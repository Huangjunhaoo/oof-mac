import AVFoundation
import CryptoKit
import Foundation

// Both sides of the older Quick Cook comparison own four knobs and
// a performance seed. Keep them separate from the global effects bank.
struct ProjectCookSide: Codable, Equatable {
    let controls: [Double], seed: Int, feel: String?, locked: Bool
    init(_ p: Player, inactive: CookSlot? = nil) {
        controls = inactive?.values ?? p.values
        seed = (inactive?.other ?? p.pool).get(8)
        feel = Feel.name(inactive?.feel ?? p.profile)
        locked = inactive?.locked ?? p.held
    }
    var valid: Bool {
        controls.count == 4 && controls.allSatisfy{ (0...100).contains($0) } && validPerformance(seed)
    }
    func apply(_ p: Player) {
        p.values = controls
        p.setFeel(feel)
        p.pool.set(8,seed)
        p.stamp = seed
        p.lock(locked)
        p.memory = locked ? p.snapshot : nil
        if locked { p.rememberSecond() }
    }
}

// Only these small musical settings live in the shelf. Never restore a live
// mic, an armed recording, a solo gesture or an old undo stack.
struct ProjectCookMix: Codable, Equatable {
    let quick: QuickSettings, dry: Int, muted: [Bool], target: Int
    let active: Bool, sound: CookSound, unisonSound: CookSound
    let originalSide: ProjectCookSide?, cookedSide: ProjectCookSide?
    let phraseSettings: PhraseSettings?
    let hasUnisonRecording: Bool?
    init(_ p: Player) {
        quick = p.quickSettings
        dry = p.dryDubSlots
        muted = p.dubMuted
        target = p.dubTarget
        active = p.cookActive
        sound = p.cookSound
        unisonSound = p.unisonSound
        phraseSettings = p.phraseLoop == nil ? nil : p.phraseSettings
        hasUnisonRecording = p.hasUnisonRecording
        originalSide = p.cookSlot.map { ProjectCookSide(p,inactive:p.cookActive ? $0:nil) }
        cookedSide = p.cookSlot.map { ProjectCookSide(p,inactive:p.cookActive ? nil:$0) }
    }
    var valid: Bool {
        quick.valid && quick.groupLevels != nil && (0...255).contains(dry) &&
        muted.count == 2 && (0...1).contains(target) &&
        originalSide?.valid != false && cookedSide?.valid != false && phraseSettings?.valid != false
    }
}

// Keep the v1 rate/channels representation for both U voices and raw
// looper takes. A loop also owns the leading rests before its first onset.
private struct ProjectPCM: Codable {
    let rate: Double, channels: [Data]
    // Old archives already start at the first onset. Only a new full take
    // with a lead-in needs trimming when the playback buffer is recreated.
    let leadingFrames: Int?
    init(_ voice: CookVoice) throws {
        try self.init(voice.original, leading: voice.original.n - voice.sample.n)
    }
    init(_ s: Sample, leading: Int = 0) throws {
        leadingFrames = leading > 0 ? leading : nil
        guard Bank.validPCM(s.data), let input = s.data.floatChannelData else { throw ProjectAudioError.invalid }
        rate = s.sr
        channels = (0..<Int(s.data.format.channelCount)).map {
            Data(bytes: input[$0], count: s.n * MemoryLayout<Float>.size)
        }
    }
    func sample(named name: String, voiceFrames: Int? = nil) throws -> Sample {
        guard let first = channels.first, (1...2).contains(channels.count), (8000...384000).contains(rate),
              first.count % 4 == 0, channels.allSatisfy({$0.count == first.count}) else { throw ProjectAudioError.invalid }
        let frames = first.count/4
        if let voiceFrames {
            guard abs(Double(frames) * 48000 / rate - Double(voiceFrames)) <= 1 else { throw ProjectAudioError.invalid }
        } else {
            guard frames >= 16, Double(frames) <= MicCapture.maximum * rate else { throw ProjectAudioError.invalid }
        }
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate:rate, channels:AVAudioChannelCount(channels.count)),
              let pcm = AVAudioPCMBuffer(pcmFormat:fmt, frameCapacity:AVAudioFrameCount(frames)),
              let output = pcm.floatChannelData else { throw ProjectAudioError.invalid }
        pcm.frameLength = pcm.frameCapacity
        for (i, samples) in channels.enumerated() {
            samples.copyBytes(to: UnsafeMutableRawBufferPointer(start: output[i], count: samples.count))
        }
        guard Bank.validPCM(pcm) else { throw ProjectAudioError.invalid }
        return Sample(data:pcm,name:name)
    }
    func materialize(_ recipe: CookRecipe) throws -> CookVoice {
        guard let t = recipe.timing, recipe.valid else { throw ProjectAudioError.invalid }
        if let leadingFrames {
            guard leadingFrames>0, leadingFrames==t.offset,
                  let take=CookVoice(try sample(named:"Quick Cook · 齐奏"),recipe:recipe) else{
                throw ProjectAudioError.invalid
            }
            return take
        }
        return CookVoice(saved:try sample(named:"Quick Cook · 人声",voiceFrames:t.frames48),url:nil)
    }
}

