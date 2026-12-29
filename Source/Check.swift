import Foundation
import AVFoundation
import SwiftUI
@main struct Check {
    static func main() throws {
        setbuf(stdout,nil)
        if ProcessInfo.processInfo.environment["OOF_IMPORT_ONLY"]=="1" {
            runGrooveTagChecks()
            runGrooveTempoChecks()
            try runImportChecks()
            return
        }
        if ProcessInfo.processInfo.environment["OOF_STYLE_ONLY"]=="1" {runAccentChecks();return}
        if ProcessInfo.processInfo.environment["OOF_PROJECT_AUDIO_ONLY"]=="1" {
            runProjectAudioChecks()
            runProjectChecks()
            return
        }
        if ProcessInfo.processInfo.environment["OOF_LIBRARY_ONLY"]=="1" {
            LibraryChecks.run()
            if !Factory.isolatedTest {runProjectChecks()}
            return
        }
        if ProcessInfo.processInfo.environment["OOF_TRIGGER_ONLY"]=="1" {
            runTriggerChecks()
            return
        }
        if ProcessInfo.processInfo.environment["SPROUT_RECORD_ONLY"]=="1" {
            RecordChecks.run(Bank.read([URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")]))
            return
        }
        if ProcessInfo.processInfo.environment["SPROUT_COOK_ONLY"]=="1" {
            let bank=Bank.read([URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")])
            runFactoryChecks()
            CursorChecks.checkUnisonScore(bank)
            try RhythmChecks.run(bank)
            return
        }
        if ProcessInfo.processInfo.environment["SPROUT_ALIGNMENT_ONLY"]=="1" {
            let bank=Bank.read([URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")])
            runToneChecks()
            ConvergenceChecks.run(bank)
            CursorChecks.run(bank)
            DownbeatChecks.run(bank)
            MixedChecks.run(bank)
            return
        }
        if ProcessInfo.processInfo.environment["SPROUT_MIXED_ONLY"]=="1" {
            MixedChecks.run(Bank.read([URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")]))
            return
        }
        if ProcessInfo.processInfo.environment["SPROUT_TRACKS_ONLY"]=="1" {
            TrackChecks.run(Bank.read([URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")]))
            return
        }
        runToneChecks()
        runGrooveTagChecks()
        runGrooveTempoChecks()
        try runImportChecks()
        runRoutingChecks()
        runFXChecks()
        LibraryChecks.run()
        runProjectChecks()
        runProjectAudioChecks()
        runTriggerChecks()
        if ProcessInfo.processInfo.environment["SPROUT_TONES_ONLY"]=="1" {return}
        PairChecks.checkDenseMorph()
        glueChecks()
        runFactoryChecks()
        if ProcessInfo.processInfo.environment["SPROUT_FACTORY_ONLY"]=="1" {return}
        runNativeChecks()
        runAccentChecks()
        print("World: "+World.groups.map{$0.0+" "+String($0.1.count)}.joined(separator:", "))
        print("Feel: "+Feel.list.map{$0.title}.joined(separator:" / "))
        print("Direct",World.direct.count,"Apple / Logic",World.apple.count,"Preview",World.previews.count)
        precondition(World.direct.allSatisfy{!$0.preview} && World.previews.allSatisfy{$0.preview})
        print("Reverb convolution",LocalRoom.shared != nil)
        var passes=0,steps=0,changedByE=0,changedByV=0,heldByV=0,filled=0
        var levels=[Double](),cutLoops=0
        for item in World.all {
            let loaded=Bank.read([item.url])
            guard let file=loaded.files.first,let bpm=Double(item.tempo) else{
                print("FAILED to open",item.id);continue
            }
            let pool=Pool([file],.auto)
            if pool.kind != .loop || abs(pool.bpm-bpm)>0.08 || pool.cycle%pool.barSize != 0 || pool.cycle>256 || file.sr != 48000 {
                print("BAD duration",item.title,file.duration,bpm,pool.bpm,pool.cycle);continue
            }
            pool.set(0,Int((bpm*10).rounded()))
            pool.set(1,100);pool.set(2,0);pool.set(3,0);pool.set(4,0);pool.set(5,100)
            sprout_reset(pool.core)
            let n=Int(ceil(48_000.0*Double(pool.takeSteps)*15/bpm))
            var l=[Float](repeating:0,count:n+2),r=l
            sprout_run(pool.core,Int32(n+2),&l,&r)
            let frames=Int(sprout_saved_frames(pool.core))
            let high=l.reduce(Float(0)){max($0,abs($1))}
            if !l.allSatisfy({$0.isFinite}) || !r.allSatisfy({$0.isFinite}) || high<0.005 || high>1 || abs(frames-n)>1{
                print("BAD audio",item.title,high,frames,n);continue
            }
            sprout_reset(pool.core)
            pool.set(14,1)
            var fL=[Float](repeating:0,count:n+2),fR=fL
            sprout_run(pool.core,Int32(n+2),&fL,&fR)
            precondition(fL.allSatisfy{$0.isFinite && abs($0)<=0.991} && fR.allSatisfy{$0.isFinite && abs($0)<=0.991})
            precondition(abs(Int(sprout_saved_frames(pool.core))-n)<=1)
            if fL != l || fR != r {changedByE+=1}
            else {print("No echo in first section",item.title)}
            precondition(pool.get(17)==0 && pool.get(20)==0)
            pool.set(14,0)
            sprout_reset(pool.core)
            let press=min(26000,n/5),ending=min(n,press+72000),count=ending-press
            sprout_run(pool.core,Int32(press),&fL,&fR)
            pool.set(34,1)
            sprout_run(pool.core,Int32(count),&fL,&fR)
            precondition(pool.get(35)>=0 && pool.get(16)==0 && pool.get(20)==0)
            var hit:Float=0,heldEnergy:Float=0
            for j in 0..<count{
                precondition(fL[j].isFinite && fR[j].isFinite && max(abs(fL[j]),abs(fR[j]))<0.991)
                let wet=max(abs(fL[j]-l[press+j]),abs(fR[j]-r[press+j]))
                if j<26000{hit=max(hit,wet)}
                if j>32000{heldEnergy+=wet*wet}
            }
            let level=sqrt(heldEnergy/Float(max(1,count-32000)))
            if hit>0.001{changedByV+=1}
            if level>0.001{heldByV+=1}
            #if CHECK
            if ProcessInfo.processInfo.environment["FREEZE_STATS"] != nil {print("FREEZE",hit,level,item.title)}
            #endif
            pool.set(34,0)
            sprout_reset(pool.core)
            let preset=PedalBank.defaults(passes%6).map{Int32($0)}
            sprout_pedal(pool.core,preset,Int32(preset.count))
            pool.set(21,1)
            let duration=min(n,Int(ceil(48_000.0*Double(pool.barSize)*15/bpm)))
            sprout_run(pool.core,Int32(duration),&fL,&fR)
            precondition(pool.get(22)>0 && pool.get(35)==0)
            var audible=false
            for j in 0..<duration{
                precondition(fL[j].isFinite && fR[j].isFinite && max(abs(fL[j]),abs(fR[j]))<0.991)
                if abs(fL[j]-l[j])>0.0001 || abs(fR[j]-r[j])>0.0001{audible=true}
            }
            if audible && pool.get(41)>0{cutLoops+=1}else{print("No F in first bar",item.title)}
            pool.set(21,0)
            sprout_reset(pool.core)
            pool.set(28,1)
            // Test the very first bar, including files with no prior audio
            // history. Stay two frames clear of a fractional clock boundary.
            sprout_run(pool.core,1,&fL,&fR)
            precondition(pool.get(29)==2 && pool.get(30)==pool.barSize,item.title)
            let planned=pool.get(32)
            precondition((1...pool.barSize).contains(planned) && pool.get(33)==1,item.title)
            let more=7_200_000*pool.barSize/pool.get(0)-3
            precondition(more>0 && more<n+2)
            sprout_run(pool.core,Int32(more),&fL,&fR)
            precondition(pool.get(29)==2 && pool.get(30)==1 && pool.get(33)==planned,item.title)
            var before=0.0,after=0.0,different=false
            for j in 0..<more {
                precondition(fL[j].isFinite && fR[j].isFinite && max(abs(fL[j]),abs(fR[j]))<=0.991)
                // The reference above starts one frame before this block.
                let x=l[j+1],y=r[j+1]
                before+=Double(x*x+y*y)
                after+=Double(fL[j]*fL[j]+fR[j]*fR[j])
                if abs(fL[j]-x)>0.0001 || abs(fR[j]-y)>0.0001 {different=true}
            }
            precondition(after>0 && different,"Silent or unchanged G fill: "+item.title)
            if before>0 {
                let delta=10*log10(after/before)
                levels.append(delta)
                if ProcessInfo.processInfo.environment["FILL_STATS"] != nil {
                    print("G level",String(format:"%.2f",delta),planned,item.title)
                }
            }
            sprout_run(pool.core,6,&fL,&fR)
            precondition(pool.get(29)==0 && pool.get(30)==0 && pool.get(32)==0 && pool.get(33)==0)
            filled+=1
            steps+=pool.cycle
            passes+=1
        }
        print("F Glitch",cutLoops,"of",passes)
        print("G first-bar fills",filled,"of",passes)
        if !levels.isEmpty{
            levels.sort()
            print("Filled bar vs original bar (dB), min / median / max",levels[0],levels[levels.count/2],levels.last!)
        }
        print("World passed",passes,"of",World.all.count,steps,"segments in total")
        print("E changed first section of",changedByE,"out of",passes)
        print("V percussion check",changedByV,"taps,",heldByV,"sustains of",passes)
        precondition(passes==World.all.count)
        let fmt=AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
        func data(_ name:String, _ n:Int)->Sample{
            let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(n))!
            buf.frameLength=buf.frameCapacity
            for channel in 0..<2{buf.floatChannelData![channel].initialize(repeating:0,count:n)}
            return Sample(data:buf,name:name)
        }
        let a=data("hat.aiff",22050), b=data("kick.wav",16000),c=data("loop.wav",176400),d=data("voice.wav",230000)
        let bank=Pool([a,b],.auto)
        precondition(bank.kind == .hits && bank.ranges.count==2)
        let loop=Pool([c],.auto)
        precondition(loop.kind == .loop && loop.ranges.count==32 && loop.bpm==120)
        let field=Pool([d],.auto)
        precondition(field.kind == .field && field.ranges.count == 32)
        for k in [20,40,80,120,140]{for i in k*441..<(k+3)*441{d.l[i]=1}}
        precondition(d.split(.field,grid:16).count==6)
        print("PASS: file groups, loop grid / tempo, transient and sustained segmentation")
        let temp=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString+".wav")
        do{var conf=fmt.settings;conf[AVLinearPCMIsNonInterleaved]=false;let w=try AVAudioFile(forWriting:temp,settings:conf);try w.write(from:c.data)}
        defer{try? FileManager.default.removeItem(at:temp)}
        let loaded=Bank.read([temp])
        precondition(loaded.files.first?.n==c.n)
        let p=Player()
        p.install(loaded,loop,.loop,true)
        p.values=[80,85,100,35];p.act(0)
        let old=p.pool.get(8)
        var l=[Float](repeating:0,count:6000),r=l
        func pass()->[Int]{
            var log=[Int]()
            sprout_reset(p.pool.core)
            for _ in 0..<32{
                sprout_run(p.pool.core,6000,&l,&r)
                log.append(p.pool.get(10))
            }
            return log
        }
        let log=pass()
        precondition(Set(log).count>3 && log==pass())
        p.pool.set(8,old+1);precondition(p.pool.get(8) != old)
        p.values[0]=0
        precondition(pass().allSatisfy{$0 == -1})
        p.act(3)
        precondition(p.held && p.pool.get(8)==old && log == pass())
        p.pressE(true);precondition(p.pool.get(14)==1 && p.pool.get(7)==0)
        p.pressE(false);precondition(p.pool.get(14)==0 && log == pass())
        print("PASS: WAV decoding, hold, seed change, zero density, restore, echo routing")
        let dub=URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")
        guard FileManager.default.fileExists(atPath:dub.path) else {
            print("No local demo. Optional WAV integration test skipped.")
            return
        }
        let bb=Bank.read([dub])
        RecordChecks.run(bb)
        ConvergenceChecks.run(bb)
        CursorChecks.run(bb)
        DownbeatChecks.run(bb)
        MixedChecks.run(bb)
        try RhythmChecks.run(bb)
        let pp=Pool(bb.files,.auto)
        precondition(pp.kind == .loop && pp.cycle==32 && pp.bpm==96)
        let low=Pool([data("Dub 77 bpm.aif",Int((240*44100.0/77).rounded()))],.auto)
        precondition(low.cycle==16 && abs(low.bpm-77)<0.005)
        precondition(pp.hasRoom == (LocalRoom.shared != nil))
        let runner=Player()
        runner.install(bb,pp,.auto,true)
        runner.volume=100;runner.values=[100,0,0,0]
        sprout_reset(pp.core)
        var reference=[Float]()
        let s=bb.files.first!
        for i in 0..<s.n{reference.append(s.l[i]);reference.append(s.r[i])}
        func render(_ frames:Int,block:Int=256)->[Float]{
            var a=[Float](repeating:0,count:block),b=a,result=[Float]()
            result.reserveCapacity(2*frames)
            for f in stride(from:0,to:frames,by:block){
                let n=min(block,frames-f)
                sprout_run(pp.core,Int32(n),&a,&b)
                for j in 0..<n{result.append(a[j]);result.append(b[j])}
            }
            return result
        }
        let clean=render(s.n)
        let clean2=render(s.n,block:311)
        precondition(clean==reference && clean==clean2)
        print("PASS: 2 neutral passes bit-exact against decoded source, 77 BPM and 96 BPM")
        runner.values=[100,70,100,100]
        runner.original(true)
        let ab=render(s.n)
        runner.original(false)
        precondition(ab==reference)
        runner.values=[70,52,0,30]
        let anchors=[0,8,16,24,26]
        var tested=0
        for i in 1...20 {
            pp.set(8,901*i)
            sprout_reset(pp.core)
            for j in 0..<32 {
                _=render(7500,block:7500)
                if anchors.contains(j){precondition(pp.get(10)==j);tested+=1}
                precondition(pp.get(10)==j || ![3,15,23,31].contains(pp.get(10)))
            }
        }
        print("PASS: protected \(tested) of \(tested) strong attacks and excluded near-silent replacements")
        runner.values=[100,35,24,12]; pp.set(8,109)
        runner.act(0)
        sprout_reset(pp.core)
        let before=render(s.n)
        pp.set(8,56912)
        let changed=render(s.n)
        precondition(changed != before)
        runner.act(3)
        sprout_reset(pp.core)
        precondition(render(s.n,block:192)==before)
        runner.pressE(true,shift:true)
        let altered=render(s.n/2)
        runner.pressE(false)
        let released=render(s.n/2)
        // With Feel at 12%, allow up to 90 frames of time offset and a
        // 4 ms join. The rest of the locked phrase must remain bit exact.
        let joinSamples=2*(90+192)
        precondition(released.dropFirst(joinSamples)==before.suffix(s.n).dropFirst(joinSamples))
        let last=altered+released
        precondition(last != before && last.count==480000)
        _=render(55000)
        guard let capture=runner.take() else {fatalError("Capture missing")}
        precondition(last==capture)
        let save=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("Loop-\(UUID().uuidString).wav")
        defer{try? FileManager.default.removeItem(at:save)}
        try Player.write(capture,to:save)
        let again=Bank.read([save])
        let source=again.files[0]
        precondition(source.n==s.n && source.sr==48000)
        var delta:Float=0
        for i in 0..<source.n{delta=max(delta,abs(source.l[i]-last[i*2]),abs(source.r[i]-last[i*2+1]))}
        precondition(delta<0.000001)
        print("PASS: locked recall identical, momentary cut restored, last complete take (240000 frames) reimported, peak error \(delta)")
        let bpmStart=runner.bpm
        precondition(runner.typeBPM(" 112.5 ") && runner.bpm==112.5 && runner.pool.get(0)==1125)
        precondition(runner.typeBPM("98,3") && runner.bpm==98.3)
        for bad in ["a","nil","241","-120","0","nan","inf","39.9",""]{
            precondition(!runner.typeBPM(bad) && runner.bpm==98.3)
        }
        runner.setBPM(241);precondition(runner.bpm==240)
        runner.setBPM(39);precondition(runner.bpm==40)
        runner.setBPM(bpmStart)
        print("PASS: tempo decimals, commas, limits and invalid edits")
        runner.values=[100,0,0,0]
        runner.volume=100
        runner.lock(true)
        func reset(){
            runner.releaseEffects()
            sprout_reset(pp.core)
        }
        reset()
        let dry=render(s.n)
        reset()
        runner.spaceOut(true)
        let minimal=render(s.n,block:113)
        precondition(pp.get(27)==8 && minimal != dry)
        // Count starts rather than the tail of the preceding stroke. Any
        // continuation must have fully faded by halfway through a rest.
        reset();runner.spaceOut(true)
        var survivors=[Int]()
        for j in 0..<32{
            let chunk=render(7500,block:257)
            precondition(chunk.elementsEqual(minimal[j*15000..<(j+1)*15000]))
            if j>=16 && pp.get(10)>=0{survivors.append(j)}
            if pp.get(10)<0{precondition(chunk.suffix(7500).allSatisfy{$0==0})}
        }
        precondition(!survivors.isEmpty && survivors.count<=4)
        precondition(Set(survivors.map{$0/4}).count>=3)
        runner.spaceOut(false)
        precondition(render(s.n).dropFirst(176)==dry.dropFirst(176) && pp.get(27)==0)
        let fillStep=7500,fillBeat=4*fillStep,fillBar=16*fillStep
        func playFill(_ block:Int)->[Float]{
            reset();runner.answer()
            var piece=render(fillStep,block:block)
            let planned=pp.get(32)
            precondition(pp.get(29)==2 && pp.get(30)==16 && (1...16).contains(planned) && pp.get(33)==1)
            piece+=render(fillBar-fillStep,block:block)
            precondition(pp.get(29)==2 && pp.get(30)==1 && pp.get(33)==planned)
            precondition(!piece.elementsEqual(dry.prefix(piece.count)))
            let next=render(fillBar,block:block)
            precondition(pp.get(29)==0 && pp.get(30)==0 && pp.get(32)==0 && pp.get(33)==0)
            // Allow the return splice, then require the original second bar
            // at its exact source position, without an added effect tail.
            precondition(next.dropFirst(4096).elementsEqual(dry.dropFirst(2*fillBar+4096)))
            piece+=next
            precondition(runner.take()==piece && render(s.n)==dry)
            return piece
        }
        let firstFill=playFill(99)
        precondition(playFill(511)==firstFill)
        // The retired kit flag can still round-trip in an old project, but
        // must no longer send key 43 or change the sound of the fill.
        precondition(!runner.otherKit && pp.get(43)==0)
        runner.otherKit=true
        precondition(playFill(127)==firstFill && pp.get(43)==0)
        runner.otherKit=false
        print("PASS: G starts cold, stays callback-independent, captures the fill and restores the next bar")
        reset();runner.answer();runner.answer()
        precondition(render(s.n)==dry && pp.get(29)==0)
        // A tap between beats waits until the next beat. A second tap
        // during that wait erases it without disturbing even one sample.
        let midBeat=fillStep+fillStep/2
        reset();_=render(midBeat);runner.answer();_=render(1)
        precondition(pp.get(29)==1 && pp.get(30)==3 && pp.get(33)==0)
        runner.answer()
        precondition(render(s.n-midBeat-1).elementsEqual(dry.dropFirst(2*(midBeat+1))) && pp.get(29)==0)
        reset();_=render(midBeat);runner.answer()
        let waiting=render(fillBeat-midBeat)
        precondition(waiting.elementsEqual(dry[(2*midBeat)..<(2*fillBeat)]) && pp.get(29)==1 && pp.get(30)==1)
        let fromBeat=render(fillStep)
        precondition(pp.get(29)==2 && pp.get(30)==12 && pp.get(33)==1)
        let restOfBar=render(fillBar-fillBeat-fillStep)
        precondition(pp.get(29)==2 && pp.get(30)==1 && pp.get(32)==pp.get(33))
        precondition(!restOfBar.elementsEqual(dry[(2*(fillBeat+fillStep))..<(2*fillBar)]))
        _=render(1);precondition(pp.get(29)==0)
        // A press right on the beat must enter on that same beat.
        reset();_=render(fillBeat);runner.answer()
        precondition(render(fillStep)==fromBeat && pp.get(29)==2 && pp.get(30)==12)
        runner.answer()
        precondition(render(fillBeat-fillStep).elementsEqual(restOfBar.prefix(2*(fillBeat-fillStep))))
        precondition(pp.get(29)==3 && pp.get(30)==9)
        _=render(1)
        precondition(pp.get(29)==0 && pp.get(30)==0)
        let resumed=render(s.n-2*fillBeat-1)
        precondition(resumed.dropFirst(4096).elementsEqual(dry.dropFirst(4*fillBeat+2+4096)))
        // A callback may already have emitted the attack. Reuse that
        // downbeat and start filling on its next cell, without a retrigger.
        reset();_=render(fillBeat+1);runner.answer()
        precondition(render(fillStep-1).elementsEqual(dry[(2*fillBeat+2)..<(2*(fillBeat+fillStep))]))
        _=render(1)
        precondition(pp.get(29)==2 && pp.get(30)==11 && pp.get(33)==1)
        reset();runner.values[0]=0;runner.answer()
        precondition(render(s.n).allSatisfy{$0==0} && pp.get(29)==0)
        runner.values[0]=100
        reset();runner.answer();runner.spaceOut(true);runner.original(true)
        precondition(render(s.n)==dry && pp.get(29)==0 && pp.get(27)==0)
        print("PASS: S keeps",survivors.count,"slots. G beat entry, queue cancel, next-beat stop, silent track and original bypass")
        reset()
        precondition(!runner.typePitch("13") && !runner.typePitch("nan") && runner.typePitch("−3，5"))
        precondition(pp.get(39) == -35)
        let shifted=render(s.n)
        precondition(shifted != dry && shifted==runner.take())
        reset();runner.original(true)
        precondition(render(s.n)==dry)
        reset();runner.setPitch(0);runner.setBPM(72)
        let slow=render(320000)
        precondition(slow==runner.take() && slow.prefix(1400).elementsEqual(dry.prefix(1400)))
        reset();runner.tape=true
        let linked=render(320000)
        precondition(linked==runner.take() && linked != slow && linked.prefix(1400) != dry.prefix(1400))
        runner.tape=false;runner.setBPM(96)
        print("PASS: BPM independent of pitch, input, 72 / 96 BPM, tape switch, export duration")
        runner.values=[100,95,0,0]
        for speed in [72,144]{
            let span=720000/speed
            runner.setBPM(Double(speed));reset()
            var lastClip = -1
            var test=[Float](),schedule=[Int]()
            for _ in 0..<32{
                let piece=render(span,block:127)
                let at=pp.get(10)
                if lastClip>=0 && (lastClip+1)%32 != at{
                    // A changed neighbour must either continue the real
                    // source or start its bridge at the last output frame.
                    for c in 0..<2{
                        let x=test[test.count-2+c],y=piece[c]
                        let adjacent=dry[((lastClip+1)%32)*15000+c]
                        precondition(y==x || abs(y-adjacent)<0.00001)
                    }
                }
                test+=piece;schedule.append(at);lastClip=at
            }
            precondition(test==runner.take() && Set(schedule).count>4)
            reset()
            precondition(render(32*span,block:509)==test)
            for at in schedule{
                _=render(span,block:span)
                precondition(pp.get(10)==at)
            }
        }
        runner.values=[100,0,0,0];runner.setBPM(96)
        print("PASS: Chaos seams, two speeds, locked cycle, identical across callback sizes")
        reset()
        func energy(_ vals:[Float])->Float {sqrt(vals.reduce(0){$0+$1*$1}/Float(vals.count))}
        func rmsDifference(_ x:[Float],_ y:[Float])->Float{energy(zip(x,y).map(-))}
        runner.pressE(true,shift:true)
        runner.pressE(true)
        let scatter=render(s.n)
        precondition(scatter != dry && pp.get(7)==2 && pp.get(14)==0 && pp.get(19)==0 && pp.get(16)==0 && pp.get(20)==0)
        reset()
        runner.pressScatter(true)
        precondition(render(s.n,block:311)==scatter)
        runner.pressE(true)
        precondition(pp.get(14)==1 && pp.get(7)==2)
        runner.pressScatter(false)
        precondition(pp.get(14)==1 && pp.get(7)==0)
        runner.pressE(false)
        runner.pressScatter(true);runner.pressE(true,shift:true);runner.pressE(false)
        precondition(pp.get(7)==2 && !runner.echoing)
        runner.original(true)
        precondition(!runner.scattering && pp.get(7)==0)
        var versions=[[Float]]()
        for k in Player.scatterNames.indices{
            runner.scatterMode=k
            reset();runner.pressScatter(true)
            precondition(runner.stateText.contains("变形") && runner.stateText.contains(Player.scatterNames[k]))
            let v=render(s.n,block:137)
            precondition(pp.get(42)==k && v != dry && !versions.contains(v))
            precondition(v.allSatisfy{$0.isFinite && abs($0)<0.991})
            reset();runner.pressE(true,shift:true)
            precondition(render(s.n,block:509)==v)
            versions.append(v)
        }
        for k in 5...6{
            reset();runner.scatterMode=k;runner.pressScatter(true)
            runner.setPitch(3);runner.setBPM(177.3)
            let h=render(54000,block:129)
            precondition(h.allSatisfy{$0.isFinite && abs($0)<0.991})
            runner.pressScatter(false)
            runner.setPitch(0);runner.setBPM(96)
            runner.values[0]=0
            reset();runner.pressScatter(true)
            precondition(render(8000).allSatisfy{$0==0})
            runner.values[0]=100
        }
        runner.scatterMode=0
        print("PASS: C independent of E, Shift+E compatibility, ten distinct repeatable modes")
        reset()
        runner.pressE(true);runner.reverb(true);runner.original(true)
        precondition(render(s.n)==dry && pp.get(14)==0 && pp.get(19)==0)
        runner.original(false)
        // Taps shorter than a single callback must survive until that callback.
        reset()
        runner.pressE(true);runner.pressE(false)
        let tappedEcho=render(s.n,block:127)
        precondition(tappedEcho != dry && pp.get(17)==0 && pp.get(20)==0)
        reset()
        runner.reverb(true);runner.reverb(false)
        let tappedRoom=render(s.n,block:477)
        precondition(tappedRoom != dry && pp.get(16)==0 && pp.get(14)==0 && pp.get(19)==0)
        precondition(tappedRoom.prefix(2048*2)==dry.prefix(2048*2))
        reset()
        runner.pressE(true);runner.pressE(false)
        precondition(render(s.n,block:522)==tappedEcho)
        reset()
        runner.reverb(true);runner.reverb(false)
        precondition(render(s.n,block:112)==tappedRoom)
        print("PASS: sub-buffer E and D taps, independent of callback size. Shift-E and A do not launch either effect.")
        // Stagger the presses and releases. Independently rendered returns
        // must sum to the simultaneous result below the safety knee.
        func returns(_ e:Bool,_ d:Bool)->[Float]{
            reset()
            if e {runner.pressE(true);runner.pressE(true,shift:true)}
            var result=render(48000)
            precondition(pp.get(14)==(e ? 1:0) && pp.get(7)==0 && pp.get(19)==0)
            if d {runner.reverb(true)}
            result+=render(96000)
            precondition(pp.get(14)==(e ? 1:0) && pp.get(19)==(d ? 1:0))
            if !e {precondition(pp.get(16)==0)}
            if !d {precondition(pp.get(17)==0 && pp.get(20)==0)}
            runner.pressE(false)
            result+=render(48000)
            precondition(pp.get(14)==0 && pp.get(19)==(d ? 1:0))
            runner.reverb(false)
            result+=render(s.n-192000)
            precondition(result==runner.take() && result.allSatisfy{$0.isFinite && abs($0)<=0.991})
            return result
        }
        let eOnly=returns(true,false),dOnly=returns(false,true),both=returns(true,true)
        precondition(eOnly != dry && dOnly != dry && both != eOnly && both != dOnly)
        var checked=0,err:Float=0
        for i in dry.indices where abs(eOnly[i])<0.8 && abs(dOnly[i])<0.8 && abs(both[i])<0.8 {
            let diff=abs((eOnly[i]-dry[i])+(dOnly[i]-both[i]))
            err=max(err,diff);checked+=1
        }
        print("Parallel null check",checked,"samples, max error",err)
        precondition(checked>dry.count*9/10 && err<0.000001)
        reset()
        runner.values[0]=0
        runner.pressE(true);runner.reverb(true)
        precondition(render(s.n).allSatisfy{$0==0})
        runner.values[0]=100
        print("PASS: independent E and D returns, staggered releases, dry gain, silent input, exact export")
        // Both keys run the same panel. Gestures must keep their own key-down
        // edges, and only the shared wet return should enter a targeted throw.
        // Keep the original free-time, dry-through fixture for routing and
        // per-control comparisons. The new saved voice uses SYNC and KILL DRY.
        let referenceVoice=(0..<Int(PedalSlots)).map{Int(sprout_pedal_default(Int32($0)))}
        runner.pedal.voices[0]=referenceVoice
        func gesture(_ keys:Int,hold:Bool,send:Int,block:Int)->[Float]{
            reset()
            var out=render(26000,block:block)
            if keys&1 != 0{runner.cut(true)}
            if keys&2 != 0{runner.freeze(true)}
            if !hold{runner.cut(false);runner.freeze(false)}
            out+=render(12000,block:block)
            precondition((pp.get(22)>0)==(keys&1 != 0) && (pp.get(35)>0)==(keys&2 != 0))
            if send&1 != 0 {runner.pressE(true)}
            if send&2 != 0 {runner.reverb(true)}
            precondition(pp.get(14)==0 && pp.get(19)==0)
            precondition(pp.get(24)==(send&1) && pp.get(25)==((send>>1)&1))
            out+=render(90000,block:block)
            runner.cut(false);runner.freeze(false)
            out+=render(3200,block:block)
            precondition(pp.get(22)==0 && pp.get(35)==0)
            precondition(pp.get(24)==(send&1) && pp.get(25)==((send>>1)&1))
            runner.releaseEffects()
            out+=render(s.n-131200,block:block)
            precondition(pp.get(24)==0 && pp.get(25)==0)
            precondition(out==runner.take() && out.allSatisfy{$0.isFinite && abs($0)<=0.991})
            return out
        }
        for key in [1,2]{
            let short=gesture(key,hold:false,send:0,block:127)
            let sustained=gesture(key,hold:true,send:0,block:255)
            precondition(short==gesture(key,hold:false,send:0,block:513))
            precondition(sustained==gesture(key,hold:true,send:0,block:733))
            precondition(short.prefix(52000)==dry.prefix(52000) && short.suffix(150000)==dry.suffix(150000))
            precondition(sustained != short && sustained != dry && sustained.suffix(90000)==dry.suffix(90000))
            let withEcho=gesture(key,hold:true,send:1,block:160)
            let withRoom=gesture(key,hold:true,send:2,block:303)
            let withBoth=gesture(key,hold:true,send:3,block:256)
            precondition(withEcho != sustained && withRoom != sustained && withBoth != withRoom && withBoth != withEcho)
            precondition(withBoth.prefix(76000)==sustained.prefix(76000))
        }
        reset();runner.freeze(true);runner.cut(true)
        _=render(48000);precondition(pp.get(41)==1 && pp.get(35)==3 && pp.get(22)==2)
        runner.pressE(true);runner.reverb(true)
        precondition(pp.get(24)==1 && pp.get(25)==1 && pp.get(14)==0 && pp.get(19)==0)
        runner.cut(false);_=render(18000)
        precondition(pp.get(22)==0 && pp.get(35)==3)
        runner.original(true);_=render(18000)
        precondition(pp.get(22)==0 && pp.get(35)==0 && pp.get(24)==0 && pp.get(25)==0)
        print("PASS: independent F/V, short and held, targeted throws, callback sizes, dry comparison and export")
        reset()
        runner.pressE(true);runner.reverb(true);runner.freeze(true)
        precondition(pp.get(14)==1 && pp.get(19)==1 && pp.get(24)==0 && pp.get(25)==0)
        runner.original(true)
        precondition(render(s.n)==dry && pp.get(35)==0)
        runner.original(false)
        reset()
        runner.values[0]=0;runner.freeze(true);runner.pressE(true);runner.reverb(true)
        precondition(render(s.n).allSatisfy{$0==0} && pp.get(35)>=0)
        reset()
        runner.values[0]=100;pp.set(24,1);pp.set(25,1)
        precondition(render(s.n)==dry)
        pp.set(24,0);pp.set(25,0)
        print("PASS: E/D-first keeps its routing, dry compare, reset and no dry drum in isolated returns")
        func pedalPass(_ keys:Int,_ block:Int=256)->[Float] {
            reset()
            var result=render(26000,block:block)
            if keys&1 != 0{runner.cut(true)}
            if keys&2 != 0{runner.freeze(true)}
            result+=render(122000,block:block)
            precondition(pp.get(22)>=0 && pp.get(35)>=0)
            runner.cut(false);runner.freeze(false)
            result+=render(92000,block:block)
            precondition(result==runner.take() && result.allSatisfy{$0.isFinite && abs($0)<0.991})
            return result
        }
        precondition(PedalBank.ranges.count==Int(PedalSlots) && runner.pedal.valid)
        func checkPanel(){
            for (i,x) in runner.pedal.active.enumerated(){precondition(pp.get(Int(PedalKey)+i)==x)}
        }
        checkPanel()
        precondition(pedalPass(0)==dry)
        let nativeG=pedalPass(1),nativeF=pedalPass(2),nativeBoth=pedalPass(3)
        precondition(nativeG != dry && nativeF != dry && nativeG != nativeF)
        precondition(nativeBoth != nativeG && nativeBoth != nativeF)
        precondition(nativeBoth.prefix(52000)==dry.prefix(52000) && nativeBoth.suffix(70000)==dry.suffix(70000))
        precondition(pedalPass(3,521)==nativeBoth)
        for (i,value) in [(0,0),(1,0),(4,247),(9,9),(10,0),(12,2),(13,10),(14,0),(15,16),(16,121),(22,1),(26,1),(6,1),(42,1)]{
            runner.pedal.voices[0]=referenceVoice;runner.editPedal(i,value)
            let y=pedalPass(3)
            print("Panel parameter",i,"RMS delta",rmsDifference(y,nativeBoth))
            precondition(y != nativeBoth && (i != 0 || y==dry))
        }
        runner.resetPedal()
        precondition(runner.pedal.active==PedalBank.defaults(0))
        var voices=[[Float]]()
        for k in 0..<8{
            runner.selectPedal(k);checkPanel()
            let both=pedalPass(3)
            precondition(both != dry && !voices.contains(both))
            voices.append(both)
            runner.editPedal(0,0)
            // Kill Dry mutes the direct path independently of the wet mix.
            if runner.pedal.active[24] != 0 {
                let muted=pedalPass(3)
                precondition(muted[70000..<240000].allSatisfy{$0==0})
                precondition(muted.suffix(70000)==dry.suffix(70000))
                runner.editPedal(24,0)
            }
            precondition(pedalPass(1)==dry && pedalPass(2)==dry)
            runner.selectPedal((k+1)%8);checkPanel()
            runner.selectPedal(k);checkPanel()
            precondition(runner.pedal.active[0]==0)
            runner.resetPedal();checkPanel()
            precondition(pedalPass(3)==both)
        }
        runner.pedal=PedalBank()
        reset();runner.cut(true);runner.freeze(true)
        for n in 0..<300{
            runner.selectPedal(n%8)
            runner.editPedal(12,(n*7)%128);runner.editPedal(16,(n*3)%128)
            runner.room2016=n%101
            checkPanel()
            precondition(render(413).allSatisfy{$0.isFinite && abs($0)<0.991})
            precondition(pp.get(22)>0 && pp.get(35)>0)
        }
        runner.pedal=PedalBank()
        print("PASS: shared mix mutes both channels, eight distinct presets survive edits, switches and reset")
        runner.room2016=65
        let ambient=pedalPass(0,113)
        precondition(ambient.prefix(1514)==dry.prefix(1514) && ambient != dry)
        precondition(ambient==pedalPass(0,517))
        let combined=pedalPass(3)
        precondition(combined != nativeBoth && combined != ambient)
        // Drive the room with the same recorded percussion, then mute the
        // source. Compare decay after normalizing away the wet level.
        func roomFall(_ amount:Int)->(Float,Float){
            reset();runner.room2016=amount;runner.values[0]=100
            let head=render(90000)
            runner.values[0]=0
            _=render(15000)
            let tail=render(72000)
            let a=energy(Array(tail.prefix(19200)))
            let b=energy(Array(tail[48000..<67200]))
            precondition(a>0 && b<a && head.prefix(1514)==dry.prefix(1514))
            runner.values[0]=100
            return (rmsDifference(head,Array(dry.prefix(head.count))),b/a)
        }
        let nearRoom=roomFall(20),midRoom=roomFall(50),wideRoom=roomFall(95)
        precondition(nearRoom.0<midRoom.0 && midRoom.0<wideRoom.0)
        precondition(nearRoom.1<midRoom.1 && midRoom.1<wideRoom.1)
        reset();runner.room2016=100
        _=render(72000)
        runner.room2016=0
        let settled=render(20000)
        precondition(settled.dropFirst(16000).elementsEqual(dry[160000..<184000]))
        print("PASS: master room keeps the attack, grows in level and decay, double-click off returns to exact dry")
        runner.room2016=0
        precondition(pedalPass(0)==dry)
        reset()
        print("PASS: Onward Live, Glitch, Freeze, both, 6 slots, controls, stereo room, bypass and export")
        var orig=0,cut=0,doubles=0
        for seed in 1...20{
            pp.set(8,seed*179)
            runner.values=[70,32,0,0]
            func mask(_ hard:Bool)->[Int]{
                reset()
                runner.pressE(hard,shift:true)
                var previousDouble = -7
                return (0..<32).map{ index in
                    _=render(7500,block:7500)
                    if pp.get(18)>0{
                        precondition(hard && !anchors.contains(index) && pp.get(10) >= 0 && index-previousDouble>=7)
                        previousDouble=index;doubles+=1
                    }
                    return pp.get(10)
                }
            }
            let normal=mask(false), reduced=mask(true)
            reset()
            runner.pressE(true)
            for i in normal.indices{
                _=render(7500,block:7500)
                precondition(pp.get(10)==normal[i])
                if normal[i] == -1 || anchors.contains(i){precondition(pp.get(19)==0)}
                if normal[i] == -1{precondition(reduced[i] == -1)}
                if anchors.contains(i){precondition(reduced[i]==i)}
                if normal[i] >= 0{orig+=1}
                if reduced[i] >= 0{cut+=1}
            }
        }
        precondition(cut<orig && cut>310 && doubles>0 && cut+doubles<orig)
        print("PASS: retained all rests and anchors across 20 runs. Active slots:",orig,"->",cut,"and",doubles,"isolated doubles")
        pp.set(8,109)
        runner.values=[100,0,0,0]
        reset()
        let start=render(7500)
        runner.pressE(true)
        let part1=render(9600)
        runner.pressE(false)
        let part2=render(s.n-7500-9600)
        let echoed=start+part1+part2
        precondition(echoed.count==dry.count && echoed != dry && echoed==runner.take()!)
        precondition(echoed.allSatisfy{$0.isFinite && abs($0)<=0.991})
        precondition(pp.get(17)==0 && pp.get(20)==0)
        var firstWet = -1
        precondition(echoed.prefix(22000*2)==dry.prefix(22000*2))
        print("PASS: exact unity dry including E press and release before any wet arrives")
        for i in 7500..<(s.n-2) {
            if abs(echoed[i*2]-dry[i*2])>0.0001 || abs(echoed[i*2+1]-dry[i*2+1])>0.0001 {firstWet=i;break}
        }
        print("Echo tap. First wet frame",firstWet,"for a 22500-frame delay, with attack catch")
        precondition(firstWet>=22500 && firstWet<7500+22500+1000)
        var stereoDiff:Float=0
        for i in 29000..<40000{
            stereoDiff+=abs((echoed[i*2]-dry[i*2])-(echoed[i*2+1]-dry[i*2+1]))
        }
        precondition(stereoDiff>1)
        _=render(420000)
        let returned=render(s.n)
        precondition(returned==render(s.n))
        print("PASS: stereo tail decayed, return to dry and last take with echo")
        reset()
        runner.reverb(true)
        let head=render(22000)
        precondition((0...3).contains(pp.get(17)))
        let rise=render(58000)
        precondition((57...63).contains(pp.get(17)))
        let wide=render(s.n-80000)
        precondition(pp.get(17)==100)
        let loud=head+rise+wide
        precondition(loud.prefix(2048*2)==dry.prefix(2048*2) && pp.get(16)==0)
        precondition(rmsDifference(loud,dry) > rmsDifference(tappedRoom,dry))
        precondition(loud.allSatisfy{$0.isFinite && abs($0)<=0.991})
        print("PASS: progressive long press and peak ceiling",loud.map{abs($0)}.max()!)
        runner.releaseEffects()
        runner.values[0]=0
        let decay=render(13*48000)
        let near=energy(Array(decay[48000..<144000]))
        let far=energy(Array(decay[336000..<432000]))
        precondition(near>far && far>0.0001 && decay.suffix(48000).allSatisfy{$0==0})
        precondition(pp.get(17)==0)
        print("PASS: room opens with an early field and a delayed return, release RMS",near,"->",far,"then silence")
        runner.values[0]=100
        reset()
        precondition(render(s.n)==dry)
        runner.values[0]=0
        reset()
        runner.reverb(true)
        precondition(render(s.n).allSatisfy{$0==0})
        runner.releaseEffects()
        runner.values[0]=100
        print("PASS: room reset does not leak older audio, no return from silence")
        for profile in Feel.list{
            runner.setFeel(profile.title)
            precondition(pp.get(15)==profile.style.rawValue)
            reset()
            let applied=render(s.n)
            precondition(applied != dry)
            runner.original(true)
            let raw=render(s.n)
            precondition(raw.dropFirst(176)==reference.dropFirst(176))
        }
        print("PASS: all local accent profiles, A bypass and durations")
        runner.profile=0;reset()
        runner.reverb(true)
        for j in 0..<160{
            runner.setBPM([40.0,240.0,132.5,77.4][j%4])
            runner.pressE(j%2==0,shift:j%5==0)
            let x=render(4800)
            precondition(x.allSatisfy{$0.isFinite && abs($0)<=0.991})
        }
        reset()
        runner.bpm=96;runner.lockTempo=true
        if !Feel.list.isEmpty {runner.profile=1}
        runner.lock(true)
        print("PASS: tempo changes while D and E active")
        runner.setPitch(-3.5);runner.tape=true;runner.scatterMode=6;runner.otherKit=true
        let domain="local.SproutTest.\(UUID().uuidString)"
        let defaults=UserDefaults(suiteName:domain)!
        defer{defaults.removePersistentDomain(forName:domain)}
        runner.selectPedal(1);runner.editPedal(13,29)
        runner.selectPedal(4);runner.editPedal(12,85);runner.room2016=27
        runner.persist(defaults)
        let reopened=Player()
        reopened.reopen(defaults)
        let limit=Date().addingTimeInterval(3)
        while reopened.busy && Date()<limit{RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
        precondition(reopened.memory?.seed==109 && reopened.held && !reopened.playing && reopened.stamp==109 && reopened.values==runner.values)
        precondition(reopened.lockTempo && reopened.profile==runner.profile)
        precondition(reopened.pedal==runner.pedal && reopened.pool.get(79)==85 && reopened.room2016==27 && reopened.pool.get(112)==27)
        precondition(reopened.scatterMode==6 && reopened.otherKit && reopened.pool.get(42)==6 && reopened.pool.get(43)==0)
        let previous=try JSONDecoder().decode(Memory.self,from:Data(#"{"seed":5,"controls":[81,31,21,31],"bpm":100,"pitch":3,"tape":true}"#.utf8))
        precondition(previous.valid)
        reopened.apply(previous)
        precondition(reopened.pedal==PedalBank())
        precondition(reopened.scatterMode==0 && !reopened.otherKit && reopened.tape && reopened.pitch==3)
        reopened.apply(runner.snapshot)
        precondition(reopened.pitch == -3.5 && reopened.tape && reopened.pedal.slot==4)
        // Inject the exact 0.4.12 mode flag and obsolete per-key values.
        // A previous switch to Sprout must not suppress the saved pedal settings.
        var oldSession=try JSONSerialization.jsonObject(with:JSONEncoder().encode(runner.snapshot)) as! [String:Any]
        var oldPedal=oldSession["pedal"] as! [String:Any]
        for wasOn in [false,true] {
            oldPedal["enabled"]=wasOn;oldSession["pedal"]=oldPedal
            oldSession["glitchTone"]=2;oldSession["freezeTone"]=3
            oldSession["sounds"]=["tones":Array(repeating:Array(repeating:50,count:11),count:12)]
            let old=try JSONDecoder().decode(Memory.self,from:JSONSerialization.data(withJSONObject:oldSession))
            precondition(old.valid)
            reopened.apply(old)
            precondition(reopened.pedal==runner.pedal && reopened.pedal.slot==4)
            precondition(reopened.pool.get(Int(PedalKey)+12)==85 && reopened.room2016==27)
            reopened.selectPedal(1);precondition(reopened.pool.get(Int(PedalKey)+13)==29)
            let encoded=try JSONSerialization.jsonObject(with:JSONEncoder().encode(reopened.snapshot)) as! [String:Any]
            precondition(encoded["sounds"]==nil && encoded["glitchTone"]==nil && encoded["freezeTone"]==nil)
            precondition((encoded["pedal"] as! [String:Any])["enabled"]==nil)
        }
        print("PASS: 0.4.12 migration from either mode, selected slot, custom edits and room")
        print("PASS: reopened source, knobs, profiles, tempo lock and locked capture without starting playback")
        if !World.all.isEmpty {
            let browse=Player()
            func loaded(){
                let limit=Date().addingTimeInterval(5)
                while browse.busy && Date()<limit {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
                precondition(!browse.busy && browse.ready)
            }
            browse.stepWorld(1);loaded()
            precondition(browse.worldIndex==0 && browse.values==[100,0,0,0])
            browse.lockTempo=true;browse.setBPM(88.7)
            browse.stepWorld(-1);loaded()
            precondition(browse.bpm==88.7 && browse.worldIndex==browse.browsing.count-1)
            browse.lockTempo=false
            browse.stepWorld(1);loaded()
            precondition(browse.bpm==Double(World.all[0].tempo)!)
            if let first=World.apple.first{
                browse.choose(first);loaded()
                precondition(browse.browsing.count==World.apple.count && browse.worldIndex==0)
                browse.stepWorld(-1);loaded()
                precondition(browse.worldItem?.caf != nil && browse.worldIndex==World.apple.count-1)
            }
            if let first=World.previews.first{
                browse.choose(first);loaded()
                precondition(browse.browsing.count==World.previews.count && browse.worldIndex==0)
                browse.stepWorld(-1);loaded()
                precondition(browse.worldItem?.preview==true)
            }
            precondition(Set(World.regions.map{$0.id}).count==World.regions.count)
            for (index,item) in World.regions.enumerated(){
                if index==0{browse.choose(item)}else{browse.stepWorld(1)}
                loaded()
                precondition(browse.worldIndex==index && browse.worldItem?.id==item.id)
                precondition(browse.meter==item.regionalMeter && browse.activeMeter==browse.meter)
                precondition(browse.browsing.count==World.regions.count && browse.isLoop)
                let pool=browse.pool
                let bar=browse.meter == .recorded ? pool.sourceBar:browse.meter.steps
                precondition(pool.barSize==bar && pool.takeSteps%bar==0)
                sprout_reset(pool.core)
                let n=Int(ceil(720000*Double(pool.takeSteps)/browse.bpm))
                var l=[Float](repeating:0,count:n+2),r=l
                sprout_run(pool.core,Int32(n+2),&l,&r)
                precondition(abs(Int(sprout_saved_frames(pool.core))-n)<2)
                precondition(l.allSatisfy{$0.isFinite && abs($0)<1} && l.contains{abs($0)>0.005})
            }
            if !World.regions.isEmpty{
                browse.stepWorld(1);loaded()
                precondition(browse.worldIndex==0)
                browse.choose(World.all[0]);loaded()
                precondition(browse.region==nil && browse.meter == .recorded)
            }
            print("PASS: regional presets",World.regions.count)
            print("PASS: loading world items, separate source lists, wrap-around, tempo lock, original tempo")
        }

    }
}
