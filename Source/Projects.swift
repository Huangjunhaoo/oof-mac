import Foundation

// A/B keep their original file references. Only Quick Cook owns project audio.
struct ProjectTrack: Codable, Equatable {
    let paths: [String], lengths: [Int], kind: Int
    let title: String, regionID: String?
    let meter: BarChoice, fraction: String
    let controls: [Double], pitch: Double, gain: Double, seed: Int
    var sequence: [BarChoice]? = nil
    var standby: [BarChoice]? = nil
    var dj: DeckFilter? = nil
    var unmuteLevel: Double? = nil
    var speed: DeckSpeed? = nil
    var importGrid: NativeGrid? = nil
    var shareDrum: String? = nil

    var valid: Bool {
        (importGrid?.importable ?? true) && BarChoice.validPattern(sequence ?? [meter]) && BarChoice.validStandby(standby) &&
        (1...96).contains(paths.count) && paths.count == lengths.count &&
        lengths.allSatisfy { $0 >= 16 } && Kind(rawValue: kind) != nil &&
        (dj?.valid ?? true) && validPerformance(seed) && controls.count == 4 &&
        controls.allSatisfy { (0...100).contains($0) } &&
        (-12...12).contains(pitch) && (0...100).contains(gain)
    }

    static func capture(_ track: Player) -> ProjectTrack {
        var refs = track.portablePaths.map { path -> String in
            if let item = World.projectDirect.first(where: { $0.url.path == path }) {
                return "@direct/" + item.url.lastPathComponent
            }
            return path
        }
        let frames = track.bank.files.map { $0.n }
        let supplied = SavedSource.suppliedTrack(refs,frames,track.bank.importGrid)
        if let supplied { refs = supplied.paths }
        let original = track.cookActive ? track.cookSlot : nil
        let source = original?.other ?? track.pool
        return ProjectTrack(paths: refs, lengths: frames, kind: track.mode.rawValue,
                            title: track.name, regionID: track.region?.id, meter: track.fixedMeter,
                            fraction: track.meter == .recorded ? source.sourceFraction : BarChoice.preview(track.meterPattern),
                            controls: original?.values ?? track.values, pitch: track.pitch,
                            gain: track.trackGain, seed: source.get(8), sequence: track.patternEnabled ? track.meterPattern : nil,
                            standby: track.standbySequence, dj: track.dj.stored, unmuteLevel: track.unmuteLevel, speed: track.speed.stored, importGrid:track.bank.importGrid, shareDrum:supplied?.shareDrum)
    }

    func source(_ player:Player) -> SavedSource {
        SavedSource(player,paths:paths,lengths:lengths,grid:importGrid)
    }
    func urls(_ player: Player) -> [URL] { source(player).originals }

    fileprivate func prepare(_ source: SavedSource, second: Bool) -> ProjectSource? {
        guard valid, let kind = Kind(rawValue: kind) else { return nil }
        let bank = source.read()
        guard !bank.files.isEmpty else { return nil }
        let pool = Pool(bank.files, kind, secondary: second)
        guard !pool.ranges.isEmpty else { return nil }
        let preset = regionID.flatMap { id in World.regions.first { $0.id == id } }
        return ProjectSource(bank: bank, pool: pool, kind: kind, region: preset)
    }

    fileprivate func apply(_ source: ProjectSource, to track: Player) {
        track.install(source.bank, source.pool, source.kind, true, preset: source.region, keepDubs: false)
        track.restoreMeter(meter, sequence: sequence, standby: standby)
        track.pitch = pitch
        track.speed = speed ?? .normal
        track.dj = dj ?? DeckFilter()
        track.restoreTrackGain(gain, unmute: unmuteLevel)
        track.values = controls
        track.pool.set(8, seed)
        track.stamp = seed
    }
}

// Session resume and explicit recall must choose the same donor. Resolve
// references on the main thread and decode only on the existing worker.
struct SavedSource {
    let originals: [URL]
    private let paths: [String], lengths: [Int], grid: NativeGrid?, alternate: URL?
    var canLoad: Bool { originals.count == paths.count || alternate != nil }

