import Foundation

// Drive both lanes from a simulated queue clock. No output device is opened.
enum CursorChecks {
    // Queue an entire take ahead of the device. The page number must follow
    // the sample that is audible now, including the final slot of each bar.
    static func checkUnisonScore(_ bank:Bank){
        let p=Player()
        p.install(bank,Pool(bank.files,.auto),.auto,true)
        p.meter = .four
        p.bpm=96
        let dsp=p.pool.core
        let step=7500
        var l=[Float](repeating:0,count:256),r=l
        func render(_ count:Int){
            for i in stride(from:0,to:count,by:l.count){
                sprout_run(dsp,Int32(min(l.count,count-i)),&l,&r)
            }
        }
        sprout_reset(dsp)
        let press=5*step+713
        render(press)
        let pair=sprout_unison_new(2)!
        precondition(sprout_unison_event(pair,0)==1)
        precondition(sprout_unison_event(pair,0.5)==1)
        sprout_unison_publish(dsp,pair)
        p.playing=true;p.unisonEnabled=true
        sprout_unison_mode(dsp,2)
        render(46*step)
        p.showPosition(Int64(press-1))
        precondition(p.unisonScoreStep==nil)
        p.showPosition(Int64(16*step-1))
        precondition(p.unisonWaiting && p.unisonScoreStep==nil)
        for i in [0,1,14,15,16,19,31,32,33]{
            p.showPosition(Int64((16+i)*step))
            precondition(p.unisonScoreStep==i%32 && p.cookBeat==i%16/4+1 && !p.unisonWaiting)
        }
        sprout_unison_mode(dsp,-1)
        sprout_unison_mode(dsp,2)
        precondition(p.unisonWaiting && p.unisonScoreStep==nil)
        p.setUnisonEnabled(false)
        precondition(p.unisonScoreStep==nil)
        p.stop()
        precondition(p.unisonScoreStep==nil)
        print("PASS: U notation follows actual audible steps over count-in, two bars, wrap and stop")
    }
    static func run(_ bank:Bank) {
        checkUnisonScore(bank)
        let a=Player()
        a.install(bank,Pool(bank.files,.auto),.auto,true)
        a.meterLinked=false
        let b=a.layerB
        b.install(bank,Pool(bank.files,.auto,secondary:true),.auto,true)
        a.values=[100,0,0,0];b.values=a.values
        a.volume=100;a.lock(true);a.profile=23
        a.setMeterPattern([.four,.five]);b.meter = .six8
        a.syncTracks()
        let step=7500,lead=3*256 // 96 BPM, 48 kHz, three buffers in flight
        precondition(a.bpm==96 && a.canAlignBeat && b.canAlignBeat)
        var left=[Float](repeating:0,count:256),right=left
        func render(_ frames:Int) {
            for i in stride(from:0,to:frames,by:left.count) {
                sprout_run(a.pool.core,Int32(min(left.count,frames-i)),&left,&right)
            }
        }
        func present(_ frame:Int){a.refresh(presented:Int64(frame))}
        func reset(){
            sprout_reset(a.pool.core)
            var point=SproutCursor()
            for track in [a,b] {
                precondition(sprout_cursor(track.pool.core,Int64.max,&point)==0)
            }
            a.playing=true;b.playing=true
        }
        reset()
        render(lead);present(-1)
        precondition(a.pulse == -1 && b.pulse == -1 && a.clip == -1)
        present(0)
        precondition(a.pulse==0 && b.pulse==0 && a.clip==0 && a.displayCount==2)
        let firstMarks=sprout_accent_marks(a.pool.core,0)
        precondition(firstMarks != 0 && firstMarks==a.displayAccents)

        // The renderer is already in 5/4. All UI fields must remain in 4/4
        // until the precise sample where the new measure becomes audible.
        render(16*step)
        precondition(a.pool.get(9)==0 && a.pool.barSize==20)
        present(16*step-1)
        precondition(a.pulse==15 && a.clip==15 && a.activeMeter == .four)
        precondition(a.displayBarSize==16 && a.displayCycle==16 && a.barInPattern==0)
        precondition(a.displaySourceBarOffset==0 && a.displayAccents==firstMarks)
        precondition(b.pulse==15 && b.activeMeter == .six8 && b.displayBarSize==12)
        present(16*step)
        precondition(a.pulse==0 && a.clip==16 && a.activeMeter == .five && a.barInPattern==1)
        precondition(a.displaySourceBarOffset==16 && a.displayCycle==20 && a.displayBarSize==20)
        precondition(a.displayAccents==sprout_accent_marks(a.pool.core,0))
        precondition(b.pulse==16 && b.activeMeter == .six8 && b.activeUnit==2)
        // The longer bar jumps through the source, it does not stretch
        // it linearly. Check all twenty sixteenths using queued snapshots.
        a.meter = .three
        precondition(a.meterPending)
        render(20*step)
        for i in 0..<20{
            present((16+i)*step)
            precondition(a.displaySource==a.clip && a.pulse==i)
        }
        present(36*step-1)
        precondition(a.meterPending && a.mixedActive && a.activeMeter == .five && a.pulse==19)
        present(36*step)
        precondition(!a.meterPending && !a.mixedActive && a.activeMeter == .three && a.pulse==0)
        precondition(b.activeMeter == .six8 && b.pulse==12)
        a.stop()
        print("PASS: delayed A/B lights, source cursor, accents and queued 4/4 → 5/4 → 3/4 at exact output frames")

        a.meter = .recorded;b.meter = .recorded
        a.tapBeatOrigin(3)
        precondition(a.displayOrigin==3 && b.displayOrigin==3)
        b.tapBeatOrigin(3)
        precondition(a.displayOrigin==0 && b.displayOrigin==0 && !b.originPending)
        a.tapBeatOrigin(3)
        precondition(a.pool.ranges.count==32 && a.displayOrigin==3 && b.beatOrigin==3)
        reset();render(lead);present(0)
        precondition(a.clip==3 && b.clip==3 && a.pulse==0)
        b.tapBeatOrigin(15)
        precondition(a.beatOrigin==15 && a.originPending && b.originPending)
        a.tapBeatOrigin(15)
        precondition(a.beatOrigin==3 && b.beatOrigin==3 && !a.originPending && !b.originPending)
        b.tapBeatOrigin(3)
        precondition(a.beatOrigin==0 && a.originPending && b.displayOrigin==3)
        a.tapBeatOrigin(0)
        precondition(b.beatOrigin==3 && !a.originPending && !b.originPending)
        b.setBeatOrigin(-1)
        precondition(a.beatOrigin==31 && a.originPending && b.originPending)
        render(16*step)
        precondition(sprout_active_origin(a.pool.core)==31)
        present(16*step-1)
        precondition(a.displayOrigin==3 && b.displayOrigin==3 && a.originPending)
        present(16*step)
        for track in [a,b] {
            precondition(!track.originPending && track.displayOrigin==31 && track.clip==15 && track.pulse==16)
        }
        a.stop()
        let suite="SproutCursorChecks."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        defer{prefs.removePersistentDomain(forName:suite)}
        a.persist(prefs)
        let reopened=Player()
        reopened.reopen(prefs)
        let end=Date().addingTimeInterval(18)
        while reopened.busy && Date()<end {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
        precondition(!reopened.busy && reopened.ready && reopened.layerB.ready)
        precondition(reopened.displayOrigin==31 && reopened.layerB.displayOrigin==31)
        reopened.layerB.tapBeatOrigin(31)
        precondition(reopened.displayOrigin==0 && reopened.layerB.displayOrigin==0)
        reopened.restoreOrigin()
        precondition(reopened.beatOrigin==0 && !reopened.originPending)
        // Cancel while playing, let the next bar pass, then reset a committed
        // marker. Neither operation should restart the transport.
        reset();render(lead);present(0)
        a.tapBeatOrigin(7);a.tapBeatOrigin(7)
        render(16*step);present(16*step)
        precondition(a.displayOrigin==31 && b.displayOrigin==31 && a.pulse==16)
        b.tapBeatOrigin(31)
        precondition(a.originPending && a.beatOrigin==0)
        render(16*step);present(32*step-1)
        precondition(a.displayOrigin==31 && a.originPending)
        present(32*step)
        precondition(a.clip==0 && b.clip==0 && a.displayOrigin==0 && !a.originPending)
        a.stop()
        print("PASS: waveform toggle, cancel queued edit / reset, shared file and exact bar-line restoration")
        print("PASS: cursor reset and file-based downbeat alignment, queued wrap, session recall and reset")

        // One lane spans a whole 4 + 5 plan. The other wraps every
        // two 4/4 measures. Exercise all 60 Hz updates *inside* a step,
        // crossing a mixed bar, a return, and a stall in the device clock.
        a.lock(false)
        a.setMeterPattern([.four,.five]);b.meter = .four
        for track in [a,b] { track.values=[100,60,45,20] }
        a.syncTracks()
        reset()
        let span=36*step,other=32*step
        render(4*span+lead)
        precondition(b.pool.cycle==32)
        present(-1)
        precondition(a.displayTurn==0 && b.displayTurn==0)
        for i in stride(from:0,through:4*span,by:800){
            present(i)
            for (lane,count) in [(a,span),(b,other)]{
                let value=lane.turnClock.reading
                precondition(value.number==1+(i/count)%4)
                precondition(abs(value.fraction-Double(i%count)/Double(count))<1e-9)
                if i>=count && i%count==0{precondition(value.previous==1)}
                if i%count>=4800{precondition(value.previous==0)}
            }
        }
        let stalled=a.turnClock.reading
        present(4*span)
        precondition(stalled==a.turnClock.reading && stalled.number==1 && stalled.previous==1)
        a.stop()
        precondition(a.turnClock.reading.number==0 && b.turnClock.reading.number==0)

        // A tempo edit applies on the next sixteenth, without shifting
        // the fraction of the turn already covered or lighting a future tick.
        reset();render(lead)
        a.setBPM(120)
        render(step+6000)
        present(step-1)
        precondition(a.turnClock.reading.fraction<1.0/36)
        present(step)
        precondition(a.turnClock.reading.fraction==1.0/36)
        present(step+3000)
        precondition(a.turnClock.reading.fraction==1.5/36 && b.turnClock.reading.fraction==1.5/32)
        a.stop();a.setBPM(96)
        print("PASS: continuous independent A/B turn meters at 60 Hz, 4+5, return, stopped clock and live tempo")

        // Q in the last sample of a turn must pin what reached the speakers,
        // even with three buffers of the next turn already rendered.
        a.setBeatOrigin(0)
        a.lock(false)
        for track in [a,b] {
            track.meter = .four
            track.values=[100,60,50,20]
            track.pool.set(8,track === a ? 80781:99127)
        }
        a.syncTracks()
        reset()
        let lap=a.pool.cycle*step
        render(4*lap+lead)
        present(4*lap-1)
        precondition(a.displayTurn==4 && b.displayTurn==4)
        var audible=SproutCursor()
        precondition(sprout_cursor(a.pool.core,Int64(4*lap-1),&audible)==1)
        let selected=Int(audible.seed)
        precondition(a.pool.get(8)==80781 && selected != 80781)
        a.act(0)
        precondition(a.held && b.held && a.displayTurn==0 && a.memory?.seed==selected)
        precondition(a.pool.get(8)==selected && b.pool.get(8)==99127 && b.memory?.seed==99127)
        render(lap)
        precondition(a.pool.get(8)==selected && b.pool.get(8)==99127)
        a.stop()
        print("PASS: Q captures the last audible turn on A/B ahead of a queued return")
        // Both the memory and the project must retain the four two-bit
        // roles; a truncated 31-bit stamp would recall the wrong accents.
        precondition(selected>Int(Int32.max))
        let captured=PlaybackProject.capture(a)
        let encoded=try! JSONEncoder().encode(captured)
        let decoded=try! JSONDecoder().decode(PlaybackProject.self,from:encoded)
        precondition(decoded==captured && decoded.a.seed==selected && decoded.valid)
        a.persist(prefs)
        let resume=Player()
        resume.reopen(prefs)
        let timeout=Date().addingTimeInterval(18)
        while resume.busy && Date()<timeout {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
        precondition(!resume.busy && resume.ready && resume.layerB.ready && resume.held)
        precondition(resume.pool.get(8)==selected && resume.layerB.pool.get(8)==99127)
        resume.pool.set(8,123)
        resume.act(3)
        precondition(resume.pool.get(8)==selected && resume.layerB.pool.get(8)==99127)
        print("PASS: evolved accents and fills survive project, session and R recall")
        for style in JazzFeel.allCases {
            a.setFeel(style.title)
            precondition(a.pool.get(15)==style.rawValue && b.pool.get(15)==style.rawValue)
            let jazz=PlaybackProject.capture(a)
            let saved=try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(a.snapshot))
            precondition(saved.valid && jazz.valid && jazz.feel==style.title && saved.feel==jazz.feel)
            a.profile=0;a.apply(saved)
            precondition(a.feelName==style.title && b.profile==style.rawValue)
        }
        a.setFeel("Jazz Swing")
        precondition(a.profile==12 && b.profile==12)
        a.setFeel(nil)
        precondition(a.profile==0 && b.profile==0)
        print("PASS: seven jazz styles, both decks, stored names, original Swing and off")
    }
}
