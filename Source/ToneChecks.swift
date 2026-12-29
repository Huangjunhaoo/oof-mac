import Foundation

private func checkPackagedTones(_ defaults:UserDefaults){
    let author=Player()
    for fx in FXKind.presetEffects {author.chooseTone(fx,0)}
    author.chooseTone(.onward,8);author.editFX(.onward,0,79)
    author.chooseTone(.onward,9);author.editFX(.onward,0,71)
    author.chooseTone(.echo,6);author.editFX(.echo,4,94);author.editFX(.echo,5,81)
    author.chooseTone(.space,5);author.editFX(.space,0,72);author.setRoute(.space,.a)
    author.setRoute(.echo,.b);author.setRoute(.room,.a)
    author.chooseTone(.resonate,9);author.editFX(.resonate,1,5);author.setRoute(.resonate,.b)
    author.editFX(.resonate,7,150);author.editFX(.resonate,8,-2)
    author.editFX(.room,0,33);author.editFX(.compress,0,56)
    author.editFX(.unison,0,85)
    let original=author.tones
    var object=try! JSONSerialization.jsonObject(with:JSONEncoder().encode(original)) as! [String:Any]
    object["privateField"]="never shipped"
    let local=FXBank.read(try! JSONSerialization.data(withJSONObject:object))!
    let bytes=try! local.packedData()
    let packed=try! JSONSerialization.jsonObject(with:bytes) as! [String:Any]
    precondition(Set(packed.keys)==["saved","live"])
    precondition(Set((packed["live"] as! [String:Any]).keys)==["selected","parameters","routes","resonanceKey"])
    precondition(FXBank.readPacked(bytes)==original)
    let fresh=Player()
    fresh.restoreTones(defaults,packagedData:bytes)
    precondition(defaults.data(forKey:FXBank.storage)==nil)
    precondition(fresh.tones==original && fresh.scatterMode==3)
    for fx in FXKind.allCases {
        precondition(fresh.route(fx)==author.route(fx) && fresh.pool.get(fx.routeKey)==author.route(fx).rawValue)
        if fx != .morph {precondition(fresh.currentFX(fx)==author.currentFX(fx))}
    }
    for (i,key) in FXState.keys.enumerated(){
        let expected=(155...156).contains(key) ? original.live.resonanceKey![key-155]:original.live.parameters[i]
        precondition(fresh.pool.get(key)==expected)
    }
    precondition(fresh.pool.get(Int(RoomKey))==33 && fresh.glue==56)
    precondition(fresh.pool.get(149)==5 && fresh.pool.get(150)==95 && fresh.pool.get(151)==5 && fresh.pool.get(121)==72 && fresh.performanceName(.space)=="弹簧")
    precondition(fresh.selectedTone(.resonate)==9 && fresh.pool.get(155)==5 && fresh.pool.get(162)==2 && fresh.pool.get(163)==0)
    precondition(fresh.pool.get(161)==150 && fresh.pool.get(164) == -2)
    precondition(fresh.selectedTone(.onward)==9 && fresh.pedal.active[0]==71)
    fresh.recallTone(.onward,8);precondition(fresh.pedal.active[0]==79)
    fresh.resetCurrentTone(.echo)
    precondition(fresh.currentFX(.echo)==FXKind.echo.factory[6] && fresh.tones != original)
    fresh.tones.persist(defaults)
    let owner=Player()
    owner.restoreTones(defaults,packagedData:bytes)
    precondition(owner.tones==fresh.tones && FXBank.readPacked(bytes)==original)
    var broken=original
    broken.saved[FXKind.echo.rawValue][6][4]=99999
    let invalid=try! JSONEncoder().encode(broken)
    precondition(FXBank.readPacked(invalid)==nil && (try? broken.packedData())==nil)
    defaults.set(invalid,forKey:FXBank.storage)
    owner.restoreTones(defaults,packagedData:bytes)
    precondition(owner.tones==original)
    owner.restoreTones(defaults,packagedData:invalid)
    precondition(owner.tones==FXBank() && owner.scatterMode==3)
    defaults.removeObject(forKey:FXBank.storage)
    print("PASS: numeric tone pack, 74 tones plus filled extras, live DSP controls, owner precedence, reset and damaged-bank fallback")
}

private func checkToneNames(_ d:UserDefaults){
    defer{d.removeObject(forKey:FXBank.storage)}
    let p=Player()
    let initial=p.tones
    for fx in FXKind.allCases {
        for i in [-1,8,9,10] where !p.hasTone(fx,i) {p.renameTone(fx,i,"空位",defaults:d)}
        if !fx.numbered {p.renameTone(fx,0,"无编号",defaults:d)}
    }
    precondition(p.tones==initial)
    for fx in FXKind.presetEffects {
        p.setRoute(fx,fx.rawValue%2==0 ? .a:.b)
        for i in FXBank.slots {
            p.chooseTone(fx,i)
            let before=p.tones,values=p.currentFX(fx)
            p.renameTone(fx,i,"  \(fx.title)\nTake \(i+1)  ",defaults:d)
            precondition(p.toneName(fx,i)=="\(fx.title) Take \(i+1)")
            precondition(p.tones.saved==before.saved && p.tones.live==before.live)
            precondition(p.selectedTone(fx)==i && p.currentFX(fx)==values)
        }
    }
    let bytes=try! p.tones.packedData()
    let packed=try! JSONSerialization.jsonObject(with:bytes) as! [String:Any]
    precondition(Set(packed.keys)==["saved","live"])
    let reopened=Player()
    reopened.restoreTones(d)
    for fx in FXKind.presetEffects {
        for i in FXBank.slots {
            reopened.chooseTone(fx,i)
            precondition(reopened.toneName(fx,i)=="\(fx.title) Take \(i+1)")
        }
    }
    reopened.editFX(.echo,2,1)
    precondition(reopened.toneName(.echo,9)=="回声 Take 10")
    let long=String(repeating:"鼓",count:25)
    reopened.renameTone(.onward,9,long,defaults:d)
    precondition(reopened.toneName(.onward,9)==String(long.prefix(24)))
    reopened.renameTone(.echo,9," \n ",defaults:d)
    reopened.chooseTone(.echo,0)
    reopened.renameTone(.echo,0,"",defaults:d)
    let cleared=Player()
    cleared.restoreTones(d)
    precondition(cleared.toneName(.echo,0)=="默认" && cleared.toneName(.echo,9)=="1/8T 低保真")
    precondition(cleared.toneName(.echo,8)=="回声 Take 9" && cleared.toneName(.onward,9)==String(long.prefix(24)))
    print("PASS: custom names across 9 effects × 10 slots, recall, edits, clearing, routes and numeric export")
}

