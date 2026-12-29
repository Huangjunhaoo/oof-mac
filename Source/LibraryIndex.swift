import Foundation

// Curate original catalogue rows by their stable source names. Tags indicate
// suggested pairings, not the performer or provenance of a recording.
enum SpiritualShelf: String, CaseIterable {
    case all="Spiritual Jazz", sanders="Pharoah Sanders", john="John Coltrane", alice="Alice Coltrane"
    var tags: String {
        switch self {
        case .all:return "灵性爵士 灵性爵士乐 spiritual jazz"
        case .sanders:return "Pharoah Sanders Pharaoh 法老 桑德斯"
        case .john:return "John Coltrane 约翰 科川 柯川 科尔特兰 Elvin Jones Rashied Ali"
        case .alice:return "Alice Coltrane 爱丽丝 艾丽丝 科川 柯川 科尔特兰"
        }
    }
    private static let lists: [(SpiritualShelf,[String])]=[
        (.sanders,["Ghosts · 弱音","Timba Conga 06","Agogô · 双铃","Udu · 陶鼓","Caxixi · 篮铃",
                  "Bembé · 牛铃","西非 · Djembe"]),
        (.john,["Jazz Break","Latin Tops · 3/4","Bebop 08","Ride · 叮叮镲","Shaker and Stick",
                 "Hi-Hat Mega Swing"]),
        (.alice,["Jazz Brushes · 鼓刷","Pakhawaj","钟声与鼓刷","Tabla 与 Dholak","沙锤 · 空间"])
    ]
    static let picks:[String:SpiritualShelf] = {
        var map=[String:SpiritualShelf]()
        for item in SignatureDrums.picks {map[item.title]=item.feel}
        for (shelf,titles) in lists {
            for title in titles {map[title]=shelf}
        }
        return map
    }()
}
extension Groove {
    var spiritualPick:SpiritualShelf? {
        guard userInfo==nil,regionalMeter==nil,!preview else{return nil}
        return SpiritualShelf.picks[title]
    }

}

// Keep one row per recording, plus one per distinct playable arrangement.
// A regional arrangement is identified by its stable project ID, not its file.
struct LibraryEntry: Identifiable {
    let groove:Groove
    let name:String, region:String, area:String, meter:String, tempo:String
    let category:GrooveCategory
    let rate:Double
    let estimated:Bool
    fileprivate let terms:String
    var id:String { groove.libraryID }
    var odd:Bool {
        guard let n=Int(meter.prefix(while:{$0 != "/"})) else{return false}
        return n>=5 && !n.isMultiple(of:2)
    }
    var grouping:String { groove.arrangedMeter?.grouping ?? "" }
    var note:String? {groove.technique}
    var spokenLabel:String {
        let hint=note ?? (grouping.isEmpty ? "":"改拍 "+grouping)
        return [name,hint,region,meter,tempo+" BPM"].filter{!$0.isEmpty}.joined(separator:"，")
    }
    var help:String {
        if let plan=groove.arrangedMeter {
            let source=World.lookup(groove.url.path)?.libraryName ?? groove.url.deletingPathExtension().lastPathComponent
            if region=="通用"{return "改拍  "+plan.title+"。内置鼓声来自 "+source+"。"}
            return "改拍  "+plan.title+"。"+region+"指拍型，鼓声来自 "+source+"。只切换当前轨，保留交替拍顺序。"
        }
        if let u=groove.userInfo {
            return [name,u.notes,u.url.lastPathComponent,"右键编辑或移出律动库"].filter{!$0.isEmpty}.joined(separator:"  ·  ")
        }
        if estimated{return "醒狮实录按 4/4 网格同步，速度为估值。"}
        return name+(note.map{"  "+$0} ?? "")+"  "+meter
    }
}

enum LibraryOrder: Int, CaseIterable {
    case normal, slow, fast
    var next: Self { self == .normal ? .slow : self == .slow ? .fast : .normal }
}

// Keep each lane's last confirmed library view, without persisting search text
// in a project. The audio thread never filters or sorts catalogue entries.
struct LibraryFilter: Equatable {
    var query=""
    var category:GrooveCategory?
    var region=""
    var meter=""
    var order:LibraryOrder = .normal
    var mine=false

    var rows:[LibraryEntry] {
        let index=LibraryIndex.shared
        if self == LibraryFilter(){return index.entries}
        let result=index.filter(query,category:category,region:region,meter:meter,order:order)
        return mine ? result.filter{$0.groove.userInfo != nil}:result
    }
}

struct LibraryArea: Identifiable {
    let id:String
    let places:[String]
}

struct LibraryIndex {
    static var shared:LibraryIndex{UserGrooves.index}
    let entries:[LibraryEntry]
    let categories:[GrooveCategory]
    let meters:[String]
    let areas:[LibraryArea]
    private let byID:[String:String]

