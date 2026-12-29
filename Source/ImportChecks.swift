import Foundation

func runImportChecks() throws {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let suite=UserGrooves.suite, d=UserGrooves.prefs
    defer{
        try? FileManager.default.removeItem(at:folder)
        d.removePersistentDomain(forName:suite)
        UserGrooves.reload()
    }
    func fixture(_ name:String,_ steps:Int,_ bars:Int,_ bpm:Double)throws->URL{
        let url=folder.appendingPathComponent(name+".wav")
        let frames=Int((Double(steps*bars)*720000/bpm).rounded())
        var pcm=Array(repeating:Float(0),count:frames*2)
        for i in stride(from:0,to:steps*bars,by:2){
            let start=Int((Double(i)*720000/bpm).rounded())
            let weight:Float=i%steps==0 ? 0.9 : (i%4==0 ? 0.65:0.18)
            for j in 0..<500 {
                let v=sin(Float(j)*0.14)*weight*exp(-Float(j)*0.015)
                pcm[(start+j)*2]=v;pcm[(start+j)*2+1]=v
            }
        }
        try Player.write(pcm,to:url)
        return url
    }
    func wait(_ p:Player){
        let end=Date().addingTimeInterval(17)
        while p.busy && Date()<end{RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
        precondition(!p.busy && p.ready,p.notice)
    }
    let prior=LibraryIndex.shared.entries.count
    let fileA=try fixture("Brush Study",16,2,96)
    let before=try Data(contentsOf:fileA)
    var a=try UserGrooves.inspect(fileA)
    precondition(a.validation==nil && a.bpm==96 && a.meter=="4/4" && a.estimated)
    a.title="鼓刷练习";a.technique="横扫";a.notes="排练第七段";a.region="广东"
    let fileB=try fixture("Odd 7-8 105bpm [地区=新疆][分类=手鼓][奏法=轮指]",14,2,105)
    let b=try UserGrooves.inspect(fileB)
    precondition(b.validation==nil && b.bpm==105 && b.meter=="7/8" && b.technique=="轮指" && b.title=="Odd")
    precondition(b.tempoForBars(2)==105 && b.tempoForBars(4)==210 && b.tempoForBars(0)==nil)
    try UserGrooves.save(a);try UserGrooves.save(b);try UserGrooves.save(a)
    UserGrooves.reload()
    precondition(LibraryIndex.shared.entries.count==prior+2 && LibraryFilter(mine:true).rows.count==2)
    let search=LibraryIndex.shared
    precondition(search.filter("新疆 轮指 105bpm 7/8",category:.hands).first?.groove.userInfo==b)
    precondition(search.filter("广东 横扫 排练第七段 96bpm").first?.groove.userInfo==a)
    precondition(Bank.read([a.url]).files.first?.native==nil)
    print("PASS: personal library import, tag parsing, saved metadata search, duplicates, raw file isolated")
    let p=Player()
    func select(_ item:ImportedGroove,_ second:Bool){
        let filter=LibraryFilter(mine:true)
        let entry=filter.rows.first{$0.id==item.id}!
        p.selectLibrary(entry,second:second,filter:filter);wait(p)
        let lane=second ? p.layerB:p
        precondition(lane.bank.importGrid==item.grid && lane.pool.kind == .loop)
        precondition(lane.pool.sourceFraction==item.meter && lane.pool.bpm==item.bpm)
        precondition(lane.worldItem?.title==item.title && lane.pool.focusBand==0)
    }
    select(a,false);select(b,true)
    precondition(p.bpm==96 && p.layerB.bpm==96 && p.layerB.pool.sourceBar==14)
    precondition(p.saveProject(5,defaults:d))
    let q=Player()
    q.reopen(d);wait(q)
    precondition(q.bank.importGrid==a.grid && q.secondPlayer?.bank.importGrid==b.grid)
    precondition(q.pool.sourceFraction=="4/4" && q.layerB.pool.sourceFraction=="7/8")
    var edit=a
    edit.bpm=192;edit.estimated=false;edit.title="Double"
    try UserGrooves.save(edit)
    select(edit,false)
    precondition(p.bpm==192 && p.pool.ranges.count==64)
    p.lockTempo=true
    select(b,false)
    precondition(p.bpm==192 && p.pool.sourceFraction=="7/8")
    try UserGrooves.remove(a.id);try UserGrooves.remove(b.id)
    UserGrooves.reload()
    precondition(LibraryIndex.shared.entries.count==prior)
    q.recallProject(5,defaults:d);wait(q)
    precondition(q.bank.importGrid==a.grid && q.secondPlayer?.bank.importGrid==b.grid && q.bpm==96)
    precondition((try? Data(contentsOf:fileA))==before)
    var bad=a;bad.bpm=112
    precondition(bad.validation != nil && (try? UserGrooves.save(bad))==nil)
    bad.bpm = .nan
    precondition(bad.validation != nil)
    precondition((try? UserGrooves.inspect(folder))==nil)
    print("PASS: A and B independent grids, locked tempo, corrected entry reload, project and app restore after reference removal")
}
