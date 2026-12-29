import Foundation
import AudioToolbox

// Import-time hints only. A missing tempo or meter belongs to the audio
// analyser. Never turn a take number or a year into a tempo.
struct GrooveTags {
    var title=""
    var bpm:Double?
    var meter:String?
    var region="",category="",technique="",notes=""

    static func read(_ url:URL)->GrooveTags {
        var tags=GrooveTags()
        let basename=url.deletingPathExtension().lastPathComponent
        var info=[String:String]()
        if url.isFileURL {
            let access=url.startAccessingSecurityScopedResource()
            defer{if access{url.stopAccessingSecurityScopedResource()}}
            info=audioInfo(url)
            if ["wav","wave"].contains(url.pathExtension.lowercased()) {
                readWave(url,into:&info)
            }
        }
        // Resolve explicit embedded tags before falling back to the filename.
        if let value=info["tempo"] {tags.bpm=tempo(value)}
        if let value=info["time signature"] {tags.meter=signature(value)}
        var details=[String]()
        for key in ["artist","genre"] {
            if let value=info[key],!value.isEmpty {details.append(value)}
        }
        for key in ["comments","keywords"] {
            if let value=info[key] {
                let text=tags.unpack(value)
                if !text.isEmpty {details.append(text)}
            }
        }
        let name=tags.unpack(basename)
        let embedded=info["title"].map{tags.unpack($0)} ?? ""
        let display=embedded.isEmpty ? name:embedded
        tags.title=tags.title.isEmpty ? (display.isEmpty ? basename:display):tags.title
        if !tags.notes.isEmpty {details.insert(tags.notes,at:0)}
        var seen=Set<String>()
        tags.notes=details.filter{seen.insert($0).inserted}.joined(separator:" · ")
        return tags
    }

    private static func tempo(_ text:String)->Double? {
        let raw=text.lowercased().replacingOccurrences(of:"bpm",with:"")
            .trimmingCharacters(in:.whitespacesAndNewlines)
        guard let bpm=Double(raw),bpm.isFinite,(40...240).contains(bpm) else{return nil}
        return bpm
    }
    private static func signature(_ text:String)->String? {
        let parts=text.components(separatedBy:CharacterSet(charactersIn:"/-_"))
        guard parts.count==2,let n=Int(parts[0]),let d=Int(parts[1]),
              (2...15).contains(n),[2,4,8].contains(d),n*16/d<=60 else{return nil}
        return "\(n)/\(d)"
    }
    private static let tempoPattern = #"(?i)(?<![\d.])\d{2,3}(?:\.\d+)?[ _-]*bpm(?![a-z])|(?<![a-z])bpm[ :=_-]*\d{2,3}(?:\.\d+)?(?![\d.])"#
    // A dated recording can also carry a separate meter (2026-7-8 7_8).
    private static let meterPattern = #"(?<!\d)(?<!\d{4}[/_-])(?:1[0-5]|[2-9])[/_-][248](?!\d|[/_-]\d{4}(?!\d))"#