    private static func fold(_ value:String)->String {
        value.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],
                      locale:Locale(identifier:"en_US_POSIX"))
    }
    init(imports:[ImportedGroove]=[]){
        var collections=[World.signatureGroups,World.groups,World.boothGroups,World.fieldGroups,
                         [("醒狮",ChinaBank.all)],World.latinGroups,World.appleGroups,World.previewGroups,World.regionGroups]
        if !imports.isEmpty{collections.append([("我的",imports.map(\.groove))])}
        var seen=Set<String>(), labels=Set<String>()
        var regions=[String:String]()
        var rows=[LibraryEntry]()
        let aliases=Dictionary(grouping:World.regions.filter{$0.regionalMeter == .recorded},by:{$0.url.path})
        for (section,takes) in collections.flatMap({$0}) {
            for take in takes where take.regionalMeter != .recorded && seen.insert(take.libraryID).inserted {
                let category=take.libraryCategory
                let base=take.libraryName
                var name=base,number=1
                while !labels.insert(name).inserted{number+=1;name=base+" "+String(number)}
                let isLion=take.url.path.contains("/Lion/")
                let estimated=take.userInfo?.estimated ?? isLion
                let meter=take.arrangedMeter?.fraction ?? take.native?.fraction ?? (take.url.lastPathComponent.contains("3-4") ? "3/4":"4/4")
                let raw=take.tempo
                let bpm=raw.hasSuffix(".0") ? String(raw.dropLast(2)):raw
                let tempo=bpm.isEmpty ? "—":(estimated ? "≈":"")+bpm
                let related=aliases[take.url.path,default:[]].map{$0.group+" "+$0.title}
                let region:String,area:String
                if let user=take.userInfo {
                    region=user.region.isEmpty ? "通用":user.region
                    area=regions[region] ?? "自定义"
                }else{
                    region=take.libraryRegion;area=take.libraryRegionGroup
                    regions[region]=area;regions[area]=area
                }
                var terms=[name,region,area,take.title,category.rawValue,section,take.group,meter,bpm+"bpm"]
                if let plan=take.arrangedMeter {
                    terms += ["改拍",plan.grouping]
                    if region=="新疆"{terms.append("xinjiang")}
                    if name.hasPrefix("帕米尔"){terms.append("pamir")}
                    if region=="保加利亚"{terms.append("bulgaria")}
                }else{
                    terms += [take.libraryAlias,take.source,take.url.lastPathComponent,take.technique ?? "",isLion ? "香港醒狮 锣鼓":""]
                    if let pick=take.spiritualPick {terms += [SpiritualShelf.all.tags,pick.tags]}
                    terms += related
                }
                rows.append(LibraryEntry(groove:take,name:name,region:region,area:area,meter:meter,tempo:tempo,category:category,
                                         rate:Double(raw) ?? 0,estimated:estimated,terms:Self.fold(terms.joined(separator:" "))))
            }
        }
        // Make neighbouring rows easy to scan without adding group headers.
        // Within each region keep the original order for related recordings.
        categories=GrooveCategory.allCases.filter{kind in rows.contains{$0.category==kind}}
        let grouped=Dictionary(grouping:rows,by:{ $0.area })
        let preferred=["亚洲","非洲","拉丁美洲","加勒比","北美洲","欧洲","通用"]
        let order=preferred+grouped.keys.filter{!preferred.contains($0)}.sorted()
        areas=order.compactMap{ group in
            guard let matches=grouped[group] else{return nil}
            let places=Set(matches.map(\.region)).subtracting([group]).sorted{
                $0.compare($1,options:[],range:nil,locale:Locale(identifier:"zh_CN")) == .orderedAscending
            }
            return LibraryArea(id:group,places:places)
        }
        entries=areas.flatMap{area -> [LibraryEntry] in
            let matches=grouped[area.id] ?? []
            return (area.places+[area.id]).flatMap{ place in matches.filter{$0.region==place} }
        }
        byID=Dictionary(uniqueKeysWithValues:rows.map{($0.id,$0.name)})
        meters=Set(rows.map(\.meter)).sorted{$0.compare($1,options:.numeric) == .orderedAscending}
    }
    func name(for take:Groove)->String { byID[take.libraryID] ?? take.libraryName }
    func name(for track:ProjectTrack,player:Player)->String {
        if let id=track.regionID,let label=byID[id]{return label}
        if track.paths.count==1,let url=track.urls(player).first,let label=byID[url.path]{return label}
        return track.title
    }
    func filter(_ query:String,category:GrooveCategory?=nil,region:String="",meter:String="",order:LibraryOrder = .normal)->[LibraryEntry]{
        let words=Self.fold(query).split(whereSeparator:{$0.isWhitespace}).map(String.init)
        let matched=entries.filter{entry in
            guard category==nil || entry.category==category,
                  region.isEmpty || entry.area==region || entry.region==region,
                  meter.isEmpty || (meter=="奇数拍" ? entry.odd:entry.meter==meter) else{return false}
            return words.allSatisfy{word in
                if word=="奇数拍" || word=="奇拍"{return entry.odd}
                if word.contains("/") && word.split(separator:"/").allSatisfy({Int($0) != nil}) {return entry.meter==word}
                if word=="bpm" {return true}
                if word.hasSuffix("bpm"),let n=Double(word.dropLast(3)){return abs(entry.rate-n)<0.05}
                return entry.terms.contains(word)
            }
        }
        if order == .normal{return matched}
        return matched.sorted{a,b in
            if a.rate==0 || b.rate==0{return a.rate>b.rate}
            return order == .slow ? a.rate<b.rate : a.rate>b.rate
        }
    }
}
