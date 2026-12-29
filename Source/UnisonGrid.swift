import Foundation

// Infer rhythm once per prepared take. Values here are measured in
// sixteenths, never audio frames. The saved onsets remain available for
// re-analysis and source slicing. No fitting occurs on the audio thread.
enum UnisonGrid {
    static func fit(_ played:[Double],widths:[Int])->[Double]{
        guard !played.isEmpty,!widths.isEmpty else{return played}
        let count=Double(widths.count)
        var bars=[[(Int,Double)]](repeating:[],count:widths.count)
        for i in played.indices{
            let p=played[i]*count
            var bar=min(widths.count-1,Int(p))
            var local=(p-Double(bar))*Double(widths[bar])
            // Anticipated downbeats belong to the new figure. Never
            // wrap the closing pickup into a rest at the start of a take.
            if bar+1<widths.count && local>=Double(widths[bar])-0.32 {
                local-=Double(widths[bar]);bar+=1
            }
            bars[bar].append((i,local))
        }
        var output=played
        for bar in widths.indices where !bars[bar].isEmpty {
            let notes=bars[bar].sorted{$0.1==$1.1 ? $0.0<$1.0:$0.1<$1.1}
            let times=notes.map{$0.1}
            let grid=targets(times,length:widths[bar])
            for (j,note) in notes.enumerated(){
                output[note.0]=(Double(bar)+grid[j]/Double(widths[bar]))/count
            }
        }
        return output
    }

    // Compare overlapping runs of up to eight onsets. Short guesses
    // should not split a steady roll into unrelated little triples.
    private static func runs(_ times:[Double],_ end:Double,_ goals:inout [Double]){
        guard times.count>=4 else{return}
        var score=[Double](repeating:-1,count:times.count)
        for i in 0...times.count-4{
            for gap:Double in [0.5,2.0/3,1,4.0/3,2,8.0/3,4]{
                let unit:Double=gap==0.5 ? 0.5:gap==gap.rounded() ? 1:2.0/3
                let first=max(0,(times[i]/unit).rounded()*unit)
                let edge=gap==0.5 ? 0.25:0.325
                var error=0.0
                for j in i..<min(i+8,times.count){
                    let at=first+Double(j-i)*gap
                    let e=abs(times[j]-at)
                    if at>=end-1e-6 || e>edge{break}
                    error+=e*e
                    let count=j-i+1
                    if count<4{continue}
                    let rms=sqrt(error/Double(count))
                    if rms>0.22{continue}
                    let fit=Double(count)-6*rms
                    for k in i...j where fit>score[k]{
                        score[k]=fit;goals[k]=first+Double(k-i)*gap
                    }
                }
            }
        }
    }

    static func targets(_ times:[Double],length:Int)->[Double]{
        guard !times.isEmpty else{return []}
        // Evaluate runs as a whole. A single early sixteenth does not
        // justify changing all its neighbours into a triplet figure.
        let inferred=PhraseTiming.destinations(times,length:length)
        var goals=inferred.map{item -> Double in
            let t=item.time
            if !item.regular{return t.rounded()}
            let ternary=(t*1.5).rounded()/1.5
            if abs(t-ternary)<0.00001{return ternary}
            // A repeated swung offbeat gets one stable subdivision.
            let half=(2*t).rounded()/2
            return abs(ternary-t)<abs(half-t) ? ternary:half
        }
        // A triplet can begin with a rest. Test each complete group,
        // requiring two displaced attacks that favour the ternary grid.
        for i in times.indices.dropFirst(){
            let x=times[i-1],y=times[i]
            let binary=abs(x-x.rounded())+abs(y-y.rounded())
            for span:Double in [2,4,8] {
                let beat=(x/span).rounded()*span,gap=span/3
                let dx=x-beat-gap,dy=y-beat-2*gap
                if abs(dx)<0.24 && abs(dy)<0.24 && abs(dx-dy)<0.23 &&
                    binary>abs(dx)+abs(dy)+0.20 && beat>=0 && beat+span<=Double(length){
                    goals[i-1]=beat+gap;goals[i]=beat+2*gap
                    break
                }
            }
        }
        // A syncopation can have several 32nd offbeats without a pair
        // colliding on a single sixteenth. Require three close matches
        // within a beat before preserving that finer subdivision.
        var offbeats=[Int]()
        for i in times.indices {
            let tick=floor(times[i])+0.5
            guard abs(times[i]-tick)<0.075 else{continue}
            if let last=offbeats.last,floor(times[last])==floor(times[i]){continue}
            offbeats.append(i)
            if offbeats.count>=3 {
                let recent=offbeats.suffix(3)
                if let first=recent.first,times[i]-times[first]<4.15 {
                    for j in recent{goals[j]=floor(times[j])+0.5}
                }
            }
        }
        let end=Double(length)
        runs(times,end,&goals)
        for i in times.indices{
            goals[i]=min(end-0.5,max(0,goals[i]))
        }
        // A flam or a roll can contain several attacks in one grid
        // cell. Refine just the colliding run, leaving the established
        // neighbours untouched. Never merge separate played notes.
        var i=1
        while i<goals.count{
            if goals[i]>goals[i-1]+1e-7{i+=1;continue}
            let start=i-1
            var last=i
            while last+1<goals.count && goals[last+1]<=goals[start]+1e-7{last+=1}
            let low=start==0 ? -1.0:goals[start-1]
            let high=last+1<goals.count ? goals[last+1]:end
            var div=2
            while true{
                let scale=Double(div)
                let first=max(0,Int(floor(low*scale+1e-7))+1)
                let limit=Int(ceil(high*scale-1e-7))-1
                if limit-first>=last-start {
                    var floorTick=first
                    for j in start...last{
                        let nearest=Int((times[j]*scale).rounded())
                        let tick=min(limit-(last-j),max(floorTick,nearest))
                        goals[j]=Double(tick)/scale
                        floorTick=tick+1
                    }
                    break
                }
                div*=2
            }
            i=last+1
        }
        return goals
    }
}

