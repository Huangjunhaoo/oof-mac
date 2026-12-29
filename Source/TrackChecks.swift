import Foundation
import AVFoundation

enum TrackChecks {
    static func run(_ bank:Bank){
        checkJazzLoops()
        let key="local.SproutTracks."+UUID().uuidString
        let prefs=UserDefaults(suiteName:key)!
        defer{prefs.removePersistentDomain(forName:key)}
        let url=URL(fileURLWithPath:bank.paths[0])
        func awaitLoad(_ model:Player){
            let limit=Date().addingTimeInterval(18)
            while model.busy && Date()<limit{RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
            precondition(model.ready && !model.busy && !model.playing && !model.followListening)
        }
        do {
            let a=Player(),b=a.layerB
            a.install(bank,Pool(bank.files,.loop),.loop,true)
            a.profile=JazzFeel.john.rawValue
            a.values=[100,0,75,0]
            b.load([url]);awaitLoad(a)
            precondition(b.ready)
            b.values=[100,0,85,0]
            func verifyFlavor(){
                for deck in [a,b] {
                    precondition(deck.profile==JazzFeel.john.rawValue && deck.pool.get(15)==deck.profile)
                }
                precondition(a.values==[100,0,75,0] && b.values==[100,0,85,0])
            }
            verifyFlavor()
            a.setTriggerMode(2,.toggle)
            a.fxEdge(2,true);a.fxEdge(2,false)
            func checkPads(){
                verifyFlavor()
                precondition(a.echoing && a.pool.get(14)==1 && !a.reverberating && a.pool.get(19)==0)
            }
            for deck in [a,b] {
                a.fxEdge(4,true)
                precondition(a.reverberating)
                deck.load([url]);awaitLoad(a);checkPads()
                a.fxEdge(4,false)
                deck.change(.field);awaitLoad(a);checkPads()
                deck.change(.loop);awaitLoad(a);checkPads()
            }
            a.fxEdge(2,true);a.fxEdge(2,false)
            precondition(!a.echoing && a.pool.get(14)==0)
            print("PASS: both file loads and re-cuts preserve latched echo, drop momentary reverb, and still accept the next tap")
            print("PASS: both tracks keep the shared flavor and independent depth on file load and re-slicing")
        }
        do {
            let pair=Player(),other=pair.layerB
            pair.install(bank,Pool(bank.files,.auto),.auto,true)
            other.install(bank,Pool(bank.files,.auto,secondary:true),.auto,true)
            pair.trackGain=47;other.trackGain=68
            pair.toggleTrackMute()
            other.trackFaderEditing(true)
            other.trackGain=18;other.trackGain=1;other.trackGain=0
            other.trackFaderEditing(false)
            precondition(pair.unmuteLevel==47 && other.unmuteLevel==68)
            precondition(pair.saveProject(5,defaults:prefs))
            let restored=Player()
            restored.reopen(prefs);awaitLoad(restored)
            func checkMuted(){
                precondition(restored.trackGain==0 && restored.layerB.trackGain==0)
                restored.toggleTrackMute();restored.layerB.toggleTrackMute()
                precondition(restored.trackGain==47 && restored.layerB.trackGain==68)
            }
            checkMuted()
            restored.trackGain=13;restored.layerB.trackGain=29
            restored.toggleTrackMute();restored.layerB.toggleTrackMute()
            restored.recallProject(5,defaults:prefs);awaitLoad(restored)
            checkMuted()
            restored.restoreTrackGain(0,unmute:nil);restored.toggleTrackMute()
            precondition(restored.trackGain==100)
            print("PASS: separate pre-mute faders after slider drag, relaunch, project recall and legacy fallback")
        }
        let m=Player()
        m.install(bank,Pool(bank.files,.auto),.auto,true)
        // No permission request, live mic or save panel in these tests.
        let io=Player()
        io.prepareCook();io.cooking = .permission
        let generation=io.cookGeneration
        io.resolveMicPermission(generation-1,allowed:true,active:true)
        precondition(io.cooking == .permission && io.capture == nil)
        io.resolveMicPermission(generation,allowed:true,active:false)
        precondition(io.cooking == .idle && io.capture == nil && !io.playing)
        let mic=MicCapture()
        mic.prepare(bank.files[0].sr,channel:0)
        mic.append(bank.files[0].data)
        precondition(!mic.status().lost)
        io.capture=mic;io.cooking = .listening
        io.pollMic(at:ProcessInfo.processInfo.systemUptime+1.6)
        precondition(io.cooking == .idle && io.capture == nil && io.notice.contains("输入已中断"))
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        let src=folder.appendingPathComponent("B.wav"),alt=folder.appendingPathComponent("other.wav")
        try! Data([1,2,3]).write(to:src)
        try! FileManager.default.linkItem(at:src,to:alt)
        io.bank.paths=[url.path];io.layerB.bank.paths=[src.path]
        for include in [true,false]{
            precondition(io.overwritesSource(url,includeVoice:include))
            precondition(io.overwritesSource(src,includeVoice:include))
            precondition(io.overwritesSource(alt,includeVoice:include))
            precondition(!io.overwritesSource(folder.appendingPathComponent("safe.wav"),includeVoice:include))
        }
        print("PASS: stale and background mic permission, input loss, A/B export and hard link protection")
        io.setDubLevel(1,62);io.setDubLevel(0,91);io.muteDubGroup(0)
        io.selectDubSlot(1,2)
        io.materialVariation=97;io.materialSpread=68
        let savedLevels=try! JSONEncoder().encode(io.quickSettings)
        let newPlayer=Player()
        newPlayer.applyQuick(try! JSONDecoder().decode(QuickSettings.self,from:savedLevels))
        precondition(newPlayer.dubLevels==[91,62] && newPlayer.dubMuted==[false,false])
        precondition(!newPlayer.followListening && newPlayer.dubLayers==0 && newPlayer.dubTarget==0)
        precondition(newPlayer.dubSlot==nil && newPlayer.materialVariation==97)
        precondition(newPlayer.materialSpread==68)
        var badSpread=io.quickSettings;badSpread.spread=101;precondition(!badSpread.valid)
        // v470 stored a manual mode. Ignore it and preserve the amount.
        var legacyQuick=try! JSONSerialization.jsonObject(with:savedLevels) as! [String:Any]
        precondition(legacyQuick["spreadMode"]==nil)
        for mode in 0...2 {
            legacyQuick["spreadMode"]=mode
            let bytes=try! JSONSerialization.data(withJSONObject:legacyQuick)
            let migrated=try! JSONDecoder().decode(QuickSettings.self,from:bytes)
            precondition(migrated.valid && migrated==io.quickSettings)
        }
        // All saved v480 voicings now use one sound and retain their amount.
        legacyQuick.removeValue(forKey:"spreadMode")
        for voice in 0...3 {
            legacyQuick["spreadVoice"]=voice
            let bytes=try! JSONSerialization.data(withJSONObject:legacyQuick)
            let migrated=try! JSONDecoder().decode(QuickSettings.self,from:bytes)
            precondition(migrated.valid && migrated==io.quickSettings)
            newPlayer.applyQuick(migrated)
            precondition(newPlayer.materialSpread==68)
            let data=try! JSONEncoder().encode(newPlayer.quickSettings)
            let saved=try! JSONSerialization.jsonObject(with:data) as! [String:Any]
            precondition(saved["spreadVoice"]==nil && saved["spreadMode"]==nil)
        }
        print("PASS: Spread preserves the amount across v470 and v480 projects and drops the old selectors")
        var badVariation=io.quickSettings;badVariation.variation=101
        precondition(!badVariation.valid)
        newPlayer.applyQuick(.factory)
        precondition(newPlayer.dubLevels==[100,75] && newPlayer.materialVariation==0 && newPlayer.materialSpread==0)
        print("PASS: two palette faders persist without restoring mute, recording or selection")
        let first=m.pool
        m.setBPM(113.5);m.setPitch(-1.5);m.tape=true;m.profile=23;m.meter = .seven8
        m.values=[83,32,0,4]
        m.trackGain=57
        m.loadTrack([url],second:true)
        awaitLoad(m)
        let b=m.layerB
        precondition(m.editB && m.selectedTrack===b && b.ready && b.pool !== first && m.pool===first)
        precondition(m.bpm==113.5 && b.bpm==113.5 && b.pitch == -1.5 && b.tape && b.profile==23)
        precondition(b.pool.barSize==14 && m.pool.barSize==14 && b.trackGain==65)
        b.trackGain=42;b.values=[62,48,53,27]
        precondition(m.values==[83,32,0,4] && m.trackGain==57)
        m.glue=37
        var cutA=DeckFilter(lowCut:158,highCut:611,q:84),cutB=DeckFilter(lowCut:246,highCut:260,q:18)
        cutA.nodes[1] = TonePoint(hz:680,gain:52,width:334)
        cutA.boom = 59
        cutB.nodes[2] = TonePoint(hz:8800,gain:-37,width:85)
        cutB.boom = 27
        m.dj=cutA;b.dj=cutB
        func verifyDJ(_ a:Player){
            let right=a.layerB
            precondition(a.dj==cutA && right.dj==cutB)
            precondition(sprout_eq_read(a.pool.core,1,1)==52 && sprout_eq_read(right.pool.core,2,1) == -37)
            precondition(sprout_boom_get(a.pool.core)==59 && sprout_boom_get(right.pool.core)==27)
            precondition(sprout_dj_low(a.pool.core)==cutA.lowCut && sprout_dj_high(a.pool.core)==cutA.highCut && sprout_dj_resonance(a.pool.core)==cutA.q)
            precondition(sprout_dj_low(right.pool.core)==cutB.lowCut && sprout_dj_high(right.pool.core)==cutB.highCut && sprout_dj_resonance(right.pool.core)==cutB.q)
        }
        verifyDJ(m)
        m.act(0)
        m.dj=DeckFilter();b.dj=DeckFilter(highCut:200,q:9)
        m.glue=82
        let aSeed=m.stamp,bSeed=b.stamp
        m.pool.set(8,aSeed+1);b.pool.set(8,bSeed+1)
        m.stamp=m.pool.get(8);b.stamp=b.pool.get(8)
        precondition(m.held && b.held && m.stamp != aSeed && b.stamp != bSeed)
        b.values[0]=5;m.values[3]=100;m.act(3)
        precondition(m.stamp==aSeed && b.stamp==bSeed && b.values[0]==62 && m.values[3]==4 && m.glue==37)
        verifyDJ(m)
        m.setPitch(2.5);m.setBPM(121.4);m.tape=false;m.meter = .six8
        precondition(b.pool.get(0)==1214 && b.pool.get(39)==25 && b.pool.barSize==12 && !b.tape)
        // Keyboard and mouse call the same edge handler.
        precondition(!m.toggleFX)
        for (pad,key) in [(2,14),(4,19),(5,21),(6,26),(8,34),(9,7)] {
            m.fxEdge(pad,true)
            precondition(m.pool.get(key)>0)
            m.fxEdge(pad,false)
            precondition(m.pool.get(key)==0)
        }
        m.toggleFX=true
        func tap(_ pad:Int,_ shift:Bool=false){
            m.fxEdge(pad,true,shift:shift);m.fxEdge(pad,false)
        }
        for (pad,key) in [(2,14),(4,19),(5,21),(6,26),(8,34),(9,7)] {
            tap(pad)
            precondition(m.pool.get(key)>0)
            tap(pad)
            precondition(m.pool.get(key)==0)
        }
        tap(2);tap(2,true)
        precondition(m.echoing && m.scattering)
        tap(9);precondition(!m.scattering && m.echoing)
        tap(2);tap(5);tap(4)
        precondition(m.roomOnward && m.cutting && m.pool.get(25)==1)
        tap(5);tap(4)
        precondition(!m.roomOnward && !m.cutting && m.pool.get(25)==0)
        tap(8);m.toggleFX=false
        precondition(!m.freezing && !m.echoing && !m.scattering && !m.reverberating)
        m.toggleFX=true;tap(4);m.releaseMomentary()
        precondition(m.reverberating)
        m.persist(prefs)
        m.stop()
        precondition(!m.reverberating)
        print("PASS: Toggle and Momentary, independent latches, Shift+E, Onward sends, stop and mode release")
        let restored=Player()
        restored.reopen(prefs);awaitLoad(restored)
        precondition(restored.toggleFX && !restored.reverberating && restored.glue==37)
        verifyDJ(restored)
        var badDJ=restored.snapshot
        badDJ.dj=DeckFilter(lowCut:1001,q:15);precondition(!badDJ.valid)
        badDJ.dj=DeckFilter(highCut:100,q:101);precondition(!badDJ.valid)
        badDJ.dj=DeckFilter(bands:[]);precondition(!badDJ.valid)
        badDJ.dj=DeckFilter(deboom:101);precondition(!badDJ.valid)
        badDJ.dj=DeckFilter()
        badDJ.dj?.nodes[2].width=1001;precondition(!badDJ.valid)
        let legacyDJ = try! JSONDecoder().decode(DeckFilter.self,from:Data(#"{"sweep":-21,"q":22}"#.utf8))
        precondition(legacyDJ.valid && legacyDJ.boom==0 && legacyDJ.nodes == TonePoint.neutral && legacyDJ.highCut==21 && legacyDJ.lowCut==0)
        let oldHP=try! JSONDecoder().decode(DeckFilter.self,from:Data(#"{"sweep":268,"q":35,"deboom":41}"#.utf8))
        precondition(oldHP==DeckFilter(lowCut:268,q:35,deboom:41))
        let oldOff=try! JSONDecoder().decode(DeckFilter.self,from:Data(#"{"sweep":0,"q":15}"#.utf8))
        precondition(oldOff==DeckFilter())
        let band=oldOff.moved(.width,by:0.22)
        precondition(band.leftEdge>0.219 && band.rightEdge<0.781)
        let raised=band.moved(.low,by:0.14),lowered=band.moved(.high,by:-0.18)
        precondition(raised.highCut==band.highCut && raised.lowCut>band.lowCut)
        precondition(lowered.lowCut==band.lowCut && lowered.highCut>band.highCut)
        let pan=band.moved(.band,by:0.12)
        precondition(pan.lowCut>band.lowCut && pan.highCut<band.highCut)
        precondition(abs((pan.rightEdge-pan.leftEdge)-(band.rightEdge-band.leftEdge))<0.002)
        precondition(raised.moved(.width,by:-1)==oldOff)
        for grip in [DeckFilter.Grip.low,.high,.band,.width] {
            for x in stride(from:-1.5,through:1.5,by:0.01) {
                let v=band.moved(grip,by:x)
                precondition(v.valid && v.leftEdge+0.036<v.rightEdge && v.q==band.q)
            }
        }
        badDJ.dj=DeckFilter(highCut:1001);precondition(!badDJ.valid)
        print("PASS: simultaneous cuts, independent grips, width, band sweep and old low/high/off migration")
        badDJ.dj=nil;precondition(badDJ.valid)
        print("PASS: independent DJ controls, Q/R and relaunch, neutral legacy settings and validation")
        var invalid=restored.snapshot;invalid.glue=101
        precondition(!invalid.valid)
        var legacy=restored.snapshot;legacy.glue=nil
        precondition(legacy.valid)
        print("PASS: Bus compression recalls on Q/R and relaunch, optional on old presets")
        let r=restored.layerB
        precondition(restored.editB && r.ready && restored.held && r.held)
        precondition(restored.trackGain==57 && r.trackGain==42 && restored.stamp==aSeed && r.stamp==bSeed)
        precondition(r.values==b.values && restored.values==m.values && r.pool.barSize==12)
        precondition(restored.secondRecord?.paths==m.secondRecord?.paths)
        precondition(restored.pitchLinked && restored.meterLinked)
        restored.pitchLinked=false
        precondition(r.pitch==2.5 && r.typePitch("−4.5"))
        restored.setPitch(3)
        restored.meter = .three
        precondition(r.pitch == -4.5 && r.pool.get(39) == -45 && r.meter == .three)
        restored.meterLinked=false
        r.meter = .seven8
        restored.meter = .five
        precondition(r.pool.barSize==14 && restored.pool.barSize==20)
        restored.act(0);restored.act(0)
        restored.pitchLinked=true
        precondition(r.pitch==3 && r.pool.get(39)==30 && r.meter == .seven8)
        restored.meterLinked=true
        precondition(r.meter == .five && r.pool.barSize==20)
        restored.act(3)
        precondition(!restored.pitchLinked && !restored.meterLinked && r.meter == .seven8 && r.pitch == -4.5)
        restored.persist(prefs)
        let split=Player()
        split.reopen(prefs);awaitLoad(split)
        precondition(!split.pitchLinked && !split.meterLinked && split.meter == .five && split.pitch==3)
        precondition(split.layerB.pitch == -4.5 && split.layerB.meter == .seven8 && split.layerB.pool.barSize==14)
        split.meterLinked=true;split.setPitch(-1)
        precondition(split.layerB.pitch == -4.5 && split.layerB.meter == .five)
        split.pitchLinked=true
        precondition(split.layerB.pitch == -1 && split.layerB.pool.get(39) == -10)
        print("PASS: Pitch and meter links recall independently on Q/R and relaunch")
        r.change(.field);awaitLoad(restored)
        precondition(r.mode == .field && restored.isLoop && r.values==b.values && r.trackGain==42)
        precondition(r.pitch == -4.5 && r.meter == .seven8)
        let retained=r.pool
        restored.loadTrack([url],second:false);awaitLoad(restored)
        verifyDJ(restored)
        precondition(restored.pool !== first && r.pool===retained && r.trackGain==42 && r.bpm==96 && r.values==b.values)
        precondition(r.pitch == -4.5 && r.meter == .seven8)
        restored.loadTrack([url.appendingPathExtension("missing")],second:true);awaitLoad(restored)
        precondition(r.pool===retained && r.ready && !restored.notice.isEmpty)
        restored.clearSecondary()
        precondition(!restored.editB && restored.secondRecord==nil && restored.ready)
        restored.persist(prefs)
        let single=Player()
        single.reopen(prefs);awaitLoad(single)
        precondition(!single.editB && single.secondRecord==nil && single.trackGain==57)
        precondition(!single.canSwapFiles)
        single.swapFiles()
        precondition(!single.busy && single.secondPlayer==nil)
        let clock=TakeClock(bar:16,step:15.0/96,phase:0)
        guard let duet=UnisonTrack.analyze(bank.files[0],clock:clock,bpm:96,unit:4,files:bank.files,imported:true),
              let prepared=duet.build() else{preconditionFailure("Missing unison fixture")}
        single.acceptUnison(duet,prepared:prepared,choice:.both,enabled:true)
        let original=single.pool
        precondition(single.canUnison && single.unisonEnabled)
        single.loadTrack([url.appendingPathExtension("missing")],second:false)
        awaitLoad(single)
        precondition(single.pool===original && single.unison===duet && !single.notice.isEmpty)
        precondition(single.canUnison && single.unisonEnabled)
        single.toggleUnison()
        precondition(!single.unisonEnabled)
        print("PASS: failed A import retains the active unison donors, graph and release control")
        single.setRoute(.unison,.b)
        single.toggleUnison()
        precondition(!single.unisonEnabled && !single.unisonWaiting && single.routeWarning.contains("B 轨"))
        single.setRoute(.unison,.both);single.toggleUnison()
        precondition(single.unisonEnabled && single.routeWarning.isEmpty)
        single.setRoute(.unison,.b)
        precondition(!single.unisonEnabled && !single.unisonWaiting)
        single.setRoute(.reply,.b);single.answer()
        precondition(single.routeWarning.contains("B 轨") && single.pool.get(138)==2)
        single.setRoute(.reply,.a);single.trackGain=0;single.answer()
        precondition(single.routeWarning.contains("静音") && single.pool.get(138)==1)
        single.trackGain=57;single.values[0]=0;single.answer()
        precondition(single.routeWarning.contains("密度"))
        single.values[0]=100;single.answer()
        precondition(single.routeWarning.isEmpty)
        single.setRoute(.onward,.b);single.setRoute(.echo,.both)
        precondition(!single.receivesCapture(.echo))
        print("PASS: missing or muted fixed targets never borrow A, U exits waiting, valid G press clears warning")
        checkFillIndicators(bank)
        if let groove=World.latin.first {
            // A and B use different, real sources. With A silent, muting and
            // restoring B mid-bar must return to the exact original position.
            let pair=Player()
            pair.install(bank,Pool(bank.files,.auto),.auto,true)
            pair.layerB.choose(groove)
            awaitLoad(pair)
            let follower=pair.layerB,d=pair.pool.core
            precondition(pair.bpm==96 && follower.ready && follower.bank.paths != pair.bank.paths)
            precondition(pair.pool.barSize==follower.pool.barSize && follower.bpm==96)
            pair.trackGain=0;follower.trackGain=75;pair.volume=100
            pair.values=[100,0,0,0];follower.values=[100,0,0,0];pair.lock(true)
            func pass(_ n:Int)->[Float]{
                var l=[Float](repeating:0,count:n),r=l
                sprout_run(d,Int32(n),&l,&r)
                return l
            }
            sprout_reset(d)
            let reference=pass(240000)
            precondition(reference.contains{abs($0)>0.003})
            sprout_reset(d)
            precondition(pass(21019).elementsEqual(reference.prefix(21019)))
            follower.trackGain=0
            precondition(pass(31981).dropFirst(240).allSatisfy{$0==0})
            follower.trackGain=75
            precondition(pass(187000).dropFirst(240).elementsEqual(reference.dropFirst(53240)))
            pair.stop()
            precondition(pair.hasCapture && pair.take()?.count==480000)
            precondition(!pair.playing && !pair.followListening)
            print("PASS: native 5/8 over 4/4, 5 ms mute ramp, sample-accurate re-entry, stopped stereo export")

            // Swap decoded material only. A's current 4/4 must survive even
            // though its setting was "follow source" and B's source is 5/8.
            let aFile=pair.bank.files[0].data,bFile=follower.bank.files[0].data
            pair.dj=cutA;follower.dj=cutB
            precondition(pair.canSwapFiles && pair.meter == .recorded && pair.meterLinked)
            pair.swapFiles()
            precondition(!pair.canSwapFiles)
            pair.swapFiles() // A second click during preparation is ignored.
            awaitLoad(pair)
            precondition(pair.bank.files[0].data===bFile && follower.bank.files[0].data===aFile)
            verifyDJ(pair)
            precondition(pair.bank.paths==[groove.url.path] && follower.bank.paths==bank.paths)
            precondition(pair.meterLinked && pair.meterText=="4/4" && follower.meterText=="4/4")
            precondition(pair.pool.barSize==16 && follower.pool.barSize==16 && !pair.hasCapture)
            precondition(pair.bpm==96 && pair.held && follower.held && pair.selectedTrack===follower)

            pair.pitchLinked=false;pair.meterLinked=false
            follower.change(.field);awaitLoad(pair)
            pair.meter = .recorded;follower.meter = .middleSeven8
            pair.setPitch(-3.5);follower.setPitch(1.5)
            pair.setBPM(116.5);pair.profile=23;pair.glue=36;pair.tape=true
            pair.values=[85,20,61,29];follower.values=[49,80,10,42]
            pair.lock(false);pair.act(0)
            let firstSeed=pair.stamp,secondSeed=follower.stamp
            pair.toggleFX=true;pair.fxEdge(2,true);pair.fxEdge(2,false)
            precondition(pair.echoing)
            guard let layer=DubMaterial(bank.files[0]) else{preconditionFailure("Missing dub material")}
            precondition(pair.addDub(layer));pair.setVoiceMix(43)
            pair.swapFiles();awaitLoad(pair)
            precondition(pair.bank.files[0].data===aFile && follower.bank.files[0].data===bFile)
            precondition(pair.mode == .auto && follower.mode == .field && follower.pool.kind == .field)
            precondition(!pair.meterLinked && !pair.pitchLinked && pair.selectedTrack===follower)
            precondition(pair.activeMeter == .five8 && pair.pool.barSize==10 && pair.activeUnit==2)
            precondition(follower.activeMeter == .middleSeven8 && follower.pool.barSize==14)
            precondition(pair.pitch == -3.5 && follower.pitch==1.5 && pair.tape && follower.tape)
            precondition(pair.pool.get(0)==1165 && follower.pool.get(0)==1165 && pair.profile==23 && follower.profile==23)
            precondition(pair.trackGain==0 && follower.trackGain==75 && pair.glue==36)
            precondition(pair.values==[85,20,61,29] && follower.values==[49,80,10,42])
            precondition(pair.held && follower.held && pair.stamp==firstSeed && follower.stamp==secondSeed)
            precondition(pair.echoing && pair.pool.get(14)>0 && pair.dubLayers==1 && pair.voiceMix==43)
            pair.meter = .three;follower.meter = .five;pair.act(3)
            precondition(pair.activeMeter == .five8 && follower.activeMeter == .middleSeven8)
            print("PASS: source-only A/B swap, linked and split meters, lane controls, Q/R, held FX and dub")

            if let recipe=CookRecipe.detect(bank.files[0],bpm:96,beats:4),
               let voice=CookVoice(bank.files[0],recipe:recipe),
               let cooked=recipe.makePool(bank.files,baseBar:16,voice:voice),
               !recipe.material(from:follower.bank.files).isEmpty {
                pair.installSynced(recipe,cooked)
                verifyDJ(pair)
                pair.cookSound = .both;pair.values=[74,24,12,9]
                pair.swapFiles();awaitLoad(pair)
                precondition(pair.bank.files[0].data===bFile && pair.cookActive && pair.voice===voice)
                precondition(pair.cookSound == .both && pair.values==[74,24,12,9] && pair.dubLayers==1)
                pair.swapCook()
                precondition(!pair.cookActive && pair.values==[85,20,61,29] && pair.pool.sourceBar==10)
                pair.swapFiles();awaitLoad(pair)
                precondition(!pair.cookActive && pair.bank.files[0].data===aFile && pair.voice===voice)
                pair.swapCook()
                precondition(pair.cookActive && pair.pool.speech===voice && pair.values==[74,24,12,9])
                pair.meter = .four
                pair.meterLinked=true
                pair.meter = .recorded
                precondition(pair.freeSelected && follower.meterText=="4/4")
                pair.swapFiles();awaitLoad(pair)
                precondition(pair.freeSelected && pair.meterLinked && pair.voice===voice && follower.meterText=="4/4")
                pair.swapFiles();awaitLoad(pair)
                precondition(pair.freeSelected && pair.voice===voice && follower.meterText=="4/4")
                pair.meter = .seven8
                precondition(follower.meter == .seven8)
                pair.meterLinked=false
                pair.clearCook()
                verifyDJ(pair)
                print("PASS: DJ filter stays with its lane across file swaps, re-slicing and Quick Cook")
                print("PASS: A/B swap retains Quick Cook voice and macros in both comparison states")
            }

            if let cut=World.latin.first(where:{$0.native?.fraction=="2/2"}){
                pair.choose(cut);awaitLoad(pair)
                pair.meterLinked=true
                precondition(pair.meter == .recorded && pair.meterText=="2/2")
                pair.swapFiles();awaitLoad(pair)
                precondition(pair.activeMeter == .two2 && follower.activeMeter == .two2)
                precondition(pair.activeUnit==8 && follower.activeUnit==8 && pair.pool.barSize==16)
                print("PASS: native 2/2 survives linked A/B swap with its half-note pulse")
            }
        }
        print("PASS: track selection, shared tempo/meter, independent controls, lock/recall, replace, failed import, relaunch, clear")
    }
    private static func checkFillIndicators(_ bank:Bank){
        let a=Player(),b=a.layerB
        a.install(bank,Pool(bank.files,.auto),.auto,true)
        b.install(bank,Pool(bank.files,.auto,secondary:true),.auto,true)
        a.meterLinked=false
        a.setBPM(96);a.values=[100,0,0,0];b.values=a.values;a.lock(true)
        let step=7500
        var l=[Float](repeating:0,count:step),r=l
        a.setRoute(.reply,.both)
        for reverse in [false,true]{
            a.meter=reverse ? .five:.six8
            b.meter=reverse ? .six8:.five
            // This fixture has stronger downbeats in its 5/4 grouping.
            // With both up the 6/8 lane leads, whichever side it's on.
            // Check each solo fallback independently in both orders.
            for gains in [(100.0,65.0),(100.0,0.0),(0.0,65.0)]{
                a.trackGain=gains.0;b.trackGain=gains.1
                let leadB=gains.0==0 || (gains.1>0 && reverse)
                a.syncTracks()
                sprout_reset(a.pool.core)
                let owner=leadB ? b:a,other=leadB ? a:b
                let aSize=reverse ? 20:12,bSize=reverse ? 12:20
                let size=leadB ? bSize:aSize,unit=size==12 ? 2:4
                let name=leadB ? "B":"A"
                a.playing=true;b.playing=true
                // Cell 3 is between beats in both meters. The fill starts
                // at cell 4, and only its owner's bar line may end it.
                for i in 0...20{
                    if i==2{a.spaceOut(true)}
                    if i==3{a.answer()}
                    sprout_run(a.pool.core,Int32(step),&l,&r)
                    a.refresh()
                    precondition(a.thin==max(a.pool.get(27),b.pool.get(27)))
                    precondition(other.pool.get(29)==0 && other.pool.get(33)==0)
                    if i==3 {
                        precondition(a.replyStage==1 && a.replyLeft==1 && a.replyOnB==leadB)
                        precondition(a.fillStatus==name+" 过门 · 等下一拍")
                    }else if (4..<size).contains(i){
                        precondition(a.replyStage==2 && a.replyOnB==leadB)
                        precondition(a.replySize==size && a.replyUnit==unit && a.replyLeft==size-i)
                        let left=(size-i+unit-1)/unit
                        precondition(a.fillStatus==name+" 过门 · 还剩 \(left) 拍")
                        let count=owner.pool.get(32)
                        precondition((1...(size-4)).contains(count) && (0...count).contains(owner.pool.get(33)))
                    }else{
                        precondition(a.replyStage==0 && a.replyLeft==0 && a.fillStatus.isEmpty)
                    }
                }
                // Even after the renderer has finished, a queued buffer
                // must display its own lane, position, and remaining steps.
                a.refresh(presented:Int64(4*step-1))
                precondition(a.replyStage==1 && a.replyLeft==1 && a.replyOnB==leadB)
                a.refresh(presented:Int64(4*step))
                precondition(a.replyStage==2 && a.replyLeft==size-4 && a.replyOnB==leadB)
                a.refresh(presented:Int64(size*step-1))
                precondition(a.replyStage==2 && a.replyLeft==1 && a.replySize==size)
                a.refresh(presented:Int64(size*step))
                precondition(a.replyStage==0 && a.replyLeft==0 && a.fillStatus.isEmpty)
                a.stop()
            }
        }
        print("PASS: S and G indicators follow the audible fill owner in 6/8 against 5/4, either order")
    }
}

// Check the installed loop decoder and paired renderer together. Keep
// only per-cell energies. No device, exported audio or user defaults.
private func checkJazzLoops(){
    let tests=[("Kpanlogo","Afrobeat · 击边",1020),("Jazz Brushes · 鼓刷","Jazz Break",700),
               ("Bebop 08","Bebop 09",1350),("Ghosts · 弱音","Timba Conga 06",900),
               ("Jazz Break","Latin Tops · 3/4",1240),("Jazz Brushes · 鼓刷","Pakhawaj",700)]
    for (name,other,bpm) in tests {
        guard let a=World.all.first(where:{$0.title==name}),
              let b=World.all.first(where:{$0.title==other}) else{continue}
        let first=Pool(Bank.read([a.url]).files,.loop)
        let second=Pool(Bank.read([b.url]).files,.loop,secondary:true)
        precondition(first.cycle>0 && second.cycle>0)
        sprout_pair(first.core,second.core)
        defer{sprout_pair(first.core,nil)}
        first.set(0,bpm);first.set(5,85)
        for i in 0..<4 {
            first.set(i+1,[100,77,84,0][i]);second.set(i+1,[80,25,63,0][i])
        }
        sprout_track_gain(first.core,87);sprout_track_gain(second.core,84)
        var previous=[[Double]]()
        for style in JazzFeel.allCases {
            first.set(15,style.rawValue);second.set(15,style.rawValue)
            first.set(8,17321);second.set(8,27394)
            sprout_reset(first.core)
            var l=[Float](repeating:0,count:256),r=l,energy=[Double]()
            let step=7200000.0/Double(bpm)
            var elapsed=0
            for index in 0..<(style == .trade ? 128:64) {
                let end=Int(ceil(Double(index+1)*step))
                var sum=0.0
                while elapsed<end{
                    let n=min(256,end-elapsed)
                    sprout_run(first.core,Int32(n),&l,&r)
                    for j in 0..<n{sum+=Double(l[j]*l[j]+r[j]*r[j])}
                    elapsed+=n
                }
                precondition(sum.isFinite)
                energy.append(sum)
            }
            precondition(energy.reduce(0,+)>0)
            for earlier in previous{
                let changed=zip(energy,earlier).filter{abs($0.0-$0.1)>0.00001}.count
                precondition(changed>4)
            }
            previous.append(energy)
        }
        print("PASS: seven jazz renderings on",name,"and",other,"at",Double(bpm)/10)
    }
}