private struct ProjectPhrase: Codable {
    let bars: Int, pcm: ProjectPCM
    let marks: [PhraseMark]?
    let recordingTrim: Float?
    init(_ take: PhraseTake) throws {
        recordingTrim = take.recordingTrim == 1 ? nil:take.recordingTrim
        guard (1...16).contains(take.bars), take.sample.n >= 16,
              take.sample.duration <= MicCapture.maximum else { throw ProjectAudioError.invalid }
        marks = take.marks.isEmpty ? nil:take.marks
        bars = take.bars
        pcm = try ProjectPCM(take.sample)
    }
    func materialize() throws -> PhraseTake {
        // Older automatic input-level metadata stays ignored.
        guard (1...Float(PhraseMaxTrim)).contains(recordingTrim ?? 1), (1...16).contains(bars) else { throw ProjectAudioError.invalid }
        guard (marks?.count ?? 0)<=128 else{throw ProjectAudioError.invalid}
        return PhraseTake(try pcm.sample(named:"Quick Cook · 乐句"),bars:bars,marks:marks ?? [],recordingTrim:recordingTrim ?? 1)
    }
}

private enum ProjectAudioError: Error { case invalid }
private struct ProjectAudio: Codable {
    let version: Int, layers: Data?
    let recipe: CookRecipe?, speech: ProjectPCM?
    let duet: UnisonPlan?, voice: ProjectPCM?
    let phrase: ProjectPhrase?
    init(_ p: Player) throws {
        // v1 projects remain readable without a phrase or looper settings.
        phrase = try p.phraseLoop.map(ProjectPhrase.init)
        version = phrase == nil ? 1 : 2
        if sprout_dub_layers(p.pool.core) > 0 {
            let n = sprout_dub_archive_size(p.pool.core)
            guard n > 0 else { throw ProjectAudioError.invalid }
            var data = Data(count: Int(n))
            guard data.withUnsafeMutableBytes({ sprout_dub_archive_write(p.pool.core, $0.baseAddress, n) }) == 1
                else { throw ProjectAudioError.invalid }
            layers = data
        } else { layers = nil }
        recipe = p.cookSlot?.recipe
        speech = try (p.cookActive ? p.pool.speech : p.cookSlot?.other.speech).map { try ProjectPCM($0) }
        duet = p.unison?.plan
        voice = try p.unison?.voice.map { try ProjectPCM($0) }
        guard !p.hasUnisonRecording || containsRecording else {throw ProjectAudioError.invalid}
    }
    var containsRecording: Bool {
        duet != nil ? voice != nil : (recipe != nil && speech != nil)
    }
}

// All preparation uses a detached, silent pool. A failed read must never
// clear a single live square or leave a partly installed voice plan.
struct PreparedProjectAudio {
    static let empty = PreparedProjectAudio(mix:nil,recipe:nil,cooked:nil,duet:nil,phrase:nil)
    let mix: ProjectCookMix?
    let recipe: CookRecipe?
    let cooked: Pool?
    let duet: UnisonTrack?
    let phrase: PhraseTake?
}