// The score describes the attack grid, not the length or pitch of the PCM.
// A hit lasts until the next hit or the end of its beat. A silent beat
// stays a rest, so even a long tail can never create another attack.
final class RhythmScore {
    // The playback cursor updates up to six times per step. Only rebuild
    // the immutable pages when an input to the notation actually changes.
    // Keep one entry per player without retaining the clip or its audio.
    final class Cache {
        private struct Input:Equatable {
            let bar,bars,unit:Int
            let groups:[Int]
            let positions:[Double]
        }
        private var last:(input:Input,book:RhythmScore)?
        func score(bar:Int,bars:Int,unit:Int,groups:[Int],positions:[Double])->RhythmScore {
            let input=Input(bar:bar,bars:bars,unit:unit,groups:groups,positions:positions)
            if let last, last.input==input {return last.book}
            let book=RhythmScore(bar:bar,bars:bars,unit:unit,groups:groups,positions:positions)
            last=(input,book)
            return book
        }
    }
    struct Mark {
        // Six display ticks per sixteenth can represent both ordinary
        // eighths and sixteenths, and either kind of triplet exactly.
        let step, length, beat, duration: Int
        let rest, triplet: Bool
        let onset: Int // highlight at the performed time, independently of spelling
        var flags: Int { rest || length >= 4 ? 0 : length == 0 ? 3 : length == 1 ? 2 : 1 }
        var dotted: Bool { length == 3 || length == 6 || (!triplet && duration == 9) }
    }
    struct Page {
        let bar, part, parts: Int
        let steps: Range<Int>
        let marks: [Mark] // empty = a full measure rest
        var entry: Int { min(steps.lowerBound, marks.first?.onset ?? steps.lowerBound) }
    }

    let bars: Int
    let pages: [Page]