private func checkToneOverwrite(_ d:UserDefaults){
    defer{d.removeObject(forKey:FXBank.storage)}
    let p=Player(),reopened=Player()
    p.setResonanceKeyLocked(false) // Check explicit copies of all parameters, including the native key.
    let initial=p.tones
    for fx in FXKind.allCases {
        for i in [-1,10] {p.saveTone(fx,i,defaults:d)}
        if !fx.numbered {p.saveTone(fx,0,defaults:d)}
    }
    precondition(p.tones==initial && d.data(forKey:FXBank.storage)==nil)
    for fx in FXKind.presetEffects {p.setRoute(fx,fx.rawValue%2==0 ? .a:.b)}
    for i in FXBank.slots {
        for fx in FXKind.presetEffects {
            p.chooseTone(fx,i) // Fill 9 and 10 before testing replacement.
            let old=p.storedTone(fx,i),name="\(fx.title) \(i+1)"
            p.renameTone(fx,i,name,defaults:d)
            let source=old==fx.factory[0] ? 1:0
            p.chooseTone(fx,source)
            let values=p.currentFX(fx),routes=p.tones.live.routes
            precondition(!old.isEmpty && source != i && old != values)
            var expected=p.tones.saved
            expected[fx.rawValue][i]=values
            p.saveTone(fx,i,defaults:d)
            precondition(p.tones.saved==expected && p.tones.live.routes==routes)
            precondition(p.selectedTone(fx)==i && p.currentFX(fx)==values && p.toneName(fx,i)==name)
        }
        reopened.restoreTones(d)
        precondition(reopened.tones==p.tones)
        for fx in FXKind.presetEffects {
            precondition(reopened.selectedTone(fx)==i && reopened.currentFX(fx)==p.storedTone(fx,i))
            precondition(reopened.route(fx)==p.route(fx) && reopened.toneName(fx,i)==p.toneName(fx,i))
            if fx.factory.indices.contains(i) {
                p.resetCurrentTone(fx)
                precondition(p.currentFX(fx)==fx.factory[i] && p.storedTone(fx,i)==fx.factory[i])
            }
        }
    }
    print("PASS: overwrite occupied slots 1–10 on 9 effects, preserve source, destination name and routes, reopen and restore factory values")
}

// Produce the historical wire shape. Leaving Z's route, slot or bank row
// in the fixture would make a broken 0.5.25 upgrade pass accidentally.
private func beforeResonate(_ live:FXState,_ size:Int=31)->FXState{
    var old=live
    old.parameters=Array(old.parameters.prefix(size))
    old.selected=Array(old.selected.prefix(10))
    old.routes=old.routes.map{Array($0.prefix(10))}
    return old
}
private func beforeResonate(_ bank:FXBank,_ size:Int=31)->FXBank{
    var old=bank
    old.saved=Array(old.saved.prefix(10))
    old.live=beforeResonate(old.live,size)
    return old
}

private let previousEcho = [
    [100,100,3,50],[77,57,0,64],[88,85,1,46],[84,82,2,66],
    [87,106,3,23],[90,96,4,48],[67,76,3,81],[80,109,2,32]
]

