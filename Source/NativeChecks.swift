import Foundation

// Only exercise installed recordings. No downloads, output device or test tones.
func runNativeChecks() {
    let fm=FileManager.default
    let booth=World.boothGroups.flatMap{$0.1}
    let field=World.fieldGroups.flatMap{$0.1}.filter{
        $0.url.isFileURL && fm.isReadableFile(atPath:$0.url.path)
    }

    // Verify all 15 main sections on a complete installation, and precisely
    // the available subset on machines with missing previews or no decoder.
    let root=World.packs.appendingPathComponent("Drum Booth/Ableton Folder Info/Previews/MIDI Clips")
    let sets=[
        ("5_4 177 bpm Straight Five Rock",5,4,177,4),
        ("7_8 84 bpm Straight Seven Rock",7,8,84,4),
        ("7_8 190 bpm Simple Seven",7,8,190,8)
    ]
    var expected=Set<String>()
    for (folder,num,den,bpm,bars) in sets where World.decoder != nil {
        let dir=root.appendingPathComponent(folder)
        let names=(try? fm.contentsOfDirectory(atPath:dir.path)) ?? []
        for name in names where name.hasSuffix(".alc.ogg") && name.range(of:" 0[2-6] ",options:.regularExpression) != nil {
            let path=dir.appendingPathComponent(name).path
            guard fm.isReadableFile(atPath:path) else{continue}
            expected.insert(path)
            guard let grid=booth.first(where:{$0.url.path==path})?.native else{
                preconditionFailure("Missing Drum Booth section: \(name)")
            }
            precondition(grid.numerator==num && grid.denominator==den &&
                         grid.bpm==Double(bpm) && grid.bars==bars,name)
        }
    }
    precondition(booth.count==expected.count && Set(booth.map{$0.url.path})==expected)

    func check(_ item:Groove) {
        let name=item.url.lastPathComponent
        let bank=Bank.read([item.url])
        guard let grid=item.native,bank.skipped==0,let sample=bank.files.first,
              let decoded=sample.native else{preconditionFailure("Native decode: \(name)")}
        precondition(decoded.numerator==grid.numerator && decoded.denominator==grid.denominator &&
                     decoded.bars==grid.bars && decoded.bpm==grid.bpm,name)
        let unit=16/grid.denominator,bar=grid.numerator*unit,steps=bar*grid.bars
        precondition(grid.stepsPerBar==bar && steps>0,name)
        let seconds=Double(steps)*15/grid.bpm
        let tolerance=item.url.pathExtension=="ogg" ? 0.005:0.051
        precondition(abs(sample.duration-seconds)<tolerance,name)

        let p=Pool(bank.files,.auto),player=Player()
        player.install(bank,p,.auto,true,preset:item)
        precondition(p.kind == .loop && p.sourceBar==bar && p.sourceUnit==unit,name)
        precondition(p.barSize==bar && p.cycle==steps && p.ranges.count==steps,name)
        precondition(player.meter == .recorded && player.activeMeter == .recorded,name)
        precondition(player.values==[100,0,0,0] && player.profile==0,name)
        precondition(player.meterText==grid.fraction && player.gridBeats==grid.numerator && player.activeUnit==unit,name)
        if grid.denominator==8 {precondition(player.followMeter.unit==2,name)}
        let tempo10=Int((p.bpm*10).rounded())
        precondition(player.bpm==Double(tempo10)/10 && p.get(0)==tempo10,name)
        precondition(abs(p.bpm-grid.bpm)<0.051 || abs(p.bpm-Double(steps)*15/sample.duration)<0.051,name)

        // Observe every source selection and the wrap, away from fractional
        // frame boundaries. Save one bar for a dry comparison against A.
        let span=720000/player.bpm
        var l=[Float](repeating:0,count:Int(ceil(span))+1),r=l
        var dryL=[Float](),dryR=[Float](),cursor=0
        sprout_reset(p.core)
        for i in 0...steps {
            let end=Int((Double(i)+0.5)*span),n=end-cursor
            sprout_run(p.core,Int32(n),&l,&r)
            precondition(p.get(9)==i%steps && p.get(10)==i%steps,name)
            if i<=bar {
                let keep=min(n,Int(Double(bar)*span)-cursor)
                dryL.append(contentsOf:l.prefix(keep))
                dryR.append(contentsOf:r.prefix(keep))
            }
            cursor=end
        }
        let clock=sprout_live_clock(p.core)
        precondition(Int(clock.bar)==bar && abs(clock.stepSeconds-15/player.bpm)<1e-8,name)
        precondition(dryL.contains{abs($0)>0.0001} || dryR.contains{abs($0)>0.0001},name)
        player.original(true)
        sprout_reset(p.core)
        var a=[Float](repeating:0,count:dryL.count),b=a
        sprout_run(p.core,Int32(a.count),&a,&b)
        precondition(p.get(13)==1 && a==dryL && b==dryR,"Unexpected re-accent: \(name)")
    }
    let latin=World.latinGroups.flatMap{$0.1}
    let lion=ChinaBank.all
    if fm.isReadableFile(atPath:"Lion/792544_3_64_1743.wav"){precondition(lion.count>=7)}
    if fm.isReadableFile(atPath:"Latin/Index.json"){precondition(latin.count==13)}
    if fm.isReadableFile(atPath:"NativeOdd/17884.mp3"){precondition(field.count==8)}
    for item in booth+field+latin+lion {autoreleasepool{check(item)}}
    if let latinFirst=latin.first,let meter=latinFirst.native {
        let p=Player()
        func loaded(){
            let till=Date().addingTimeInterval(9)
            while p.busy && Date()<till {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
            precondition(!p.busy && p.ready)
        }
        p.choose(latinFirst);loaded()
        precondition(p.browsing.count==latin.count && p.worldIndex==0)
        p.profile=23
        let snap=p.snapshot
        p.profile=0;p.apply(snap)
        precondition(p.profile==23 && p.pool.get(15)==23 && snap.feel=="原奏强调")
        if let s=p.bank.files.first,let recipe=CookRecipe.detect(s,bpm:p.bpm,beats:5,unit:2),
           let mix=recipe.makePool(p.bank.files,baseBar:p.pool.sourceBar,voice:nil){
            p.installRecipe(recipe,mix)
            p.bpm=100.8;p.meter = .six8
            p.choose(latinFirst);loaded()
            precondition(!p.cookActive && p.cookSlot != nil && p.bpm==meter.bpm && p.meter == .recorded)
            p.lockTempo=true;p.setBPM(104.2);p.stepWorld(1);loaded()
            precondition(p.bpm==104.2 && !p.cookActive && p.worldIndex==1)
            p.lockTempo=false
            p.stepWorld(-1);loaded()
            precondition(p.bpm==meter.bpm && p.pool.get(0)==Int((meter.bpm*10).rounded()))
            if let other=World.direct.first{
                p.swapCook();p.setBPM(103.3)
                p.choose(other);loaded()
                precondition(p.cookActive && p.bpm==Double(other.tempo)! && p.pool.get(0)==Int((p.bpm*10).rounded()))
                p.swapCook()
            }
            print("PASS: Quick Cook retained, original meter and unlocked BPM restored")
        }
        if let first=lion.first{
            p.choose(first);loaded()
            precondition(p.browsing.count==lion.count && p.worldIndex==0)
        }
    }
    print("Native recordings checked: Drum Booth \(booth.count), field \(field.count), Latin \(latin.count), Lion \(lion.count)")
}
