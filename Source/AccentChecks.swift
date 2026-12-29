import Foundation
import AVFoundation

// Check the display against the actual gain on a flat test signal. This
// runs even when the optional Live recordings are absent. There is no I/O.
private func checkAccentMarks(){
    let d=sprout_new()!
    defer{sprout_free(d)}
    let step=3000 // 240 BPM
    for i in 0..<16 {
        let value:Float=i==3 ? 0:([1,5,10,15].contains(i) ? 0.24:0.08)
        let probe=[Float](repeating:value,count:step)
        precondition(sprout_add(d,probe,probe,Int32(step),48000,0)==1)
    }
    for (key,value) in [(0,2400),(1,100),(5,100),(6,1),(12,16),(31,16)] {
        sprout_set(d,Int32(key),Int32(value))
    }
    // A nine-cell template rotates on every source wrap in all three meters.
    let profile:[Float]=[1.7,0.54,0.54,1.7,0.54,1.7,0.54,0.54,0.54]
    let late=[Float](repeating:0,count:profile.count)
    precondition(sprout_profile(d,1,Int32(profile.count),late,profile)==1)
    sprout_prepare(d)
    func marks(_ preview:Bool)->UInt64 {sprout_accent_marks(d,preview ? 1:0)}
    func clear(){precondition(marks(true)==0 && marks(false)==0)}
    for meter in [BarChoice.recorded,.seven8,.fifteen] {
        sprout_meter(d,Int32(meter.code),0)
        let bar=meter == .recorded ? 16:meter.steps
        var l=[Float](repeating:0,count:bar*step),r=l
        func oneBar()->[Float] {
            sprout_run(d,Int32(bar*step),&l,&r)
            // At the center of each cell, the gain slew has settled and
            // the previous slice no longer contributes to the signal.
            return (0..<bar).map{l[$0*step+step/2]}
        }
        sprout_set(d,15,0);sprout_reset(d)
        let raw=oneBar()
        clear()
        for slot:Int32 in [1,23] {
            sprout_set(d,15,slot);sprout_reset(d)
            let first=marks(true)
            precondition(first != 0 && first>>bar==0)
            if bar==60 {precondition(first>>32 != 0)}
            if bar==16 && slot==23 {precondition(first==0x8422)}
            for lap in 0..<2 {
                let accented=oneBar()
                var measured:UInt64=0
                for i in 0..<bar where accented[i]>raw[i]*1.0001 {
                    measured |= UInt64(1)<<i
                }
                precondition(marks(false)==measured && marks(true)==first)
                if lap==0 || slot==23 {precondition(measured==first)}
                else {precondition(measured != first)}
            }
            sprout_set(d,1,0);clear();sprout_set(d,1,100)
            sprout_track_gain(d,0);clear();sprout_track_gain(d,100)
            sprout_set(d,13,1);clear();sprout_set(d,13,0)
            precondition(marks(true)==first)
        }
    }
    print("PASS: accent previews and live marks match gain in 4/4, 7/8 and 15/4, including rests and mute")
}