private func checkEchoTones(){
    let fx=FXKind.echo,e=fx.rawValue,keys=fx.keys,d=FXKind.space.rawValue
    precondition(keys==[117,118,119,120,147,148,152,153] && fx.range(2)==0...8)
    precondition(FXKind.echoDivisions==["1/16","1/8T","1/8","1/8.","1/4T","1/16T","1/16.","1/4","1/4."])
    precondition(FXKind.echoColors==["磁带饱和","失真","五度共振","声像摆动","高八度","Dub滤波","环形调制","低保真"])
    precondition(fx.range(6)==0...100 && FXState.offset(152)==29 && sprout_fx_default(152)==0)
    precondition(fx.range(7)==0...7 && FXState.offset(153)==30 && sprout_fx_default(153)==0)
    precondition(fx.labels==["默认","1/16 失真","1/8T 五度","1/8 摆动","1/4 Dub","1/4T 八度","1/16. 环调","1/4. 低保真"])
    precondition(fx.factory[0]==previousEcho[0]+[45,0,0,0])
    let p=Player()
    precondition(p.currentFX(fx)==fx.factory[0])
    for size in [24,26,27,28,29] {
        let rows=previousEcho.map{size==24 ? $0:$0+[45,0]}
        var old=FXBank()
        old.saved[e]=rows+[[],[]]
        old.live.routes=Array(repeating:.both,count:FXKind.allCases.count)
        old.live.routes![e] = .a
        old.live.routes![d] = .b
        if size==29 {
            old.saved[d][0]=[99,15,57,40,4,20,6]
            for (k,v) in zip(FXKind.space.keys,old.saved[d][0]){old.live.parameters[FXState.offset(k)]=v}
        }
        old=beforeResonate(old,size)
        func select(_ i:Int,_ row:[Int]){
            old.live.selected[e]=i
            for (k,v) in zip(keys,row){old.live.parameters[FXState.offset(k)]=v}
        }
        for i in rows.indices {
            select(i,rows[i])
            let bytes=try! JSONEncoder().encode(old)
            p.tones=FXBank.read(bytes)!
            precondition(FXBank.readPacked(bytes)==p.tones && p.currentFX(fx)==fx.factory[i])
            precondition(p.tones.saved[e]==fx.factory+[[],[]] && p.tones.saved[d]==old.saved[d])
            // Re-save a Q/R copy twice before recall. Even the exact earlier
            // factory values must still play as recorded, without colour.
            var m=p.snapshot
            m.workingFX=old.live
            for _ in 0..<2{m=try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(m))}
            p.apply(m)
            let original=previousEcho[i]+[45,0,0,0]
            precondition(p.currentFX(fx)==original && keys.map{p.pool.get($0)}==original)
            precondition(p.route(fx) == .a && p.route(.space) == .b && p.currentFX(.space)==old.saved[d][0])
            precondition(p.storedTone(fx,i)==fx.factory[i])
        }
        old.saved[e][1][0]+=1
        old.names=[FXBank.nameKey(fx,2):"我的三连"]
        old.saved[e][3]=rows[4]
        old.saved[e][8]=rows[1];old.saved[e][9]=rows[7]
        if size>24 {old.saved[e][0]=previousEcho[0]+[19,44]}
        for i in [0,1,2,3,8,9] {
            let row=old.saved[e][i]
            select(i,row)
            p.tones=FXBank.read(try! JSONEncoder().encode(old))!
            precondition(p.currentFX(fx)==row+(size==24 ? [45,0,0,0]:[0,0]) && !p.toneDirty(fx))
            precondition(p.toneName(fx,2)=="我的三连" && p.storedTone(fx,4)==fx.factory[4])
            precondition(FXBank.read(try! JSONEncoder().encode(p.tones))==p.tones)
        }
        var edit=rows[5];edit[0]=71
        select(5,edit)
        p.tones=FXBank.read(try! JSONEncoder().encode(old))!
        precondition(p.currentFX(fx)==edit+(size==24 ? [45,0,0,0]:[0,0]) && p.storedTone(fx,5)==fx.factory[5])
    }
    p.recallTone(fx,4)
    p.editFX(fx,2,5);p.editFX(fx,6,32);p.editFX(fx,7,0)
    precondition(p.toneName(fx,4)=="1/16T 磁带" && p.pool.get(119)==5 && p.pool.get(152)==32 && p.pool.get(153)==0)
    p.editFX(fx,6,0)
    precondition(p.toneName(fx,4)=="1/16T")
    for (index,value) in [(2,9),(6,101),(7,8)] {
        var broken=p.tones
        broken.saved[e][4][index]=value
        precondition(FXBank.read(try! JSONEncoder().encode(broken))==nil)
    }
    print("PASS: E divisions, independent colours, names, 24–29 field migration, D, modulation, Q/R and edited tones")
}

