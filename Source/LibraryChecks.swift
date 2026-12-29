import Foundation

enum LibraryChecks {
    static func run(){
        let index=LibraryIndex.shared,rows=index.entries
        let originals=rows.filter{$0.groove.regionalMeter==nil}
        let variants=rows.filter{$0.groove.regionalMeter != nil}
        precondition(originals.count>=15 && variants.count==21)
        precondition(Set(rows.map(\.id)).count==rows.count)
        precondition(Set(originals.map(\.name)).count==originals.count)
        precondition(Set(originals.map{$0.groove.url.path}).count==originals.count)
        for row in rows{
            precondition(!row.name.isEmpty && row.name.range(of:"[·•/]",options:.regularExpression)==nil,row.name)
            precondition(row.name.unicodeScalars.allSatisfy{!$0.properties.isEmojiPresentation})
            precondition(row.name==index.name(for:row.groove) && row.id==row.groove.id,row.name)
            precondition(index.filter(row.name).contains{$0.id==row.id})
        }
        let counts=index.categories.map{kind in index.filter("",category:kind).count}
        precondition(counts.reduce(0,+)==rows.count)
        print("PASS: \(originals.count) distinct files, \(variants.count) meter variations, single original titles. \(counts)")
        precondition(index.areas.map{index.filter("",region:$0.id).count}.reduce(0,+)==rows.count)
        for area in index.areas {
            let group=index.filter("",region:area.id)
            precondition(!group.isEmpty && group.allSatisfy{$0.area==area.id})
            for place in area.places {
                let exact=index.filter("",region:place)
                precondition(!exact.isEmpty && exact.allSatisfy{$0.region==place && $0.area==area.id})
            }
        }
        if !index.filter("Semba").isEmpty {
            let records=index.filter("semba 100",category:.bands,region:"安哥拉")
            precondition(Set(records.map(\.name))==["Perc Semba","Semba Percussion"])
            precondition(index.filter("森巴",region:"非洲").map(\.id)==records.map(\.id))
            precondition(index.filter("semba",region:"巴西").isEmpty)
        }
        precondition(index.filter("Daf 7/8",category:.hands,region:"西亚").count==2)
        precondition(index.filter("土耳其",region:"亚洲",meter:"7/8").filter{$0.groove.regionalMeter==nil}.count==5)
        precondition(index.filter("达夫",region:"西亚",meter:"5/8").first?.name=="Daf")
        precondition(index.filter("香港",category:.bands,region:"中国香港").count>=7)
        precondition(index.filter("醒狮",region:"非洲").allSatisfy{$0.groove.regionalMeter != nil})
        precondition(index.filter("Mozambique").filter{$0.groove.group.hasPrefix("拉丁实录")}.allSatisfy{$0.region=="古巴"})
        print("PASS: geographic groups, local variants, original names, aliases and combined filters",index.areas.map{[$0.id]+$0.places})
        precondition(index.filter("Daf 5/8").filter{$0.groove.regionalMeter==nil}.count==1)
        precondition(index.filter("醒狮").count>=7)
        precondition(index.filter("醒狮",meter:"7/8").allSatisfy{$0.groove.regionalMeter != nil})
        precondition(index.filter("锣鼓交替 169bpm").filter{$0.groove.regionalMeter==nil}.count==1)
        for format in index.meters{
            if format=="奇数拍"{continue}
            let found=index.filter(format)
            precondition(!found.isEmpty && found.map(\.id)==index.filter("",meter:format).map(\.id))
        }
        for alias in World.regions where alias.regionalMeter == .recorded {
            precondition(originals.filter{$0.id==alias.url.path && $0.region==alias.libraryRegion}.count==1)
            precondition(index.name(for:alias)==originals.first{$0.id==alias.url.path}?.name)
        }
        checkRegionalRows(index,originals,variants)
        for row in rows{
            if let note=row.groove.technique {
                precondition(!note.isEmpty && !row.name.contains(note))
                precondition(index.filter(note).contains{$0.id==row.id})
            }
        }
        precondition(index.filter("奇数拍").count==index.filter("",meter:"奇数拍").count)
        precondition(index.filter("新疆 3+2+2").count==1)
        precondition(index.filter("Daf").filter{$0.groove.technique != nil}.isEmpty)
        print("PASS: optional technique hints",rows.compactMap{$0.groove.technique}.count,"odd",index.filter("",meter:"奇数拍").count)
        if Factory.isolatedTest {precondition(Factory.drum==nil)}
        do {
            // Audition through the same path as a row tap: this configures
            // tempo, density, monitor volume and track gain before rendering.
            let player=Player()
            for row in variants {
                player.choose(row.groove)
                let end=Date().addingTimeInterval(18)
                while player.busy && Date()<end{RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
                let pool=player.pool,plan=row.groove.arrangedMeter!
                precondition(!player.busy && player.ready && player.worldItem?.id==row.id && player.activeMeter==plan,row.name)
                precondition(abs(player.bpm-row.rate)<0.15,row.name)
                sprout_reset(pool.core)
                precondition(!pool.ranges.isEmpty && pool.barSize==plan.steps && pool.takeSteps%plan.steps==0)
                var l=[Float](repeating:0,count:512),r=l,peak:Float=0
                for _ in 0..<200{
                    sprout_run(pool.core,512,&l,&r)
                    for j in l.indices{
                        precondition(l[j].isFinite && r[j].isFinite)
                        peak=max(peak,abs(l[j]),abs(r[j]))
                    }
                }
                print("Audition",row.name,plan.title,player.bpm,peak)
                precondition(peak>0.0001 && peak<=1,row.name)
            }
            print("PASS: all 21 standalone arrangements have their own working bar and finite audio")
        }
        let rates=index.filter("",order:.slow).map(\.rate).filter{$0>0}
        precondition(rates.sorted()==rates && Array(rates.reversed())==index.filter("",order:.fast).map(\.rate).filter{$0>0})
        print("PASS: original titles, legacy meter aliases, exact meter, tempo, combined and sorted search")
        let suite="OOF.catalog."+UUID().uuidString,prefs=UserDefaults(suiteName:suite)!
        defer{prefs.removePersistentDomain(forName:suite)}
        let p=Player()
        if Factory.isolatedTest{
            precondition(LocalRoom.shared != nil && Set(["2/2","3/4","5/4","5/8","6/8","7/8","9/8","11/8","13/8","15/8","4/4"]).isSubset(of:Set(index.meters)))
            precondition(Set(Feel.list.map{$0.gain}).count==GrooveStyle.allCases.count)
            print("Portable",Factory.isolatedTest,World.direct.count,World.latin.count,World.apple.count,World.decoder as Any,Feel.list.count,PlaybackProjects.firstName)

            precondition(originals.filter{$0.region=="中国香港"}.count==7 && originals.filter{$0.region=="土耳其"}.count==5 && originals.filter{$0.region=="西亚"}.count==3)
            precondition(originals.count==15 && rows.count==36 && World.direct.isEmpty && World.latin.isEmpty && World.apple.isEmpty && World.decoder==nil)
            precondition(Feel.list.count==46 && !Factory.canMigrate(.standard))
            precondition(PlaybackProjects.firstName=="广州过年" && PlaybackProject.first == .portableFirst)
            for row in originals{
                let bank=Bank.read([row.groove.url])
                print(row.name, row.groove.url.lastPathComponent,bank.skipped,bank.files.first?.n ?? -1)
                precondition(bank.skipped==0 && bank.files.count==1,row.groove.url.lastPathComponent)
                let pool=Pool(bank.files,.auto)
                precondition(pool.sourceFraction==row.meter && !pool.ranges.isEmpty && pool.get(29)==0,row.name)
            }
            print("PASS: clean install without Live, Logic, caches or FFmpeg decodes and slices all 15 bundled recordings")
        }
        p.projects.slots[0] = .portableFirst
        p.recallProject(0,defaults:prefs)
        let until=Date().addingTimeInterval(18)
        while p.busy && Date()<until {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
        precondition(p.ready && !p.playing && p.layerB.ready && PlaybackProject.capture(p) == .portableFirst)
        precondition(index.name(for:PlaybackProject.portableFirst.a,player:p)=="锣鼓交替")
        precondition(index.name(for:PlaybackProject.portableFirst.b!,player:p)=="醒狮鼓钹")
        precondition(p.saveProject(2,name:"测试",defaults:prefs))
        var restored=PlaybackProjects()
        restored.restore(prefs)
        var savedFirst = PlaybackProject.portableFirst; savedFirst.quickAudio = ""; savedFirst.songKey=SongKey(p)
        precondition(restored.slots[2] == savedFirst && restored.name(at:2)=="测试")
        var l=[Float](repeating:0,count:256),r=l,gain:Float=0
        p.syncTracks();sprout_reset(p.pool.core)
        for _ in 0..<512{
            sprout_run(p.pool.core,256,&l,&r)
            for i in l.indices{precondition(l[i].isFinite && r[i].isFinite);gain=max(gain,abs(l[i]),abs(r[i]))}
        }
        precondition(gain>0.001)
        print("PASS: portable first project, two named decks, offline render, rename and save")
        checkRegionalPlayback(index,p,prefs)
        checkNavigation(index)
        checkSpiritual(index)
        checkFocus(originals,prefs)
    }

    private static func checkSpiritual(_ index:LibraryIndex){
        let retired:Set<String>=["Singing Bowl","Breathless Harp","Upright Funk Bass 01","Jazz Hustle Sax 01","Jazz Hustle Sax 02","Jazz Hustle Flute 01"]
        precondition(!index.categories.contains{$0.rawValue=="乐器"})
        precondition(index.entries.allSatisfy{!retired.contains($0.groove.title)})
        precondition(World.all.allSatisfy{!retired.contains($0.title)})
        for name in retired{precondition(index.filter(name).isEmpty)}
        let legacy=World.files.values.filter{retired.contains($0.title)}
        for file in legacy {
            let p=Player()
            let bank=Bank.read([file.url])
            precondition(bank.skipped==0 && !bank.files.isEmpty)
            p.install(bank,Pool(bank.files,.auto),.auto,true)
            let saved=ProjectTrack.capture(p)
            precondition(saved.urls(p)==[file.url] && p.browsing.allSatisfy{!retired.contains($0.title)})
            if file.title=="Singing Bowl"{
                precondition(saved.paths==["@direct/Singing Bowl D.aif"] && p.pool.bpm==75)
            }
        }
        print("PASS: removed pitched category and six catalogue entries; legacy files still resolve",legacy.count)
        let installed=index.filter("Splice",category:.kits)
        precondition(installed.count==World.signature.count)
        for row in installed {
            precondition(row.groove.source==SignatureDrums.source && row.groove.spiritualPick != nil)
            precondition(index.filter(row.groove.group).contains{$0.id==row.id})
            let bank=Bank.read([row.groove.url])
            let p=Player()
            p.install(bank,Pool(bank.files,.auto),.auto,true)
            let saved=ProjectTrack.capture(p)
            precondition(p.isLoop && p.bpm==row.rate && p.pool.sourceFraction==row.meter)
            precondition(saved.paths.first?.hasPrefix("@signature/")==true && saved.urls(p)==[row.groove.url])
        }
        if ProcessInfo.processInfo.environment["OOF_TEST_SIGNATURE"] != nil && !Factory.isolatedTest {
            precondition(installed.count==8 && installed.filter{$0.meter=="3/4"}.map(\.name)==["Bishshih"])
            precondition(index.filter("pastime").count==4 && index.filter("shapes").count==4)
        }
        print("PASS: local Splice drum loops only, native bar grids and project references",installed.count)
        let rows=LibraryFilter(query:"灵性爵士").rows
        precondition(rows.map(\.id)==index.filter("Spiritual Jazz").map(\.id))
        precondition(rows.map(\.id)==index.entries.filter{$0.groove.spiritualPick != nil}.map(\.id))
        precondition(rows.allSatisfy{!$0.help.contains("推荐风格")})
        if Factory.isolatedTest {
            precondition(rows.isEmpty)
            print("PASS: no local jazz packs, no unavailable rows")
            return
        }
        for term in ["香港","醒狮","锣鼓"] {
            precondition(!index.filter(term).contains{$0.groove.title=="Singing Bowl"})
        }
        let styles = JazzFeel.spiritual
        precondition(styles.map(\.rawValue)==[28,29,30])
        precondition(SpiritualShelf.picks.count==18+SignatureDrums.picks.count && styles.map(\.title)==SpiritualShelf.allCases.dropFirst().map(\.rawValue))
        var loaded=0
        for style in styles {
            let shelf=SpiritualShelf(rawValue:style.title)!
            let filter=LibraryFilter(query:style.title)
            let list=filter.rows
            precondition(list.map(\.id)==rows.filter{$0.groove.spiritualPick==shelf}.map(\.id))
            let lane=Player()
            lane.profile=style.rawValue
            for row in list {
                lane.selectLibrary(row,second:false,filter:filter)
                let end=Date().addingTimeInterval(20)
                while lane.busy && Date()<end {RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
                precondition(lane.ready && !lane.busy && lane.worldItem?.libraryID==row.id && !lane.playing,row.name)
                precondition(lane.profile==style.rawValue && lane.pool.get(15)==style.rawValue,row.name)
                precondition(lane.isLoop && abs(lane.bpm-row.rate)<0.16 && lane.pool.sourceFraction==row.meter,row.name)
                lane.values=[100,24,85,10]
                sprout_reset(lane.pool.core)
                var left=[Float](repeating:0,count:512),right=left,peak:Float=0
                let size=Int(ceil(720000/row.rate*Double(lane.pool.cycle)))
                for _ in stride(from:0,to:size,by:512) {
                    sprout_run(lane.pool.core,512,&left,&right)
                    for i in 0..<512 {
                        precondition(left[i].isFinite && right[i].isFinite,row.name)
                        peak=max(peak,abs(left[i]),abs(right[i]))
                    }
                }
                precondition(peak>0.0001 && peak<=1,row.name)
                print("Jazz audition",shelf.rawValue,row.name,row.meter,row.rate,peak)
                loaded+=1
            }
            if list.count>1 {
                lane.stepLibrary(1,second:false)
                let end=Date().addingTimeInterval(20)
                while lane.busy && Date()<end {RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
                precondition(!lane.busy && lane.worldItem?.libraryID==list[0].id && lane.profile==style.rawValue)
            }
        }
        precondition(loaded==rows.count && rows.count<=18+World.signature.count)
        print("PASS: \(loaded) Spiritual Jazz picks, names, decoded audio, native grids, arrows, independent flavor")
    }

    private static func checkFocus(_ originals:[LibraryEntry],_ defaults:UserDefaults){
        for row in originals where ["Tabla and Dholak","Big Maracas 05"].contains(row.name){
            let bank=Bank.read([row.groove.url])
            let a=Player(),b=a.layerB
            a.install(bank,Pool(bank.files,.auto),.auto,true)
            b.install(bank,Pool(bank.files,.auto,secondary:true),.auto,true)
            guard a.pool.focusBand != 0 else{continue} // alternate local recordings may differ
            precondition(a.focusOn && b.focusOn)
            b.setFocus(false)
            precondition(!a.focusOn && !b.focusOn)
            a.persist(defaults)
            let saved=Player()
            saved.reopen(defaults)
            let end=Date().addingTimeInterval(20)
            while saved.busy && Date()<end{RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
            precondition(saved.ready && saved.layerB.ready && saved.pool.focusBand==a.pool.focusBand)
            precondition(!saved.focusOn && !saved.layerB.focusOn)
            saved.setFocus(true)
            precondition(saved.focusOn && saved.layerB.focusOn)
            var unlisted=bank.files[0];unlisted.catalogue=false
            precondition(Pool([unlisted],.auto).focusBand==0)
            print("PASS: catalogue focus, linked bypass on identical takes, reopen and private import isolation",row.name)
        }
    }

    private static func checkNavigation(_ index:LibraryIndex){
        let rows=index.entries,first=rows.first!,last=rows.last!
        func expect(_ root:Player,_ row:LibraryEntry,second:Bool=false){
            let end=Date().addingTimeInterval(18)
            while root.busy && Date()<end{RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
            let lane=second ? root.layerB:root
            precondition(!root.busy && !lane.busy && lane.ready && root.editB==second,root.notice)
            precondition(lane.worldItem?.libraryID==row.id,row.name)
            if let meter=row.groove.arrangedMeter{precondition(lane.activeMeter==meter,row.name)}
        }
        let a=Player(),backward=Player()
        a.stepLibrary(1,second:true)
        precondition(!a.busy && !a.ready && !a.editB)
        backward.stepLibrary(-1,second:false);expect(backward,last)
        a.stepLibrary(1,second:false);expect(a,first)
        a.stepSelected(-1);expect(a,last)
        a.stepSelected(1);expect(a,first)
        a.dubArmed=true;a.stepLibrary(-1,second:true);a.dubArmed=false
        precondition(!a.busy && !a.editB)
        a.cooking = .listening;a.stepSelected(1);a.cooking = .idle
        precondition(!a.busy && a.worldItem?.libraryID==first.id)
        a.stepLibrary(-1,second:true)
        a.stepLibrary(1,second:false) // Another click during the pending B load must be ignored.
        expect(a,last,second:true)
        precondition(a.worldItem?.libraryID==first.id)

        let x=index.filter("",region:"新疆",meter:"奇数拍"),b=index.filter("",region:"保加利亚")
        precondition(x[0].id != x[1].id && x[0].groove.url==x[1].groove.url)
        a.selectLibrary(x[0],second:false,filter:LibraryFilter(region:"新疆",meter:"奇数拍"))
        expect(a,x[0])
        a.selectLibrary(b[0],second:true,filter:LibraryFilter(region:"保加利亚"))
        expect(a,b[0],second:true)
        a.stepLibrary(1,second:false);expect(a,x[1])
        a.stepSelected(1);expect(a,x[2])
        a.stepSelected(1);expect(a,x[0])
        precondition(a.layerB.worldItem?.libraryID==b[0].id)
        a.stepLibrary(-1,second:true);expect(a,b.last!,second:true)
        a.stepSelected(1);expect(a,b[0],second:true)
        precondition(a.worldItem?.libraryID==x[0].id)

        // A single search hit should not trap the arrows on one preset.
        a.selectLibrary(x[1],second:false,filter:LibraryFilter(region:"新疆",meter:"7/8"))
        expect(a,x[1])
        let position=rows.firstIndex{$0.id==x[1].id}!
        a.stepSelected(1);expect(a,rows[(position+1)%rows.count])
        print("PASS: waveform arrows, keyboard, loading guards, independent filters and wraparound")
    }

    private static func checkRegionalRows(_ index:LibraryIndex,_ originals:[LibraryEntry],_ variants:[LibraryEntry]){
        let ids=Set(variants.map(\.id))
        precondition(ids==Set(World.regions.filter{$0.regionalMeter != .recorded}.map(\.id)))
        for row in variants {
            guard let meter=row.groove.regionalMeter else{preconditionFailure(row.name)}
            precondition(meter != .recorded && row.meter==meter.fraction,row.name)
            precondition(originals.contains{$0.id==row.groove.url.path},row.name)
            precondition(index.filter("",region:row.region,meter:row.meter).contains{$0.id==row.id},row.name)
        }
        let bulgaria=index.filter("",region:"保加利亚")
        let xinjiang=index.filter("",region:"新疆")
        precondition(bulgaria.count==7 && xinjiang.count==4)
        precondition(Set(bulgaria.map(\.meter))==["5/8","7/8","9/8","11/8","13/8","15/8"])
        precondition(Set(xinjiang.map(\.meter))==["4/4","5/8","7/8","9/8"])
        precondition(index.filter("Kopanitsa 11/8",region:"欧洲").count==1)
        precondition(index.filter("新疆 7/8",region:"亚洲").count==1)
        precondition(index.filter("",region:"土耳其",meter:"9/8").filter{ids.contains($0.id)}.count==3)
        let odd=index.filter("",meter:"奇数拍")
        let oddIDs=Set(odd.map(\.id))
        for row in index.entries{
            let n=Int(row.meter.split(separator:"/")[0])!
            if n>=5 && !n.isMultiple(of:2) {precondition(oddIDs.contains(row.id),row.name)}
            if n.isMultiple(of:2) {precondition(!oddIDs.contains(row.id),row.name)}
        }
        precondition(ids.intersection(oddIDs).count==16)
        precondition(index.filter("",region:"新疆",meter:"奇数拍").count==3)
        print("PASS: 21 distinct variations, including 16 odd meters, plus original odd recordings")
    }

    private static func checkRegionalPlayback(_ index:LibraryIndex,_ a:Player,_ prefs:UserDefaults){
        let five=index.filter("",region:"新疆",meter:"5/8")[0]
        let seven=index.filter("",region:"新疆",meter:"7/8")[0]
        precondition(five.id != seven.id && five.groove.url.path==seven.groove.url.path)
        let plan:[BarChoice]=[.six,.six,.six,.five]
        let b=a.layerB
        a.lockTempo=true;a.setBPM(163)
        a.pitchLinked=false;a.setPitch(-1.5);b.setPitch(2.5)
        func waitFor(_ leader:Player) {
            let end=Date().addingTimeInterval(18)
            while leader.busy && Date()<end{RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
            precondition(!leader.busy && !leader.playing && leader.ready && leader.layerB.ready,leader.notice)
        }
        func check(_ lane:Player,_ entry:LibraryEntry,_ meter:BarChoice) {
            precondition(lane.region?.id==entry.id && lane.worldItem?.id==entry.id,entry.name)
            precondition(lane.fixedMeter==meter && lane.activeMeter==meter && lane.meterText==entry.meter,entry.name)
            precondition(!lane.patternEnabled && lane.patternDraft==plan && lane.pool.barSize==meter.steps,entry.name)
            precondition(index.name(for:ProjectTrack.capture(lane),player:lane.leader ?? lane)==entry.name,entry.name)
        }
        // Changing the row must change the actual clock even when the
        // underlying file is identical and a linked pattern was active.
        for target in [a,b] {
            let other=target===a ? b:a
            a.meter = .six
            a.setMeterPattern(plan)
            a.restoreMeterLinks(fixed:true,pattern:true)
            precondition(a.activeMeterLinked && b.meterPattern==plan && b.fixedMeter == .six)
            let before=ProjectTrack.capture(other)
            let controls=target.values,gain=target.trackGain
            for (item,signature) in [(five,BarChoice.five8),(seven,BarChoice.longSeven8)] {
                target.choose(item.groove);waitFor(a)
                check(target,item,signature)
                precondition(!a.meterLinked && !a.patternLinked && !a.activeMeterLinked)
                precondition(ProjectTrack.capture(other)==before && other.meterPattern==plan)
                precondition(target.values==controls && target.trackGain==gain)
                precondition(a.lockTempo && a.bpm==163 && !a.pitchLinked && a.pitch == -1.5 && b.pitch==2.5)
            }
        }
        a.choose(five.groove);waitFor(a)
        check(a,five,.five8);check(b,seven,.longSeven8)
        precondition(a.saveProject(5,name:"帕米尔",defaults:prefs))
        let restored=Player()
        restored.projects.restore(prefs)
        restored.recallProject(5,defaults:prefs);waitFor(restored)
        check(restored,five,.five8);check(restored.layerB,seven,.longSeven8)
        precondition(PlaybackProject.capture(restored)==PlaybackProject.capture(a))
        guard let original=index.entries.first(where:{$0.id==five.groove.url.path}) else{
            preconditionFailure("Missing original row for Pamir meter variants")
        }
        restored.choose(original.groove);waitFor(restored)
        precondition(restored.region==nil && restored.worldItem?.id==original.id)
        precondition(restored.activeMeter == .recorded && restored.meterText==original.meter)
        check(restored.layerB,seven,.longSeven8)
        print("PASS: same-file Pamir 5/8 and 7/8 on A and B, linked patterns, preserved drafts and project recall")
    }
}
