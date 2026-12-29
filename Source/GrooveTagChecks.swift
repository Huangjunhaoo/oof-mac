import Foundation

func runGrooveTagChecks(){
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:folder)}
    func parse(_ name:String)->GrooveTags {GrooveTags.read(folder.appendingPathComponent(name))}
    let odd=parse("My loop 7-8 105bpm [地区=新疆][分类=手鼓][奏法=指击].wav")
    precondition(odd.title=="My loop" && odd.bpm==105 && odd.meter=="7/8")
    precondition(odd.region=="新疆" && odd.category=="手鼓" && odd.technique=="指击")
    let decimal=parse("Live_BPM-92.5_3_4.aiff")
    precondition(decimal.title=="Live" && decimal.bpm==92.5 && decimal.meter=="3/4")
    let dated=parse("Break_BPM_112_Take 2026-7-8 7_8.wav")
    precondition(dated.title=="Break Take 2026-7-8" && dated.bpm==112 && dated.meter=="7/8")
    for name in ["2026-7-8 Take 120.wav","7_8_2026.aif","Beat 1111bpm.wav","1200bpm.wav","Take_07.wav"] {
        let plain=parse(name)
        precondition(plain.bpm==nil && plain.meter==nil && plain.region.isEmpty && plain.category.isEmpty)
    }
    func appendLE<T:FixedWidthInteger>(_ n:T,to data:inout Data){
        withUnsafeBytes(of:n.littleEndian){data.append(contentsOf:$0)}
    }
    func chunk(_ id:String,_ body:Data)->Data{
        var part=Data(id.utf8)
        appendLE(UInt32(body.count),to:&part)
        part.append(body)
        if !body.count.isMultiple(of:2) {part.append(0)}
        return part
    }
    // Minimal silent mono WAV, with an odd-sized unknown chunk before INFO.
    var body=Data("WAVE".utf8)
    body+=chunk("fmt ",Data([1,0,1,0,128,187,0,0,0,119,1,0,2,0,16,0]))
    body+=chunk("data",Data(count:4096))
    body+=chunk("JUNK",Data([7]))
    let path=folder.appendingPathComponent("Fallback 4-4 100bpm.wav")
    var acid=Data(count:12)
    appendLE(UInt32(7),to:&acid)
    appendLE(UInt16(8),to:&acid)
    appendLE(UInt16(7),to:&acid)
    appendLE(Float(121.5).bitPattern,to:&acid)
    body+=chunk("acid",acid)
    var info=Data("INFO".utf8)
    for (id,text) in [("INAM","鼓圈"),("IART","A"),("IGNR","Funk"),("IKEY","category=hands;technique=轮指"),
                      ("ICMT","地区：广东；备注=现场 2")] {
        info+=chunk(id,Data((text+"\0").utf8))
    }
    body+=chunk("LIST",info)
    try! chunk("RIFF",body).write(to:path)
    let wave=GrooveTags.read(path)
    precondition(wave.title=="鼓圈" && wave.bpm==121.5 && wave.meter=="7/8")
    precondition(wave.region=="广东" && wave.category=="手鼓" && wave.technique=="轮指")
    precondition(wave.notes=="现场 2 · A · Funk")
    try! Data("RIFFxxxxWAVELISTxxxx".utf8).write(to:path)
    let incomplete=GrooveTags.read(path)
    precondition(incomplete.bpm==100 && incomplete.meter=="4/4")
    print("PASS: loop filename, decimal BPM, dates, WAV ACID + INFO, custom tags and truncated metadata fallback")
}