private func checkSpaceTones(){
    let fx=FXKind.space,d=fx.rawValue,keys=fx.keys
    let previous=[
        [100,27,50,50],[65,7,20,62],[78,19,35,34],[104,40,77,42],
        [84,24,57,85],[98,52,93,25],[116,10,68,56],[90,60,64,64]
    ]
    precondition(keys==[121,122,123,124,149,150,151] && fx.range(4)==0...7 && FXState.offset(149)==26)
    precondition(fx.labels==["默认","近场","远场","小房间","大厅","弹簧","钢板","门限"])
    precondition(fx.range(5)==0...100 && FXState.offset(150)==27 && sprout_fx_default(150)==0)
    precondition(fx.range(6)==0...7 && FXState.offset(151)==28 && sprout_fx_default(151)==0)
    precondition(fx.factory.map{$0[6]}==Array(0...7))
    precondition(fx.factory[0]==previous[0]+[0,66,0] && fx.factory.map{$0[4]}==Array(0...7))
    precondition(fx.factory.map{$0[5]}==[66,86,82,88,88,95,88,96])
    let p=Player()
    precondition(p.currentFX(fx)==fx.factory[0])
    func state(_ slot:Int,_ row:[Int])->FXState{
        var s=FXState()
        // The last available field was the final entry of this D row.
        s.routes=Array(repeating:.both,count:FXKind.allCases.count)
        s.routes![d] = .b
        s.selected[d]=slot
        for (k,v) in zip(keys,row){s.parameters[FXState.offset(k)]=v}
        return beforeResonate(s,29-keys.count+row.count)
    }
    func recall(_ s:FXState){
        var m=p.snapshot
        m.workingFX=s
        // A Q/R copy may be re-saved without being heard on first launch.
        for _ in 0..<2{m=try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(m))}
        p.apply(m)
    }
    let prior=[
        [100,27,50,50,0],[94,6,12,60,1],[104,22,87,30,2],[93,5,32,53,3],
        [100,46,72,44,4],[94,17,38,66,5],[92,19,43,65,6],[99,10,40,59,7]
    ]
    let amounts=[66,86,82,88,88,95,88,96]
    let colored=prior.indices.map{prior[$0]+[amounts[$0]]}
    precondition(fx.factory.map{Array($0.prefix(6))}==colored)
    func preservedRow(_ row:[Int])->[Int]{
        let six=row+Array(repeating:0,count:6-row.count)
        return six+[six[4]]
    }
    for sounds in [previous,prior,colored] {
        var old=beforeResonate(FXBank())
        old.saved[d]=sounds+[[],[]]
        for i in sounds.indices {
            old.live=state(i,sounds[i])
            let bytes=try! JSONEncoder().encode(old)
            p.tones=FXBank.read(bytes)!
            let upgraded=p.tones
            precondition(FXBank.readPacked(bytes)==upgraded && p.currentFX(fx)==fx.factory[i])
            p.recallTone(fx,0)
            recall(old.live)
            precondition(p.tones==upgraded && p.route(fx) == .b && keys.map{p.pool.get($0)}==fx.factory[i])
            // Preview all seven values, including colour type, and restore the
            // exact live sound without editing the bank or changing its route.
            let target=(i+3)%8
            p.fxDigits=[FXDigit(code:18,slot:target)]
            p.focusTonePad(4,true)
            precondition(keys.map{p.pool.get($0)}==fx.factory[target] && p.performanceName(fx)==fx.labels[target])
            p.focusTonePad(4,false);p.clearToneDigits()
            precondition(keys.map{p.pool.get($0)}==fx.factory[i] && p.tones==upgraded)
        }
        old.saved[d][1][0]+=1
        old.names=[FXBank.nameKey(fx,2):"保留原声"]
        old.saved[d][3]=sounds[6]
        old.saved[d][8]=sounds[2];old.saved[d][9]=sounds[7]
        if sounds==colored {
            old.saved[d][1][5]=20
            old.saved[d][2][5]=0
            old.saved[d][8][5]=43
        }
        for i in [1,2,3,8,9] {
            old.live=state(i,old.saved[d][i])
            p.tones=FXBank.read(try! JSONEncoder().encode(old))!
            let preserved=p.tones
            let expected=preservedRow(old.saved[d][i])
            precondition(p.currentFX(fx)==expected && !p.toneDirty(fx))
            precondition(p.toneName(fx,2)=="保留原声" && p.toneName(fx,8)==(sounds==previous ? "偏暖":"远场"))
            recall(old.live)
            precondition(p.tones==preserved && p.pool.get(150)==expected[5] && p.pool.get(151)==expected[6])
        }
        // A working edit in an otherwise untouched slot must stay independent.
        var custom=sounds[4];custom[0]+=1
        if sounds==colored {custom[4]=3;custom[5]=20}
        recall(state(4,custom))
        precondition(p.currentFX(fx)==preservedRow(custom) && p.storedTone(fx,4)==fx.factory[4])
        if sounds==colored {
            let restored=FXBank.readPacked(try! JSONEncoder().encode(old))!
            precondition(restored.saved[d]==old.saved[d].map(preservedRow))
            precondition(p.pool.get(151)==3 && p.pool.get(150)==20)
        }
    }
    p.recallTone(fx,4)
    p.editFX(fx,5,20);p.editFX(fx,6,6)
    precondition(p.currentFX(fx)==prior[4]+[20,6] && p.toneName(fx,4)=="大厅")
    p.editFX(fx,4,5)
    precondition(p.pool.get(149)==5 && p.pool.get(150)==20 && p.pool.get(151)==6)
    p.editFX(fx,4,4)
    p.editFX(fx,5,0)
    precondition(p.pool.get(150)==0 && p.toneName(fx,4)=="大厅")
    var numeric=p.tones
    numeric.names=nil
    let muted=try! p.tones.packedData()
    precondition(FXBank.readPacked(muted)==numeric)
    p.editFX(fx,5,101)
    precondition(p.pool.get(150)==100 && p.storedTone(fx,4)[5]==100)
    var modern=p.tones
    modern.saved[d][4][5]=101
    precondition(FXBank.read(try! JSONEncoder().encode(modern))==nil)
    modern.saved[d][4]=previous[4]+[0,0,0]
    precondition(FXBank.read(try! JSONEncoder().encode(modern))==modern)
    modern.saved[d][4][4]=8
    precondition(FXBank.read(try! JSONEncoder().encode(modern))==nil)
    modern.saved[d][4]=fx.factory[4]
    modern.saved[d][4][6]=8
    precondition(FXBank.read(try! JSONEncoder().encode(modern))==nil)
    print("PASS: independent D space, colour type and amount, digits, four- to six-field banks, Q/R, edits, names and user slots")
}