// Exercise a single recorded bar against longer envelopes. Compare local
// stereo energies so that constant gain changes cannot pass this check.
func runAccentChecks(){
    checkPlayingStyles()
    checkAccentMarks()
    let step=6000 // 48 kHz at 120 BPM
    let root=World.core.appendingPathComponent("Samples/Loops/Drums/Percussion")
    let slots=Feel.list.map{$0.style.rawValue}+[23]
    precondition(slots.count==47 && Set(slots).count==47)
    var runs=0,worst=Double.infinity,largestDrift=0.0
    for name in ["Djembe 120 bpm.wav","Clapping Flamenco 120 bpm.aif"] {
        let url=root.appendingPathComponent(name)
        guard FileManager.default.isReadableFile(atPath:url.path) else{continue}
        let file=try! AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let rate=file.processingFormat.sampleRate,n=Int(2*rate)
        let pcm=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(n))!
        try! file.read(into:pcm,frameCount:AVAudioFrameCount(n))
        precondition(Int(pcm.frameLength)==n)
        let d=sprout_new()!
        defer{sprout_free(d)}
        withExtendedLifetime(pcm){
            let data=pcm.floatChannelData!,right=pcm.format.channelCount>1 ? 1:0
            for i in 0..<16 {
                let lo=i*n/16,hi=(i+1)*n/16
                precondition(sprout_add(d,data[0]+lo,data[right]+lo,Int32(hi-lo),rate,0)==1)
            }
        }
        for (k,v) in [(0,1200),(1,100),(5,100),(6,1),(12,16),(31,16)] {
            sprout_set(d,Int32(k),Int32(v))
        }
        Feel.install(d)
        sprout_prepare(d)
        func render(_ slot:Int,_ count:Int,compare:Bool=false,reference:[Float]?=nil)->([Float],[Double]){
            sprout_set(d,15,Int32(slot))
            sprout_set(d,13,compare ? 1:0)
            sprout_reset(d)
            var l=[Float](repeating:0,count:count*step),r=l
            sprout_run(d,Int32(l.count),&l,&r)
            var energy=[Double](repeating:0,count:count)
            for k in l.indices {
                precondition(abs(l[k])<=0.991 && abs(r[k])<=0.991)
                // Original dynamics mode may scale the waveform but must
                // never displace, reorder, or reverse it.
                if let reference {precondition(l[k]*reference[k]>=0)}
                energy[k/step]+=Double(l[k]*l[k]+r[k]*r[k])
            }
            return (l,energy)
        }
        for meter in [BarChoice.recorded,.seven8] {
            sprout_meter(d,Int32(meter.code),0)
            let bar=Int(sprout_get(d,31)),count=bar*4
            let (ref,power)=render(0,count)
            let gate=power.max()!*0.015
            precondition(gate>0)
            for slot in slots {
                let (_,wet)=render(slot,count,reference:slot==23 ? ref:nil)
                let db=power.indices.filter{power[$0]>gate}.map{10*log10(wet[$0]/power[$0])}.sorted()
                precondition(db.allSatisfy{$0.isFinite})
                let spread=db[db.count-1-db.count/10]-db[db.count/10]
                let drift=abs(10*log10(wet.reduce(0,+)/power.reduce(0,+)))
                if ProcessInfo.processInfo.environment["SPROUT_ACCENT_STATS"] != nil {
                    print("Accent",name,meter,slot,spread,drift)
                }
                precondition(spread>2 && drift<1.8,"Weak accent \(name) \(meter) \(slot) \(spread) dB, drift \(drift)")
                worst=min(worst,spread);largestDrift=max(largestDrift,drift);runs+=1
                precondition(Int(sprout_saved_frames(d))==bar*step)
                if meter == .recorded && slot != 23 && slot==GrooveStyle.gqom.rawValue{
                    precondition(zip(wet,wet.dropFirst(bar)).contains{abs($0-$1)>0.001})
                }
            }
            let raw=render(0,bar,compare:true).0
            if meter == .recorded {precondition(raw.elementsEqual(ref.prefix(bar*step)))}
            for slot in [slots.first!,23] {precondition(render(slot,bar,compare:true).0==raw)}
            sprout_set(d,1,0)
            precondition(render(23,bar).1.allSatisfy{$0==0})
            sprout_set(d,1,100)
        }
    }
    if runs>0 {print("PASS: \(runs) accent renders, min contrast \(worst) dB, max drift \(largestDrift) dB")}
    else {print("SKIP: no installed percussion recordings for accent measurements")}
}

