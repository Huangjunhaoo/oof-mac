import Foundation

// No playback device or microphone, only a private preference suite.
func runTriggerChecks(){
    let suite="SproutTriggerChecks."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer{prefs.removePersistentDomain(forName:suite)}
    let demo=URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")
    let source=FileManager.default.fileExists(atPath:demo.path) ? demo:(ChinaBank.all.first ?? World.direct.first)?.url
    guard let source else{print("SKIP: No trigger check source");return}
    let bank=Bank.read([source])
    let p=Player()
    p.install(bank,Pool(bank.files,.auto),.auto,true)
    precondition(p.ready && Player.triggerPads.allSatisfy{p.triggerMode($0) == .follow})
    func tap(_ pad:Int,shift:Bool=false){p.fxEdge(pad,true,shift:shift);p.fxEdge(pad,false)}
    // A tap starts one fill. G does not borrow the momentary/latch policy.
    p.setTriggerMode(7,.toggle)
    precondition(p.triggerMode(7) == .follow)
    for (pad,key) in [(2,14),(4,19),(5,21),(6,26),(8,34),(9,7),(11,163)] {
        p.setTriggerMode(pad,.toggle)
        tap(pad)
        p.releaseMomentary()
        precondition(p.pool.get(key)>0)
        p.toggleFX=true
        precondition(p.pool.get(key)>0)
        p.setTriggerMode(pad,.momentary)
        precondition(p.pool.get(key)==0)
        p.fxEdge(pad,true)
        precondition(p.pool.get(key)>0)
        p.releaseMomentary()
        precondition(p.pool.get(key)==0)
        p.fxEdge(pad,false)
        p.setTriggerMode(pad,.follow)
        tap(pad);precondition(p.pool.get(key)>0)
        p.toggleFX=false;precondition(p.pool.get(key)==0)
    }
    // Two owners for a single pad, and C + Shift/E with independent E latch.
    p.fxEdge(4,true);p.fxEdge(4,true,pointer:true);p.fxEdge(4,false)
    precondition(p.reverberating)
    p.fxEdge(4,false,pointer:true)
    precondition(!p.reverberating)
    p.setTriggerMode(2,.toggle);tap(2)
    p.fxEdge(2,true,shift:true);p.fxEdge(9,true)
    p.fxEdge(2,false)
    precondition(p.scattering && p.echoing)
    p.fxEdge(9,false)
    precondition(!p.scattering && p.echoing)
    p.setTriggerMode(9,.toggle)
    p.setTriggerMode(2,.momentary)
    p.fxEdge(2,true,pointer:true);tap(2,shift:true)
    precondition(p.scattering && p.echoing)
    p.releaseMomentary()
    precondition(p.scattering && !p.echoing)
    tap(9);precondition(!p.scattering)
    // F momentary, V latched, E on captured F and D on dry. Release F
    // before changing the graph: E must not suddenly start processing dry.
    p.setTriggerMode(2,.toggle);p.setTriggerMode(4,.toggle);p.setTriggerMode(8,.toggle)
    tap(4);p.fxEdge(5,true);tap(2);p.fxEdge(5,false)
    tap(8);p.fxEdge(6,true)
    p.setTriggerMode(11,.toggle);tap(11)
    let restore=p.heldFXSnapshot()
    p.stop()
    precondition(!p.echoing && !p.reverberating && !p.freezing && !p.sparse && !p.resonate && p.pool.get(163)==0)
    restore()
    precondition(p.freezing && !p.cutting && !p.sparse && p.resonate && p.pool.get(163)==1)
    precondition(p.echoing && p.echoOnward && p.pool.get(24)==1 && p.pool.get(14)==0)
    precondition(p.reverberating && !p.roomOnward && p.pool.get(19)==1 && p.pool.get(25)==0)
    p.setTriggerMode(8,.follow)
    precondition(!p.freezing && p.echoing && p.reverberating)
    p.stop()
    // Only the settings travel to the next launch. Missing overrides
    // reproduce the original global switch, as in older releases.
    p.toggleFX=true;p.setTriggerMode(5,.momentary);tap(2)
    p.chooseTone(.resonate,8);p.setRoute(.resonate,.a)
    p.editFX(.resonate,7,150);p.editFX(.resonate,8,2);tap(11)
    precondition(p.resonate && p.pool.get(163)==1)
    p.persist(prefs)
    func reopen()->Player{
        let next=Player()
        next.reopen(prefs)
        let limit=Date().addingTimeInterval(10)
        while next.busy && Date()<limit{RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
        precondition(next.ready && !next.busy && !next.playing && !next.echoing && next.toggleFX)
        return next
    }
    let loaded=reopen()
    precondition(loaded.triggerMode(11) == .toggle && !loaded.resonate && loaded.pool.get(163)==0)
    precondition(loaded.selectedTone(.resonate)==8 && loaded.pool.get(154)==8 && loaded.pool.get(162)==1)
    precondition(loaded.pool.get(161)==150 && loaded.pool.get(164)==2)
    precondition(loaded.triggerMode(2) == .toggle && loaded.triggerMode(5) == .momentary)
    precondition(loaded.triggerMode(8) == .follow && loaded.isToggle(8) && !loaded.isToggle(5))
    let key=prefs.persistentDomain(forName:suite)!.keys.first{$0.hasPrefix("OOFSession")}!
    var object=try! JSONSerialization.jsonObject(with:prefs.data(forKey:key)!) as! [String:Any]
    // A 0.5.27 session has no octave, even when a newer saved sound does.
    var previous=object["current"] as! [String:Any]
    var previousFX=previous["workingFX"] as! [String:Any]
    previousFX.removeValue(forKey:"resonanceKey")
    previousFX["parameters"]=Array((previousFX["parameters"] as! [Int]).prefix(38))+[85]
    previous["workingFX"]=previousFX
    object["current"]=previous;object["saved"]=previous
    prefs.set(try! JSONSerialization.data(withJSONObject:object),forKey:key)
    let prior=reopen()
    precondition(prior.resonanceKeyLocked && prior.tones.live.resonanceKey==Array((previousFX["parameters"] as! [Int])[32...33]))
    precondition(prior.pool.get(161)==85 && prior.pool.get(164)==0 && prior.pool.get(162)==1)
    precondition(prior.memory?.workingFX==prior.tones.live && prior.storedTone(.resonate,8)[8]==2)
    object.removeValue(forKey:"triggerOverrides")
    // 0.5.25 sessions used the original 10 rows and 31 controls. Exercise
    // reopening the full session (including the saved Q/R working copy).
    var oldCurrent=object["current"] as! [String:Any]
    var oldFX=oldCurrent["workingFX"] as! [String:Any]
    for (field,width) in [("parameters",31),("selected",10),("routes",10)] {
        oldFX[field]=Array((oldFX[field] as! [Int]).prefix(width))
    }
    oldCurrent["workingFX"]=oldFX
    object["current"]=oldCurrent;object["saved"]=oldCurrent
    prefs.set(try! JSONSerialization.data(withJSONObject:object),forKey:key)
    let older=reopen()
    precondition(older.route(.resonate) == .both && older.selectedTone(.resonate)==0 && !older.resonate)
    precondition(older.currentFX(.resonate)==FXKind.resonate.factory[0] && older.memory?.workingFX==older.tones.live)
    precondition(Player.triggerPads.allSatisfy{older.triggerMode($0) == .follow && older.isToggle($0)})
    print("PASS: per-pad policies, overlapping mouse/keyboard gates, Shift+E, live sends, focus, session and migration")

    // Use a fresh, silent player. Include unsaved edits and a user tone on 0
    // so a release that recalls a factory slot cannot pass for a restore.
    let q=Player()
    q.install(bank,Pool(bank.files,.auto),.auto,true)
    q.scatterMode=4
    q.setFX(.echo,0,111);q.saveTone(.echo,9,defaults:prefs)
    q.recallTone(.echo,0);q.setFX(.echo,0,92);q.setFX(.onward,0,73)
    q.renameTone(.echo,2,"远鼓回声",defaults:prefs)
    q.renameTone(.space,2,"空走廊",defaults:prefs)
    q.renameTone(.reply,2,"鼓边连打",defaults:prefs)
    // Use the exact context-menu action while stopped. Selecting a saved
    // slot is independent of a G trigger, digit preview and routing.
    let initialRoute=q.route(.reply),beforeG=q.pool.get(28)
    q.chooseTone(.reply,2)
    precondition(q.performanceName(.reply)=="鼓边连打" && q.pool.get(129)==1)
    precondition(!q.playing && q.pool.get(28)==beforeG && q.route(.reply)==initialRoute)
    q.playing=true
    q.fxDigit(22,true);q.fxEdge(7,true,pointer:true)
    precondition(q.performanceName(.reply)=="渐密" && q.selectedTone(.reply)==2)
    q.fxEdge(7,false,pointer:true);q.fxDigit(22,false)
    precondition(q.performanceName(.reply)=="鼓边连打" && q.pool.get(129)==1)
    q.stop();q.chooseTone(.reply,0)
    print("PASS: G menu chooses a named preset while stopped, keeps routing and restores the name after a digit")
    q.chooseTone(.resonate,8);q.editFX(.resonate,7,150);q.editFX(.resonate,8,2)
    q.chooseTone(.resonate,3);q.setRoute(.resonate,.a);q.setFX(.resonate,8,-2)
    q.setFX(.resonate,1,11);q.setFX(.resonate,7,41)
    q.renameTone(.resonate,8,"低声应答",defaults:prefs)
    precondition(q.performanceName(.resonate)=="竖琴" && !q.resonate && q.pool.get(163)==0)
    let originalTones=q.tones,originalPedal=q.pedal
    let originals=FXKind.allCases.map{q.currentFX($0)}
    let slots=FXKind.allCases.map{q.selectedTone($0)}
    let codes:[UInt16]=[18,19,20,21,23,22,26,28,25,29]
    func digit(_ n:Int,_ down:Bool){_ = q.fxDigit(codes[n-1],down)}
    func check(_ fx:FXKind,_ index:Int?){
        precondition(q.tones==originalTones && q.pedal==originalPedal && q.scatterMode==4)
        precondition(q.currentFX(fx)==originals[fx.rawValue] && q.selectedTone(fx)==slots[fx.rawValue])
        if fx == .morph {
            let active=index ?? 4
            precondition(q.performanceScatter==active && q.pool.get(42)==active)
        }else{
            precondition(q.previewSlot(fx)==index)
            var row=index.map{q.storedTone(fx,$0)} ?? originals[fx.rawValue]
            if fx == .resonate {
                precondition(q.resonanceKeyLocked)
                row[1...2]=originals[fx.rawValue][1...2]
            }
            let keys=fx == .onward ? row.indices.map{Int(PedalKey)+$0}:fx.keys
            precondition(keys.map{q.pool.get($0)}==row)
        }
    }
    // Z adopts digits in either order. Releasing a digit restores the
    // working pitch, octave and wet level without closing a still-held gate.
    for n in 1...10 {
        digit(n,true);q.fxEdge(11,true);check(.resonate,n-1)
        let label=n==9 ? "低声应答":FXKind.resonate.labels[n-1]
        precondition(q.resonate && q.pool.get(163)==1 && q.performanceName(.resonate)==label)
        if n==9 {precondition(q.pool.get(161)==150 && q.pool.get(164)==2)}
        q.fxEdge(11,false);check(.resonate,nil);digit(n,false)
        precondition(!q.resonate && q.pool.get(163)==0 && q.pool.get(162)==1 && q.pool.get(147)==45)
        q.fxEdge(11,true,pointer:true);digit(n,true);check(.resonate,n-1)
        q.fxEdge(11,true);q.fxEdge(11,false,pointer:true);check(.resonate,n-1)
        digit(n,false);check(.resonate,nil)
        precondition(q.resonate && q.pool.get(163)==1 && q.pool.get(155)==11 && q.pool.get(161)==41)
        precondition(q.pool.get(164) == -2)
        q.fxEdge(11,false)
        precondition(!q.resonate && q.pool.get(163)==0)
    }
    q.fxEdge(11,true);digit(10,true);q.fxEdge(2,true)
    check(.resonate,9);check(.echo,9)
    digit(2,true);check(.resonate,9);check(.echo,1)
    q.releaseMomentary();check(.resonate,nil);check(.echo,nil)
    precondition(!q.resonate && !q.echoing && q.fxDigits.isEmpty)
    print("PASS: Z keyboard and pointer, 10 named previews, both key orders, E overlap, latch, focus and unsaved controls")
    precondition(Array(Player.scatterNames.prefix(3))==["混合","减音","换位"])
    q.fxEdge(9,true)
    precondition(Player.scatterNames.count==10 && FXKind.morph.range(0)==0...9)
    for n in 1...10 {
        digit(n,true);check(.morph,n-1)
        digit(n,false);check(.morph,nil)
    }
    q.fxEdge(9,false)
    // Numbers can be held across releases, successive gates and a chord.
    for n in 1...10{
        digit(n,true);digit(n,true)
        precondition(q.fxDigits.count==1 && !q.scattering)
        check(.morph,nil)
        q.fxEdge(9,true);check(.morph,n-1)
        q.fxEdge(9,false);check(.morph,nil)
        q.fxEdge(2,true,shift:true);check(.morph,n-1)
        digit(n,false);check(.morph,nil)
        q.fxEdge(2,false)
        precondition(q.fxDigits.isEmpty)
    }
    digit(3,true)
    q.fxEdge(2,true);check(.echo,2)
    precondition(q.performanceName(.echo)=="远鼓回声")
    q.fxEdge(4,true,pointer:true);check(.space,2)
    precondition(q.performanceName(.space)=="空走廊")
    digit(5,true);check(.echo,2);check(.space,4)
    digit(5,false);check(.space,2)
    digit(3,false);check(.echo,nil);check(.space,nil)
    precondition(q.performanceName(.echo)=="默认" && q.performanceName(.space)=="默认")
    q.fxEdge(2,false);q.fxEdge(4,false,pointer:true)
    digit(8,true);digit(9,true)
    q.fxEdge(2,true);check(.echo,7) // 9 is empty for E
    q.fxEdge(9,true);check(.morph,8)
    digit(9,false);check(.morph,7)
    digit(8,false);check(.morph,nil);check(.echo,nil)
    q.fxEdge(2,false);q.fxEdge(9,false)
    precondition(q.fxDigit(82,true)) // keypad 0
    q.setTriggerMode(9,.toggle)
    q.fxEdge(9,true);q.fxEdge(9,false);check(.morph,9)
    q.releaseMomentary();check(.morph,nil)
    precondition(q.scattering && q.fxDigits.isEmpty)
    q.fxEdge(9,true);q.fxEdge(9,false)
    q.setTriggerMode(9,.follow)
    digit(8,true)
    for (pad,fx) in [(2,FXKind.echo),(4,.space),(5,.onward),(8,.onward),(6,.thin)]{
        q.fxEdge(pad,true);check(fx,7)
        q.fxEdge(pad,false);check(fx,nil)
    }
    q.releaseMomentary()
    q.fxEdge(9,true);check(.morph,nil)
    print("PASS: digits first, 10 algorithms, held across pads, simultaneous names, overlap, blanks, auto-repeat and lost focus")
    digit(2,true);digit(3,true);check(.morph,2)
    digit(3,false);check(.morph,1)
    digit(2,false);check(.morph,nil)
    digit(2,true);digit(3,true);digit(2,false);check(.morph,2)
    q.fxEdge(9,false);check(.morph,nil)
    digit(3,false);check(.morph,nil)
    q.fxEdge(2,true,shift:true);digit(2,true)
    precondition(q.scattering && !q.echoing)
    check(.morph,1);check(.echo,nil)
    q.fxEdge(2,false);check(.morph,nil);digit(2,false)

    // Give the number to the last held effect. Releasing it exposes C again.
    q.fxEdge(9,true);q.fxEdge(2,true)
    digit(3,true);check(.echo,2);check(.morph,nil)
    digit(3,false);q.fxEdge(2,false)
    digit(2,true);check(.morph,1);check(.echo,nil)
    digit(2,false);q.fxEdge(9,false)
    let effects:[(Int,FXKind)]=[(2,.echo),(4,.space),(5,.onward),(8,.onward),(6,.thin)]
    for (pad,fx) in effects {
        q.fxEdge(pad,true)
        digit(8,true);check(fx,7)
        digit(8,false);check(fx,nil)
        precondition(!q.hasTone(fx,8))
        digit(9,true);check(fx,nil);digit(9,false)
        precondition(!q.hasTone(fx,8))
        q.fxEdge(pad,false)
    }
    q.setTriggerMode(2,.toggle)
    q.fxEdge(2,true);q.fxEdge(2,false)
    digit(10,true);check(.echo,9)
    digit(10,false);check(.echo,nil)
    precondition(q.fxDigit(84,true)) // keypad 2
    check(.echo,1)
    q.releaseMomentary()
    precondition(q.echoing && q.pool.get(14)==1)
    check(.echo,nil)
    _ = q.fxDigit(84,false)
    q.fxEdge(2,true);q.fxEdge(2,false)
    precondition(!q.echoing)
    // Presets must not change the held routing or retrigger the gates.
    q.fxEdge(5,true);digit(2,true);check(.onward,1)
    q.fxEdge(8,true);digit(4,true);check(.onward,3)
    q.fxEdge(8,false);check(.onward,1)
    digit(4,false);digit(2,false);check(.onward,nil)
    q.fxEdge(2,true);q.fxEdge(2,false);q.fxEdge(5,false)
    digit(3,true);check(.echo,2)
    precondition(q.echoOnward && q.pool.get(24)==1 && q.pool.get(14)==0)
    let rebuild=q.heldFXSnapshot()
    q.stop();rebuild()
    check(.echo,nil)
    digit(3,false);digit(1,true);check(.echo,0)
    digit(1,false);check(.echo,nil)
    q.releaseEffects()
    sprout_reset(q.pool.core)
    q.playing=true
    q.fxEdge(7,true);digit(3,true);check(.reply,2)
    precondition(q.performanceName(.reply)=="鼓边连打" && q.pool.get(129)==1)
    q.fxEdge(7,false);check(.reply,nil);digit(3,false)
    precondition(q.pool.get(28)==1 && q.performanceName(.reply)=="默认")
    // A second tap before the next audio callback cancels the pending fill.
    digit(6,true);q.fxEdge(7,true,pointer:true);check(.reply,5)
    precondition(q.performanceName(.reply)=="渐密" && q.pool.get(129)==4)
    q.fxEdge(7,false,pointer:true);digit(6,false);check(.reply,nil)
    precondition(q.pool.get(28)==0)
    // Two overlapping owners are one gesture. Releasing the first leaves
    // both the pending trigger and the held preset with the other owner.
    for pointer in [false,true] {
        digit(3,true)
        q.fxEdge(7,true,pointer:pointer)
        q.fxEdge(7,true,pointer:!pointer)
        precondition(q.pool.get(28)==1)
        q.fxEdge(7,false,pointer:pointer);check(.reply,2)
        q.fxEdge(7,false,pointer:!pointer);check(.reply,nil)
        digit(3,false)
        precondition(q.pool.get(28)==1)
        q.fxEdge(7,true,pointer:pointer);q.fxEdge(7,false,pointer:pointer)
        precondition(q.pool.get(28)==0)
    }
    q.replyStage=1
    precondition(q.fillStatus.contains("等下一拍"))
    q.replyStage=2;q.replyLeft=q.replyUnit+1
    precondition(q.fillStatus.contains("还剩 2 拍"))
    q.replyStage=3
    precondition(q.fillStatus.contains("下一拍收回"))
    q.replyStage = -1
    precondition(q.fillStatus.contains("没有可用的鼓点"))
    q.replyStage=0;q.replyLeft=0
    precondition(q.fillStatus.isEmpty)
    q.playing=false
    print("PASS: G keyboard and pointer overlap, both digit orders, quick cancellation and fill status")
    checkFillPresetRender(bank)
    print("PASS: momentary C algorithms and effect tones, overlapping digits, last held owner, Shift+E, F/V, empty slots, keypad and latch recall")

    // A context menu can take the key-up for Shift+E and both digit
    // sources. A second focus-loss notification must be harmless. A
    // latched echo and Q survive, with no temporary tone in the snapshot.
    q.setTriggerMode(2,.toggle)
    q.setTriggerMode(9,.momentary)
    q.fxEdge(2,true);q.fxEdge(2,false)
    digit(3,true)
    q.fxEdge(2,true,shift:true)
    precondition(q.fxDigit(82,true))
    check(.echo,2);check(.morph,9)
    q.act(0)
    precondition(q.held && q.memory?.scatterMode==4)
    q.releaseMomentary();q.releaseMomentary()
    precondition(q.held && q.echoing && !q.scattering && q.fxDigits.isEmpty)
    check(.echo,nil);check(.morph,nil)
    q.fxEdge(2,false)
    precondition(!q.fxDigit(82,false))
    digit(3,false)
    q.fxEdge(2,true,shift:true)
    precondition(q.scattering && q.echoing)
    q.fxEdge(2,false)
    q.releaseEffects()
    q.setTriggerMode(9,.follow)
    print("PASS: menu interruption clears held Shift+E and top-row/keypad previews, retains Q and latched echo")

    // Render the same performance twice. The second uses only number
    // gestures to switch algorithms, including releases between ticks.
    q.releaseEffects()
    q.values=[100,0,0,0];q.volume=100;q.lock(true)
    func perform(_ useDigits:Bool,_ block:Int,_ changeMode:Bool=true)->[Float]{
        q.scatterMode=1;q.pool.set(8,567)
        sprout_reset(q.pool.core)
        q.fxEdge(9,true)
        var l=[Float](repeating:0,count:block),r=l,pcm=[Float]()
        // Positive numbers press a digit. Negative ones release it.
        let moves=[(0,1,30_003),(1,0,95_217),(3,2,90_017),(-3,0,60_003),(-1,1,79_010)]
        for (key,algorithm,count) in moves{
            if changeMode{
                if useDigits{
                    if key != 0{digit(abs(key),key>0)}
                    precondition(q.scatterMode==1 && q.snapshot.scatterMode==1 && q.performanceScatter==algorithm)
                }else{q.scatterMode=algorithm}
            }
            for i in stride(from:0,to:count,by:block){
                let n=min(block,count-i)
                sprout_run(q.pool.core,Int32(n),&l,&r)
                pcm.append(contentsOf:l.prefix(n))
            }
        }
        q.fxEdge(9,false)
        return pcm
    }
    let reference=perform(false,256)
    precondition(perform(true,311)==reference && perform(false,256,false) != reference)
    print("PASS: C+1, C+3, release 3, release 1 render exactly like direct algorithm changes; Q keeps the original")
    func renderFirst(_ algorithm:Int,_ presetFirst:Bool)->[Float]{
        q.scatterMode=presetFirst ? 1:algorithm
        q.pool.set(8,567);sprout_reset(q.pool.core)
        if presetFirst{digit(algorithm+1,true)}
        q.fxEdge(9,true)
        var l=[Float](repeating:0,count:257),r=l,out=[Float]()
        for _ in 0..<960{
            sprout_run(q.pool.core,257,&l,&r)
            out += l
        }
        q.fxEdge(9,false)
        if presetFirst{digit(algorithm+1,false)}
        return out
    }
    var prints=[[Float]]()
    for algorithm in Player.scatterNames.indices{
        let direct=renderFirst(algorithm,false)
        precondition(direct==renderFirst(algorithm,true))
        if q.pool.kind == .loop && q.pool.cycle==32 {
            precondition(!prints.contains(direct))
        }
        prints.append(direct)
    }
    for algorithm in 7...9{
        q.editFX(.morph,0,algorithm)
        let saved=try! JSONEncoder().encode(q.snapshot)
        let restored=try! JSONDecoder().decode(Memory.self,from:saved)
        precondition(restored.valid && restored.scatterMode==algorithm)
    }
    print("PASS: all ten digit-first C renders match direct selection from the first sample, new modes round-trip")
}

// Compare the audible result, not just the transient parameter readout.
// In both shortcuts all keys are up before the next beat arrives.
private func checkFillPresetRender(_ bank:Bank){
    enum Gesture {case direct,numberFirst,padFirst}
    let player=Player()
    player.install(bank,Pool(bank.files,.loop),.loop,true)
    player.meter = .four
    player.setBPM(96);player.values=[100,0,0,0];player.volume=100
    player.lock(true);player.pool.set(8,731);player.playing=true
    let pool=player.pool,step=7500,mid=11250
    let baseline=player.storedTone(.reply,0)
    func render(_ frames:Int)->[Float]{
        var left=[Float](repeating:0,count:frames),right=left
        sprout_run(pool.core,Int32(frames),&left,&right)
        return left+right
    }
    func play(_ slot:Int,_ gesture:Gesture)->[Float]{
        let direct=gesture == .direct
        let code:UInt16=slot==2 ? 20:22 // 3 连打 or 6 渐密
        player.recallTone(.reply,direct ? slot:0)
        sprout_reset(pool.core)
        _=render(mid)
        if gesture == .numberFirst {_=player.fxDigit(code,true)}
        player.fxEdge(7,true,pointer:gesture == .numberFirst)
        if gesture == .padFirst {
            // The audio thread has already received G before the digit.
            _=render(1);precondition(pool.get(29)==1)
            _=player.fxDigit(code,true)
            _=player.fxDigit(code,false)
        }
        player.fxEdge(7,false,pointer:gesture == .numberFirst)
        if gesture == .numberFirst {_=player.fxDigit(code,false)}
        if !direct{
            precondition(player.previewSlot(.reply)==nil && player.selectedTone(.reply)==0)
            precondition(FXKind.reply.keys.map{pool.get($0)}==baseline)
        }
        _=render(4*step-mid-(gesture == .padFirst ? 1:0))
        precondition(pool.get(29)==1)
        let fill=render(12*step)
        precondition(pool.get(29)==2 && pool.get(30)==1 && pool.get(32)>0 && pool.get(33)==pool.get(32))
        // No reset here. The next plain G must use the restored live tone.
        player.recallTone(.reply,0)
        _=render(mid);precondition(pool.get(29)==0)
        player.fxEdge(7,true);player.fxEdge(7,false)
        _=render(4*step-mid)
        let next=render(12*step)
        precondition(pool.get(29)==2 && pool.get(30)==1)
        return fill+next
    }
    let roll=play(2,.direct),build=play(5,.direct)
    precondition(roll != build)
    precondition(play(2,.numberFirst)==roll && play(5,.padFirst)==build)
    player.stop()
    print("PASS: G preserves short digit previews through the queued fill, restores the next plain G")
}
