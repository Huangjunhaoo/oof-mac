import Foundation
import AVFoundation
import CryptoKit

// Offline end-to-end project tests. No personal presets, library, device or mic.
func runProjectAudioChecks() {
    let fm = FileManager.default, suite = "OOF.ProjectAudio." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let folder = fm.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    let store = folder.appendingPathComponent("audio", isDirectory: true)
    try! fm.createDirectory(at: store, withIntermediateDirectories: true)
    let prior = ProjectAudioStore.testDirectory
    ProjectAudioStore.testDirectory = store
    defer {
        ProjectAudioStore.testDirectory = prior
        prefs.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: folder)
    }

    // Only the A track has an external file. All eight layers and the
    // stereo voice begin life in RAM, with no source paths to fall back to.
    let url = folder.appendingPathComponent("Test Loop 120bpm.wav")
    var loop = [Float](repeating: 0, count: 96000 * 2)
    for start in stride(from: 1200, to: 96000, by: 12000) {
        for j in 0..<3600 {
            let value = 0.36 * sinf(Float(j) * 0.09) * (1 - Float(j) / 3600)
            loop[2 * (start + j)] = value
            loop[2 * (start + j) + 1] = value
        }
    }
    try! Player.write(loop, to: url)
    let bank = Bank.read([url])
    precondition(bank.files.count == 1)
    func preview(_ p: Player, _ i: Int) -> [Float] {
        guard let reader = sprout_dub_preview(p.pool.core, Int32(i / 4), Int32(i % 4)) else { return [] }
        defer { sprout_preview_free(reader) }
        var samples = [Float](repeating: 0, count: 48000)
        sprout_preview_mono(reader, &samples, 48000)
        return samples
    }
    func previews(_ p: Player) -> [[Float]] { (0..<8).map { preview(p, $0) } }
    func voicePCM(_ p: Player) -> [Float] {
        guard let s = p.unison?.voice?.sample else { return [] }
        precondition(s.sr == 48000 && s.data.format.channelCount == 2)
        return Array(UnsafeBufferPointer(start: s.l, count: s.n))
            + Array(UnsafeBufferPointer(start: s.r, count: s.n))
    }
    @discardableResult func attachVoice(_ p: Player) -> Sample {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48240)!
        pcm.frameLength = pcm.frameCapacity
        for i in 0..<48240 {
            pcm.floatChannelData![0][i] = 0.25 * sinf(Float(i) * 0.079)
            pcm.floatChannelData![1][i] = 0.19 * sinf(Float(i) * 0.101)
        }
        pcm.floatChannelData![0][0] = 0.03125
        pcm.floatChannelData![1][0] = -0.015625
        // A nonzero trim offset must not be applied again at recall.
        let recipe = CookRecipe(hits: [CookHit(position: 0, level: 1, color: 0.2),
                                       CookHit(position: 0.5, level: 0.7, color: 0.9)],
                                bars: 1, timing: CookTiming(frames48: 48000, tempo10: 1200, offset: 240))
        let raw = Sample(data: pcm, name: "voice")
        let voice = CookVoice(raw, recipe: recipe)!
        let plan = UnisonPlan(recipe: recipe, bar: 16, bars: 1, slots: [1, 5])
        let u = UnisonTrack(plan, voice: voice, files: p.bank.files)
        precondition(u.paired && voice.savedURL == nil)
        p.acceptUnison(u, prepared: u.build()!, choice: .both, enabled: false)
        return raw
    }
    // Neither loop shares storage, sample rate or channel layout with U.
    // Keep real silence at both ends, which must survive even on import.
    func makePhrase(_ channelCount: Int, _ bars: Int) -> PhraseTake {
        let rate = channelCount == 1 ? 48000.0 : 44100.0
        let format = AVAudioFormat(standardFormatWithSampleRate:rate,channels:AVAudioChannelCount(channelCount))!
        let count = Int(rate)*2*bars
        let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count))!
        pcm.frameLength = pcm.frameCapacity
        for c in 0..<channelCount {
            let dst = pcm.floatChannelData![c]
            for i in 0..<count {
                let t = Float(i)*Float(c+1)*0.043
                dst[i] = (2400..<(count-1800)).contains(i) ? 0.14*sinf(t) : 0
            }
        }
        return PhraseTake(Sample(data:pcm,name:"独立乐句"),bars:bars,marks:channelCount==2 ? [PhraseMark(source:2400,target:1824)]:[],recordingTrim:channelCount==2 ? 2.3:1)
    }
    func checkPhrase(_ p: Player, _ original: PhraseTake, _ settings: PhraseSettings) {
        guard let take = p.phraseLoop else { preconditionFailure("Missing phrase") }
        precondition(p.pool.installedPhrase === take)
        let s = take.sample, ref = original.sample
        precondition(take.marks == original.marks && take.recordingTrim == original.recordingTrim)
        precondition(take.bars == original.bars && p.phraseSettings == settings)
        precondition(s.n == ref.n && s.sr == ref.sr && s.data.format.channelCount == ref.data.format.channelCount)
        for i in 0..<Int(s.data.format.channelCount) {
            precondition(memcmp(s.data.floatChannelData![i], ref.data.floatChannelData![i], s.n*4) == 0)
        }
    }
    func waitForLoad(_ p: Player) {
        let end = Date().addingTimeInterval(20)
        while p.busy && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        precondition(p.ready && !p.busy && !p.playing && !p.followListening && !p.dubArmed)
    }
    func recall(_ p: Player, _ index: Int, success: Bool = true) {
        p.recallProject(index, defaults: prefs)
        waitForLoad(p)
        if success { precondition(p.projects.selected == index, p.notice) }
    }
    let empty = 1, full = 2, sparse = 3, phraseOnly = 9
    let mono = makePhrase(1,1), stereo = makePhrase(2,2)
    let oldSettings = Data(#"{"enabled":false,"density":99,"shuffle":17,"evolution":43}"#.utf8)
    let legacyPhrase = try! JSONDecoder().decode(PhraseSettings.self, from:oldSettings)
    precondition(legacyPhrase == PhraseSettings(enabled:false,volume:100,density:99,shuffle:17,evolution:43))
    precondition(!PhraseSettings(volume:-1).valid && PhraseSettings(volume:200).valid && !PhraseSettings(volume:201).valid)
    var phraseMix = PhraseSettings()
    precondition(legacyPhrase.playback == .normal)
    for kind in PhrasePlayback.allCases {
        let v=PhraseSettings(playback:kind)
        let bytes=try! JSONEncoder().encode(v)
        let decoded=try! JSONDecoder().decode(PhraseSettings.self,from:bytes)
        precondition(decoded==v)
    }
    phraseMix.playback = .glitch6
    phraseMix.volume = 178
    phraseMix.enabled = true; phraseMix.density = 74; phraseMix.shuffle = 42; phraseMix.evolution = 68
    var mutedPhrase = phraseMix
    mutedPhrase.playback = .seven
    mutedPhrase.enabled = false; mutedPhrase.shuffle = 15; mutedPhrase.volume = 0
    let originals: [[Float]], sparsePCM: [[Float]], roles: [Int], voice: [Float]
    do {
        let p = Player()
        p.install(bank, Pool(bank.files, .loop), .loop, true)
        precondition(p.saveProject(empty, name: "无录音", defaults: prefs))
        precondition(p.projects.slots[empty]?.quickAudio == "")
        precondition(p.acceptPhrase(mono.sample,bars:mono.bars) && p.quickAudioEdited)
        p.phraseSettings = mutedPhrase
        precondition(p.saveProject(phraseOnly, name:"单独乐句", defaults:prefs))
        precondition(p.projects.slots[phraseOnly]?.quickAudio?.isEmpty == false)
        // Old projects kept a non-destructive automatic level beside dry PCM.
        // Test both directions through the real decoder and audio renderer.
        let saved = p.projects.slots[phraseOnly]!
        let data = try! Data(contentsOf:store.appendingPathComponent(saved.quickAudio! + ".oofaudio"))
        var archive = try! PropertyListSerialization.propertyList(from:data,format:nil) as! [String:Any]
        var phrase = archive["phrase"] as! [String:Any]
        precondition(phrase["playbackGain"] == nil)
        for gain in [0.35, 12.5] {
            phrase["playbackGain"] = gain
            archive["phrase"] = phrase
            let old = try! PropertyListSerialization.data(fromPropertyList:archive,format:.binary,options:0)
            let id = SHA256.hash(data:old).map{String(format:"%02x",$0)}.joined()
            let file = store.appendingPathComponent(id + ".oofaudio")
            try! old.write(to:file,options:.atomic)
            let test = Pool(bank.files,.loop,secondary:true)
            let prepared = try! ProjectAudioStore.prepare(id,mix:saved.quickMix,pool:test,files:bank.files)
            precondition(prepared.phrase!.publish(to:test))
            sprout_set(test.core,0,1200)
            sprout_set(test.core,1,100)
            sprout_set(test.core,5,100)
            sprout_track_gain(test.core,0)
            sprout_loop_mix_controls(test.core,1,100,100,100,0,0)
            sprout_reset(test.core)
            var left = [Float](repeating:0,count:6000), right = left
            sprout_run(test.core,6000,&left,&right)
            for i in 3000..<6000 { precondition(abs(left[i] - mono.sample.l[i]) < 0.00001) }
            precondition((try! Data(contentsOf:file)) == old)
        }
        print("PASS: recalled phrases play at the recorded level and leave legacy files untouched")
        precondition(p.acceptPhrase(stereo.sample,bars:stereo.bars,marks:stereo.marks,recordingTrim:stereo.recordingTrim) && p.quickAudioEdited)
        p.phraseSettings = phraseMix
        // Deliberately interleave groups and skip positions. Last recorded
        // does not correspond to the highest numbered button.
        for i in [7, 0, 3, 4, 6, 2, 5, 1] {
            p.dubID += 8
            let core = p.pool.core
            precondition(sprout_dub_begin(core, p.dubID, Int32(i / 4), Int32(i % 4)) == 1)
            let n = i == 3 ? 36000 : 2600 + i * 103
            let frequency = Float(i + 2) * 0.023
            let sound = (0..<n).map { 0.32 * sinf(Float($0) * frequency) }
            precondition(sprout_material(core, sound, Int32(n), 48000, p.dubID) == 1)
            if i == 6 {
                let second = sound.map { -$0 }
                precondition(sprout_material(core, second, Int32(n), 48000, p.dubID) == 1)
            }
            precondition(sprout_dub_finish(core, p.dubID, 1) == 1)
        }
        p.dubLayers = Int(sprout_dub_layers(p.pool.core))
        p.syncVoiceMix()
        p.setDubLevel(0, 78); p.setDubLevel(1, 53); p.setVoiceMix(62)
        p.grooveStyle = 2; p.materialDensity = 57; p.materialVariation = 43; p.materialSpread = 81
        p.toggleDubVariation(0, 1); p.toggleDubVariation(1, 3)
        originals = previews(p); roles = p.voiceRoles
        precondition(roles.reduce(0,+) == 9 && roles[3] > 0)
        for i in originals.indices {
            precondition(originals[i].contains { abs($0) > 0.01 })
            for j in 0..<i { precondition(originals[i] != originals[j]) }
        }
        attachVoice(p); voice = voicePCM(p)
        precondition(voice.count == 96000)
        checkPhrase(p,stereo,phraseMix)
        p.playing=true
        p.dubSolo=true
        p.toggleMaterialPlayback()
        precondition(p.playing && !p.dubSolo && !p.materialPlaying && p.materialPaused)
        precondition(p.materialDensity==57 && p.voiceMix==62 && p.dubLayers==8)
        p.toggleMaterialPlayback()
        precondition(p.playing && p.materialPlaying && !p.materialPaused)
        p.toggleMaterialPlayback();p.playing=false
        checkPhrase(p,stereo,phraseMix)
        precondition(p.saveProject(full, name: "八层与齐奏和乐句", defaults: prefs))
        let key = p.projects.slots[full]!.quickAudio!
        precondition(!key.isEmpty)
        precondition(p.saveProject(full, defaults: prefs))
        precondition(p.projects.slots[full]?.quickAudio == key)
        p.materialPaused=false
        p.clearUnison()
        checkPhrase(p,stereo,phraseMix)
        p.clearPhraseLoop()
        precondition(p.phraseLoop == nil && p.pool.installedPhrase == nil && p.quickAudioEdited)
        p.selectDubSlot(0,1); p.undoDub()
        p.selectDubSlot(1,0); p.undoDub()
        p.setDubLevel(0, 31); p.materialSpread = 19; p.setVoiceMix(44)
        sparsePCM = previews(p)
        precondition(sparsePCM[1].isEmpty && sparsePCM[4].isEmpty)
        precondition(p.saveProject(sparse, name: "留空两格", defaults: prefs))
        precondition(p.projects.slots[sparse]!.quickAudio != key)
    }

    // Start a fresh player, restore only the project shelf and switch
    // between nonempty, empty and sparse projects several times.
    let player = Player()
    player.projects.restore(prefs)
    func verifyFull(_ player: Player) {
        precondition(player.dubLayers == 8 && player.dubMasks == [15,15] && player.dubCounts == [4,4])
        precondition(player.voiceRoles == roles && previews(player) == originals)
        precondition(player.dryDubSlots == 130 && player.dubLevels == [78,53] && player.voiceMix == 62)
        precondition(player.grooveStyle == 2 && player.materialDensity == 57 && player.materialPaused)
        precondition(player.materialVariation == 43 && player.materialSpread == 81)
        precondition(player.canUnison && player.unison?.plan.slots == [1,5] && voicePCM(player) == voice)
        checkPhrase(player,stereo,phraseMix)
    }
    // Reproduce the musician's exact button order, including the missing
    // audio field on the factory first slot. Keep this shelf isolated.
    do {
        let testName = suite + ".Switch"
        let shelf = UserDefaults(suiteName:testName)!
        defer { shelf.removePersistentDomain(forName:testName) }
        let p = Player()
        p.projects.slots[1] = player.projects.slots[full]
        precondition(p.projects.slots[0] == .first && p.projects.slots[0]?.quickAudio == nil)
        func switchTo(_ index:Int, reset:Bool = false) {
            p.recallProject(index,restoreFirst:reset,defaults:shelf)
            waitForLoad(p)
            precondition(p.projects.selected == index, p.notice)
        }
        func checkEmpty(_ q:Player) {
            precondition(q.dubLayers == 0 && sprout_dub_layers(q.pool.core) == 0, "Previous project layers leaked")
            precondition(q.dubMasks == [0,0] && q.dubCounts == [0,0] && q.dubRestoreMasks == [0,0])
            precondition(q.dubSlot == nil && !q.dubSolo && !q.materialPaused && !q.dubRestorable)
            precondition(q.dryDubSlots == 0 && q.dubMuted == [false,false] && q.voiceRoles == [0,0,0,0])
            precondition(!q.quickAudioEdited && q.activeProjectAudio?.isEmpty != false)
            precondition(q.cookSlot == nil && !q.cookActive && q.voice == nil && q.unison == nil)
            precondition(!q.unisonEnabled && !q.unisonPending && q.phraseLoop == nil && q.pool.installedPhrase == nil)
            precondition(previews(q).allSatisfy { $0.isEmpty })
        }
        func peakWithoutDrums(_ q:Player) -> Float {
            let core = q.pool.core
            sprout_track_gain(core,0)
            if let b = q.secondPlayer { sprout_track_gain(b.pool.core,0) }
            sprout_reset(core)
            var l = [Float](repeating:0,count:96000), r = l
            sprout_run(core,96000,&l,&r)
            return max(l.suffix(48000).map { abs($0) }.max()!, r.suffix(48000).map { abs($0) }.max()!)
        }
        switchTo(1); verifyFull(p)
        let plan = p.savedUnison!
        let savedFull = shelf.data(forKey:"OOFSessionV536")!
        p.materialPaused = false
        p.phraseSettings.enabled = false
        p.syncVoiceMix()
        precondition(peakWithoutDrums(p) > 0.001)
        p.selectDubSlot(1,2); p.dubSolo = true
        switchTo(0); checkEmpty(p)
        precondition(peakWithoutDrums(p) == 0)
        let savedEmpty = shelf.data(forKey:"OOFSessionV536")!
        var legacy = try! JSONDecoder().decode(Session.self,from:savedEmpty)
        legacy.duet = plan
        ProjectAudioStore.migrateSession(&legacy,shelf:p.projects)
        precondition(legacy.duet == nil)
        legacy.duet = SavedUnison(plan:plan.plan,path:url.path,sound:plan.sound,enabled:false)
        ProjectAudioStore.migrateSession(&legacy,shelf:p.projects)
        precondition(legacy.duet?.path == url.path)
        legacy.duet = plan
        ProjectAudioStore.migrateSession(&legacy,shelf:PlaybackProjects())
        precondition(legacy.duet != nil)
        let restarted = Player()
        restarted.reopen(shelf); waitForLoad(restarted)
        checkEmpty(restarted)
        // An interrupted write can leave slot 2's resume data with slot 1 selected.
        shelf.set(savedFull,forKey:"OOFSessionV536")
        let stale = Player()
        stale.reopen(shelf); waitForLoad(stale)
        precondition(stale.projects.selected == 0)
        checkEmpty(stale)
        // The reverse write order used to silently reopen an empty kit.
        // The selection and the session are stored independently.
        let emptyShelf=shelf.data(forKey:PlaybackProjects.key)!
        var chosen=p.projects
        chosen.commitSelection(1)
        for bytes in [savedEmpty, nil, Data([0])] as [Data?] {
            precondition(chosen.persist(shelf))
            if let bytes {shelf.set(bytes,forKey:"OOFSessionV536")}
            else{shelf.removeObject(forKey:"OOFSessionV536")}
            let resumed=Player()
            resumed.reopen(shelf);waitForLoad(resumed)
            precondition(resumed.projects.selected==1)
            verifyFull(resumed)
        }
        // An archive hash alone cannot distinguish two saved mixes of
        // the same layers, even when overwriting the same project number.
        let mixWriter=Player()
        mixWriter.reopen(shelf);waitForLoad(mixWriter)
        mixWriter.setVoiceMix(24)
        chosen.slots[1]?.quickMix=ProjectCookMix(mixWriter)
        chosen.commitSelection(1)
        precondition(chosen.persist(shelf))
        shelf.set(savedFull,forKey:"OOFSessionV536")
        let sameTake=Player()
        sameTake.reopen(shelf);waitForLoad(sameTake)
        precondition(sameTake.projects.selected==1 && sameTake.voiceMix==24 && sameTake.dubLayers==8)
        shelf.set(emptyShelf,forKey:PlaybackProjects.key)
        shelf.set(savedEmpty,forKey:"OOFSessionV536")
        print("PASS: missing, invalid or stale resume restores selected full project, including same-audio mix overwrite")
        // Interrupted overwrite of the ONLY slot holding this recording.
        // Its previous file is still there, but it is no longer a valid
        // source for the saved selection. No new archive needs to be written.
        let originalShelf = shelf.data(forKey:PlaybackProjects.key)!
        var replaced = p.projects
        replaced.selected = 1
        let oldSession = try! JSONDecoder().decode(Session.self,from:savedFull)
        for replacement in [empty,sparse] {
            replaced.slots[1] = player.projects.slots[replacement]
            precondition(replaced.persist(shelf))
            shelf.set(savedFull,forKey:"OOFSessionV536")
            let resumed = Player()
            resumed.reopen(shelf); waitForLoad(resumed)
            precondition(resumed.projects.selected == 1)
            if replacement == empty { checkEmpty(resumed) }
            else { precondition(previews(resumed) == sparsePCM && resumed.unison == nil) }
        }
        shelf.removeObject(forKey:PlaybackProjects.key)
        precondition(!ProjectAudioStore.hasStaleSession(oldSession,shelf:replaced,defaults:shelf))
        shelf.set(Data([0]),forKey:PlaybackProjects.key)
        precondition(!ProjectAudioStore.hasStaleSession(oldSession,shelf:replaced,defaults:shelf))
        shelf.set(originalShelf,forKey:PlaybackProjects.key)
        print("PASS: interrupted single-slot overwrite restores the new empty or sparse take, standalone sessions survive a missing shelf")
        shelf.set(savedEmpty,forKey:"OOFSessionV536")
        let reuse = Player()
        reuse.install(bank,Pool(bank.files,.loop),.loop,true)
        precondition(reuse.addDub(DubMaterial.load(url)!))
        reuse.reopen(shelf); waitForLoad(reuse)
        checkEmpty(reuse)
        switchTo(1); verifyFull(p)
        p.projects.slots[0] = player.projects.slots[sparse]
        switchTo(0)
        precondition(previews(p) == sparsePCM)
        switchTo(0,reset:true); checkEmpty(p)
        switchTo(1); verifyFull(p)
        print("PASS: 2 -> factory 1 -> reopen -> 2 and reset 1, silence with A/B muted, exact original eight layers, phrase and unison restored")
    }
    recall(player, full); verifyFull(player)
    recall(player, empty)
    precondition(player.dubLayers == 0 && player.dubMasks == [0,0] && player.dryDubSlots == 0)
    precondition(player.voice == nil && player.unison == nil && player.cookSlot == nil)
    precondition(previews(player).allSatisfy { $0.isEmpty })
    precondition(player.phraseLoop == nil && player.phraseSettings == PhraseSettings())
    recall(player,phraseOnly)
    precondition(player.dubLayers == 0 && player.unison == nil && player.voice == nil)
    checkPhrase(player,mono,mutedPhrase)
    recall(player, sparse)
    precondition(player.phraseLoop == nil && player.phraseSettings == PhraseSettings())
    print("PASS: phrase-only mono, full stereo and eight-layer U projects restore independent PCM, controls and phrase volume, legacy volume defaults to unity")
    precondition(player.dubLayers == 6 && player.dubMasks == [13,14] && player.dryDubSlots == 128)
    precondition(player.voice == nil && player.dubLevels == [31,53] && player.materialSpread == 19)
    precondition(previews(player) == sparsePCM)
    print("PASS: independent projects restore eight dry previews, sparse slots, long notes, effects, exclusions, unison and explicit empty state")

    // Block directory creation using a regular file. This works even if
    // the test process can ignore POSIX permissions. Make the audio unique
    // so a cache hit cannot turn a failed write into a successful recall.
    let blocker = folder.appendingPathComponent("blocked")
    try! Data([7]).write(to: blocker)
    let savedSlots = player.projects.slots
    let label = player.projects.name(at: full)
    player.selectDubSlot(0,0); player.undoDub()
    precondition(player.dubLayers == 5)
    ProjectAudioStore.testDirectory = blocker.appendingPathComponent("audio", isDirectory: true)
    precondition(!player.saveProject(full, name: "不应写入", defaults: prefs))
    ProjectAudioStore.testDirectory = store
    precondition(player.projects.slots == savedSlots && player.projects.name(at: full) == label)
    precondition(player.projects.selected == sparse && player.dubLayers == 5)
    var disk = PlaybackProjects()
    disk.restore(prefs)
    precondition(disk.slots == savedSlots && disk.name(at: full) == label && disk.selected == sparse)
    recall(player, sparse)
    precondition(previews(player) == sparsePCM)
    print("PASS: identical audio reuses its key and failed writes preserve prior projects in memory and on disk")

    // Move only the private audio store, not the donor loop. A failed
    // recall must leave both the graph and every active square untouched.
    let parked = folder.appendingPathComponent("offline", isDirectory: true)
    try! fm.moveItem(at: store, to: parked)
    let active = player.pool
    recall(player, full, success: false)
    precondition(player.pool === active && player.projects.selected == sparse && !player.notice.isEmpty)
    precondition(player.unison == nil && previews(player) == sparsePCM && player.dryDubSlots == 128)
    if fm.fileExists(atPath: store.path) { try! fm.removeItem(at: store) }
    try! fm.moveItem(at: parked, to: store)
    recall(player, full); verifyFull(player)
    print("PASS: missing project audio preserves the current graph and selection, retry restores the original recording")

    player.persist(prefs)
    let reopened = Player()
    reopened.reopen(prefs)
    waitForLoad(reopened)
    precondition(reopened.projects.selected == full)
    verifyFull(reopened)
    recall(reopened, sparse)
    precondition(reopened.unison == nil && previews(reopened) == sparsePCM)
    recall(reopened, full); verifyFull(reopened)
    print("PASS: session reopen restores project audio automatically and keeps other slots independently switchable")

    // Discard unsaved replacements and their mix together, but retain
    // the current machine's input choice when reopening the saved layers.
    player.selectDubSlot(0,2)
    precondition(player.addDub(DubMaterial.load(url)!) && preview(player,2) != originals[2])
    player.selectDubSlot(1,3); player.undoDub()
    player.clearUnison()
    precondition(player.acceptPhrase(mono.sample,bars:mono.bars))
    player.phraseSettings = mutedPhrase
    player.materialSpread = 12; player.setVoiceMix(28)
    player.setDubLevel(0, 39); player.setDubLevel(1, 65); player.cookChannel = 9
    precondition(player.quickAudioEdited && player.dubLayers == 7 && player.unison == nil)
    player.persist(prefs)
    let restored = Player()
    restored.reopen(prefs); waitForLoad(restored)
    precondition(restored.projects.selected == full && restored.cookChannel == 9)
    verifyFull(restored)
    print("PASS: unsaved edits reopen with the stored Quick Cook audio and mix, retaining the current mic channel")

    // Two different mixes can share audio. Overwriting either must not
    // delete the other one's audio. A bad checksum must not change a graph.
    let copy = 4, imported = 5
    let key = reopened.projects.slots[full]!.quickAudio!
    reopened.materialSpread = 29
    reopened.phraseSettings = mutedPhrase
    precondition(reopened.saveProject(copy,defaults:prefs))
    precondition(reopened.projects.slots[copy]?.quickAudio == key)
    let other = Player()
    other.reopen(prefs); waitForLoad(other)
    precondition(other.materialSpread == 29 && previews(other) == originals)
    checkPhrase(other,stereo,mutedPhrase)
    let owned = store.appendingPathComponent(key + ".oofaudio")
    let intact = try! Data(contentsOf:owned)
    var corrupt = intact
    corrupt[corrupt.count/2] ^= 0x20
    try! corrupt.write(to:owned,options:.atomic)
    let before = other.pool
    recall(other,full,success:false)
    precondition(other.pool === before && other.projects.selected == copy && !other.notice.isEmpty)
    checkPhrase(other,stereo,mutedPhrase)
    try! intact.write(to:owned,options:.atomic)
    recall(other,empty)
    precondition(other.saveProject(copy,defaults:prefs))
    recall(other,full); verifyFull(other)
    print("PASS: corrupt audio fails before commit, shared clips survive overwriting a second project with different settings")

    // A real import through DubMaterial and an original voice with a former
    // external WAV path must both work after the external files disappear.
    recall(other,empty)
    let importedURL = folder.appendingPathComponent("Transient.wav")
    try! Player.write(loop,to:importedURL)
    precondition(other.addDub(DubMaterial.load(importedURL)!))
    let slices = previews(other)
    precondition(!slices[0].isEmpty && other.quickAudioEdited)
    attachVoice(other)
    let exportedURL = folder.appendingPathComponent("Exported.wav")
    try! other.voice!.write(exportedURL)
    other.muteDubGroup(0)
    precondition(other.saveProject(imported,defaults:prefs) && !other.quickAudioEdited)
    try! fm.removeItem(at:importedURL)
    try! fm.removeItem(at:exportedURL)
    let noFiles = Player()
    noFiles.reopen(prefs); waitForLoad(noFiles)
    precondition(noFiles.dubMuted == [true,false] && noFiles.voice?.savedURL == nil)
    precondition(previews(noFiles) == slices && voicePCM(noFiles) == voice)
    recall(noFiles,full); verifyFull(noFiles)
    recall(noFiles,imported)
    precondition(noFiles.phraseLoop == nil && noFiles.phraseSettings == PhraseSettings())
    precondition(previews(noFiles) == slices && voicePCM(noFiles) == voice)
    print("PASS: imported layers, muted groups and original Float32 voice survive removal of external WAVs")

    // A missing audio field is an empty destination, even for a non-factory slot.
    var old = noFiles.projects.slots[empty]!
    old.quickAudio = nil
    noFiles.projects.slots[6] = old
    precondition(noFiles.acceptPhrase(mono.sample,bars:mono.bars))
    noFiles.phraseSettings = mutedPhrase
    checkPhrase(noFiles,mono,mutedPhrase)
    recall(noFiles,6)
    precondition(noFiles.phraseLoop == nil && noFiles.pool.installedPhrase == nil && noFiles.phraseSettings == PhraseSettings())
    precondition(noFiles.dubLayers == 0 && noFiles.unison == nil && noFiles.voice == nil)
    precondition(noFiles.activeProjectAudio == nil && previews(noFiles).allSatisfy { $0.isEmpty })
    recall(noFiles,imported)
    precondition(previews(noFiles) == slices && voicePCM(noFiles) == voice)
    let matched = noFiles.unison!.plan.recipe
    let speech = noFiles.voice!
    noFiles.clearUnison()
    // Give the original and cooked performances distinct controls and
    // seeds so restoring one side on both pools cannot satisfy this check.
    let originalKnobs = [86.0, 15, 43, 6], cookedKnobs = [71.0, 52, 38, 21]
    noFiles.values = originalKnobs; noFiles.pool.set(8, 17413); noFiles.lock(false)
    noFiles.installRecipe(matched, matched.makePool(noFiles.bank.files,baseBar:noFiles.pool.sourceBar,voice:speech)!)
    noFiles.cookSound = .both
    noFiles.values = cookedKnobs; noFiles.pool.set(8, 91247); noFiles.lock(true)
    func checkComparison(_ cooked: Bool) {
        let knobs = cooked ? cookedKnobs : originalKnobs
        precondition(noFiles.cookActive == cooked && noFiles.values == knobs)
        precondition(noFiles.held == cooked && noFiles.pool.get(6) == (cooked ? 1 : 0))
        precondition(noFiles.pool.get(8) == (cooked ? 91247 : 17413))
        for i in knobs.indices { precondition(noFiles.pool.get(i+1) == Int(knobs[i])) }
    }
    precondition(noFiles.saveProject(7,defaults:prefs))
    noFiles.swapCook()
    precondition(noFiles.saveProject(8,defaults:prefs))
    recall(noFiles,empty)
    for id in [7,8,7] {
        recall(noFiles,id)
        checkComparison(id == 7)
        noFiles.swapCook(); checkComparison(id != 7)
        noFiles.swapCook(); checkComparison(id == 7)
        precondition(noFiles.cookSound == .both)
        precondition(noFiles.voice!.sample.n == 48000 && noFiles.voice!.sample.l[100] == voice[100])
        precondition(previews(noFiles) == slices && noFiles.unison == nil)
    }
    print("PASS: legacy comparison round trips preserve controls, seeds, lock states and trimmed speech")
    let comparing = Player()
    comparing.reopen(prefs); waitForLoad(comparing)
    precondition(comparing.cookActive && comparing.values == cookedKnobs && comparing.held)
    comparing.swapCook()
    precondition(comparing.values == originalKnobs && !comparing.held && comparing.pool.get(8) == 17413)
    comparing.swapCook()
    precondition(comparing.values == cookedKnobs && comparing.held && comparing.pool.get(8) == 91247)

    // Replacing a project cannot remove its audio before the new shelf
    // is readable on a subsequent launch. Other live slots keep their audio.
    recall(noFiles,6)
    precondition(noFiles.cookSlot == nil && !noFiles.cookActive && noFiles.voice == nil && noFiles.dubLayers == 0)
    let previous = folder.appendingPathComponent("previous-version.oofaudio")
    try! fm.linkItem(at:owned,to:previous)
    recall(noFiles,empty)
    precondition(noFiles.saveProject(full,defaults:prefs) && fm.fileExists(atPath:owned.path))
    let goodShelf = prefs.data(forKey:PlaybackProjects.key)!
    prefs.set(Data([0]),forKey:PlaybackProjects.key)
    ProjectAudioStore.pruneRetired(prefs,sessionData:nil)
    precondition(fm.fileExists(atPath:owned.path))
    prefs.set(goodShelf,forKey:PlaybackProjects.key)
    let reloaded = Player()
    reloaded.reopen(prefs); waitForLoad(reloaded)
    precondition(!fm.fileExists(atPath:owned.path) && (try? Data(contentsOf:previous)) == intact)
    recall(reloaded,sparse)
    precondition(previews(reloaded) == sparsePCM)
    print("PASS: relaunch keeps comparison settings and removes only retired, unreferenced project audio")

    // U by itself, switched off, with no exported file. There must be no
    // dependency on a dub, a phrase or a previous player's in-memory voice.
    let solo = 6
    recall(reloaded,empty)
    precondition(!reloaded.hasUnisonRecording)
    let raw = attachVoice(reloaded)
    precondition(reloaded.hasUnisonRecording && !reloaded.unisonEnabled && reloaded.voice?.savedURL == nil)
    precondition(reloaded.dubLayers == 0 && reloaded.cookSlot == nil && reloaded.phraseLoop == nil)
    let reference = (0...1).map { Data(bytes:raw.data.floatChannelData![$0],count:raw.n*4) }
    precondition(reloaded.saveProject(solo,name:"仅齐奏",defaults:prefs))
    precondition(reloaded.projects.slots[solo]?.quickMix?.hasUnisonRecording == true)
    precondition(reloaded.projects.slots[solo]?.quickAudio?.isEmpty == false)
    func checkSolo(_ p:Player){
        guard let u = p.unison, let v = u.voice else { preconditionFailure("Missing project U recording") }
        precondition(p.hasUnisonRecording && p.canUnison && v.savedURL == nil)
        precondition(u.plan.slots == [1,5] && u.plan.recipe.timing?.offset == 240)
        precondition(p.dubLayers == 0 && p.phraseLoop == nil && p.cookSlot == nil)
        precondition(v.original.n == 48240 && v.original.sr == 48000 && v.original.data.format.channelCount == 2)
        precondition(v.sample.n == 48000 && voicePCM(p) == voice)
        for c in 0...1 {
            let input = v.original.data.floatChannelData![c]
            precondition(input[0] != 0 && Data(bytes:input,count:v.original.n*4) == reference[c])
            precondition(memcmp(input+240,v.sample.data.floatChannelData![c],48000*4) == 0)
        }
    }
    for _ in 0..<2 {
        let fresh = Player()
        fresh.reopen(prefs); waitForLoad(fresh)
        precondition(fresh.projects.selected == solo)
        checkSolo(fresh)
        recall(fresh,empty)
        precondition(!fresh.hasUnisonRecording && fresh.voice == nil)
        recall(fresh,solo); checkSolo(fresh)
        precondition(fresh.saveProject(solo,defaults:prefs))
    }
    print("PASS: U alone preserves every original stereo frame and the 240-frame pickup through repeated saves and launches, without WAV export")

    // v1 had no recording flag. One archive contains the already-trimmed
    // voice, another contains only a valid plan. Neither may borrow a voice
    // from the preceding project. A plan by itself must not show a score.
    struct OldPCM:Encodable { let rate:Double, channels:[Data] }
    struct OldArchive:Encodable { let version = 1, duet:UnisonPlan, voice:OldPCM? }
    let oldPCM = OldPCM(rate:48000,channels:reference.map { Data($0.dropFirst(240*4)) })
    var legacyProject = reloaded.projects.slots[solo]!
    let mixBytes = try! JSONEncoder().encode(legacyProject.quickMix!)
    var fields = try! JSONSerialization.jsonObject(with:mixBytes) as! [String:Any]
    fields.removeValue(forKey:"hasUnisonRecording")
    legacyProject.quickMix = try! JSONDecoder().decode(ProjectCookMix.self,from:JSONSerialization.data(withJSONObject:fields))
    precondition(legacyProject.quickMix?.hasUnisonRecording == nil)
    let plan = reloaded.unison!.plan
    for hasVoice in [true,false] {
        let bytes = try! PropertyListEncoder().encode(OldArchive(duet:plan,voice:hasVoice ? oldPCM:nil))
        let digest = SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
        try! bytes.write(to:store.appendingPathComponent(digest+".oofaudio"),options:.atomic)
        legacyProject.quickAudio = digest
        reloaded.projects.slots[7] = legacyProject
        recall(reloaded,7)
        precondition(reloaded.hasUnisonRecording == hasVoice)
        if hasVoice { precondition(voicePCM(reloaded) == voice) }
        else { precondition(reloaded.voice == nil && !reloaded.canUnison) }
        recall(reloaded,solo); checkSolo(reloaded)
    }
    print("PASS: legacy trimmed U voices restore without a second cut, and a plan without PCM has no score")

    // Rebuild the two donor sets from the right files. Keeping the same
    // recording, grid and controls is independent of changing the backing.
    do {
        let aURL=folder.appendingPathComponent("U A 120bpm.wav")
        let bURL=folder.appendingPathComponent("U B 120bpm.wav")
        try! Player.write(loop,to:aURL)
        try! Player.write(loop.map{$0 * 0.5},to:bURL)
        let a=Bank.read([aURL]),p=Player()
        p.install(a,Pool(a.files,.loop),.loop,true)
        attachVoice(p)
        let original=voicePCM(p),slots=p.unison!.plan.slots
        func donors(_ a:URL,_ b:URL?){
            precondition(!original.isEmpty && voicePCM(p)==original && p.unison!.plan.slots==slots)
            precondition(p.unison!.drums.first?.name==a.lastPathComponent)
            precondition(p.unison!.backing.first?.name==b?.lastPathComponent)
        }
        donors(aURL,nil)
        p.loadSecondary([bURL],kind:.loop);waitForLoad(p)
        donors(aURL,bURL)
        p.unisonFollow=74
        precondition(p.saveProject(0,defaults:prefs))
        p.unisonFollow=9
        p.swapFiles();waitForLoad(p);donors(bURL,aURL)
        p.clearSecondary();donors(bURL,nil)
        recall(p,0);donors(aURL,bURL)
        precondition(p.unisonFollow==74)
        precondition(!p.quickAudioEdited && !p.unisonEnabled)
        print("PASS: U follows loaded, swapped, cleared and recalled A/B files without changing PCM or the score")
        let quiet=makePhrase(2,1)
        for i in 0..<quiet.sample.n{
            quiet.sample.l[i] *= 0.025;quiet.sample.r[i] *= 0.025
        }
        let g=PhraseTake.replayTrim(quiet.sample)
        precondition(g>16 && g<=100)
        precondition(p.acceptPhrase(quiet.sample,bars:1,recordingTrim:g))
        let reference=PhraseTake(quiet.sample,bars:1,recordingTrim:g)
        let settings=p.phraseSettings
        precondition(p.saveProject(0,defaults:prefs))
        p.clearPhraseLoop()
        recall(p,0);checkPhrase(p,reference,settings)
        print("PASS: high phrase trim and untouched stereo PCM round trip separately")
    }
}