    // Resolve only the shipped recordings, never a personal import with a
    // similar filename. Earlier sessions wrote absolute Live/Logic paths.
    private static let supplied: [ProjectTrack] = {
        guard let root = ProjectAudioStore.shipped,
              let data = try? Data(contentsOf:root.appendingPathComponent("Slots.json")),
              let shelf = try? JSONDecoder().decode(PlaybackProjects.self,from:data) else { return [] }
        return shelf.slots.compactMap{$0}.flatMap { [$0.a,$0.b].compactMap{$0} }
            .filter { $0.valid && $0.shareDrum != nil && $0.paths.count == 1 }
    }()
    static func suppliedTrack(_ refs:[String], _ lengths:[Int], _ grid:NativeGrid?) -> ProjectTrack? {
        guard grid == nil, refs.count == 1, !supplied.isEmpty else { return nil }
        var ref = refs[0]
        if ref.hasPrefix("/") {
            let file = URL(fileURLWithPath:ref).lastPathComponent
            if ref.contains("/Contents/App-Resources/Core Library/Samples/Loops/Drums/") {
                ref = "@direct/" + file
            } else if ref.contains("/Apple Loops/") && (ref.contains("/Logic Pro Library.bundle/") || ref.contains("/Library/Audio/Apple Loops/")) {
                ref = "@apple/" + file
            } else { return nil }
        }
        return supplied.first { $0.paths[0] == ref && $0.lengths == lengths }
    }
    init(_ player: Player, paths:[String], lengths:[Int], grid:NativeGrid?) {
        self.paths = paths
        self.lengths = lengths
        self.grid = grid
        let supplied = Self.suppliedTrack(paths,lengths,grid)
        originals = (supplied?.paths ?? paths).compactMap { path in
            if path.hasPrefix("@direct/") {
                return World.projectDirect.first { "@direct/" + $0.url.lastPathComponent == path }?.url
            }
            if path.hasPrefix("@apple/") {
                return World.apple.first { "@apple/" + $0.url.lastPathComponent == path }?.url
            }
            return player.resolveTracks([path]).first
        }
        if let ref = supplied?.shareDrum, ref.hasPrefix("@odd/") || ref.hasPrefix("@lion/") {
            alternate = player.resolveTracks([ref]).first
        } else { alternate = nil }
    }
    func read() -> Bank {
        if originals.count == paths.count {
            let bank = Bank.read(originals,importGrid:grid)
            if bank.skipped == 0 && (bank.files.map({$0.n}) == lengths || FieldBank.sameTake(paths,lengths,bank)) {
                return bank
            }
        }
        if let alternate, originals != [alternate] {
            let bank = Bank.read([alternate])
            if bank.skipped == 0 && bank.files.count == 1 { return bank }
        }
        return Bank()
    }
}

private struct ProjectSource {
    let bank: Bank, pool: Pool, kind: Kind, region: Groove?
}

// A song contributes only its musical key. Its effect selection, voicing,
// routes, octave and key lock remain the musician's global controls.
struct SongKey: Codable, Equatable {
    let root:Int, scale:Int
    init(_ p:Player) {
        root=p.fxValue(.resonate,1)
        scale=p.fxValue(.resonate,2)
    }
    var valid:Bool {
        FXKind.resonateRoots.indices.contains(root) && FXKind.resonateScales.indices.contains(scale)
    }
}

struct PlaybackProject: Codable, Equatable {
    let a: ProjectTrack, b: ProjectTrack?
    let bpm: Double, feel: String?
    let lockTempo: Bool, tape: Bool, pitchLinked: Bool, meterLinked: Bool, locked: Bool, selectedB: Bool
    var patternLinked: Bool? = nil
    // Keep nil for old project identities. Both nil and "" mean the
    // destination has no recordings. Never inherit the live performance.
    var quickAudio: String? = nil
    var quickMix: ProjectCookMix? = nil
    var songKey: SongKey? = nil
    var valid: Bool { a.valid && (b?.valid ?? true) && (40...240).contains(bpm) }
    var tempo: String { bpm.formatted(.number.precision(.fractionLength(0...1))) }

