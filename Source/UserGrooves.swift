import Foundation

// A project keeps the grid that was loaded, even after library edits.
extension NativeGrid {
    var importable:Bool {
        ImportedGroove.meters.contains(fraction) && (40...240).contains(bpm) &&
        bars>0 && bars<=1024/stepsPerBar
    }
}

struct ImportedGroove:Codable,Equatable,Identifiable {
    let url:URL
    var title:String,region:String,category:String,technique:String,notes:String
    var meter:String,bpm:Double
    var estimated:Bool, uncertain:Bool
    let duration:Double
    var id:String{url.path}
    static let meters=BarChoice.allCases.reduce(into:[String]()){list,choice in
        if choice != .recorded && !list.contains(choice.fraction){list.append(choice.fraction)}
    }
    // Convert a known bar count to the playback clock, in quarter notes.
    func tempoForBars(_ count:Int)->Double?{
        guard duration.isFinite,duration>0,count>0,
              let choice=BarChoice.allCases.first(where:{$0 != .recorded && $0.fraction==meter}),
              count<=1024/choice.steps else{return nil}
        let bpm=(Double(count*choice.steps)*150/duration).rounded()/10
        return (40...240).contains(bpm) ? bpm:nil
    }
    var grid:NativeGrid? {
        guard (40...240).contains(bpm), (0.05...1200).contains(duration),
              let choice=BarChoice.allCases.first(where:{$0 != .recorded && $0.fraction==meter}) else{return nil}
        let bars=Int((duration*bpm/(Double(choice.steps)*15)).rounded())
        let g=NativeGrid(numerator:choice.beats,denominator:16/choice.unit,bars:bars,bpm:bpm)
        return g.importable ? g:nil
    }
    var validation:String? {
        if !url.isFileURL || !url.path.hasPrefix("/") || url.path.utf8.count>4096{return "请选择本机音频文件"}
        if title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return "请填写律动名称"}
        if title.count>96 || region.count>24 || technique.count>40 || notes.count>400{return "名称、地区、奏法或备注太长了"}
        if GrooveCategory(rawValue:category)==nil{return "请选择分类"}
        if !(40...240).contains(bpm){return "请填写 40 到 240 之间的 BPM"}
        if !Self.meters.contains(meter){return "请选择支持的拍号"}
        guard let g=grid else{return "请用完整的循环，最多 1024 个十六分音符"}
        let aligned=Double(g.bars*g.stepsPerBar)*15/duration
        if abs(aligned-bpm)>max(0.5,bpm*0.035) {
            return "按 \(g.bars) 小节算约 \(String(format:"%.1f",aligned)) BPM，请核对速度或拍号"
        }
        return nil
    }
    var groove:Groove {
        Groove(group:"我的",title:title,source:"本机导入",url:url,bpmOverride:bpm,native:grid,userInfo:self)
    }
    func normalized()->Self {
        var copy=self
        func clean(_ s:String)->String{s.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")}
        copy.title=clean(title);copy.region=clean(region)
        copy.technique=clean(technique);copy.notes=clean(notes)
        copy.bpm=(bpm*10).rounded()/10
        return copy
    }
}

struct ImportIssue:LocalizedError {
    let text:String
    init(_ message:String){text=message}
    var errorDescription:String?{text}
}

// UI-only cache. A loader receives just a URL and an immutable grid.
enum UserGrooves {
    static let key="OOF.MyGrooves.1"
    #if CHECK
    static let suite="OOF.ImportCheck."+UUID().uuidString
    static let prefs=UserDefaults(suiteName:suite)!
    #else
    private static let prefs=UserDefaults.standard
    #endif
    private static func restore()->[ImportedGroove]? {
        var data=prefs.data(forKey:key)
        if data==nil && Factory.canMigrate(prefs){data=Player.previousSetting(key)}
        guard let data else{return []}
        guard let list=try? JSONDecoder().decode([ImportedGroove].self,from:data),
              list.allSatisfy({$0.validation==nil}),Set(list.map(\.id)).count==list.count else{return nil}
        return list
    }
    private static var saved=restore()
    private static var cached:LibraryIndex?
    static var index:LibraryIndex {
        if let cached{return cached}
        let current=LibraryIndex(imports:saved ?? [])
        cached=current
        return current
    }
    static func find(_ path:String)->ImportedGroove?{saved?.first{$0.id==path}}
    static func reload(){saved=restore();cached=nil}
    private static func commit(_ rows:[ImportedGroove]) throws {
        let bytes=try JSONEncoder().encode(rows)
        prefs.set(bytes,forKey:key)
        guard prefs.data(forKey:key)==bytes else{throw ImportIssue("写入律动库失败")}
        saved=rows;cached=nil
    }
    static func save(_ record:ImportedGroove) throws {
        guard var rows=saved else{throw ImportIssue("无法读取个人律动库，已保留原数据")}
        let item=record.normalized()
        if let problem=item.validation{throw ImportIssue(problem)}
        guard FileManager.default.isReadableFile(atPath:item.id) else{throw ImportIssue("原文件已移动或无法读取")}
        if let n=rows.firstIndex(where:{$0.id==item.id}){rows[n]=item}
        else{rows.insert(item,at:0)}
        try commit(rows)
    }
    static func remove(_ path:String) throws {
        guard let list=saved,list.contains(where:{$0.id==path}) else{throw ImportIssue("找不到这条律动")}
        try commit(list.filter{$0.id != path})
    }
    static func inspect(_ source:URL)throws -> ImportedGroove {
        guard source.isFileURL else{throw ImportIssue("请选择本机音频文件")}
        let grant=source.startAccessingSecurityScopedResource()
        defer{if grant{source.stopAccessingSecurityScopedResource()}}
        let url=source.standardizedFileURL.resolvingSymlinksInPath()
        guard World.lookup(url.path)==nil else{throw ImportIssue("这段音频已在内置律动库里")}
        guard (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true,
              let sample=Bank.read([url]).files.first else{
            throw ImportIssue("无法读取。请使用较短的单声道或立体声音频")
        }
        let tags=GrooveTags.read(url)
        let meter=tags.meter.flatMap{ImportedGroove.meters.contains($0) ? $0:nil}
        let probe=GrooveTempo.detect(sample,bpm:tags.bpm,meter:meter)
        let speed=tags.bpm ?? probe?.bpm ?? 0
        return ImportedGroove(url:url,title:String(tags.title.prefix(96)),region:String(tags.region.prefix(24)),
            category:GrooveCategory(rawValue:tags.category)?.rawValue ?? "鼓组",
            technique:String(tags.technique.prefix(40)),notes:String(tags.notes.prefix(400)),
            meter:meter ?? probe?.meter ?? "4/4",bpm:speed,estimated:tags.bpm==nil,
            uncertain:probe?.confident != true || meter==nil,duration:sample.duration).normalized()
    }
}
