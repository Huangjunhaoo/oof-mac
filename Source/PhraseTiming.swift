import Foundation
import AVFoundation

// Analyse a finished take on the loader queue. Only the playback destinations
// move. Saving, converting and exporting still use the original PCM.
enum PhraseTiming {
    private struct Hit {
        let frame:Int
        let weight:Float
    }

    private static func attacks(_ sample:Sample)->[Hit] {
        let n=sample.n,l=sample.l,r=sample.r
        defer{withExtendedLifetime(sample){}}
        // Use the same 2 ms bins and refractory period as the phrase slicer.
        // Look at each channel separately so out-of-phase stereo survives.
        let hop=96,spacing=2016 // 2 ms bins, 42 ms including pre-roll
        var top:Float=0,slow:Float=0,prior:Float=0,al:Float=0,ar:Float=0
        var recent=[Float](repeating:0,count:10),last = -spacing
        var hits=[Hit]()
        for i in stride(from:0,to:n,by:hop){
            let end=min(i+hop,n)
            var peak:Float=0,edge:Float=0
            for j in i..<end{
                let a=l[j],b=r[j]
                peak=max(peak,abs(a),abs(b))
                edge=max(edge,abs(a-al),abs(b-ar))
                al=a;ar=b
            }
            let power=peak+0.75*edge
            if i-last>=spacing && power>max(0.00002,0.06*top) && power>1.8*slow && power>1.35*prior {
                last=max(0,i-hop)
                // Reject periodic peaks in a continuing low note. Refine the
                // accepted onset within this bin, not at the peak of the note.
                let bed=recent.max() ?? 0
                // When only the very first samples land at the end of a
                // bin, use its neighbour for confidence, not for placement.
                var crest=peak
                for j in end..<min(end+hop,n){crest=max(crest,abs(l[j]),abs(r[j]))}
                if crest>=0.0006 && crest>1.6*bed {
                    let floor=max(0.12*peak,1.1*bed)
                    var start=i
                    while start<end-1 && max(abs(l[start]),abs(r[start]))<floor{start+=1}
                    hits.append(Hit(frame:start,weight:crest-bed))
                }
            }
            recent[(i/hop)%recent.count]=peak
            top=max(power,0.995*top)
            slow+=0.095*(power-slow);prior=power
        }
        return hits
    }

    // The first frame past a barline can still belong to a ringing
    // note. Only a new, measured onset asks for another bar of playback.
    static func hasAttack(_ sample:Sample, from frame:Int)->Bool {
        attacks(sample).contains { $0.frame>=frame && $0.weight>0.001 }
    }

    // All times are in sixteenths from the start of this bar. Three
    // successive notes must fit one subdivision together. Choosing the
    // closest grid for each note alone pulls laid-back eighths into triplets.
    static func destinations(_ times:[Double], length:Int)->[(time:Double,regular:Bool)]{
        let count=times.count
        var goals=times.map{$0.rounded()}
        var regular=[Bool](repeating:false,count:count)
        var cost=[Double](repeating:.infinity,count:count)
        if count>=3 {
            for i in 0..<(count-2){
                // Sixteenth-, eighth- and quarter-note triplets. A figure
                // can enter on the "and" after a rest or halfway through a bar.
                let width=(times[i+2]-times[i])/2
                let gap=width<1 ? 2.0/3:(width<2 ? 4.0/3:8.0/3)
                let tolerance=min(0.31,gap*0.36)
                guard abs(width-gap)<tolerance else{continue}
                let mean=(times[i]+times[i+1]+times[i+2])/3
                let middle=(mean*1.5).rounded()/1.5
                guard middle>=gap-0.0001,middle+gap<Double(length)-0.0001 else{continue}
                let e0=times[i]-(middle-gap),e1=times[i+1]-middle,e2=times[i+2]-(middle+gap)
                let worst=max(abs(e0),abs(e1),abs(e2))
                guard worst<tolerance else{continue}
                let spread=max(e0,e1,e2)-min(e0,e1,e2)
                guard spread<min(0.38,gap*0.46) else{continue}
                let score=spread+worst
                for j in i...i+2 where score<cost[j] {
                    goals[j]=middle+Double(j-i-1)*gap
                    regular[j]=true;cost[j]=score
                }
            }
        }

        // Measure swing against nearby quarter-note anchors. A consistent
        // common delay is removable while the player's long/short ratio is
        // preserved. Require a second pair and no intervening sixteenth.
        var pairs=[(index:Int,beat:Int,lag:Double)]()
        for i in times.indices.dropFirst() where !regular[i]{
            let start=(times[i-1]/4).rounded()*4
            let down=times[i-1]-start
            let late=times[i]-times[i-1]-2
            if abs(down)<0.39 && (0.09...0.83).contains(late) && start+2<Double(length){
                pairs.append((i,Int(start),late))
            }
        }
        for pair in pairs{
            let mates=pairs.filter{abs($0.beat-pair.beat)<=12 && abs($0.lag-pair.lag)<0.13}
            guard mates.count>=2 else{continue}
            let swing=mates.map{$0.lag}.sorted()
            let center=(swing[(swing.count-1)/2]+swing[swing.count/2])*0.5
            goals[pair.index]=Double(pair.beat+2)+center
            regular[pair.index]=true
        }

        // A run of straight hits sharing one offset gives stronger evidence
        // of latency than a single early or late pickup. Also accept a run
        // of three slightly late downbeats after a long rest.
        let lag=zip(times,goals).map(-)
        for i in times.indices where !regular[i]{
            let neighbours=max(0,i-3)...min(i+3,count-1)
            let support=neighbours.filter{abs(lag[$0]-lag[i])<0.085}
            if support.count>=3 && abs(lag[i])<0.39{regular[i]=true}
        }
        return Array(zip(goals,regular))
    }