private func checkResonanceKey(_ defaults:UserDefaults){
    defer{defaults.removeObject(forKey:FXBank.storage)}
    let p=Player(),fx=FXKind.resonate,z=fx.rawValue
    precondition(p.resonanceKeyLocked && p.tones.live.resonanceKey == [0,0])
    let factory=p.tones.saved
    p.editFX(fx,1,6);p.editFX(fx,2,2)
    for i in FXBank.slots {
        p.chooseTone(fx,i)
        precondition(p.pool.get(155)==6 && p.pool.get(156)==2 && p.tones.saved==factory)
    }
    // Legacy sessions omitted the unlocked field. Migrate the sounding
    // key instead of substituting the default or the selected preset.
    p.setResonanceKeyLocked(false)
    p.setFX(fx,1,8);p.setFX(fx,2,3)
    var legacy=try! JSONSerialization.jsonObject(with:JSONEncoder().encode(p.tones)) as! [String:Any]
    var live=legacy["live"] as! [String:Any]
    precondition(live["resonanceKey"] is NSNull)
    live.removeValue(forKey:"resonanceKey")
    legacy["live"]=live
    let bytes=try! JSONSerialization.data(withJSONObject:legacy)
    let migrated=FXBank.read(bytes)!
    precondition(migrated.live.resonanceKey == [8,3] && migrated.saved==factory)
    precondition(FXBank.readPacked(bytes)==migrated)
    p.tones.persist(defaults)
    let explicit=Player()
    explicit.restoreTones(defaults)
    precondition(!explicit.resonanceKeyLocked && explicit.tones==p.tones)
    print("PASS: Z lock on by default, F-sharp minor across ten tones, legacy live key and explicit unlock on reopen")
    precondition(!p.resonanceKeyLocked)
    p.chooseTone(fx,0)
    p.editFX(fx,1,6);p.editFX(fx,2,4)
    p.chooseTone(fx,1)
    p.editFX(fx,1,7);p.editFX(fx,2,3);p.editFX(fx,8,-1)
    p.chooseTone(fx,0)
    let before=p.tones
    p.setResonanceKeyLocked(true)
    for slot in FXBank.slots {
        p.chooseTone(fx,slot)
        var expected=before.saved[z][slot]
        expected[1]=6;expected[2]=4
        precondition(p.currentFX(fx)==expected && fx.keys.map{p.pool.get($0)}==expected)
        precondition(!p.toneDirty(fx) && p.tones.saved==before.saved)
    }
    p.chooseTone(fx,1)
    // A borrowed sound follows live key edits without affecting either slot.
    p.fxDigits=[FXDigit(code:29,slot:9,owners:[11])]
    p.syncPreviews()
    precondition(p.pool.get(154)==9 && p.pool.get(155)==6 && p.pool.get(156)==4)
    p.editFX(fx,1,11);p.editFX(fx,2,0)
    precondition(p.pool.get(154)==9 && p.pool.get(155)==11 && p.pool.get(156)==0)
    precondition(p.tones.saved==before.saved)
    p.editFX(fx,7,119)
    var saved=before.saved
    saved[z][1][7]=119
    precondition(p.tones.saved==saved && p.pool.get(161)==before.saved[z][9][7])
    p.fxDigit(29,false)
    precondition(p.pool.get(154)==1 && p.pool.get(155)==11 && p.pool.get(156)==0)
    precondition(p.pool.get(161)==119 && p.pool.get(164) == -1 && !p.toneDirty(fx))
    let locked=p.tones,snapshot=p.snapshot
    precondition(FXBank.readPacked(try! locked.packedData())==locked)
    locked.persist(defaults)
    let next=Player()
    next.restoreTones(defaults)
    precondition(next.tones==locked && next.resonanceKeyLocked)
    precondition(next.pool.get(155)==11 && next.pool.get(156)==0)
    next.setResonanceKeyLocked(false)
    precondition(next.currentFX(fx)==saved[z][1] && next.pool.get(155)==7 && next.pool.get(156)==3)
    next.apply(try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(snapshot)))
    precondition(next.tones==locked && next.pool.get(155)==11 && next.pool.get(156)==0)
    next.saveTone(fx,0,defaults:defaults)
    var copy=saved[z][1];copy[1]=6;copy[2]=4
    precondition(next.pool.get(155)==11 && next.pool.get(156)==0 && next.storedTone(fx,0)==copy)
    next.setResonanceKeyLocked(false)
    precondition(next.currentFX(fx)==copy && fx.keys.map{next.pool.get($0)}==copy)
    for key in [[],[1],[1,2,3],[-1,0],[12,0],[11,6],[0,-1]] {
        var bad=locked; bad.live.resonanceKey=key
        let data=try! JSONEncoder().encode(bad)
        precondition(!bad.valid && FXBank.read(data)==nil && FXBank.readPacked(data)==nil)
    }
    print("PASS: Z key lock, ten slots, borrowed tone, live edits, unlock, Q/R, overwrite, persistence and validation")
}

private func checkOctaveUpgrade(_ defaults:UserDefaults){
    defer{defaults.removeObject(forKey:FXBank.storage)}
    let fx=FXKind.resonate,z=fx.rawValue
    let p=Player()
    p.chooseTone(fx,0);p.editFX(fx,0,6);p.editFX(fx,1,6);p.editFX(fx,4,3);p.editFX(fx,7,100)
    p.chooseTone(fx,9);p.editFX(fx,7,93);p.renameTone(fx,9,"演奏",defaults:defaults)
    p.setFX(fx,7,68) // Working copy differs from the edited preset.
    for withRoute in [false,true] {
        if withRoute {p.setRoute(fx,.b)}
        let expected=p.tones
        var legacy=expected
        legacy.live.parameters.removeLast()
        legacy.saved[z]=legacy.saved[z].map{Array($0.dropLast())}
        let data=try! JSONEncoder().encode(legacy)
        precondition(FXBank.read(data)==expected)
        var packed=expected;packed.names=nil
        precondition(FXBank.readPacked(data)==packed)
        defaults.set(data,forKey:FXBank.storage)
        let next=Player()
        next.restoreTones(defaults)
        precondition(next.tones==expected && next.toneName(fx,9)=="演奏" && next.toneDirty(fx))
        precondition(next.pool.get(161)==68 && next.pool.get(164)==0 && next.pool.get(163)==0)
        precondition(next.pool.get(162)==(withRoute ? 2:3) && next.storedTone(fx,0)[4]==3)
        next.editFX(fx,7,150);next.editFX(fx,8,-2)
        let current=next.tones
        precondition(FXBank.read(try! JSONEncoder().encode(current))==current)
        var snapshot=p.snapshot;snapshot.workingFX=legacy.live
        for _ in 0..<2{snapshot=try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(snapshot))}
        next.apply(snapshot)
        precondition(next.tones.live==expected.live && next.tones.saved==current.saved)
        precondition(next.pool.get(164)==0 && next.pool.get(161)==68)
        next.recallTone(fx,9)
        precondition(next.pool.get(164) == -2 && next.pool.get(161)==150)

        func reject(_ bank:FXBank){
            let bytes=try! JSONEncoder().encode(bank)
            precondition(FXBank.read(bytes)==nil && FXBank.readPacked(bytes)==nil)
        }
        var bad=legacy;bad.saved[z][2].append(0);reject(bad)
        bad=legacy;bad.saved[z][0][7]=101;reject(bad)
        bad=legacy;bad.live.parameters[38]=101;reject(bad)
        bad=expected;bad.saved[z][4].removeLast();reject(bad)
        bad=expected;bad.live.parameters.removeLast();reject(bad)
        bad=expected;bad.live.parameters[39]=3;reject(bad)
    }
    print("PASS: 0.5.26–27 Z banks, packed tones and Q/R retain names, routes, dirty live copy, span and level with octave zero")
}

