import Foundation
@main enum SharedProjectsCheck {
    static func main() throws {
        let fm=FileManager.default
        let suite="OOF.share.test."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        let folder=fm.temporaryDirectory.appendingPathComponent(suite)
        ProjectAudioStore.testDirectory=folder
        defer {
            prefs.removePersistentDomain(forName:suite)
            try? fm.removeItem(at:folder)
            ProjectAudioStore.testDirectory=nil
        }
        let root=URL(fileURLWithPath:fm.currentDirectoryPath)
        let bytes=try Data(contentsOf:root.appendingPathComponent("Tones.json"))
        guard let tones=FXBank.readPacked(bytes) else{fatalError("Tones.json")}
        precondition(tones.saved.joined().filter{!$0.isEmpty}.count==74)
        tones.persist(prefs)
        let source=try JSONDecoder().decode(PlaybackProjects.self,from:Data(contentsOf:root.appendingPathComponent("Projects/Slots.json")))
        let onlyBundled=Factory.isolatedTest
        func waitFor(_ p: Player) {
            let end=Date().addingTimeInterval(25)
            while p.busy && Date()<end { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
            precondition(!p.busy && p.ready && p.layerB.ready && !p.playing && !p.followListening && !p.dubArmed,p.notice)
        }
        func check(_ p: Player,_ slot:Int) {
            waitFor(p)
            let s=source.slots[slot]!
            precondition(p.projects.selected==slot && p.projects.slots==source.slots && p.projects.slots.count==10,p.notice)
            precondition(p.projects.name(at:slot)==source.name(at:slot))
            precondition(p.bpm==s.bpm && p.tones.saved==tones.saved)
            precondition(s.songKey==nil || SongKey(p)==s.songKey)
            precondition(p.meterLinked==s.meterLinked && p.patternLinked==s.patternLinked)
            let layers=sprout_dub_layers(p.pool.core)
            precondition(layers==(slot==1 ? 8:0))
            precondition((p.unison != nil)==(slot != 0) && !p.hasUnisonRecording)
            if let id=s.quickAudio,!id.isEmpty {
                let a=try! Data(contentsOf:root.appendingPathComponent("Projects/"+id+".oofaudio"))
                let b=try! Data(contentsOf:folder.appendingPathComponent(id+".oofaudio"))
                precondition(a==b)
            }
            for (track,copy) in [(p,s.a),(p.layerB,s.b!)] {
                precondition(track.fixedMeter==copy.meter && track.pitch==copy.pitch && track.trackGain==copy.gain)
                precondition(track.values==copy.controls)
                if let sequence=copy.sequence {precondition(track.patternEnabled && track.meterPattern==sequence)}
                if let alt=copy.shareDrum, onlyBundled {
                    precondition(track.bank.paths==p.resolveTracks([alt]).map{$0.path},track.bank.paths[0])
                } else {
                    precondition(track.bank.files.map{$0.n}==copy.lengths, "expected original length for "+copy.title)
                    precondition(track.bank.paths==copy.urls(p).map{$0.path})
                }
                var l=[Float](repeating:0,count:512),r=l
                var peak=Float(0)
                sprout_reset(track.pool.core)
                for _ in 0..<360 {
                    sprout_run(track.pool.core,512,&l,&r)
                    for i in 0..<512 {
                        precondition(l[i].isFinite && r[i].isFinite)
                        peak=max(peak,abs(l[i]),abs(r[i]))
                    }
                }
                precondition(peak>0.00001 && peak<=1.001)
                print("PASS",onlyBundled ? "portable":"installed",slot+1,p.projects.name(at:slot),track.name,copy.fraction,p.bpm,"layers",layers,"peak",peak)
            }
        }
        let p=Player()
        p.reopen(prefs)
        check(p,source.selected)
        for id in [0,1,2,1,0,2] {
            p.recallProject(id,defaults:prefs)
            check(p,id)
        }
        let renamed="本机名称"
        precondition(p.renameProject(1,to:renamed,defaults:prefs))
        let q=Player()
        q.reopen(prefs)
        waitFor(q)
        precondition(q.projects.name(at:1)==renamed && q.projects.selected==2)
        precondition(q.projects.slots==source.slots)
        print("PASS: reload keeps the recipient's changes and all three projects")

        // Keep an association only for the packaged sources. Right after a
        // save-as or an overwrite, restart with a damaged *local* copy.
        p.recallProject(1,defaults:prefs); waitFor(p)
        precondition(sprout_dub_layers(p.pool.core) == 8)
        let saved = source.slots[1]!
        for n in [6,1] {
            precondition(p.saveProject(n,defaults:prefs))
            let captured = p.projects.slots[n]!
            for (old,new) in [(saved.a,captured.a),(saved.b!,captured.b!)] {
                if !onlyBundled {
                    precondition(new.shareDrum == old.shareDrum && new.paths == old.paths)
                } else {
                    precondition(new.paths == [old.shareDrum!])
                }
                let privateFile = folder.appendingPathComponent(URL(fileURLWithPath:old.paths[0]).lastPathComponent)
                precondition(SavedSource.suppliedTrack([privateFile.path],old.lengths,nil) == nil)
                precondition(SavedSource.suppliedTrack(old.paths,[old.lengths[0]+1],nil) == nil)
            }
        }
        p.setBPM(121.7)
        p.persist(prefs)
        let key = p.projects.slots[1]!.quickAudio!
        precondition(key == saved.quickAudio)
        let local = folder.appendingPathComponent(key+".oofaudio")
        let damaged = Data(repeating:0,count:16)
        try damaged.write(to:local,options:.atomic)
        let resumed = Player()
        resumed.reopen(prefs);waitFor(resumed)
        precondition(resumed.bpm == 121.7 && resumed.projects.selected == 1)
        precondition(sprout_dub_layers(resumed.pool.core) == 8 && resumed.unison != nil)
        resumed.recallProject(6,defaults:prefs);waitFor(resumed)
        precondition(resumed.bpm == 92 && resumed.projects.selected == 6)
        precondition(sprout_dub_layers(resumed.pool.core) == 8 && resumed.unison != nil)
        let untouched = try Data(contentsOf:local)
        precondition(untouched == damaged)
        print("PASS: exact packaged backup after interrupted sync, both decks, eight layers, tempo, save-as and overwrite")
        // A personal archive has no donor. Preserve the error while B opens.
        let personalKey = String(repeating:"7", count:64)
        var shelf = resumed.projects
        shelf.slots[6]!.quickAudio = personalKey
        precondition(shelf.persist(prefs))
        let sessionName = "OOFSessionV536"
        var session = try JSONDecoder().decode(Session.self,from:prefs.data(forKey:sessionName)!)
        session.projectAudio = personalKey
        prefs.set(try JSONEncoder().encode(session),forKey:sessionName)
        let missing = Player()
        missing.reopen(prefs);waitFor(missing)
        precondition(missing.projects.selected == 6 && sprout_dub_layers(missing.pool.core) == 0)
        precondition(missing.notice.contains("Quick Cook"),missing.notice)
        print("PASS: missing personal recording keeps the warning after B and never borrows other audio")
        for id in 381440...381444 {
            let ref = ["@odd/\(id)"]
            let urls = p.resolveTracks(ref)
            let bank = Bank.read(urls)
            let count = bank.files[0].n
            precondition(count == 155077 || count == 155062)
            let other = count == 155077 ? 155062:155077
            precondition(!SavedSource(p,paths:ref,lengths:[other],grid:nil).read().files.isEmpty)
            precondition(SavedSource(p,paths:ref,lengths:[count+1],grid:nil).read().files.isEmpty)
            precondition(SavedSource(p,paths:[urls[0].path],lengths:[other],grid:nil).read().files.isEmpty)
        }
        print("PASS: five known cache-to-WAV pairs in both directions and unrelated lengths rejected")
    }
}