enum ProjectAudioStore {
    #if CHECK
    static var testDirectory: URL?
    #endif
    private static var folder: URL? {
        #if CHECK
        return testDirectory
        #else
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
            .appendingPathComponent("OOF!/ProjectAudio/share-v536", isDirectory:true)
        #endif
    }
    // Up to 120 MiB of layers and three 12 s, stereo 384 kHz Float32 takes.
    private static let limit = 232 * 1024 * 1024
    private static func digest(_ data: Data) -> String {
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    private static func url(_ key: String) throws -> URL {
        guard key.utf8.count == 64, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let folder else { throw ProjectAudioError.invalid }
        return folder.appendingPathComponent(key + ".oofaudio")
    }
    static func save(_ p: Player) throws -> String {
        guard p.phraseLoop != nil || p.cookSlot != nil || p.unison != nil || sprout_dub_layers(p.pool.core) > 0 else { return "" }
        guard p.phraseLoop == nil || p.phraseSettings.valid else { throw ProjectAudioError.invalid }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(ProjectAudio(p))
        guard data.count <= limit else { throw ProjectAudioError.invalid }
        let key = digest(data), file = try url(key)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        if let existing = try? Data(contentsOf:file,options:.mappedIfSafe), existing == data { return key }
        try data.write(to:file,options:.atomic)
        return key
    }
    static var shipped: URL? {
        #if CHECK
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Projects")
        #else
        return Bundle.main.resourceURL?.appendingPathComponent("Projects")
        #endif
    }
    // Restore only content-addressed audio explicitly referenced by this
    // shelf. No migration from, or writes into, another app installation.
    static func retainOlderFiles(_ shelf: PlaybackProjects) {
        let fm = FileManager.default
        guard let shipped else {return}
        for key in Set(shelf.slots.compactMap({$0?.quickAudio})) where !key.isEmpty {
            guard let file = try? url(key), !fm.fileExists(atPath:file.path),
                  let data = try? Data(contentsOf:shipped.appendingPathComponent(file.lastPathComponent),options:.mappedIfSafe),
                  data.count <= limit, digest(data)==key else {continue}
            try? fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try? data.write(to:file,options:[.withoutOverwriting])
        }
    }
    // UserDefaults may flush after the save action returns. Wait for a
    // subsequent launch and a fully readable shelf before pruning old takes.
    private static let retired = "OOF.RetiredProjectAudio"
    static func deferRemoval(_ key: String?, unlessUsedBy shelf: PlaybackProjects, defaults: UserDefaults) {
        guard let key, !key.isEmpty, !shelf.slots.contains(where:{$0?.quickAudio == key}),
              (try? url(key)) != nil else { return }
        var pending = Set(defaults.stringArray(forKey:retired) ?? [])
        pending.insert(key)
        defaults.set(Array(pending),forKey:retired)
    }
    static func pruneRetired(_ defaults: UserDefaults, sessionData: Data?) {
        guard let pending = defaults.stringArray(forKey:retired), !pending.isEmpty,
              let bytes = defaults.data(forKey:PlaybackProjects.key),
              let disk = try? JSONDecoder().decode(PlaybackProjects.self,from:bytes),
              disk.slots.count == PlaybackProjects.numbers.count else { return }
        var used = Set(disk.slots.compactMap{$0?.quickAudio})
        if let sessionData {
            guard let session = try? JSONDecoder().decode(Session.self,from:sessionData) else { return }
            if let key = session.projectAudio { used.insert(key) }
        }
        let fm = FileManager.default
        var retry = [String]()
        for key in pending where !used.contains(key) {
            guard let file = try? url(key), fm.fileExists(atPath:file.path),
                  let attrs = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
                  attrs.isRegularFile == true, attrs.isSymbolicLink != true else { continue }
            do { try fm.removeItem(at:file) } catch { retry.append(key) }
        }
        defaults.set(retry,forKey:retired)
    }
    // The shelf and the resume session are separate preference writes.
    // A replacement can retire the last reference to the previous take
    // before the session updates. Only overrule a standalone session if
    // the selected project really exists on disk, never a fallback slot.
    static func hasStaleSession(_ session: Session, shelf: PlaybackProjects, defaults: UserDefaults) -> Bool {
        guard let key = session.projectAudio, !key.isEmpty,
              let current = shelf.slots[shelf.selected], current.quickAudio != key else { return false }
        if shelf.slots.contains(where: { $0?.quickAudio == key }) { return true }
        guard let bytes = defaults.data(forKey:PlaybackProjects.key),
              let saved = try? JSONDecoder().decode(PlaybackProjects.self,from:bytes),
              saved.slots.count == PlaybackProjects.numbers.count, saved.selected == shelf.selected,
              saved.slots[saved.selected] == current else { return false }
        return current.quickAudio != nil || (defaults.stringArray(forKey:retired) ?? []).contains(key)
    }
    // Older recalls copied a previous project's unison into an empty slot's
    // resume data, even though the shelf itself stayed correct. On upgrade,
    // remove only an exact, pathless duplicate. Preserve standalone sessions.
    static func migrateSession(_ session: inout Session, shelf: PlaybackProjects) {
        guard let project = shelf.slots[shelf.selected], project.quickAudio == nil,
              session.projectAudio == nil, session.cooked == nil, session.voicePath == nil,
              session.paths == project.a.paths, session.lengths == project.a.lengths,
              let prior = session.duet, prior.path == nil else { return }
        struct PlanOnly: Decodable { let duet: UnisonPlan? }
        for key in Set(shelf.slots.compactMap({ $0?.quickAudio })) where !key.isEmpty {
            guard let file = try? url(key), let size = try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                  (1...limit).contains(size), let bytes = try? Data(contentsOf:file,options:.mappedIfSafe),
                  let copy = try? PropertyListDecoder().decode(PlanOnly.self,from:bytes),
                  copy.duet == prior.plan, digest(bytes) == key else { continue }
            session.duet = nil
            return
        }
    }
    static func prepare(_ key: String, mix: ProjectCookMix?, pool: Pool, files: [Sample], secondary: [Sample] = []) throws -> PreparedProjectAudio {
        if key.isEmpty { return .empty }
        guard let mix, mix.valid else { throw ProjectAudioError.invalid }
        let file = try url(key)
        // A partially synced local copy must not mask the same recording in
        // the app. Only an exact content match can stand in for this key.
        func verified(_ url:URL?) -> Data? {
            guard let url, let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                  (1...limit).contains(size),
                  let data = try? Data(contentsOf:url,options:.mappedIfSafe),
                  data.count == size, digest(data) == key else { return nil }
            return data
        }
        guard let bytes = verified(file) ?? verified(shipped?.appendingPathComponent(file.lastPathComponent))
        else { throw ProjectAudioError.invalid }
        let a = try PropertyListDecoder().decode(ProjectAudio.self,from:bytes)
        guard a.version == (a.phrase == nil ? 1 : 2), a.recipe?.valid != false, a.duet?.valid != false,
              !mix.active || a.recipe != nil,
              mix.hasUnisonRecording != true || a.containsRecording else { throw ProjectAudioError.invalid }
        let phrase = try a.phrase?.materialize()
        var cooked: Pool?, duet: UnisonTrack?
        if let recipe = a.recipe {
            let speech = try a.speech?.materialize(recipe)
            guard let c = recipe.makePool(files,baseBar:pool.sourceBar,voice:speech) else { throw ProjectAudioError.invalid }
            cooked = c
        }
        if let plan = a.duet {
            let track = UnisonTrack(plan,voice:try a.voice?.materialize(plan.recipe),files:files,secondary:secondary)
            guard let check = track.build() else { throw ProjectAudioError.invalid }
            sprout_unison_free(check)
            duet = track
        }
        if let layers = a.layers {
            guard layers.withUnsafeBytes({sprout_dub_archive_read(pool.core,$0.baseAddress,Int32($0.count))}) == 1
                else { throw ProjectAudioError.invalid }
        }
        return PreparedProjectAudio(mix:mix,recipe:a.recipe,cooked:cooked,duet:duet,phrase:phrase)
    }
}

extension Player {
    func resetProjectCook(_ prepared: PreparedProjectAudio) {
        phraseLoop = prepared.phrase
        phraseSettings = prepared.mix?.phraseSettings ?? PhraseSettings()
        quickAudioEdited = false
        unison = prepared.duet
        unisonEnabled = false
        unisonPending = false
        unisonSound = prepared.mix?.unisonSound ?? .both
        dubSlot = nil
        dubTarget = prepared.mix?.target ?? 0
        dubMuted = prepared.mix?.muted ?? [false,false]
        dubSolo = false
        lastDubHits = 0
        dryDubSlots = prepared.mix?.dry ?? 0
        if let levels = prepared.mix?.quick.groupLevels { dubLevels = levels }
    }
    func applyProjectCook(_ prepared: PreparedProjectAudio, session: Bool = false) {
        if let mix = prepared.mix {
            if !session { applyQuick(mix.quick,keepInput:true) }
            if let recipe = prepared.recipe, let cooked = prepared.cooked {
                if session { mix.originalSide?.apply(self) }
                installRecipe(recipe,cooked)
                cookSound = mix.sound
                mix.cookedSide?.apply(self)
                if !mix.active { swapCook() }
            }
        }
        syncVoiceMix()
    }
}