    // Tags can be written in comments, keywords or filename brackets:
    // [地区=新疆][分类=手鼓][奏法=指击]. Preserve all unrecognised text.
    private mutating func unpack(_ input:String)->String {
        let separators=CharacterSet(charactersIn:";；|,，\r\n[]【】")
        var remaining=[String]()
        for token in input.components(separatedBy:separators) {
            let part=token.trimmingCharacters(in:.whitespaces)
            if part.isEmpty {continue}
            if let pos=part.firstIndex(where:{"=:：".contains($0)}) {
                let key=part[..<pos].trimmingCharacters(in:.whitespaces).lowercased()
                let value=part[part.index(after:pos)...].trimmingCharacters(in:.whitespaces)
                switch key {
                case "名称","标题","title","name":if title.isEmpty {title=value};continue
                case "地区","地域","region","country":if region.isEmpty {region=value};continue
                case "奏法","演奏法","technique":if technique.isEmpty {technique=value};continue
                case "备注","说明","notes","note":if notes.isEmpty {notes=value};continue
                case "分类","类别","category":
                    guard let kind=Self.categories[value.lowercased()] else{break}
                    if category.isEmpty {category=kind}
                    continue
                case "bpm","tempo","速度":
                    if let v=Self.tempo(value){bpm=bpm ?? v;continue}
                case "拍号","meter","time signature":
                    if let v=Self.signature(value){meter=meter ?? v;continue}
                default:break
                }
            }
            var text=part
            if let range=text.range(of:Self.tempoPattern,options:.regularExpression) {
                let digits=text[range].filter{$0.isNumber || $0=="."}
                if let v=Self.tempo(String(digits)) {
                    bpm=bpm ?? v
                    text.replaceSubrange(range,with:" ")
                }
            }
            if let range=text.range(of:Self.meterPattern,options:.regularExpression),
               let v=Self.signature(String(text[range])) {
                meter=meter ?? v
                text.replaceSubrange(range,with:" ")
            }
            if text != part {
                text=text.replacingOccurrences(of:#"\(\s*\)|[-_]\s+[-_]|[_-]+\s+|\s+[_-]+"#,with:" ",options:.regularExpression)
            }
            let label=text.trimmingCharacters(in:CharacterSet(charactersIn:" -_·\t"))
            if !label.isEmpty {remaining.append(label)}
        }
        return remaining.joined(separator:" ").split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
    }

    private static let categories=["鼓组":"鼓组","kit":"鼓组","kits":"鼓组","drums":"鼓组",
        "手鼓":"手鼓","hand drums":"手鼓","hands":"手鼓","小打击":"小打击","percussion":"小打击",
        "tops":"小打击","合奏":"合奏","ensemble":"合奏","bands":"合奏"]

    private static func audioInfo(_ url:URL)->[String:String] {
        var handle:AudioFileID?
        guard AudioFileOpenURL(url as CFURL,.readPermission,0,&handle)==noErr,let file=handle else{return [:]}
        defer{AudioFileClose(file)}
        var pointer:Unmanaged<CFDictionary>?
        var size=UInt32(MemoryLayout.size(ofValue:pointer))
        guard AudioFileGetProperty(file,kAudioFilePropertyInfoDictionary,&size,&pointer)==noErr,
              let raw=pointer?.takeRetainedValue() as? [String:Any] else{return [:]}
        var fields=[String:String]()
        for key in ["title","artist","genre","comments","keywords","tempo","time signature"] {
            if let s=raw[key] as? String {fields[key]=String(s.prefix(2048)).trimmingCharacters(in:.whitespacesAndNewlines)}
            else if let n=raw[key] as? NSNumber {fields[key]=n.stringValue}
        }
        return fields
    }

    // AudioToolbox omits some WAV tags. Skip the sample payload entirely.
    private static func readWave(_ url:URL,into info:inout [String:String]) {
        guard let f=try? FileHandle(forReadingFrom:url) else{return}
        defer{try? f.close()}
        func read(_ start:Int,_ count:Int)->[UInt8]? {
            do {
                try f.seek(toOffset:UInt64(start))
                guard let bytes=try f.read(upToCount:count),bytes.count==count else{return nil}
                return Array(bytes)
            }catch{return nil}
        }
        func u32(_ bytes:[UInt8],_ i:Int)->Int {
            Int(bytes[i]) | Int(bytes[i+1])<<8 | Int(bytes[i+2])<<16 | Int(bytes[i+3])<<24
        }
        guard let header=read(0,12),header.prefix(4).elementsEqual("RIFF".utf8),
              header.suffix(4).elementsEqual("WAVE".utf8),let size=try? f.seekToEnd() else{return}
        let end=min(Int(clamping:size),8+u32(header,4))
        var p=12,budget=131072
        let mapping=["INAM":"title","IART":"artist","IGNR":"genre","ICMT":"comments","IKEY":"keywords",
                     "IBPM":"tempo","ITMP":"tempo","IMTR":"time signature"]
        for _ in 0..<512 {
            guard p+8<=end,let hdr=read(p,8) else{break}
            let n=u32(hdr,4),offset=p+8
            guard n<=end-offset else{break}
            p=offset+n+n%2
            if hdr.prefix(4).elementsEqual("acid".utf8),n>=24,let b=read(offset,24),b[0]&1==0 {
                let value=Float(bitPattern:UInt32(u32(b,20)))
                if value.isFinite,(40...240).contains(value){info["tempo"]=String(value)}
                let n=Int(b[18])+256*Int(b[19]),d=Int(b[16])+256*Int(b[17])
                if let meter=signature("\(n)/\(d)"){info["time signature"]=meter}
            }else if hdr.prefix(4).elementsEqual("LIST".utf8),n>=4,n<=budget {
                budget-=n
                guard let b=read(offset,n),b.prefix(4).elementsEqual("INFO".utf8) else{continue}
                var j=4
                while j+8<=n {
                    let id=String(decoding:b[j..<(j+4)],as:UTF8.self),len=u32(b,j+4)
                    j+=8
                    guard len<=n-j else{break}
                    if let key=mapping[id],(1...4096).contains(len) {
                        let bytes=b[j..<(j+len)].prefix(while:{$0 != 0})
                        if let value=String(bytes:bytes,encoding:.utf8) ?? String(bytes:bytes,encoding:.isoLatin1) {
                            let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
                            if !text.isEmpty {info[key]=text}
                        }
                    }
                    j+=len+len%2
                }
            }
        }
    }
}
