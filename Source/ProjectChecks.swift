import Foundation

// Offline: dedicated preferences and temporary audio only. No audio devices.
private func checkSafeExport() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let source = dir.appendingPathComponent("原始录音.wav")
    let alias = dir.appendingPathComponent("录音链接.wav")
    let destination = dir.appendingPathComponent("循环.wav")
    let samples = [Float](repeating: 0.125, count: 4096)
    try Player.write(samples, to: source)
    try fm.createSymbolicLink(at: alias, withDestinationURL: source)
    let io = Player()
    io.bank.paths = [source.path]
    for includeVoice in [false, true] {
        precondition(io.overwritesSource(alias, includeVoice: includeVoice))
        precondition(!io.overwritesSource(destination, includeVoice: includeVoice))
    }
    let original = try Data(contentsOf: source)
    do {
        try Player.write([Float](repeating: 0.25, count: 128), to: alias)
        preconditionFailure("Direct WAV writer followed a symbolic link")
    } catch {}
    precondition((try? Data(contentsOf: source)) == original)
    try Player.write([Float](repeating: 0, count: 128), to: destination)
    try Player.write(samples, to: destination)
    let exported = try Data(contentsOf: destination)
    precondition(Bank.read([destination]).files.first?.n == samples.count / 2)
    let invalidSamples: [[Float]] = [[], [0, 1, 2], [0, .nan], [.infinity, 0]]
    for invalid in invalidSamples {
        do {
            try Player.write(invalid, to: destination)
            preconditionFailure("Invalid capture replaced a good WAV")
        } catch {}
        precondition((try? Data(contentsOf: destination)) == exported)
    }
    let entries = try fm.contentsOfDirectory(atPath: dir.path)
    precondition(entries.count == 3)
    print("PASS: WAV replacement, symlink protection, rejected incomplete and non-finite captures, cleanup")
}

private final class RejectProjectWrite: UserDefaults {
    override func set(_ value: Any?, forKey defaultName: String) {}
    override func data(forKey defaultName: String) -> Data? { nil }
}