    // Keep the same performance settings on every Mac. Never ship a copy
    // of the local Semba recording. A second two-bar lion take provides the
    // four-beat lane when the user's own Semba file isn't installed.
    private static func opening(_ path:String,_ frames:Int,_ title:String)->PlaybackProject{
        PlaybackProject(
            a: ProjectTrack(paths: ["@lion/792545_2_32_1690.wav"], lengths: [136331], kind: Kind.auto.rawValue,
                            title: "锣鼓交替", regionID: nil, meter: .six, fraction: "6/4",
                            controls: [100,65,57,0], pitch: 0, gain: 82, seed: 1089676120,
                            standby: [.four,.four,.four,.five]),
            b: ProjectTrack(paths: [path], lengths: [frames], kind: Kind.loop.rawValue,
                            title: title, regionID: nil, meter: .four, fraction: "4/4",
                            controls: [80,75,29,31], pitch: 0, gain: 57, seed: 2069632812,
                            standby: [.four,.four,.four,.five]),
            bpm: 163, feel: nil, lockTempo: false, tape: false, pitchLinked: false, meterLinked: false,
            locked: false, selectedB: true, patternLinked: false)
    }
    fileprivate static let studioFirst = opening("@direct/Perc Semba 100 bpm.wav",230400,"安哥拉 · Semba 打击乐")
    static let portableFirst = opening("@lion/792544_2_32_1661.wav",138712,"鼓与钹")
    static let first = !Factory.isolatedTest && World.direct.contains(where:{$0.url.lastPathComponent=="Perc Semba 100 bpm.wav"})
        ? studioFirst : portableFirst

    // Match the entire former factory slot when upgrading. A different seed,
    // grouping, gain or other customization makes it a user project.
    static let legacyFirst = PlaybackProject(
        a: ProjectTrack(paths: ["@lion/792545_1_16_1547.wav"], lengths: [74467], kind: Kind.auto.rawValue,
                        title: "滚奏 · 短句", regionID: nil, meter: .recorded, fraction: "4/4",
                        controls: [80,71,68,0], pitch: 0, gain: 41, seed: 1525660994),
        b: ProjectTrack(paths: ["@direct/Perc Semba 100 bpm.wav"], lengths: [230400], kind: Kind.loop.rawValue,
                        title: "安哥拉 · Semba 打击乐", regionID: nil, meter: .six8, fraction: "6/8",
                        controls: [100,53,29,31], pitch: 0, gain: 70, seed: 1520107119),
        bpm: 155, feel: nil, lockTempo: false, tape: false, pitchLinked: false, meterLinked: false,
        locked: false, selectedB: true, patternLinked: false)

    static func capture(_ player: Player) -> PlaybackProject {
        let b = player.secondPlayer.flatMap { $0.ready ? ProjectTrack.capture($0) : nil }
        let original = player.cookActive ? player.cookSlot : nil
        let profile = original?.feel ?? player.profile
        let feel = Feel.name(profile)
        return PlaybackProject(a: .capture(player), b: b, bpm: player.bpm, feel: feel,
                               lockTempo: player.lockTempo, tape: player.tape,
                               pitchLinked: player.pitchLinked, meterLinked: player.meterLinked,
                               locked: original?.locked ?? player.held, selectedB: b != nil && player.editB,
                               patternLinked: player.patternLinked)
    }
}

struct PlaybackProjects: Codable {
    static let numbers = (1...10).map(String.init)
    static let firstName = "广州过年"
    static let nameLimit = 24
    static func cleanName(_ text:String) -> String? {
        let name=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty, name.count<=nameLimit,
              name.rangeOfCharacter(from:.newlines.union(.controlCharacters))==nil else{return nil}
        return name
    }
    // Names belong to slots, independently of live or stored audio state.
    // A missing array identifies the old numeric-only format.
    private var names:[String]? = [firstName]+Array(repeating:"",count:9)
    func name(at index:Int) -> String {
        guard slots.indices.contains(index), slots[index] != nil,
              let names, names.indices.contains(index) else{return ""}
        return names[index]
    }
    fileprivate mutating func setName(_ name:String, at index:Int){
        if names?.count != slots.count {names=Array(repeating:"",count:slots.count)}
        names?[index]=name
    }
    static let key = "SproutPlaybackProjects1"
    var slots: [PlaybackProject?] = [.first] + Array(repeating: nil, count: 9)
    var selected = 0
    // Written with the shelf and separately with the last live session.
    // Renaming does not change playback. Saving over the same slot does.
    private(set) var selectionID: UUID?
    mutating func commitSelection(_ index:Int) {
        selected = index
        selectionID = UUID()
    }

