import Foundation
import AVFoundation

// All timestamps and PCM are injected. Never start an AudioQueue or input tap.
enum RecordChecks {
    private static let rate = 48_000.0
    private static func now() -> Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
    private static func stamp(_ seconds: Double) -> UInt64 { AVAudioTime.hostTime(forSeconds: seconds) }

    static func run(_ bank: Bank) {
        checkInputStamp()
        checkInputTiming()
        let a = Player()
        a.install(bank, Pool(bank.files,.auto), .auto, true)
        a.meterLinked = false
        a.patternLinked = false
        a.setRoute(.unison,.b)
        precondition(!a.validateUnisonCapture() && a.routeWarning.contains("B 轨"))
        precondition(a.recordGate==nil && a.cooking == .idle && a.capture==nil)
        a.setRoute(.unison,.both)
        precondition(a.validateUnisonCapture())
        let b = a.layerB
        b.install(bank, Pool(bank.files,.auto,secondary:true), .auto, true)
        a.setBPM(96)
        b.meter = .six8
        a.values = [0,0,0,0]; b.values = a.values
        a.lock(true)
        let step = 7500
        // Use a reproducible host origin for synthetic frame positions.
        let zero = 0.0
        func next(_ frame: Int) -> RecordWindow? {
            RecordWindow.next(a, frame: Int64(frame), host: zero + Double(frame)/rate)
        }
        func expect(_ frame: Int, _ downbeat: Int, _ target: BarChoice) {
            guard let w = next(frame) else { preconditionFailure("Missing next bar at frame \(frame)") }
            precondition(w.bar == target.steps && w.unit == target.unit && w.signature == target)
            precondition(abs(w.step*rate - Double(step)) < 0.001)
            precondition(abs((w.host-zero)*rate - Double(downbeat*step)) < 0.1)
        }
        func render(_ plan: [BarChoice], through tick: Int) {
            a.stop()
            a.setMeterPattern(plan)
            a.syncTracks()
            sprout_reset(a.pool.core)
            a.playing = true; b.playing = true
            precondition(next(-1) == nil && next(0) == nil)
            // Render ahead of the audible cursor, including the target bar.
            var l = [Float](repeating: 0,count: 511), r = l
            let count = tick*step+1
            for i in stride(from: 0, to: count, by: l.count) {
                sprout_run(a.pool.core, Int32(min(l.count,count-i)), &l, &r)
            }
            precondition(next(-1) == nil)
        }
        func clock(_ frame:Int,_ bar:Int,_ bars:Int,_ beat:Int,_ beats:Int) {
            a.showPosition(Int64(frame))
            precondition(a.cookBar == bar && a.cookBarCount == bars)
            precondition(a.cookBeat == beat && a.cookBeatCount == beats)
        }
        render([.four], through: 33)
        expect(0,16,.four)
        expect(12*step+703,16,.four)   // B has just wrapped, A is still in 4/4.
        expect(16*step-1,16,.four)
        expect(16*step,32,.four)       // On the downbeat means the following bar.
        expect(32*step+1,48,.four)
        // The very same presented frame is one sample before B's downbeat,
        // but a quarter note before A's. Waveform selection is immaterial.
        func armedBar(_ frame:Int,_ signature:BarChoice){
            let gate=a.armRecording()
            a.refresh(presented:Int64(frame))
            guard let w=gate.window else{preconditionFailure("Missing recording downbeat")}
            precondition(w.bar==signature.steps && w.signature==signature && w.unit==signature.unit)
            precondition(a.recordingMeterSource === (signature == .four ? a:b))
            if !a.phraseCapturing && !a.dubArmed{
                precondition(a.unisonClock.bar==w.bar && a.unisonClock.phase==0)
                precondition(a.unisonScoreBar==a.unisonMeterSource.displayBarSize)
            }
            a.clearRecordingGate()
        }
        a.setRoute(.unison,.b)
        precondition(a.validateUnisonCapture())
        armedBar(12*step-1,.six8)
        precondition(b.cookBeat==6 && a.cookBeat==3 && a.unisonLane=="B")
        precondition(RecordWindow.forPhraseImport(a.unisonMeterSource).bar==12)
        a.phraseCapturing=true
        armedBar(12*step-1,.four)
        a.phraseCapturing=false
        a.dubArmed=true
        armedBar(12*step-1,.four)
        a.dubArmed=false
        a.stop()
        b.setMeterPattern([.six8,.seven8])
        render([.four], through: 33)
        armedBar(12*step-1,.seven8)
        precondition(RecordWindow.forPhraseImport(a.unisonMeterSource).pattern==[14,12])
        armedBar(12*step,.six8)
        a.editB=true
        a.setRoute(.unison,.both)
        armedBar(12*step,.four)
        a.setRoute(.unison,.a)
        armedBar(12*step,.four)
        a.setRoute(.unison,.both)
        a.editB=false
        a.stop()
        b.meter = .six8
        print("PASS: U follows B-only 6/8 and alternating 6/8→7/8, A and A+B, phrase and overdub retain A")
        render([.four,.five], through: 53)
        expect(0,16,.five)
        precondition(next(0)?.pattern == [20,16] && next(16*step)?.pattern == [16,20])
        expect(16*step-1,16,.five)
        expect(16*step,36,.four)
        expect(30*step+3517,36,.four)
        expect(36*step-1,36,.four)
        expect(36*step,52,.five)
        clock(0,1,2,1,4)
        clock(16*step-1,1,2,4,4)
        clock(16*step,2,2,1,5)
        clock(36*step-1,2,2,5,5)
        clock(36*step,1,2,1,4)
        render([.five8,.seven8], through: 35)
        expect(0,10,.seven8)
        expect(10*step-1,10,.seven8)
        expect(10*step,24,.five8)
        expect(24*step,34,.seven8)
        clock(10*step-1,1,2,5,5)
        clock(10*step,2,2,1,7)
        clock(24*step-1,2,2,7,7)
        clock(24*step,1,2,1,5)
        render([.four,.four,.seven8], through: 48)
        clock(16*step,2,3,1,4)
        precondition(next(16*step)?.pattern == [14,16,16])
        clock(32*step,3,3,1,7)
        clock(46*step,1,3,1,4)
        a.stop()
        print("PASS: next audible A bar at 96 BPM, one-frame boundaries, mixed quarter/eighth meters, B independence and wraps")
        a.setSpeed(.half);b.setSpeed(.double)
        render([.four],through:33)
        let slow=next(0)!
        let fast=RecordWindow.next(b,frame:0,host:zero)!
        precondition(abs(slow.step*rate-15000)<0.01 && abs(slow.host*rate-240000)<0.01)
        precondition(abs(fast.step*rate-3750)<0.01 && abs(fast.host*rate-45000)<0.01)
        a.stop();a.setSpeed(.normal);b.setSpeed(.normal)
        render([.four],through:2)
        a.setSpeed(.threeQuarter)
        let pending=next(100)!
        precondition(abs(pending.step*rate-10000)<0.01 && abs(pending.host*rate-120000)<0.01)
        a.stop();a.setSpeed(.normal)
        b.meter = .four;a.meterLinked=true
        b.setSpeed(.threeQuarter)
        render([.four],through:2)
        b.setSpeed(.normal)
        var signal=[Float](repeating:0,count:500),other=signal
        for _ in 0..<310 {sprout_run(a.pool.core,500,&signal,&other)}
        let relink=RecordWindow.next(b,frame:160000,host:zero)!
        precondition(abs(relink.host*rate-80000)<0.01 && abs(relink.step*rate-7500)<0.01)
        a.stop();a.meterLinked=false
        print("PASS: half and double capture clocks, pending 3/4 before UI refresh and linked B rejoin")
        // The active project has a fractional sixteenth at 163 BPM.
        // A is in 6/4 and B cycles after four beats. The controller must
        // stay armed past B's next downbeat, without a device or a timer.
        a.setBPM(163)
        b.meter = .four
        render([.six], through: 24)
        let targetFrame=Int64(ceil(48_000*360.0/163.0))
        let at=targetFrame-1
        var boundary=SproutCursor()
        precondition(sprout_cursor(a.pool.core,at,&boundary)==1 && boundary.nextBarFrame==targetFrame)
        let plan=RecordWindow.next(a,frame:at,host:zero)!
        let clockOrigin=now()
        let live=RecordWindow.next(a,frame:at,host:clockOrigin)!
        precondition(abs((live.host-clockOrigin)*rate-1)<0.05)
        precondition(plan.unit==4 && plan.bar==24 && abs((plan.host-zero)*rate-1)<0.05)
        var downbeat=SproutCursor()
        precondition(sprout_cursor(a.pool.core,targetFrame,&downbeat)==1 && downbeat.pulse%24==0)
        let ticket=a.armRecording()
        let voice=MicCapture()
        voice.prepare(44100,channel:1,gate:ticket)
        a.capture=voice;a.cooking = .listening
        a.refresh(presented:-1)
        precondition(a.recordWaiting && ticket.window==nil && a.cookElapsed==0)
        a.refresh(presented:0)
        let start=ticket.window!.host
        precondition(a.recordWaiting && a.unisonClock.bar==24 && a.unisonClock.phase==0)
        a.refresh(presented:Int64(ceil(48_000*240/163.0)))
        precondition(a.recordWaiting && ticket.window!.host==start)
        a.finishCook()
        precondition(a.playing && !a.recordWaiting && a.cooking == .idle && a.recordGate==nil && a.capture==nil)
        a.stop()
        print("PASS: 163 BPM 6/4 over 4/4, exact fractional A boundary, deferred scheduling, re-poll, cancel and keep playback")
        checkInput(a)
        checkVoice()
        checkCaptureEnd()
        checkDub(a)
        checkPhrase(a)
        PhraseTimingChecks.run()
        checkMeterWhileRecording(bank)
        checkAutoChannels(bank)
    }