private func checkResonateTones(_ defaults:UserDefaults){
    defer{defaults.removeObject(forKey:FXBank.storage)}
    let fx=FXKind.resonate,h=fx.rawValue,keys=fx.keys
    precondition(FXKind.allCases.prefix(10).map{$0.routeKey}==Array(137...146))
    precondition(h==10 && fx.key=="Z" && fx.title=="共振" && fx.routeKey==162)
    precondition(keys==Array(154...161)+[164] && keys.map(FXState.offset)==Array(31...39))
    precondition(fx.labels==["弹拨","低音","铜钟","竖琴","和弦","倒吸","点阵","弦乐","问答","失控"])
    precondition(fx.factory.map{$0[0]}==Array(0...9))
    precondition(fx.factory[0]==[0,0,0,75,2,2,0,60,0] && keys.map{Int(sprout_fx_default(Int32($0)))}==fx.factory[0])
    let bounds=[0...9,0...11,0...5,0...100,1...3,0...3,0...4,0...150,-2...2]
    precondition(keys.indices.map{fx.range($0)}==bounds)
    let p=Player()
    p.chooseTone(.echo,9);p.editFX(.echo,4,75);p.editFX(.echo,5,64)
    p.renameTone(.echo,9,"回声十",defaults:defaults)
    p.setFX(.echo,4,99) // Live E differs from its stored sound.
    for hasRoutes in [false,true] {
        if hasRoutes {p.setRoute(.echo,.b);p.setRoute(.space,.a)}
        let expected=p.tones,old=beforeResonate(expected)
        let bytes=try! JSONEncoder().encode(old)
        precondition(FXBank.read(bytes)==expected)
        var numeric=expected;numeric.names=nil
        precondition(FXBank.readPacked(bytes)==numeric)
        defaults.set(bytes,forKey:FXBank.storage)
        let next=Player()
        next.restoreTones(defaults)
        precondition(next.tones==expected && next.toneName(.echo,9)=="回声十" && next.toneDirty(.echo))
        precondition(next.route(fx) == .both && next.pool.get(162)==3 && next.pool.get(163)==0 && next.pool.get(147)==99)
        // Re-encode the pre-Z working copy before recall. It must not import
        // a newer route, replace the local Z edits, or open a live gate.
        var m=p.snapshot;m.workingFX=old.live
        for _ in 0..<2{m=try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(m))}
        next.chooseTone(fx,8);next.editFX(fx,1,11);next.setRoute(fx,.b)
        let saved=next.tones.saved
        next.apply(m)
        precondition(next.tones.live==expected.live && next.tones.saved==saved)
        precondition(keys.map{next.pool.get($0)}==fx.factory[0] && next.pool.get(162)==3 && next.pool.get(163)==0)
    }
    p.setResonanceKeyLocked(false)
    p.chooseTone(fx,9);p.setRoute(fx,.a)
    for (i,range) in bounds.enumerated(){
        for value in [range.lowerBound-1,range.upperBound+1] {
            p.editFX(fx,i,value)
            let limited=min(range.upperBound,max(range.lowerBound,value))
            precondition(p.pool.get(keys[i])==limited && p.storedTone(fx,9)[i]==limited)
            var broken=p.tones;broken.saved[h][9][i]=value
            precondition(FXBank.read(try! JSONEncoder().encode(broken))==nil)
        }
    }
    precondition(p.pool.get(147)==99 && p.pool.get(148)==64 && p.pool.get(162)==1 && p.pool.get(163)==0)
    p.renameTone(fx,9,"演出十",defaults:defaults)
    let current=p.tones
    var bad=current;bad.saved[h][9]=[]
    precondition(!bad.valid && FXBank.read(try! JSONEncoder().encode(bad))==nil)
    bad=current;bad.saved.removeLast()
    precondition(FXBank.read(try! JSONEncoder().encode(bad))==nil)
    bad=current;bad.live.parameters.removeLast()
    precondition(FXBank.read(try! JSONEncoder().encode(bad))==nil)
    let restored=Player()
    restored.restoreTones(defaults)
    precondition(restored.tones==current && restored.toneName(fx,9)=="演出十")
    precondition(keys.map{restored.pool.get($0)}==p.currentFX(fx) && restored.pool.get(162)==1)
    let snapshot=try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(p.snapshot))
    restored.recallTone(fx,1);restored.setRoute(fx,.b);restored.apply(snapshot)
    precondition(restored.tones==current && restored.pool.get(162)==1 && restored.pool.get(147)==99)
    print("PASS: Z ten factory slots, control bounds, independent E modulation, 0.5.25 bank and Q/R migration, edits and recovery")
}