    @discardableResult
    func persist(_ defaults: UserDefaults) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.key)
        return defaults.data(forKey:Self.key) == data
    }

    // Keep the original slot numbers even if one project contains a field
    // this version can't read. An invalid name mustn't hide playable audio.
    private struct Entry<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }
    private struct Shelf: Decodable {
        let slots: [Entry<PlaybackProject>]
        let names: Entry<[Entry<String>]>?
        let selected: Entry<Int>?
        let selectionID: Entry<UUID>?
    }

    @discardableResult mutating func restore(_ defaults: UserDefaults) -> Bool {
        var data = defaults.data(forKey: Self.key)
        let fromPackage = data == nil
        if fromPackage, let root = ProjectAudioStore.shipped {
            data = try? Data(contentsOf:root.appendingPathComponent("Slots.json"))
        }
        let migrating = data == nil && Factory.canMigrate(defaults)
        if migrating {
            data = Player.previousSetting(Self.key)
        }
        guard let data, let saved = try? JSONDecoder().decode(Shelf.self, from: data),
              saved.slots.count == Self.numbers.count else { return false }
        slots = saved.slots.map { $0.value?.valid == true ? $0.value : nil }
        names=Array(repeating:"",count:slots.count)
        if let oldNames=saved.names?.value {
            for i in slots.indices where slots[i] != nil && oldNames.indices.contains(i) {
                setName(Self.cleanName(oldNames[i].value ?? "") ?? "",at:i)
            }
        }
        var legacy=slots[0]
        if legacy != nil && legacy?.patternLinked == nil {legacy?.patternLinked=false}
        if slots[0] == nil || (saved.names == nil && (legacy == .legacyFirst || legacy == .studioFirst || legacy == .portableFirst)) {
            slots[0] = .first
            setName(Self.firstName,at:0)
        } else if migrating && legacy == .studioFirst && PlaybackProject.first == .portableFirst {
            // Only substitute the untouched factory mix. Never remap another
            // slot or silently change a musician's custom playback settings.
            slots[0] = .portableFirst
        }
        let index = saved.selected?.value ?? 0
        let recorded = saved.slots.indices.contains(index) && saved.slots[index].value?.valid == true
        selected = recorded ? index : 0
        selectionID = recorded ? saved.selectionID?.value : nil
        // Commit an upgraded shelf in this version's own preferences even
        // when the user has not opened a project or quit the application.
        if fromPackage || migrating || saved.names == nil { persist(defaults) }
        return recorded
    }
}

extension Player {
    var canUseProjects: Bool {
        leader == nil && canSwitch && !followPending && !followListening && followAmount == 0
    }

    @discardableResult
    func renameProject(_ slot:Int, to text:String, defaults:UserDefaults = .standard)->Bool{
        guard canUseProjects, projects.slots.indices.contains(slot), projects.slots[slot] != nil,
              let name=PlaybackProjects.cleanName(text) else{return false}
        var next = projects
        next.setName(name,at:slot)
        guard next.persist(defaults) else {
            notice = "工程名写入失败，已保留原名称"
            return false
        }
        projects = next
        return true
    }

