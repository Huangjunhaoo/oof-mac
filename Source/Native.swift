import Foundation
import AppKit

// On upgrade, reference the owner's existing local excerpts in place.
// This never imports preferences or copies audio into the distributable.
enum LocalExtras {
    #if !CHECK
    private static let roots:[URL] = {
        let sibling=Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OOF047/OOF-0.4.47/OOF!.app")
        let old=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"local.jiwan.OOF.v447")
        return [old,sibling].compactMap{$0}.compactMap { url in
            guard Bundle(url:url)?.bundleIdentifier=="local.jiwan.OOF.v447" else{return nil}
            return url.appendingPathComponent("Contents/Resources")
        }
    }()
    #endif
    static func resource(_ name:String)->URL? {
        #if CHECK
        let root=[URL(fileURLWithPath:FileManager.default.currentDirectoryPath)]
        #else
        let root=roots
        #endif
        return root.map{$0.appendingPathComponent(name)}.first{FileManager.default.isReadableFile(atPath:$0.path)}
    }
}

struct NativeGrid:Codable,Equatable {
    let numerator:Int,denominator:Int,bars:Int
    let bpm:Double
    var stepsPerBar:Int{numerator*16/denominator}
    var fraction:String{"\(numerator)/\(denominator)"}
}

extension World {
    static let booth=boothGroups.flatMap{$0.1}
    private struct Excerpt:Decodable {
        let group:String,title:String,track:String,file:String,channel:String
        let grid:NativeGrid
    }
    static let latinGroups:Groups = {
        guard let url=LocalExtras.resource("Latin/Index.json"),
              let info=try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),
              info.isRegularFile==true,let size=info.fileSize,(1...524288).contains(size),
              let data=try? Data(contentsOf:url),data.count==size,
              let records=try? JSONDecoder().decode([Excerpt].self,from:data),records.count<=512 else{return []}
        let folder=url.deletingLastPathComponent()
        var groups=Groups(),seen=Set<String>()
        for e in records {
            let grid=e.grid,url=folder.appendingPathComponent(e.file+".wav")
            guard e.file.range(of:"^L[1-3][0-9]{2}(-B)?$",options:.regularExpression) != nil,
                  [2,4,8].contains(grid.denominator),(2...15).contains(grid.numerator),
                  (1...32).contains(grid.bars),(40...240).contains(grid.bpm),
                  grid.stepsPerBar<=60,FileManager.default.isReadableFile(atPath:url.path),
                  seen.insert(url.path).inserted else{continue}
            let channel=e.channel=="left" ? "左声道":e.channel=="right" ? "右声道":"立体声"
            let g=Groove(group:"拉丁实录 · "+grid.fraction,title:e.title,
                         source:e.track+" · "+channel,url:url,bpmOverride:grid.bpm,native:grid)
            if let at=groups.firstIndex(where:{$0.0==e.group}){groups[at].1.append(g)}
            else{groups.append((e.group,[g]))}
        }
        return groups
    }()
    static let latin=latinGroups.flatMap{$0.1}

    // The five Anatolian files are alternative tracks from one session.
    static let fieldIDs=[17884,17886,17887,381441,381440,381442,381443,381444]
    static var fieldGroups:Groups {
        var result=Groups()
        func group(_ label:String,_ items:[(Int,String,Int,Int,Double)]){
            var grooves=[Groove]()
            for (id,name,num,bars,bpm) in items {
                guard let url=FieldBank.installed(id) else{continue}
                let raw=url.pathExtension=="wav"
                let author=id<30000 ? "ajneye":"bassdream"
                let grid=NativeGrid(numerator:num,denominator:8,bars:bars,bpm:bpm)
                grooves.append(Groove(group:label,title:name,source:author+(raw ? " · WAV":" · MP3 预听"),
                                     url:url,bpmOverride:bpm,native:grid))
            }
            if !grooves.isEmpty{result.append((label,grooves))}
        }
        group("Daf · 框鼓实录",[(17884,"Daf",5,20,70),(17886,"Daf · 慢",7,8,70),(17887,"Daf · 快",7,16,120)])
        group("安纳托利亚 · 同组分轨",[(381441,"Genel · 合奏",7,2,130),(381440,"Tef",7,2,130),
            (381442,"Bas Darbuka",7,2,130),(381443,"Bas Bendir",7,2,130),(381444,"Tiz Bendir",7,2,130)])
        return result
    }
    static func lookup(_ path:String)->Groove? {
        if let g=files[path]{return g}
        if path.contains("/Lion/"){return ChinaBank.all.first{$0.url.path==path}}
        guard path.contains("/NativeOdd/") else{return nil}
        return fieldGroups.flatMap{$0.1}.first{$0.url.path==path}
    }
}
enum ChinaBank {
    static let ids=[792544,792545,846021]
    static let folder=URL.applicationSupportDirectory.appending(path:"Sprout/Lion")
    static func parts(_ id:Int)->[Groove]{
        let fm=FileManager.default
        var list=[Groove]()
        #if CHECK
        let bundled=URL(fileURLWithPath:"Lion",isDirectory:true).resolvingSymlinksInPath()
        #else
        let bundled=Bundle.main.resourceURL?.appendingPathComponent("Lion")
        #endif
        let folders:[URL]=(Factory.isolatedTest ? [bundled]:[folder,bundled]).compactMap{$0}
        for root in folders {
            let files=(try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? []
            for url in files.sorted(by:{$0.lastPathComponent<$1.lastPathComponent}) where url.pathExtension=="wav" {
                let fields=url.deletingPathExtension().lastPathComponent.split(separator:"_")
                guard fields.count==4,Int(fields[0])==id,let part=Int(fields[1]),(1...4).contains(part),
                      let steps=Int(fields[2]),[16,32,64].contains(steps),let tenths=Int(fields[3]),
                      (800...1850).contains(tenths),fm.isReadableFile(atPath:url.path) else{continue}
                let grid=NativeGrid(numerator:4,denominator:4,bars:steps/16,bpm:Double(tenths)/10)
                let names=[792544:["齐击 · 短句","鼓与钹","由疏入密 · 长句","鼓边问答"],
                           792545:["滚奏 · 短句","锣鼓交替","锣声展开 · 长句"]]
                let title=names[id].flatMap{part<=$0.count ? $0[part-1]:nil} ?? "新春醒狮 · \(part)"
                let author=id==846021 ? "ivolipa":"Jor92"
                if !list.contains(where:{$0.title==title}){
                    list.append(Groove(group:"中国 · 香港醒狮",title:title,source:author+" · 估速 · 循环网格",
                                    url:url,bpmOverride:grid.bpm,native:grid))
                }
            }
        }
        return list.sorted{($0.native?.bars ?? 0)>($1.native?.bars ?? 0)}
    }
    static var all:[Groove]{ids.flatMap{parts($0)}}
}