    static func markers(_ sample:Sample, window:RecordWindow, bars:Int)->[(source:Int32,target:Int32)] {
        guard sample.sr==48000,sample.n>=576,sample.n<=576000,
              !sample.data.format.isInterleaved,sample.data.floatChannelData != nil,
              window.step.isFinite,window.step>0,(1...16).contains(bars) else{return []}
        let sizes=window.pattern.isEmpty ? [window.bar]:window.pattern
        guard sizes.allSatisfy({(1...256).contains($0)}) else{return []}
        // The pattern already starts at the first captured bar. Keep the
        // renderer's 4:5 (or 5:4) division, even at fractional frame tempos.
        var boundaries=[0]
        for j in 0..<bars{boundaries.append(boundaries[j]+sizes[j%sizes.count])}
        let step=Double(sample.n)/Double(boundaries[bars])
        guard abs(step-window.step*sample.sr)<=max(1,0.02*step) else{return []}
        let hits=attacks(sample)
        guard !hits.isEmpty else{return []}
        let ticks=hits.map{Double($0.frame)/step}
        // Reset the local grid at each real barline, including e.g.
        // 5/8 -> 7/8. A duple fill and a triplet can share one measure.
        var goals=[(time:Double,regular:Bool)](),first=0
        for bar in 0..<bars {
            let start=Double(boundaries[bar]),end=Double(boundaries[bar+1])
            var last=first
            while last<ticks.count,ticks[last]<end{last+=1}
            let local=ticks[first..<last].map{$0-start}
            let grid=destinations(local,length:boundaries[bar+1]-boundaries[bar])
            for point in grid{
                // Do not pull a pickup forward into the following bar.
                let time=point.time+start
                goals.append((time>=end-0.0001 ? ticks[goals.count]:time,point.regular))
            }
            first=last
        }
        let range=min(0.265*step,0.046*sample.sr)
        var edits=[(source:Int32,target:Int32,weight:Float)]()
        for (i,hit) in hits.enumerated(){
            let goal=goals[i],delta=goal.time*step-Double(hit.frame)
            // A flam must not collapse onto a single destination.
            if i>0 && abs(goals[i-1].time-goal.time)<0.0001{continue}
            if i+1<hits.count && abs(goals[i+1].time-goal.time)<0.0001{continue}
            let reach=goal.regular ? min(0.39*step,0.058*sample.sr):range
            guard abs(delta)>0.004*sample.sr,abs(delta)<reach else{continue}
            // Preserve some of the player's touch. Limit movement on fast
            // pairs relative to both neighbours, even if both are edited.
            let before=i>0 ? hit.frame-hits[i-1].frame:sample.n
            let after=i+1<hits.count ? hits[i+1].frame-hit.frame:sample.n
            let cap=min(0.049*sample.sr,Double(min(before,after))*0.24)
            let move=Int(max(-cap,min(cap,delta*(goal.regular ? 0.84:0.72))).rounded())
            let target=hit.frame+move
            guard target>=0,target<sample.n,move != 0 else{continue}
            edits.append((Int32(hit.frame),Int32(target),hit.weight))
        }
        if edits.count>128 {
            // Distribute the archived marker budget across the whole take.
            // Repeated hits of equal strength must not lose the last bars.
            let all=edits
            edits=(0..<128).map{i in
                let span=(i*all.count/128)..<((i+1)*all.count/128)
                return all[span].max{$0.weight<$1.weight}!
            }
        }
        return edits.map{($0.source,$0.target)}
    }
}