    init(bar: Int, bars: Int, unit: Int, groups: [Int], positions: [Double]) {
        self.bars = bars
        let cycle = bar * bars
        let total=cycle*6
        // Keep fractional positions until a whole figure has been scored.
        // Rounding each attack to sixteenths first biases triplets at both
        // ends. Allow a pushed beat across its printed boundary, but do not
        // wrap a late pickup to the start of the recording.
        let strikes=positions.map{min(Double(total).nextDown,max(0,$0*Double(total)))}.sorted()
        var cursor=0
        func stop(at bound:Int)->Int{
            var i=cursor
            let cutoff=bound==total ? Double(total):Double(bound)-2.1
            while i<strikes.count && strikes[i]<cutoff{i+=1}
            return i
        }
        func halfStep(_ tick:Double)->Bool {
            let phase=tick/6
            return abs(phase-phase.rounded(.down)-0.5)<0.000001
        }
        // Compare a regular three-note figure with straight subdivisions.
        // A small common push or pull is better evidence than three unrelated
        // near misses. Do not infer a triplet from an isolated swung pair.
        func triple(_ notes:ArraySlice<Double>,_ beat:Int,_ spacing:Int)->[Mark]?{
            let count=notes.count
            guard count==3 || count==2 else{return nil}
            // A resolved 32nd is not a slightly early sixteenth-triplet.
            if notes.contains(where:halfStep){return nil}
            let base=Double(beat),gap=Double(spacing)
            var cells=[Double?](repeating:nil,count:3)
            var errors=[Double](),binary=0.0
            for note in notes{
                let x=note-base
                let i=Int((x/gap).rounded())
                guard (0..<3).contains(i),cells[i]==nil else{return nil}
                cells[i]=note
                errors.append(x-Double(i)*gap)
                binary+=abs(x-(x/6).rounded()*6)
            }
            // Two off-grid syllables filling slots 2 and 3 can also
            // describe an initial triplet rest. A single syncopation cannot.
            if count==2 && (cells[0] != nil || binary<2.5){return nil}
            let bias=max(-1.5,min(1.5,errors.reduce(0,+)/Double(count)))
            let tolerance=min(1.8,gap*0.36)
            var cost=abs(bias)*0.4
            for e in errors {
                if abs(e)>2.15 || abs(e-bias)>tolerance{return nil}
                cost+=abs(e-bias)
            }
            guard cost+0.6<binary else{return nil}
            return (0..<3).map{i in
                let at=beat+i*spacing
                return Mark(step:at,length:spacing/4,beat:beat,duration:spacing,
                            rest:cells[i]==nil,triplet:true,onset:cells[i].map{Int($0.rounded())} ?? at)
            }
        }
        func straight(_ points:ArraySlice<Double>,from:Int,to:Int,beat:Int)->[Mark]{
            let span=to-from
            let near=points.map{max(0,min(span/6-1,Int((($0-Double(from))/6).rounded())))}
            // Keep the exact 32nd grid used by the sequencer, even if the
            // played offbeat has no neighbour sharing its sixteenth.
            let fine=points.contains(where:halfStep) || Set(near).count != points.count
            let grid=fine ? 3:6
            let slots=span/grid
            var hits=[(step:Int,onset:Int)](),last = -1
            for (i,p) in points.enumerated(){
                let nearest=Int(((p-Double(from))/Double(grid)).rounded())
                let lo=last+1,hi=slots-(points.count-i)
                let slot=points.count<=slots ? min(hi,max(lo,nearest)):min(slots-1,max(0,nearest))
                hits.append((from+slot*grid,Int(p.rounded())))
                last=slot
            }
            var result=[Mark](),i=0,now=from
            while now<to {
                let hit=i<hits.count && hits[i].step==now
                let onset=hit ? hits[i].onset:now
                if hit{i+=1}
                let next=i<hits.count ? hits[i].step:to
                let gap=next-now
                // Dotted rests inside a beat are less clear than two rests.
                // A zero-duration ornament is printed only above 32nd speed.
                let values=hit ? [36,24,18,12,9,6,3,0]:[36,24,12,6,3,0]
                let d=values.first{$0<=gap} ?? gap
                result.append(Mark(step:now,length:d/6,beat:beat,duration:d,
                                   rest:!hit,triplet:false,onset:onset))
                now+=d
            }
            return result
        }
        var beats = [Int]()
        if unit == 2, groups.reduce(0,+) * unit == bar {
            for n in groups {
                if n == 4 { beats += [4,4] } else { beats.append(n * unit) }
            }
        } else if unit == 2, bar % 6 == 0 {
            beats = Array(repeating:6,count:bar/6)
        } else {
            for start in stride(from: 0, to: bar, by: 4) { beats.append(min(4,bar-start)) }
        }

        var sheets = [Page]()
        for measure in 0..<bars {
            let from = measure * bar*6, end = from + bar*6
            if stop(at:end)==cursor{
                sheets.append(Page(bar: measure, part: 0, parts: 1, steps: from..<end, marks: []))
                continue
            }
            var packets = [[Mark]](), beat = from
            var beatIndex=0
            while beatIndex<beats.count {
                let width=beats[beatIndex]
                beatIndex+=1
                if width==4 && beatIndex<beats.count && beats[beatIndex]==4 {
                    let j=stop(at:beat+48)
                    if let group=triple(strikes[cursor..<j],beat,16){
                        packets.append(group);beat+=48;cursor=j;beatIndex+=1
                        continue
                    }
                }
                let limit=beat+width*6,finish=stop(at:limit)
                if width==4,let group=triple(strikes[cursor..<finish],beat,8){
                    packets.append(group);cursor=finish;beat=limit
                    continue
                }
                var notes=[Mark](),start=beat,first=cursor
                // Test each eighth on its own, including compound meters.
                for at in stride(from:beat,to:limit-11,by:12){
                    let j=stop(at:at+12)
                    if let group=triple(strikes[cursor..<j],at,4){
                        if at>start{notes+=straight(strikes[first..<cursor],from:start,to:at,beat:beat)}
                        notes+=group;start=at+12;first=j
                    }
                    cursor=j
                }
                if start<limit{notes+=straight(strikes[first..<finish],from:start,to:limit,beat:beat)}
                cursor=finish
                // Extremely dense rolls may need more than one line.
                while notes.count>16{
                    var split=16
                    while split>1 && notes[split].triplet && notes[split].step != notes[split].beat{split-=1}
                    packets.append(Array(notes.prefix(split)));notes.removeFirst(split)
                }
                packets.append(notes)
                beat=limit
            }

            // Break only between beats. A typical 4/4 bar, even if entirely
            // sixteenths, fits in one view. Balance longer bars across pages.
            var sections = [[Mark]](), segment = [Mark]()
            var left = packets.reduce(0) { $0 + $1.count }
            for group in packets {
                let target = Double(left) / ceil(Double(left) / 16)
                if !segment.isEmpty && (segment.count + group.count > 16 ||
                    Double(segment.count) + Double(group.count) / 2 > target) {
                    sections.append(segment)
                    left -= segment.count
                    segment = []
                }
                segment += group
            }
            sections.append(segment)
            for (i, row) in sections.enumerated() {
                guard let first = row.first, let last = row.last else { continue }
                sheets.append(Page(bar: measure, part: i, parts: sections.count,
                    steps: first.step..<(last.step + last.duration), marks: row))
            }
        }
        pages = sheets
    }
}
