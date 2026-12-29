import Foundation

// No microphone, audio device or standard preferences. Both the Quick Cook
// phrase and the eight overdubs below come from the installed recording.
func runFactoryChecks() {
    precondition(Player().resolveTracks(["@factory-mix"]).isEmpty)
    print("PASS: no personal print fallback in the library or session migration")
    let legacy=Player()
    for style in 0...3{
        let json=#"{"mix":46,"lastMix":46,"channel":1,"style":\#(style),"density":25}"#
        let old=try! JSONDecoder().decode(QuickSettings.self,from:Data(json.utf8))
        legacy.applyQuick(old)
        precondition(legacy.materialDensity==(style==3 ? 25:100) && legacy.grooveStyle==(style==3 ? 1:style))
        legacy.materialDensity=0
        let restored=try! JSONDecoder().decode(QuickSettings.self,from:JSONEncoder().encode(legacy.quickSettings))
        precondition(restored.valid && restored.activeDensity==0 && restored.activeStyle==legacy.grooveStyle)
    }
    print("PASS: legacy manual keeps density, other modes keep full playback and new density 0 survives save")
    let id = "北非/摩洛哥 · 六拍"
    guard let source = Factory.drum else {
        print("SKIP: factory recording unavailable (Nile 02)")
        return
    }
    let suite = "SproutFactoryChecks." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }

    func loaded(_ p: Player) {
        let limit = Date().addingTimeInterval(12)
        while p.busy && Date() < limit {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(!p.busy && p.ready && !p.playing, "Offline factory load failed")
        precondition(!p.followPending && !p.followListening && !p.dubArmed && p.followAmount == 0)
        precondition(p.cooking == .idle && p.capture == nil && p.followInput == nil)
    }

    func factory(_ p: Player,channel:Int=1) {
        loaded(p)
        precondition(p.worldItem?.id == id && p.bank.paths == [source.url.path])
        precondition(p.isLoop && !p.cookActive && !p.dubSolo)
        precondition(p.meter == .six8 && p.activeMeter == .six8)
        precondition(!p.lockTempo && p.bpm == 100.8 && p.pool.get(0) == 1008)
        precondition(p.values == [100, 35, 39, 0])
        for i in p.values.indices { precondition(p.pool.get(i + 1) == Int(p.values[i])) }
        precondition(abs(p.volume - 75.20153985507247) < 1e-8 && p.pool.get(5) == 75)
        precondition(p.room2016 == 65 && p.pool.get(Int(RoomKey)) == 65)
        precondition(p.scatterMode == 1 && p.pool.get(42) == 1)
        precondition(p.pedal.valid && p.pedal.slot == 0)
        for (i, value) in [(0, 100), (4, 457), (22, 1), (24, 1)] {
            precondition(p.pedal.active[i] == value && p.pool.get(Int(PedalKey) + i) == value)
        }
        precondition(p.voiceMix == 46 && p.cookChannel == channel && p.grooveStyle == 1)
    }

    let first = Player()
    first.reopen(prefs)
    factory(first)
    precondition(first.cookSlot == nil && first.voice == nil && first.dubLayers == 0)
    let original = first.pedal
    // The same donor has several regional interpretations. Restoring by
    // path alone would silently select the wrong one.
    let alternate = World.regions.first { $0.id != id && $0.url == source.url }!
    first.choose(alternate)
    loaded(first)
    first.setBPM(123.4)
    first.lockTempo = true
    first.values = [84, 7, 8, 5]
    first.volume = 47
    first.room2016 = 19
    first.scatterMode = 3
    first.editPedal(4, 228)
    first.selectPedal(2)
    first.voiceMix = 28
    first.cookChannel = 9
    first.grooveStyle = 2
    first.syncVoiceMix()
    first.persist(prefs)

    let p = Player()
    p.reopen(prefs)
    loaded(p)
    precondition(p.worldItem?.id == alternate.id && p.meter == first.meter)
    precondition(p.lockTempo && p.bpm == 123.4 && p.values == first.values)
    precondition(p.volume == 47 && p.room2016 == 19 && p.scatterMode == 3)
    precondition(p.pedal == first.pedal && p.pedal != original)
    precondition(p.voiceMix == 28 && p.cookChannel == 9 && p.grooveStyle == 2)
    print("PASS: factory first launch and independent personal session")
    precondition(p.pool.get(4)==5)
    p.act(0)
    p.values[3]=0
    precondition(p.pool.get(4)==0)
    p.act(3)
    precondition(p.values==first.values && p.pool.get(4)==5)
    p.lock(false)
    print("PASS: HUMAN restores from disk and from the four-knob Q/R memory")

    guard let input = p.bank.files.first,
          let recipe = CookRecipe.detect(input, bpm: p.bpm, beats: p.gridBeats, unit: p.activeUnit),
          let voice = CookVoice(input, recipe: recipe),
          let cooked = recipe.makePool(p.bank.files, baseBar: p.pool.sourceBar, voice: voice),
          let palette = DubMaterial(input) else {
        preconditionFailure("Unable to analyze installed percussion for the retention test")
    }
    p.installSynced(recipe, cooked)
    for group in [1,0] {
        p.selectDubGroup(group)
        for _ in 0..<4 { precondition(p.addDub(palette)) }
    }
    let roles = p.voiceRoles
    precondition(p.cookActive && p.dubLayers == 8 && p.dubCounts == [4,4] && roles.reduce(0, +) > 0)
    // Check both sides of the Quick Cook comparison. Set the solo flag
    // directly because the UI's solo action would start the output device.
    for active in [true, false] {
        precondition(p.cookActive == active)
        p.dubSolo = true
        p.syncVoiceMix()
        p.restoreFactory()
        factory(p,channel:9)
        precondition(p.pedal == original && p.voice === voice && p.cookSlot != nil)
        precondition(p.dubLayers == 8 && sprout_dub_layers(p.pool.core) == 8 && p.voiceRoles == roles)
        precondition(p.dubCounts == [4,4] && sprout_dub_last_group(p.pool.core) == 0)
        p.swapCook()
        precondition(p.cookActive && p.pool.speech === voice && p.dubLayers == 8 && p.dubCounts == [4,4])
        p.swapCook()
        factory(p,channel:9)
    }
    precondition(!p.canUndoDub && p.dubUndoName == "撤销所选")
    p.undoDub()
    precondition(p.dubLayers == 8 && p.dubMasks == [15,15])
    p.selectDubSlot(0,0)
    precondition(p.canUndoDub && p.dubUndoName == "撤销主打 1")
    p.undoDub()
    precondition(p.dubLayers == 7 && p.dubCounts == [3,4] && sprout_dub_layers(p.pool.core) == 7)
    precondition(p.dubMasks == [14,15] && p.dubSlot == nil && !p.canUndoDub)
    print("PASS: factory recall returns to drums, keeps Quick Cook and 4+4 undoable overdubs, no device")
}