func runProjectChecks() {
    let carried=["OOFSessionV506":Data([6])]
    for v in 506...508 {precondition(Player.priorSession(v,domain:carried)==Data([6]))}
    precondition(Player.priorSession(508,domain:["OOFSessionV508":Data([8]),"OOFSessionV506":Data([6])])==Data([8]))
    precondition(Player.priorSession(509,domain:["OOFSessionV509":Data([9])])==Data([9]))
    precondition(Player.priorSession(505,domain:carried)==nil)
    print("PASS: restore 0.5.7 / 0.5.8 using their actual session keys in newest-first order")
    try! checkSafeExport()
    let suite = "SproutProjectChecks." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let m = Player()
    let one = PlaybackProject.first
    precondition(m.projects.slots.count == 10 && m.projects.slots[0] == one)
    precondition(m.projects.slots.dropFirst().allSatisfy { $0 == nil })
    precondition(PlaybackProjects.numbers == (1...10).map { String($0) })
    precondition(m.projects.name(at: 0) == "广州过年")
    precondition((1..<10).allSatisfy { m.projects.name(at: $0).isEmpty })
    let standby: [BarChoice] = [.four,.four,.four,.five]
    precondition(one.a.meter == .six && one.b?.meter == .four && one.bpm == 163)
    precondition(one.a.gain == 82 && one.b?.gain == 57)
    precondition(one.a.controls == [100,65,57,0] && one.b?.controls == [80,75,29,31])
    precondition(one.a.pitch == 0 && one.b?.pitch == 0)
    precondition(one.a.sequence == nil && one.b?.sequence == nil)
    precondition(one.a.standby == standby && one.b?.standby == standby)
    precondition(!one.pitchLinked && !one.meterLinked && one.patternLinked == false)
    precondition(!m.saveProject(0, defaults: prefs))
    let local = ChinaBank.all.first ?? World.direct.first
    guard let source = local else { print("SKIP: no recordings for playback project checks"); return }
    func wait() {
        let end = Date().addingTimeInterval(20)
        while m.busy && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        precondition(!m.busy && m.ready && !m.playing && !m.followListening && !m.dubArmed)
    }
    let exact = one.a.urls(m).count == 1 && one.b?.urls(m).count == 1
    if exact {
        m.recallProject(0, defaults: prefs); wait()
        precondition(PlaybackProject.capture(m) == one)
    } else {
        m.choose(source); wait()
        m.layerB.choose(source); wait()
    }
    m.meterLinked = false; m.pitchLinked = false
    m.meter = .five8; m.layerB.meter = .seven8
    m.setPitch(-2.5); m.layerB.setPitch(4.5)
    let legacySpeeds = try! JSONDecoder().decode([DeckSpeed].self,from:Data("[12,8,6,4,3]".utf8))
    precondition(legacySpeeds == [.half,.threeQuarter,.normal,.oneAndHalf,.double])
    precondition(DeckSpeed.allCases.map(\.label) == ["x0.5","x0.75","x1","x1.25","x1.5","x2"])
    for rate in DeckSpeed.allCases {
        precondition(DeckSpeed(ticks:rate.ticks) == rate && Double(rate.label.dropFirst()) == rate.factor)
    }
    print("PASS: six x-prefixed rates, reversible integer clock and 0.5.23 project codes")
    m.setSpeed(.threeQuarter); m.layerB.setSpeed(.oneAndQuarter)
    m.values = [43,22,16,5]; m.layerB.values = [72,13,24,52]
    m.trackGain = 26; m.layerB.trackGain = 84
    m.setBPM(100.5); m.tape = true; m.lockTempo = true; m.profile = 23
    m.editB = true; m.lock(true)
    m.dj=DeckFilter(lowCut:182,highCut:560,q:90)
    m.dj.nodes[0]=TonePoint(hz:69,gain:-63,width:244)
    m.dj.boom=55
    m.layerB.dj=DeckFilter(lowCut:401,highCut:218,q:0)
    m.layerB.dj.nodes[2]=TonePoint(hz:4200,gain:37,width:52)
    m.layerB.dj.boom=16
    let pair = PlaybackProject.capture(m)
    precondition(pair.a.speed == .threeQuarter && pair.b?.speed == .oneAndQuarter)
    precondition(pair.a.dj==m.dj && pair.b?.dj==m.layerB.dj)
    var session = Session(paths: m.portablePaths, lengths: m.bank.files.map { $0.n }, kind: m.mode.rawValue,
                          current: m.snapshot, locked: m.held, saved: m.memory, volume: m.volume)
    precondition(session.matches(m.bank))
    session.lengths[0] += 1
    precondition(!session.matches(m.bank))
    session.lengths = []
    precondition(!session.valid)
    print("PASS: session recovery checks recording lengths before restoring voice or B")
    // Emulate both generations before names existed, including the one
    // that had no independent alternating Link. Never replace a user slot.
    func migrate(_ first: PlaybackProject) -> PlaybackProjects {
        var old = PlaybackProjects()
        old.slots[0] = first
        old.slots[9] = pair
        old.selected = 9
        let data = try! JSONEncoder().encode(old)
        var object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        object.removeValue(forKey: "names")
        prefs.set(try! JSONSerialization.data(withJSONObject: object), forKey: PlaybackProjects.key)
        var restored = PlaybackProjects()
        restored.restore(prefs)
        precondition(restored.slots[9] == pair && restored.name(at: 9).isEmpty && restored.selected == 9)
        return restored
    }
    var legacy = PlaybackProject.legacyFirst
    precondition(legacy.bpm == 155)
    for independent in [false, nil] as [Bool?] {
        legacy.patternLinked = independent
        let upgraded = migrate(legacy)
        precondition(upgraded.slots[0] == one && upgraded.name(at: 0) == "广州过年")
    }
    precondition(migrate(pair).slots[0] == pair)
    print("PASS: Guangzhou factory mix, Arabic slot numbers and pre-name migrations preserving custom projects")
    m.setFX(.resonate,1,11);m.setFX(.resonate,2,4)
    precondition(!m.saveProject(10, defaults: prefs))
    precondition(m.saveProject(9, name: "试演", defaults: prefs))
    precondition(m.projects.name(at: 9) == "试演")
    precondition(m.saveProject(9, defaults: prefs) && m.projects.name(at: 9) == "试演")
    var savedPair = pair; savedPair.quickAudio = ""; savedPair.songKey=SongKey(m)
    let body = String(decoding: prefs.data(forKey: PlaybackProjects.key)!, as: UTF8.self)
    for key in ["pedal","room2016","scatterMode","glue","voiceMix","volume","toggleFX","workingFX","resonanceKey","routes","parameters"] {
        precondition(!body.contains("\"" + key + "\""))
    }
    m.clearSecondary()
    m.pitchLinked = true; m.meterLinked = true; m.lock(false)
    m.setPitch(3); m.setBPM(90); m.trackGain = 60
    m.setSpeed(.normal)
    m.dj=DeckFilter()
    let solo = PlaybackProject.capture(m)
    precondition(solo.a.dj==nil && solo.a.speed == nil)
    precondition(m.saveProject(1, defaults: prefs) && m.projects.name(at: 1).isEmpty)
    var savedSolo = solo; savedSolo.quickAudio = ""; savedSolo.songKey=SongKey(m)
    m.volume = 39; m.glue = 46; m.room2016 = 34; m.scatterMode = 4
    m.selectPedal(2); m.editPedal(4, 270)
    m.setFX(.unison,0,128); m.setFX(.unison,1,72); m.setRoute(.unison,.a)
    m.recallTone(.echo,4); m.setFX(.eq,0,-35); m.saveTone(.eq,7,defaults:prefs)
    m.setFX(.eq,1,21); m.setFX(.compress,1,67); m.setFX(.morph,1,77)
    m.setRoute(.echo,.a);m.setRoute(.eq,.b);m.setRoute(.morph,.b)
    m.recallTone(.resonate,8);m.setFX(.resonate,1,11);m.setRoute(.resonate,.a)
    let tones=m.tones
    let pedal = m.pedal
    m.setVoiceMix(36); m.toggleFX = true
    m.pressScatter(true);m.fxEdge(11,true);m.fxEdge(11,false)
    func retained() {
        precondition(m.tones==tones && m.selectedTone(.echo)==4 && m.selectedTone(.eq)==7)
        precondition(m.selectedTone(.resonate)==8 && m.route(.resonate) == .a && m.pool.get(162)==1)
        precondition(m.resonate && m.pool.get(163)==1 && m.pool.get(155)==11)
        precondition(m.currentFX(.unison)==[128,72] && m.route(.unison) == .a && m.pool.get(Int(RouteUnison))==1)
        // Only Z's two sounding controls diverge from the native preset.
        precondition(tones.live.resonanceKey == [11,4])
        for (i,v) in tones.live.parameters.enumerated(){
            let k=FXState.keys[i]
            let expected = (155...156).contains(k) ? [11,4][k-155] : v
            precondition(m.pool.get(k)==expected)
        }
        precondition(m.pool.get(142)==1 && m.pool.get(145)==2 && m.pool.get(140)==2)
        precondition(m.volume == 39 && m.glue == 46 && m.room2016 == 34 && m.scatterMode == 4)
        precondition(m.pool.get(42) == 4 && m.pool.get(Int(RoomKey)) == 34)
        precondition(m.pedal == pedal && m.voiceMix == 36 && m.toggleFX && m.scattering)
    }
    // Rename a different slot during a simulated performance. Editing
    // metadata cannot swap the graph, capture new controls or stop FX.
    let graph = m.pool, savedSlots = m.projects.slots
    m.playing = true
    for i in [-1, 2, 10] { precondition(!m.renameProject(i, to: "无效", defaults: prefs)) }
    let limit = String(repeating: "鼓", count: 24)
    for invalid in ["", "   \t\n", limit + "声"] {
        precondition(!m.renameProject(9, to: invalid, defaults: prefs))
    }
    precondition(m.projects.name(at: 9) == "试演")
    precondition(!m.renameProject(9,to:"不应改名",defaults:RejectProjectWrite(suiteName:suite)!))
    precondition(m.projects.name(at:9) == "试演" && !m.notice.isEmpty)
    precondition(m.renameProject(9, to: limit, defaults: prefs))
    precondition(m.projects.name(at: 9) == limit)
    precondition(m.renameProject(9, to: "珠江夜场", defaults: prefs))
    precondition(m.playing && m.pool === graph && !m.busy && m.projects.selected == 1)
    precondition(m.projects.slots == savedSlots && PlaybackProject.capture(m) == solo)
    retained()
    m.playing = false
    m.projects = PlaybackProjects()
    m.projects.restore(prefs)
    precondition(m.projects.selected == 1 && m.projects.slots[9] == savedPair)
    precondition(m.projects.name(at: 9) == "珠江夜场" && m.projects.name(at: 1).isEmpty)
    print("PASS: named and unnamed saves, retained names, 24-character limit and isolated live rename")
    do {
        let data = prefs.data(forKey: PlaybackProjects.key)!
        defer { prefs.set(data, forKey: PlaybackProjects.key) }
        var object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        var slots = object["slots"] as! [Any]
        var names = object["names"] as! [Any]
        slots[8] = ["a": ["kind": "unknown"]]
        names[1] = 31
        object["slots"] = slots
        object["names"] = names
        prefs.set(try! JSONSerialization.data(withJSONObject: object), forKey: PlaybackProjects.key)
        var recovered = PlaybackProjects()
        recovered.restore(prefs)
        precondition(recovered.slots[8] == nil && recovered.slots[9] == savedPair)
        precondition(recovered.slots[1] == savedSolo && recovered.selected == 1)
        precondition(recovered.name(at: 9) == "珠江夜场" && recovered.name(at: 1).isEmpty)
        object["names"] = "damaged"
        prefs.set(try! JSONSerialization.data(withJSONObject:object),forKey:PlaybackProjects.key)
        var withoutLabels = PlaybackProjects()
        withoutLabels.restore(prefs)
        precondition(withoutLabels.slots[1] == savedSolo && withoutLabels.slots[9] == savedPair)
        precondition(withoutLabels.selected == 1 && withoutLabels.name(at:9).isEmpty)
        print("PASS: failed rename and damaged slot, name or name array leave other projects intact")
    }
    m.recallProject(9, defaults: prefs); wait(); retained()
    precondition(PlaybackProject.capture(m) == pair && m.projects.selected == 9)
    precondition(sprout_eq_read(m.pool.core,0,0)==69 && sprout_eq_read(m.pool.core,0,1) == -63)
    precondition(sprout_boom_get(m.pool.core)==55 && sprout_boom_get(m.layerB.pool.core)==16)
    precondition(sprout_eq_read(m.layerB.pool.core,2,0)==4200 && sprout_eq_read(m.layerB.pool.core,2,2)==52)
    precondition(sprout_dj_low(m.pool.core)==182 && sprout_dj_high(m.pool.core)==560 && sprout_dj_resonance(m.pool.core)==90)
    precondition(sprout_dj_low(m.layerB.pool.core)==401 && sprout_dj_high(m.layerB.pool.core)==218 && sprout_dj_resonance(m.layerB.pool.core)==0)
    m.recallProject(1, defaults: prefs); wait(); retained()
    precondition(sprout_boom_get(m.pool.core)==0 && sprout_eq_read(m.pool.core,0,1)==0)
    precondition(sprout_dj_low(m.pool.core)==0 && sprout_dj_high(m.pool.core)==0 && sprout_dj_resonance(m.pool.core)==15)
    print("PASS: project restores A and B filters independently, neutral on legacy project")
    precondition(PlaybackProject.capture(m) == solo && m.secondRecord == nil)
    // Missing B must leave the active A graph, FX and selection untouched.
    var bytes = try! JSONSerialization.jsonObject(with: prefs.data(forKey: PlaybackProjects.key)!) as! [String: Any]
    var slots = bytes["slots"] as! [Any]
    var bad = slots[9] as! [String: Any], missing = bad["b"] as! [String: Any]
    missing["paths"] = ["@direct/missing-" + UUID().uuidString]
    bad["b"] = missing; slots[8] = bad; bytes["slots"] = slots
    prefs.set(try! JSONSerialization.data(withJSONObject: bytes), forKey: PlaybackProjects.key)
    m.projects.restore(prefs)
    let before = m.pool
    m.recallProject(8, defaults: prefs); wait(); retained()
    precondition(m.pool === before && m.projects.selected == 1 && !m.notice.isEmpty)
    if exact {
        precondition(m.saveProject(0, name: "自选", defaults: prefs) && m.projects.slots[0] != one)
        precondition(m.projects.name(at: 0) == "自选")
        m.recallProject(0, restoreFirst: true, defaults: prefs); wait(); retained()
        precondition(PlaybackProject.capture(m) == one && m.projects.slots[0] == one)
        var recovered = PlaybackProjects()
        recovered.restore(prefs)
        precondition(recovered.slots[0] == one && recovered.name(at: 0) == "广州过年")
        precondition(recovered.name(at: 9) == "珠江夜场")
    }
    // Only the song's key follows a saved project. Q holds the correct
    // new key, while the gate, routes and all the numbered tones survive.
    precondition(m.resonanceKeyLocked)
    m.editFX(.resonate,1,3);m.editFX(.resonate,2,1)
    m.chooseTone(.resonate,5);m.editFX(.resonate,8,2)
    m.fxDigits=[FXDigit(code:29,slot:9,owners:[11])]
    m.syncPreviews()
    precondition(m.saveProject(4,defaults:prefs))
    let bankBefore=m.tones.saved
    let shared=m.pedal
    m.recallProject(9,defaults:prefs);wait()
    precondition(m.tones.live.resonanceKey==[11,4] && m.memory?.workingFX?.resonanceKey==[11,4])
    precondition(m.pool.get(155)==11 && m.pool.get(156)==4 && m.pool.get(164)==2)
    precondition(m.fxDigits.isEmpty && m.selectedTone(.resonate)==5 && m.resonate && m.pool.get(163)==1)
    precondition(m.tones.saved==bankBefore && m.pedal==shared && m.route(.resonate) == .a)
    m.chooseTone(.resonate,9)
    precondition(m.pool.get(155)==11 && m.pool.get(156)==4)
    m.recallProject(4,defaults:prefs);wait()
    precondition(m.resonanceKeyLocked && m.pool.get(155)==3 && m.pool.get(156)==1)
    m.chooseTone(.resonate,5)
    precondition(m.pool.get(155)==3 && m.pool.get(156)==1 && m.tones.saved==bankBefore)
    m.setResonanceKeyLocked(false)
    m.recallProject(4,defaults:prefs);wait()
    precondition(!m.resonanceKeyLocked && m.currentFX(.resonate)[1...2]==[3,1] && m.tones.saved==bankBefore)
    m.editFX(.resonate,7,111)
    precondition(m.storedTone(.resonate,5)[1...2]==bankBefore[FXKind.resonate.rawValue][5][1...2])
    precondition(m.pool.get(155)==3 && m.pool.get(156)==1 && m.pool.get(161)==111)
    m.chooseTone(.resonate,0)
    precondition(m.currentFX(.resonate)==bankBefore[FXKind.resonate.rawValue][0])
    print("PASS: project key without tone overwrite, lock on/off, borrowed digit, Q, route, FX and active Z retained")
    // Save the live performance without capturing a held number or
    // A/B changes from an unfinished load. The earlier Q lock is separate.
    m.setResonanceKeyLocked(true)
    m.editFX(.resonate,1,7);m.editFX(.resonate,2,4)
    m.persist(prefs)
    let last=try! JSONDecoder().decode(Session.self,from:prefs.data(forKey:"OOFSessionV536")!)
    let archived=prefs.data(forKey:PlaybackProjects.key)
    m.busy=true
    m.bpm=83.5
    m.editFX(.resonate,1,9);m.editFX(.resonate,2,3)
    m.editFX(.space,0,71);m.scatterMode=8;m.room2016=39;m.glue=51
    m.fxDigits=[FXDigit(code:29,slot:9,owners:[11])]
    m.syncPreviews()
    m.persist(prefs)
    let pending=try! JSONDecoder().decode(Session.self,from:prefs.data(forKey:"OOFSessionV536")!)
    precondition(pending.current.bpm==last.current.bpm && pending.paths==last.paths && pending.selectionID==last.selectionID)
    precondition(pending.current.workingFX==m.tones.live && pending.current.workingFX?.resonanceKey==[9,3])
    precondition(pending.current.scatterMode==8 && pending.current.room2016==39 && pending.current.glue==51)
    precondition(pending.saved?.workingFX==last.saved?.workingFX && prefs.data(forKey:PlaybackProjects.key)==archived)
    m.busy=false
    m.clearToneDigits()
    print("PASS: FX while loading persist without capturing tempo, temporary Z digit, Q or project edits")
    print("PASS: ten project slots, independent FX, A/B restore, single deck, missing B and first project recovery")
    print("PASS: Quick Cook mix and latched Z with its own route survive unrelated edits and project recall")
}