// Listen to a known input after the full deck renderer. This runs both
// with the user's optional local envelopes and with the portable set.
private func checkPlayingStyles(){
    let families=StyleFamily.all
    let ids=families.flatMap(\.profiles)
    precondition(families.map(\.title)==["爵士","放克与嘻哈","摇滚与蓝调","四拍舞曲","碎拍舞曲","雷鬼","非洲与拉丁","奇数拍"])
    let expectedSections:[[[Int]]]=[
        [[12,24,21,25,26,27,31],[28,29,30]],
        [[10,32,33,9,16,34]],
        [[20,22,19,17,15,51,18]],
        [[11,35,36,37]],
        [[8,38,39,40]],
        [[41,42,13,44,43,6]],
        [[1,45,3,2,46],[4,5,7,47,48],[49,14,50]],
        [[52,53,54]]
    ]
    precondition(families.map(\.sections)==expectedSections)
    precondition(ids.sorted()==Array(1...22)+Array(24...54))
    precondition(ids.count==53 && Set(ids).count==53)
    let jazz=families[0].sections[0], players=families[0].sections[1]
    precondition(jazz.map(Feel.displayTitle)==["基础摇摆","互动摇摆","三拍摇摆","比波普","鼓刷","四小节轮奏","新奥尔良二线"])
    precondition(jazz.compactMap(Feel.name)==["Jazz Swing","摇摆 · Swing","Swing Waltz · 3/4","比波普 · Bebop","刷奏 · Ballad","四小节轮奏","Second Line"])
    precondition(players.map(Feel.displayTitle)==["Pharoah Sanders","John Coltrane","Alice Coltrane"])
    precondition(players.allSatisfy{Feel.guidance($0).contains("Spiritual Jazz")})
    precondition(Feel.guidance(21).contains("3/4") && Feel.guidance(25).contains("Bebop") && Feel.guidance(26).contains("Ballad"))
    precondition(Set(([0,23]+ids).map(Feel.displayTitle)).count==55)
    let restored=Player()
    for id in [0,23]+ids {
        restored.setFeel(Feel.name(id))
        precondition(restored.profile==id && restored.feelName==Feel.name(id))
    }
    print("PASS: eight families, 53 unique styles, flat jazz and regional sections, all 55 saved selections keep their original IDs")
    let entries=ids.compactMap(GrooveStyle.init(rawValue:))
    precondition(entries.map(\.rawValue).sorted()==Array(1...22)+Array(31...54))
    let slots=Feel.list
    precondition(slots.map(\.style)==GrooveStyle.allCases)
    precondition(Set(slots.map(\.gain)).count==46 && Set(entries.map(\.hint)).count==46)
    func lane(_ step:Int,late:Int=0,flat:Bool=false)->OpaquePointer{
        let d=sprout_new()!
        sprout_meter_book(d,BarChoice.book,Int32(BarChoice.book.count))
        for j in 0..<16{
            var x=[Float](repeating:0,count:step)
            let begin=j%4==2 ? late:0
            for k in begin..<step{x[k]=flat ? 0.08:0.12*exp(-0.006*Float(k-begin))}
            precondition(sprout_add(d,x,x,Int32(step),48000,0)==1)
        }
        for (k,v) in [(0,7_200_000/step),(1,100),(5,100),(6,1),(12,16),(31,16)]{
            sprout_set(d,Int32(k),Int32(v))
        }
        Feel.install(d);sprout_prepare(d);return d
    }
    for f in slots {
        let n=f.style.period
        precondition(f.gain.count==n*4 && f.late.count==n*4 && f.tint.count==n*4)
        let power=f.gain.reduce(Float(0)){$0+$1*$1}/Float(n*4)
        precondition(abs(power-1)<0.0001 && f.gain.allSatisfy{$0.isFinite && $0>0})
        precondition(f.late.allSatisfy{$0.isFinite && $0>=0} && f.tint.allSatisfy{$0.isFinite})
        let bars=(0..<4).map{Array(f.gain[($0*n)..<(($0+1)*n)])}
        precondition(Set(bars).count>1,"No phrase contour: "+f.title)
    }
    // Guard musical distinctions that are easy to lose to normalization.
    func weight(_ style:GrooveStyle,_ bar:Int,_ cell:Int)->Float {
        Feel.byID[style.rawValue]!.gain[bar*style.period+cell]
    }
    for bar in 0..<4 {
        let three:GrooveStyle=bar%2==0 ? .son32:.son23
        let two:GrooveStyle=bar%2==0 ? .son23:.son32
        for cell in [0,6,12] {precondition(weight(three,bar,cell)>weight(two,bar,cell))}
        for cell in [4,8] {precondition(weight(two,bar,cell)>weight(three,bar,cell))}
        precondition(weight(.dnb,bar,12)>weight(.dnb,bar,11))
        if bar%2==1 {precondition(weight(.jungle,bar,11)>1.4*weight(.jungle,bar,12))}
        for style in [GrooveStyle.paidushko,.rachenitsa,.kopanitsa] {
            let signature:BarChoice = style == .paidushko ? .shortFive8 : style == .rachenitsa ? .seven8 : .eleven8
            precondition(style.period == signature.steps)
            var at=0
            for group in signature.groups {
                precondition(weight(style,bar,at)>weight(style,bar,at+1))
                at+=2*group
            }
        }
    }
    print("PASS: both two-bar Son directions, distinct Jungle pickup and DnB backbeat, all 5/8, 7/8 and 11/8 group leads")
    let d=lane(3000,flat:true)
    defer{sprout_free(d)}
    let probe=[Float](repeating:1,count:64)
    for reserved:Int32 in [-1,0,23,24,30,55,10000]{
        precondition(sprout_style(d,reserved,16,64,probe,probe,probe)==0)
    }
    for f in slots {
        precondition(sprout_style(d,Int32(f.style.rawValue),Int32(f.style.period),Int32(f.late.count),f.late,f.gain,f.tint)==1)
    }
    func test(_ seq:[BarChoice],_ styles:[GrooveStyle]){
        if seq.count==1 {sprout_meter(d,Int32(seq[0].code),0)}
        else{
            let plan=seq.enumerated().reduce(UInt64(0)){$0 | (UInt64($1.element.rawValue) << ($1.offset*6))}
            sprout_meter_sequence(d,plan,0)
        }
        func render(_ slot:Int)->[[Float]]{
            sprout_set(d,15,Int32(slot));sprout_reset(d)
            var signal=[[Float]](),frame:Int64=0
            for i in 0..<max(2,seq.count){
                let cells=seq[i%seq.count].steps
                var l=[Float](repeating:0,count:cells*3000),r=l
                sprout_run(d,Int32(l.count),&l,&r)
                var cur=SproutCursor()
                precondition(sprout_cursor(d,frame,&cur)==1 && cur.styleMeasure==i && cur.pulse==0)
                precondition(cur.bar==cells && sprout_cursor_accents(d,&cur)==sprout_accent_marks(d,0))
                signal.append((0..<cells).map{l[3000*$0+2350]})
                frame+=Int64(l.count)
            }
            return signal
        }
        let base=render(0)
        for style in styles {
            let result=render(style.rawValue)
            var frame:Int64=0
            for i in result.indices{
                var cur=SproutCursor()
                precondition(sprout_cursor(d,frame,&cur)==1)
                var gold=UInt64(0)
                for j in result[i].indices where result[i][j]>base[i][j]*1.0001{gold |= 1<<j}
                precondition(sprout_cursor_accents(d,&cur)==gold,"cue mismatch \(style) \(seq) \(i)")
                frame+=Int64(result[i].count*3000)
            }
        }
    }
    for meter in [BarChoice.four,.three,.six8,.shortFive8,.seven8,.longSeven8,.eleven8,.fifteen]{
        test([meter],GrooveStyle.allCases)
    }
    test([.four,.five,.longSeven8,.six8],GrooveStyle.allCases)
    print("PASS: 46 style envelopes, 3/4, 6/8, 5/8, both 7/8 groups, 11/8, 15/4 and alternating bars agree with historical gold cues")
    // S is momentary. A queued cursor still represents the thinned bar
    // when the live DSP has already released S and moved on.
    sprout_meter(d,Int32(BarChoice.four.code),0)
    sprout_set(d,15,Int32(GrooveStyle.motorik.rawValue))
    sprout_set(d,125,8);sprout_set(d,126,1)
    sprout_reset(d);sprout_set(d,26,1)
    var l=[Float](repeating:0,count:48000),r=l
    sprout_run(d,48000,&l,&r)
    var then=SproutCursor()
    precondition(sprout_cursor(d,45000,&then)==1 && then.thin>0)
    let thinned=sprout_cursor_accents(d,&then)
    precondition(thinned != 0 && thinned.nonzeroBitCount<=4)
    for j in 0..<16 where thinned & (1<<j) != 0{precondition(l[j*3000+2350]>0.08)}
    sprout_set(d,26,0);sprout_run(d,48000,&l,&r)
    precondition(sprout_cursor_accents(d,&then)==thinned && sprout_accent_marks(d,0).nonzeroBitCount>4)
    print("PASS: S hides missing accents and the presentation cursor remembers the audible cut")
    for step in [3000,6000,12000] {
        let plain=lane(step),behind=lane(step,late:step/4)
        defer{sprout_free(plain);sprout_free(behind)}
        func hear(_ core:OpaquePointer,_ style:GrooveStyle?,_ human:Int32=0)->[Int]{
            sprout_set(core,15,Int32(style?.rawValue ?? 0));sprout_set(core,4,human)
            sprout_reset(core)
            var l=[Float](repeating:0,count:step),r=l,starts=[Int]()
            for _ in 0..<8 {
                sprout_run(core,Int32(step),&l,&r)
                starts.append(l.firstIndex{abs($0)>0.006} ?? step)
            }
            return starts
        }
        let straight=hear(plain,.motorik),swing=hear(plain,.shuffle)
        let hip=hear(plain,.hipHop),boom=hear(plain,.boomBap)
        precondition(straight.max()!<90 && swing[2]>200 && swing[0]<90)
        precondition(hip[1]>180 && hip[2]<90 && boom[4]>90 && hip[4]<90)
        precondition(abs(hear(behind,.shuffle)[2]-hear(behind,nil)[2])<30)
        precondition(abs(hear(plain,.shuffle,100)[2]-swing[2])<20)
        print("PASS: style timing at",720000/step,"BPM, frames shuffle / hip hop / backbeat",swing[2],hip[1],boom[4])
    }
}