    // Poll the progress/level display while feeding the first block of a
    // manually selected input. Re-arming drains the previous analysis work,
    // so any missing attack here is independent of ring capacity or I/O.
    private static func checkMeterWhileRecording(_ bank:Bank){
        let pool=Pool(bank.files,.auto), input=FollowInput(pool)
        let format=AVAudioFormat(standardFormatWithSampleRate:rate,channels:2)!
        let frames=256
        let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames))!
        pcm.frameLength=pcm.frameCapacity
        for c in 0..<2 {pcm.floatChannelData![c].initialize(repeating:c==1 ? 0.05:0,count:frames)}
        let gate=RecordGate(), start=now()+10
        gate.schedule(RecordWindow(host:start,step:0.125,bar:16,unit:4))
        input.prepare(rate:rate,channel:2,level:45,pass:0,gate:gate)
        let reads=DispatchGroup()
        DispatchQueue.global(qos:.userInitiated).async(group:reads){
            for _ in 0..<20000 {_ = input.status(at:start)}
        }
        var missed=0
        for _ in 0..<256 {
            input.arm(0,gate:gate)
            input.append(pcm,host:start)
            let reading=input.status(at:start)
            if reading.channel != 2 || abs(reading.progress-Double(frames)/(2*rate))>1e-8{missed+=1}
        }
        reads.wait()
        input.close(commit:false)
        print("Overdub first blocks lost during meter polling:",missed,"of 256")
        precondition(missed==0)
    }

    private static func checkAutoChannels(_ bank:Bank){
        let pool=Pool(bank.files,.auto)
        let layout=AVAudioChannelLayout(layoutTag:kAudioChannelLayoutTag_DiscreteInOrder | 10)!
        let format=AVAudioFormat(standardFormatWithSampleRate:rate,channelLayout:layout)
        let n=1920,span=Double(n)/rate
        let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n))!
        pcm.frameLength=pcm.frameCapacity
        let x=pcm.floatChannelData!
        for c in 0..<10{x[c].initialize(repeating:0,count:n)}
        for i in 0..<n{x[1][i]=i%48<24 ? 0.015 : -0.015}
        for (gated,channel) in [(true,0),(false,0),(false,2)] {
            let mic=MicCapture(),follow=FollowInput(pool)
            defer{follow.close(commit:false)}
            let start=now()+1,gate=gated ? RecordGate():nil
            gate?.schedule(RecordWindow(host:start,step:0.125,bar:16,unit:4))
            mic.prepare(rate,channel:channel,gate:gate)
            follow.prepare(rate:rate,channel:channel,level:45,pass:0,gate:gate)
            func feed(_ host:Double){
                mic.append(pcm,at:stamp(host))
                follow.append(pcm,host:host)
            }
            x[8].update(repeating:0,count:n)
            for i in (1...(gated ? 5:1)).reversed(){feed(start-Double(i)*span)}
            let before=follow.status()
            if gated {
                precondition(mic.firstSeconds==nil && mic.status().peak==0)
                precondition(before.waiting && before.level==0 && before.clips==0)
            }else{
                precondition(mic.status().channel==2 && before.channel==2)
            }
            // The 5 ms attack on 9 is softer than the steady count-in on 2.
            // A new, much louder attack must also dislodge an early auto pick.
            let hit:Float=gated ? 0.009:0.24
            for i in 0..<240{x[8][i]=i%48<24 ? hit : -hit}
            feed(start)
            let expected=channel==0 ? 9:2,after=follow.status()
            precondition(mic.status().channel==expected && after.channel==expected)
            precondition(abs(after.level-CookInputLevel.meter(channel==0 ? hit:0.015))<0.0001)
            let offset=gated ? 0:n
            guard let take=mic.take() else{preconditionFailure("No channel audio")}
            precondition(take.n==offset+n)
            precondition((0..<n).allSatisfy{take.l[offset+$0]==x[expected-1][$0]})
        }
        // The same dry device buffers feed both recording paths and
        // the cue. Gain is set once, and never written to those buffers.
        for db in [0,6,12,18,24]{
            let mic=MicCapture(),follow=FollowInput(pool),cue=InputCue()
            let expected=Float(0.015)*powf(10,Float(db)/20)
            mic.prepare(rate,channel:2,gainDB:db)
            follow.prepare(rate:rate,channel:2,level:40,pass:0,gainDB:db)
            cue.prepare(rate:rate,channel:2)
            cue.checkFeed(pcm,sink:true,level:50,master:80,gainDB:db)
            mic.append(pcm);follow.append(pcm,host:now())
            precondition(abs(cue.peak-expected)<0.00001)
            precondition(abs(cue.checkRead(n)[n-1]+expected*0.40)<0.00001)
            precondition(abs(follow.status().level-CookInputLevel.meter(expected))<0.0001)
            let take=mic.take()!
            precondition(abs(take.l[0]-expected)<0.00001 && x[1][0]==0.015)
            follow.arm(9,gainDB:0);follow.append(pcm,host:now())
            precondition(abs(follow.status().level-CookInputLevel.meter(0.015))<0.0001)
            follow.close(commit:false);cue.end()
        }
        print("PASS: fixed mic gain 0 to +24 dB reaches monitor, mic and overdub once, re-arming resets it")
        print("PASS: ten-channel mic and overdub, count-in rejection, quiet pickup on 9, automatic reselection and manual 2")
    }

    private static func checkInput(_ a:Player){
        precondition(CookInputLevel.meter(0)==0 && CookInputLevel.meter(.nan)==0)
        precondition(CookInputLevel.meter(0.8)<CookInputLevel.nearClip && CookInputLevel.meter(0.9)>CookInputLevel.nearClip)
        precondition(CookInputLevel.meter(1)==1)
        // Simulate both callback orders, with no capture or transport.
        // Whichever path wins, there must be exactly one copy in the ring.
        for sink in [true,false]{
            let cue=InputCue(),pcm=buffer(2048)
            let channels=pcm.floatChannelData!
            for i in 0..<2048{channels[0][i]=0;channels[1][i]=0.50}
            cue.prepare(rate:rate,channel:0)
            cue.checkFeed(pcm,sink:sink,level:40,master:50)
            cue.checkFeed(pcm,sink:!sink,level:40,master:50)
            precondition(cue.channel==2 && cue.peak==0.50 && cue.peak==0)
            let output=cue.checkRead(2048)+cue.checkRead(2048)
            precondition(abs(output[2047]-0.10)<0.0001 && output[2048...].allSatisfy{$0==0})
            cue.checkFeed(pcm,sink:sink,level:100,master:100)
            precondition(abs(cue.checkRead(2048)[2047]-0.50)<0.0001)
            cue.checkFeed(pcm,sink:sink,level:0,master:100)
            precondition(cue.checkRead(2048).allSatisfy{$0==0})
            cue.end()
        }
        print("PASS: cue sink and tap fallback, no duplicate audio, independent monitor and master, meter and mute")
        let savedChannel=a.cookChannel
        var legacy=a.quickSettings;legacy.channel=0
        precondition(legacy.valid)
        a.applyQuick(legacy)
        a.detectedChannel=9
        precondition(a.inputChannelTitle=="输入 1" && a.quickSettings.channel==1)
        precondition(a.inputGainDB==0)
        a.setInputGainDB(12);precondition(a.inputGainDB==12)
        a.setInputGainDB(90);precondition(a.inputGainDB==12)
        a.cookChannel=3
        precondition(a.inputGainDB==0)
        a.cooking = .listening
        a.setInputGainDB(6);precondition(a.inputGainDB==0)
        precondition(a.inputChannelTitle=="输入 3" && a.quickSettings.channel==3)
        a.cooking = .idle;a.followListening=true
        precondition(a.inputChannelTitle=="输入 3")
        a.followListening=false;a.detectedChannel=0;a.cookChannel=savedChannel
        print("PASS: legacy automatic input maps to 1, manual routing stays fixed across recording modes")
        let mix=a.voiceMix,settings=a.phraseSettings
        precondition(a.inputMonitor==0)
        a.setInputMonitor(72);a.toggleInputMonitor()
        precondition(a.inputMonitor==0)
        a.toggleInputMonitor()
        precondition(a.inputMonitor==72)
        a.setInputMonitor(150)
        precondition(a.inputMonitor==100)
        a.setInputMonitor(-3)
        precondition(a.inputMonitor==0 && a.voiceMix==mix && a.phraseSettings==settings && a.capture==nil && a.followInput==nil)
        print("PASS: input cue opt-in, mute and recall independent of transport and mix")
    }

    private static func checkPhrase(_ a:Player){
        // Two beats of a 4/4 take must still occupy one bar. Keep the
        // silent attack gap, stereo image and all incoming sample positions.
        let pcm=buffer(48_000)
        for i in 3600..<48_000 {
            let amplitude:Float = i<24_000 ? 0.01 : 0.68
            let x = i%64<32 ? amplitude : -amplitude
            pcm.floatChannelData![0][i]=x;pcm.floatChannelData![1][i] = -x
        }
        let raw=Sample(data:pcm,name:"fixture")
        let grid=RecordWindow(host:now(),step:0.125,bar:16,unit:4)
        let (one,n)=grid.phraseAudio(raw)!
        precondition(n==1 && one.n==96_000 && one.data.format.channelCount==2)
        precondition(one.l[3599]==0 && one.r[3600]==raw.r[3600] && one.r[3600] == -one.l[3600])
        precondition(one.l[47_999]==raw.l[47_999] && one.l[48_000]==0 && one.r[95_999]==0)
        precondition(grid.phraseAudio(Sample(data:buffer(6000),name:"silent")) == nil)
        let slow=RecordWindow(host:now(),step:0.375,bar:60,unit:4)
        let (capped,bars)=slow.phraseAudio(raw)!
        precondition(capped.n==12*48_000 && bars==1)
        let alt=RecordWindow(host:now(),step:0.125,bar:20,unit:4,pattern:[20,16])
        let long=buffer(216_900)
        long.floatChannelData![0][2000]=0.6
        let (two,m)=alt.phraseAudio(Sample(data:long,name:"fixture"))!
        precondition(m==2 && two.n==216_000 && two.l[2000]==0.6)
        // Inject a captured buffer directly. No audio device is opened.
        a.playing=true
        let oldClock=a.unisonClock,oldDuet=a.unison,oldLayers=a.dubLayers
        func arm(_ host:Double)->MicCapture {
            a.cookPage = .phrase;a.phraseCapturing=true
            let ticket=a.armRecording()
            ticket.schedule(RecordWindow(host:host,step:0.125,bar:16,unit:4))
            let mic=MicCapture()
            mic.prepare(rate,channel:1,gate:ticket)
            a.capture=mic;a.cooking = .listening
            return mic
        }
        func waitForResult(){
            let timeout=Date().addingTimeInterval(8)
            while a.cooking != .idle && Date()<timeout {
                RunLoop.current.run(until:Date().addingTimeInterval(0.01))
            }
            precondition(a.cooking == .idle && !a.phraseCapturing && a.capture == nil && a.recordGate == nil)
            precondition(a.unison === oldDuet && a.unisonClock.bar==oldClock.bar && a.dubLayers==oldLayers)
        }
        let host=now()-1
        let mic=arm(host)
        mic.append(pcm,at:stamp(host))
        a.pressPhrase()
        waitForResult()
        guard let previous=a.phraseLoop else{preconditionFailure(a.notice)}
        precondition(previous.bars==1 && previous.sample.n==96_000 && a.phraseOn)
        precondition(previous.sample.l[3600]==0.01 && previous.sample.l[30_000] == -0.68 && previous.sample.l[48_000]==0)
        let waiting=arm(now()+1)
        precondition(waiting.status().waiting && !a.phraseOn)
        a.pressPhrase()
        waitForResult()
        precondition(a.phraseLoop === previous && a.phraseOn && a.playing)
        let silent=arm(host)
        silent.append(buffer(48_000),at:stamp(host))
        a.finishCook()
        waitForResult()
        precondition(a.phraseLoop === previous && a.phraseOn)
        let fresh=arm(host)
        fresh.append(pcm,at:stamp(host))
        a.finishCook();a.cancelCook()
        waitForResult()
        precondition(a.phraseLoop === previous && a.phraseOn)
        precondition(previous.recordingTrim==1)
        // Same input route as a real recording. Measure the resulting
        // playback with the factory Quick Cook fader and both drums muted.
        let quiet=buffer(48_000)
        for i in 4000..<48_000 {
            quiet.floatChannelData![0][i] = i%96<48 ? 0.015 : -0.015
        }
        let soft=arm(host)
        soft.append(quiet,at:stamp(host))
        a.pressPhrase();waitForResult()
        let recorded=a.phraseLoop!
        precondition(recorded !== previous && abs(recorded.recordingTrim-0.22/0.015)<0.001)
        precondition(recorded.sample.l[3999]==0 && abs(recorded.sample.l[4000])==0.015)
        precondition(PhraseTake(recorded.sample,bars:1).recordingTrim==1)
        precondition(PhraseTake.replayTrim(Sample(data:buffer(2000),name:"silence"))==1)
        let test=Pool(a.bank.files,.loop,secondary:true)
        precondition(recorded.publish(to:test))
        sprout_set(test.core,0,1200);sprout_set(test.core,1,100);sprout_set(test.core,5,100)
        sprout_track_gain(test.core,0)
        sprout_loop_mix_controls(test.core,1,46,100,100,0,0)
        sprout_reset(test.core)
        var l=[Float](repeating:0,count:18000),r=l
        sprout_run(test.core,18000,&l,&r)
        let loudest=l.map{abs($0)}.max()!
        precondition(abs(loudest-0.22*0.46)<0.0001)
        precondition(l==r && abs(recorded.sample.l[4000])==0.015)
        print("PASS: quiet mic 0.015 ->",loudest,"at 46% Quick Cook, unchanged raw PCM and unity import")
        // Use a quiet periodic probe with a written pickup and padded
        // ending. The level must not depend on the duration of the rests.
        for amp:Float in [0.002,0.005,0.010,0.20,0.9]{
            let whistle=buffer(48_000),src=whistle.floatChannelData![0]
            for i in 4800..<43_200{src[i]=amp*sinf(Float(i%32)*Float.pi/16)}
            let mic=arm(now()-1)
            mic.append(whistle,at:stamp(a.recordGate!.window!.host));a.pressPhrase();waitForResult()
            let take=a.phraseLoop!
            precondition(take.sample.l[4799]==0 && abs(take.sample.l[4808]-amp)<0.00001)
            precondition(take.publish(to:test))
            sprout_loop_mix_controls(test.core,1,40,100,100,0,0);sprout_reset(test.core)
            sprout_run(test.core,18000,&l,&r)
            let top=l.map{abs($0)}.max()!
            let expected=max(amp,min(amp*100,0.22*sqrt(Float(2))))*0.40
            precondition(abs(top-expected)<0.0002 && l==r && l.prefix(4800).allSatisfy{$0==0})
            print("PASS: mic -> phrase -> 40% Quick Cook periodic input",amp,"trim",take.recordingTrim,"peak",top)
        }
        let noise=buffer(48_000)
        var seed:UInt32=1
        for i in 0..<48_000{
            seed=seed &* 1664525 &+ 1013904223
            noise.floatChannelData![0][i]=0.005*Float(Int32(bitPattern:seed))/Float(Int32.max)
        }
        let bed=Sample(data:noise,name:"Floor")
        precondition(PhraseTake.replayTrim(bed)==1)
        for end in [25200,24960,24600,24240,24003]{
            (noise.floatChannelData![0]+end).update(repeating:0,count:48000-end)
            precondition(PhraseTake.replayTrim(bed)==1)
        }
        noise.floatChannelData![0][100]=0.94
        precondition(PhraseTake.replayTrim(bed)==1)
        print("PASS: continuous low noise and loud transient cannot trigger high phrase gain")
        a.stop()
        print("PASS: separate phrase take, count-in cancellation, measured rests, silence rejection and stereo 5+4 alignment")
    }

    private static func buffer(_ n: Int) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let p = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        p.frameLength = p.frameCapacity
        for c in 0..<2 { p.floatChannelData![c].initialize(repeating: 0, count: n) }
        return p
    }

    private static func checkCaptureEnd(){
        let start=now(), n=6000, lead=207
        for hz:Double in [44100,48000,96000] {
            let fmt=AVAudioFormat(standardFormatWithSampleRate:hz,channels:1)!
            func pcm(_ count:Int)->AVAudioPCMBuffer {
                let p=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(count))!
                p.frameLength=p.frameCapacity
                p.floatChannelData![0].initialize(repeating:0,count:count)
                return p
            }
            for delay:Double in [-0.042,0,0.055,0.165] {
                let gate=RecordGate(compensation:delay)
                gate.schedule(RecordWindow(host:start,step:0.125,bar:16,unit:4))
                for delivered in [false,true] {
                    let mic=MicCapture()
                    mic.prepare(hz,channel:1,gate:gate)
                    let first=pcm(n-lead),last=pcm(1024)
                    first.floatChannelData![0][117]=0.25
                    last.floatChannelData![0][lead-1]=0.5
                    last.floatChannelData![0][lead]=0.99
                    let origin=start+delay
                    let stop=start+Double(n)/hz
                    precondition(mic.status(at:start-0.001).waiting && !mic.status(at:start+0.001).waiting)
                    mic.append(first,at:stamp(origin))
                    func tail(){mic.append(last,at:stamp(origin+Double(n-lead)/hz))}
                    if delivered {tail()}
                    var ready=false
                    mic.finish(at:stop){ready=true}
                    if !delivered {precondition(!ready);tail();tail()}
                    let limit=Date().addingTimeInterval(1)
                    while !ready && Date()<limit {RunLoop.current.run(until:Date().addingTimeInterval(0.002))}
                    guard ready,let result=mic.take() else{preconditionFailure("Lost final input")}
                    precondition(result.n==n && result.l[116]==0 && result.l[117]==0.25)
                    precondition(result.l[n-1]==0.5 && result.l[n-2]==0)
                }
            }
        }
        let mic=MicCapture(),gate=RecordGate()
        gate.schedule(RecordWindow(host:start,step:0.125,bar:16,unit:4))
        mic.prepare(rate,channel:1,gate:gate)
        var calls=0
        mic.finish(at:start+0.25){calls+=1}
        mic.close()
        let timeout=Date().addingTimeInterval(1)
        while calls==0 && Date()<timeout{RunLoop.current.run(until:Date().addingTimeInterval(0.005))}
        precondition(calls==1 && mic.take()==nil)
        print("PASS: 24 stop-boundary tests, 44.1/48/96 kHz, -42 to +165 ms, final frame retained and next frame excluded")
    }
    private static func checkVoice() {
        let mic = MicCapture(), gate = RecordGate()
        mic.prepare(rate,channel:0,gate:gate)
        let start = now()+1
        let pcm = buffer(2048)
        let left = pcm.floatChannelData![0], right = pcm.floatChannelData![1]
        for i in 0..<2048 { left[i] = 0.95 }
        mic.append(pcm,at:stamp(start-1))
        let idle = mic.status()
        precondition(idle.waiting && idle.elapsed == 0 && idle.peak == 0 && !idle.done)
        precondition(mic.firstSeconds == nil)
        let window = RecordWindow(host:start,step:15.0/96,bar:20,unit:4)
        gate.schedule(window)
        mic.append(pcm,at:stamp(start-0.5))
        precondition(mic.status().waiting && mic.firstSeconds == nil)
        // The louder left channel exists only before beat one. Both the
        // channel search and the copy must begin at precisely sample 1301.
        let skip = 1301
        for i in skip..<2048 { left[i] = 0; right[i] = i == skip ? 0.5 : 0.125 }
        mic.append(pcm,at:stamp(start-Double(skip)/rate))
        precondition(abs(((mic.firstSeconds ?? 0)-start)*rate) < 0.5)
        guard let captured = mic.take() else { preconditionFailure("Downbeat was not recorded") }
        precondition(captured.n == 2048-skip && captured.l[0] == 0.5)
        precondition((1..<captured.n).allSatisfy { captured.l[$0] == 0.125 })

        let softMic=MicCapture(),softHits=buffer(4800)
        softMic.prepare(rate,channel:0)
        for j in 15..<185{softHits.floatChannelData![1][j]=0.009}
        softMic.append(softHits)
        guard let softTake=softMic.take() else{preconditionFailure("quiet pickup")}
        precondition(softTake.l[14]==0 && softTake.l[15]==0.009 && softTake.l[185]==0)
        print("PASS: short quiet pickup in long silent input buffer, raw -54 dBFS meter and near-clip indicator")
        let cancelled = MicCapture(), ticket = RecordGate()
        cancelled.prepare(rate,channel:0,gate:ticket)
        ticket.schedule(window)
        cancelled.append(pcm,at:stamp(start-0.5))
        precondition(cancelled.status().waiting && cancelled.take() == nil)
        precondition(cancelled.firstSeconds == nil)
        // At 44.1 kHz preserve an input dropout as silence. Do not let
        // overlapping callbacks add time, and never use the 48 kHz rate.
        let external=MicCapture(), secondGate=RecordGate()
        secondGate.schedule(window)
        external.prepare(44100,channel:1,gate:secondGate)
        let f=AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
        let packet=AVAudioPCMBuffer(pcmFormat:f,frameCapacity:1024)!
        packet.frameLength=1024
        packet.floatChannelData![0].initialize(repeating:0.3,count:1024)
        external.append(packet,at:stamp(start+100.0/44100))
        external.append(packet,at:stamp(start+100.0/44100))
        let stream=external.take()!
        precondition(stream.n==1124 && stream.l[99]==0 && stream.l[100]==0.3)
        print("PASS: 44.1 kHz input, no shifting attacks across gaps or overlapping callbacks")
        print("PASS: voice waiting and cancellation, auto-channel selection after the boundary, exact first PCM sample and host time")
    }

    private static func checkDub(_ a: Player) {
        // A 5/8 bar at 240 BPM fits into a single tap. The old A clock
        // still has a different bar and tempo, so using it here must fail.
        let n = 30_000, edge = 1200
        let pcm = buffer(n+2*edge), x = pcm.floatChannelData![0]
        for i in 0..<edge {
            let v: Float = i%24 < 12 ? 0.9 : -0.9
            x[i] = v; x[edge+n+i] = v
        }
        let core = a.pool.core
        precondition(sprout_dub_layers(core) == 0)
        for signal in [false,true] {
            let gate = RecordGate(), input = FollowInput(a.pool)
            input.prepare(rate:rate,channel:1,level:45,pass:27,gate:gate)
            let start = now()+1
            input.append(pcm,host:start-1)
            let before = input.status()
            precondition(before.waiting && !before.finished && before.progress == 0)
            precondition(before.channel == 0 && before.level == 0 && before.clips == 0)
            gate.schedule(RecordWindow(host:start,step:15.0/240,bar:10,unit:2))
            input.append(pcm,host:start-0.8)
            let ready = input.status()
            precondition(ready.waiting && ready.level == 0 && ready.channel == 0 && ready.progress == 0)
            if signal {
                for i in 0..<4800 { x[edge+i] = i%96 < 48 ? 0.25 : -0.25 }
            }
            input.append(pcm,host:start-Double(edge)/rate)
            let end = input.status()
            precondition(end.finished && end.progress == 1 && end.channel == 1)
            if !signal { precondition(end.level == 0) }
            input.append(pcm,host:start+Double(n)/rate)
            input.close(commit:true)
            precondition(input.status().clips == (signal ? 1:0))
            precondition(sprout_dub_layers(core) == (signal ? 1:0))
        }
        // Stop while waiting for the first clock. Keep the previous pass.
        let cancelled = FollowInput(a.pool)
        cancelled.prepare(rate:rate,channel:0,level:45,pass:35,gate:RecordGate())
        a.followInput = cancelled; a.dubArmed = true
        a.followListening = true; a.followAmount = 45
        cancelled.append(pcm,host:now())
        precondition(cancelled.status().waiting && cancelled.status().channel == 0)
        a.stop()
        precondition(!a.dubArmed && !a.followListening && a.followInput == nil)
        precondition(a.dubLayers == 1 && sprout_dub_layers(core) == 1)
        // Simulate Esc after the automatic overdub worker has already
        // detected a real clip. The original layer must be the only one
        // visible before and after cancellation. Reuse the same free slot.
        let originalMasks=a.dubMasks,wasEdited=a.quickAudioEdited
        for discard in [true,false]{
            let worker=FollowInput(a.pool)
            worker.prepare(rate:rate,channel:1,level:45,pass:0)
            a.followInput=worker;a.followListening=true;a.followAmount=45
            a.playing=true;a.toggleDub()
            precondition(a.dubArmed && a.recordWaiting && a.dubSlot==nil)
            let start=now()
            a.recordGate!.schedule(RecordWindow(host:start,step:15.0/240,bar:10,unit:2))
            worker.append(pcm,host:start-Double(edge)/rate)
            // Drain the analysis queue, but defer the user's save/cancel.
            worker.close(commit:true)
            precondition(worker.status().clips==1 && sprout_dub_layers(core)==1)
            a.setFollow(0,discard:discard)
            if discard{
                precondition(a.quickAudioEdited==wasEdited)
            }else{
                precondition(a.dubLayers==2 && a.dubMasks==[3,0])
                a.selectDubSlot(0,1);a.undoDub()
            }
            precondition(a.dubMasks==originalMasks && a.dubLayers==1 && a.dubSlot==nil)
            a.stop()
        }
        print("PASS: automatic overdub stays private until commit, Esc discards detected clips and frees the slot")
        a.selectDubSlot(0,0)
        precondition(a.replacingDub && a.dubLayers==1)
        for cancel in [true,false] {
            let worker=FollowInput(a.pool)
            worker.prepare(rate:rate,channel:1,level:45,pass:0)
            a.followInput=worker;a.followListening=true;a.followAmount=45
            a.playing=true
            a.toggleDub()
            precondition(a.dubArmed && a.recordWaiting && a.replacingDub)
            sprout_reset(core)
            let start=now()+1
            a.recordGate!.schedule(RecordWindow(host:start,step:15.0/240,bar:10,unit:2))
            worker.append(pcm,host:start-1)
            if cancel{
                a.stop()
                precondition(!a.dubArmed && !a.dubRestorable && a.replacingDub)
            }else{
                worker.append(pcm,host:start-Double(edge)/rate)
                a.pollFollow()
                precondition(!a.dubArmed && a.dubSlot==nil && a.dubRestorable && a.playing)
                precondition(worker.status().clips==1 && !a.recordWaiting && a.recordGate==nil)
                a.stop()
                precondition(!a.canUndoDub && !a.selectedDubRestorable)
                a.undoDub()
                precondition(a.dubRestorable && a.dubLayers==1)
                a.selectDubSlot(0,0)
                precondition(a.canUndoDub && a.selectedDubRestorable && a.dubUndoName=="撤销主打 1")
                a.undoDub()
                precondition(a.dubSlot==nil && !a.canUndoDub)
            }
            precondition(a.dubLayers==1 && a.dubMasks==[1,0] && !a.dubRestorable)
        }
        a.selectDubSlot(0,0)
        precondition(a.canUndoDub && !a.selectedDubRestorable)
        a.undoDub()
        precondition(sprout_dub_layers(core) == 0 && a.dubSlot==nil)
        print("PASS: replace across count-in and clock reset, waiting cancellation, automatic commit and restore")
        print("PASS: gated overdub trims both edges, ignores count-in, silent and late audio, and cancels without touching earlier layers")
    }
}