func runToneChecks(){
    let id="SproutToneChecks."+UUID().uuidString
    let d=UserDefaults(suiteName:id)!
    defer{d.removePersistentDomain(forName:id)}
    checkPackagedTones(d)
    checkToneNames(d)
    checkToneOverwrite(d)
    checkEchoTones()
    checkSpaceTones()
    checkResonateTones(d)
    checkOctaveUpgrade(d)
    checkResonanceKey(d)
    // The bank may be present without a session, e.g. after an edit while
    // a new track is still loading. Some bus amounts live outside FXState.
    let buses=Player()
    buses.chooseTone(.room,5);buses.editFX(.room,0,41);buses.setRoute(.room,.a)
    buses.chooseTone(.compress,3);buses.editFX(.compress,0,53);buses.setRoute(.compress,.b)
    buses.tones.persist(d)
    let bankOnly=Player()
    bankOnly.restoreTones(d)
    precondition(bankOnly.tones==buses.tones && bankOnly.room2016==41 && bankOnly.glue==53)
    precondition(bankOnly.pool.get(Int(RoomKey))==41 && bankOnly.route(.room) == .a && bankOnly.route(.compress) == .b)
    print("PASS: standalone tone bank restores routed room and compression amounts")
    var oldBank=FXBank()
    let fv=FXKind.onward.rawValue
    var oldPedal=PedalBank()
    oldBank.revisedVoices=nil
    oldPedal.revisedVoices=nil
    for i in 1...7{
        oldBank.saved[fv][i]=PedalBank.legacyDefaults(i)
        oldPedal.voices[i]=PedalBank.legacyDefaults(i)
    }
    oldBank.saved[fv][4][0]=77;oldPedal.voices[4][0]=77
    oldBank.saved[fv][9]=oldBank.saved[fv][3]
    oldPedal.slot=6
    oldBank.live.selected[fv]=6
    oldBank.persist(d)
    let imported=Player()
    imported.restoreTones(d)
    var snap=imported.snapshot
    snap.pedal=oldPedal
    imported.apply(snap)
    for i in 1...7{
        let expected=i==4 ? oldPedal.voices[4]:PedalBank.defaults(i)
        precondition(imported.storedTone(.onward,i)==expected && imported.pedal.voices[i]==expected)
        precondition(PedalBank.defaults(i)[0]>50 && PedalBank.defaults(i)[30]==0)
    }
    precondition(imported.pedal.active==PedalBank.defaults(6) && imported.selectedTone(.onward)==6)
    precondition(imported.storedTone(.onward,0)==oldBank.saved[fv][0] && imported.storedTone(.onward,9)==oldBank.saved[fv][9])
    precondition(FXBank.read(try! JSONEncoder().encode(imported.tones))==imported.tones)
    print("PASS: F/V 2–8 upgraded in library and working copies, preserving user changes, 1 and 9–10")
    let p=Player()
    precondition(p.tones.valid && p.tones.saved.count==11)
    p.setResonanceKeyLocked(false) // Audit each factory sound in its own key.
    precondition(FXKind.allCases.flatMap{$0.keys}.filter{$0>=113}.sorted()==FXState.keys)
    // A pre-fill bank must map its original G rows to the new five patterns
    // without renumbering any parameter, route or stored user position.
    let fill=FXKind.reply
    precondition(fill.rawValue==1 && fill.title=="过门" && fill.key=="G" && fill.keys==[127,128,129])
    precondition(fill.range(0)==0...150 && fill.range(1)==25...150 && fill.range(2)==0...4)
    precondition(fill.factory==[[100,100,0],[70,55,0],[93,85,1],[90,90,2],[92,80,3],[94,110,4],[76,145,0],[115,52,2]])
    precondition(fill.labels==["默认","轻敲","连打","切分","留空","渐密","密集","重切分"])
    precondition(FXKind.fillPatterns==["自动","连打","切分","留空","渐密"])
    for (pattern,label) in FXKind.fillPatterns.enumerated() {
        precondition(fill.describe([101,99,pattern])==label)
    }
    precondition(fill.describe([104,64,0])=="稀疏" && fill.describe([104,125,0])=="密集")
    print("PASS: G fill names, five patterns, ranges, stable IDs and eight legacy numeric rows")
    for fx in FXKind.presetEffects {
        precondition(fx.labels.count==(fx == .resonate ? 10:8) && fx.labels.allSatisfy{ (2...(fx == .echo ? 8:4)).contains($0.count) })
        precondition(p.tones.saved[fx.rawValue].count==10)
        for i in fx.labels.indices {
            p.recallTone(fx,i)
            precondition(p.hasTone(fx,i) && p.currentFX(fx)==fx.factory[i])
            precondition(p.selectedTone(fx)==i && !p.toneDirty(fx) && p.toneName(fx,i)==fx.labels[i])
        }
        p.recallTone(fx,0)
    }
    precondition(p.room2016==59 && p.glue==100 && p.pedal.active[4]==457 && p.pedal.active[5]==8)
    precondition(p.tones.live.parameters==FXState().parameters)
    let priorEffects=FXKind.presetEffects.filter{$0 != .resonate}
    for fx in priorEffects {
        let before=p.currentFX(fx), range=fx.range(0)
        p.setFX(fx,0,before[0]==range.upperBound ? range.lowerBound:range.upperBound)
        let edit=p.currentFX(fx)
        for i in 8...9 {
            precondition(!p.hasTone(fx,i) && p.storedTone(fx,i).isEmpty)
            p.recallTone(fx,i)
            precondition(p.currentFX(fx)==edit && p.selectedTone(fx)==0 && p.toneDirty(fx))
        }
        p.saveTone(fx,7,defaults:d)
        precondition(!p.toneDirty(fx) && p.selectedTone(fx)==7)
        p.originalTone(fx);precondition(p.currentFX(fx)==fx.factory[7] && p.storedTone(fx,7)==edit)
        p.recallTone(fx,7)
    }
    // The previous eight-slot format can contain user edits in any position.
    var legacy=beforeResonate(p.tones)
    legacy.saved=legacy.saved.map{Array($0.prefix(8))}
    let u=FXKind.unison.rawValue
    legacy.saved[u]=Array(repeating:[105,70],count:8)
    legacy.live.selected[u]=5
    d.set(try! JSONEncoder().encode(legacy),forKey:"SproutFXBank1")
    let upgraded=Player()
    upgraded.restoreTones(d)
    precondition(upgraded.tones==p.tones)
    precondition(FXKind.presetEffects.count==9 && p.tones.saved[u].isEmpty)
    p.setFX(.unison,0,87);p.setFX(.unison,1,126);p.setRoute(.unison,.b)
    var prior=beforeResonate(p.tones)
    prior.saved[u]=Array(repeating:[88,124],count:10)
    prior.live.selected[u]=9
    precondition(FXBank.read(try! JSONEncoder().encode(prior))==p.tones)
    let live=p.tones
    for i in FXBank.slots {
        p.recallTone(.unison,i);p.originalTone(.unison);p.saveTone(.unison,i,defaults:d)
        precondition(!p.hasTone(.unison,i) && !p.toneDirty(.unison) && p.tones==live)
    }
    p.setRoute(.unison,.both)
    p.tones.live.routes=nil
    print("PASS: Quick Cook has no presets, migrates prior live values and route, preserves all other banks")
    for fx in priorEffects {
        let edit=p.currentFX(fx),previous=p.tones.saved
        p.saveTone(fx,8,defaults:d)
        precondition(p.hasTone(fx,8) && !p.hasTone(fx,9))
        p.recallTone(fx,0);p.saveTone(fx,9,defaults:d)
        precondition(p.storedTone(fx,8)==edit && p.storedTone(fx,9)==fx.factory[0])
        precondition(p.selectedTone(fx)==9 && !p.toneDirty(fx))
        p.recallTone(fx,8);p.originalTone(fx)
        precondition(p.currentFX(fx)==edit && p.selectedTone(fx)==8)
        for other in FXKind.allCases where other != fx {
            precondition(p.tones.saved[other.rawValue]==previous[other.rawValue])
        }
        p.recallTone(fx,9);p.setFX(fx,0,edit[0])
        precondition(p.toneDirty(fx) && p.storedTone(fx,9)==fx.factory[0])
    }
    for fx in FXKind.allCases {
        precondition(p.route(fx) == .both && p.pool.get(fx.routeKey)==3)
        let destination:FXRoute=fx == .resonate ? .both:(fx.rawValue%2==0 ? .a:.b)
        p.setRoute(fx,destination)
        precondition(p.route(fx)==destination && p.pool.get(fx.routeKey)==destination.rawValue)
    }
    p.tones.persist(d)
    let restored=Player()
    restored.restoreTones(d)
    restored.apply(try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(p.snapshot)))
    precondition(restored.tones==p.tones)
    for fx in priorEffects {
        precondition(restored.selectedTone(fx)==9 && restored.toneDirty(fx) && restored.currentFX(fx)==p.currentFX(fx))
        restored.recallTone(fx,9);precondition(restored.currentFX(fx)==fx.factory[0])
        restored.recallTone(fx,8);precondition(restored.currentFX(fx)==p.currentFX(fx))
        precondition(restored.route(fx)==p.route(fx) && restored.pool.get(fx.routeKey)==p.route(fx).rawValue)
        restored.saveTone(fx,9,defaults:d)
        precondition(restored.route(fx)==p.route(fx))
    }
    // Re-open a 0.4.36 bank with the earlier E length and the numbered C row.
    p.setFX(.space,5,0) // 0.4.36 had no colour on its hand-edited slot 10.
    var compat=beforeResonate(p.tones,24)
    let morph=FXKind.morph.rawValue,echo=FXKind.echo.rawValue
    compat.saved[morph]=Array(repeating:[3,100],count:10)
    compat.live.selected[morph]=7
    compat.saved[echo]=compat.saved[echo].map{Array($0.prefix(4))}
    for i in 1...6 {compat.saved[echo][i]=previousEcho[i]}
    let decoded=FXBank.read(try! JSONEncoder().encode(compat))
    precondition(decoded==p.tones && decoded?.live.parameters[24..<31]==[45,0,0,0,0,0,0])
    let edits=Player()
    for fx in priorEffects {
        edits.chooseTone(fx,0)
        precondition(edits.toneName(fx,0)=="默认")
        let original=edits.currentFX(fx)
        let value=original[0]==fx.range(0).lowerBound ? fx.range(0).upperBound:fx.range(0).lowerBound
        edits.editFX(fx,0,value)
        let modified=edits.currentFX(fx)
        precondition(original != modified && edits.storedTone(fx,0)==modified && edits.toneName(fx,0)=="默认")
        edits.chooseTone(fx,8)
        precondition(edits.currentFX(fx)==modified && edits.selectedTone(fx)==8)
        edits.editFX(fx,0,original[0])
        edits.chooseTone(fx,0)
        precondition(edits.currentFX(fx)==modified && edits.storedTone(fx,8)==original)
        edits.resetCurrentTone(fx)
        precondition(edits.currentFX(fx)==original && edits.storedTone(fx,0)==original)
    }
    edits.editFX(.echo,4,63);edits.editFX(.echo,5,94)
    edits.editFX(.morph,0,5);edits.editFX(.morph,1,75)
    edits.chooseTone(.morph,9)
    precondition(!edits.hasTone(.morph,9) && edits.currentFX(.morph)==[5,75])
    precondition(edits.pool.get(147)==63 && edits.pool.get(148)==94)
    edits.tones.persist(d)
    let resumed=Player()
    resumed.restoreTones(d)
    resumed.apply(try! JSONDecoder().decode(Memory.self,from:JSONEncoder().encode(edits.snapshot)))
    precondition(resumed.currentFX(.morph)==[5,75] && resumed.tones.saved[morph].isEmpty)
    precondition(resumed.pool.get(147)==63 && resumed.pool.get(148)==94 && resumed.tones==edits.tones)
    print("PASS: default names, direct C, auto-stored edits, blank copies, E modulation and 0.4.36 upgrade")
    for size in [6,8] {
        var old=PedalBank();old.voices=Array(old.voices.prefix(size));old.slot=size-1
        precondition(old.valid && old.expanded.valid && old.expanded.voices.count==10 && old.expanded.active==old.active)
    }
    var broken=p.tones;broken.saved[0][0]=[];precondition(!broken.valid)
    broken=p.tones;broken.saved[0][9]=[400,500];precondition(!broken.valid)
    broken=p.tones;broken.live.selected[2]=10;precondition(!broken.valid)
    broken=p.tones;broken.live.routes=[.b];precondition(!broken.valid)
    print("PASS: per-effect routing independent of tone save and recall, persisted across sessions")
    print("PASS: 9 independent effect banks, 74 factory tones + 16 blank slots, edits, persistence, six/eight-slot migration and validation")
}