    @discardableResult
    func saveProject(_ slot: Int, name:String? = nil, defaults: UserDefaults = .standard) -> Bool {
        guard canUseProjects, ready, projects.slots.indices.contains(slot) else { return false }
        let label = name.flatMap(PlaybackProjects.cleanName)
        guard name == nil || label != nil else{return false}
        var project = PlaybackProject.capture(self)
        project.songKey = SongKey(self)
        guard project.valid else { notice = "当前素材无法存入工程"; return false }
        let oldKey = projects.slots[slot]?.quickAudio
        do {
            let key = try ProjectAudioStore.save(self)
            project.quickAudio = key
            project.quickMix = key.isEmpty ? nil : ProjectCookMix(self)
        } catch {
            notice = "Quick Cook 音频写入失败，原工程已保留。请检查磁盘空间。"
            return false
        }
        var next = projects
        next.slots[slot] = project
        if let label {next.setName(label,at:slot)}
        next.commitSelection(slot)
        guard next.persist(defaults) else {
            notice = "工程设置写入失败，原工程已保留"
            return false
        }
        projects = next
        activeProjectAudio = project.quickAudio
        quickAudioEdited = false
        persist(defaults)
        ProjectAudioStore.deferRemoval(oldKey, unlessUsedBy:projects, defaults:defaults)
        notice = ""
        return true
    }

    // Load the two sources on a worker. A missing B must never leave half a
    // recalled project on stage. Keep the old graph playing until commit.
    func recallProject(_ slot: Int, firstLaunch: Bool = false, restoreFirst: Bool = false,
                       defaults: UserDefaults = .standard) {
        guard canUseProjects, projects.slots.indices.contains(slot),
              let project = (restoreFirst && slot == 0 ? .first : projects.slots[slot]), project.valid else { return }
        let sourceA = project.a.source(self), sourceB = project.b?.source(self)
        let slotBeforeLoad = cookSlot
        let existing = unison, phraseBeforeLoad = phraseLoop
        busy = true
        notice = ""
        func failed(_ message: String) {
            DispatchQueue.main.async {
                self.busy = false
                if firstLaunch && !self.ready { self.restoreFactory(preservingEffects:true) }
                else { self.notice = message }
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let a = project.a.prepare(sourceA, second: false) else {
                failed("工程中的 A 轨素材已移动或更改，保留当前双轨")
                return
            }
            let b = sourceB.flatMap { project.b?.prepare($0, second:true) }
            guard project.b == nil || b != nil else {
                failed("工程中的 B 轨素材已移动或更改，保留当前双轨")
                return
            }
            let prepared: PreparedProjectAudio
            do {
                prepared = try ProjectAudioStore.prepare(project.quickAudio ?? "",mix:project.quickMix,
                    pool:a.pool,files:a.bank.files,secondary:b?.bank.files ?? [])
            } catch {
                failed("工程的 Quick Cook 音频缺失或损坏，已保留当前播放和录音")
                return
            }
            DispatchQueue.main.async {
                guard self.cookSlot === slotBeforeLoad, self.unison === existing, self.phraseLoop === phraseBeforeLoad else {
                    self.busy = false
                    self.notice = "录音已更改，保留当前双轨"
                    return
                }
                let run = self.playing
                let restoreFX = self.heldFXSnapshot(keepUnison:false)
                self.stop()
                self.resetSecondary()
                self.pitchLinked = false
                self.restoreMeterLinks(fixed: false, pattern: false)
                self.resetProjectCook(prepared)
                project.a.apply(a, to: self)
                if let b, let lane = project.b { lane.apply(b, to: self.layerB) }
                self.lockTempo = project.lockTempo
                self.bpm = project.bpm
                self.tape = project.tape
                self.setFeel(project.feel)
                self.pitchLinked = project.pitchLinked
                self.restoreMeterLinks(fixed: project.meterLinked, pattern: project.patternLinked ?? false)
                self.editB = b != nil && project.selectedB
                if let key=project.songKey, key.valid { self.applySongKey(key) }
                self.lock(project.locked)
                if project.locked { self.memory = self.snapshot; self.rememberSecond() }
                self.applyProjectCook(prepared)
                self.activeProjectAudio = project.quickAudio
                self.syncTracks()
                restoreFX()
                let oldKey = self.projects.slots[slot]?.quickAudio
                self.projects.slots[slot] = project
                if restoreFirst && slot==0 {self.projects.setName(PlaybackProjects.firstName,at:0)}
                self.projects.commitSelection(slot)
                self.persist(defaults)
                ProjectAudioStore.deferRemoval(oldKey, unlessUsedBy:self.projects, defaults:defaults)
                if run { self.start() }
            }
        }
    }
}
