import Foundation

extension World {
    // The matching Live clips specify the meter. Count full bars in the
    // actual preview, since the 5/4 preview covers only half of its clip.
    static let boothGroups:Groups = {
        guard decoder != nil else{return []}
        let root=packs.appendingPathComponent("Drum Booth/Ableton Folder Info/Previews/MIDI Clips")
        let sections=[
            ("02 Verse","主歌"),("03 Buildup","推进"),("04 Chorus","副歌"),
            ("05 Breakdown","间奏"),("06 Verse Variant","主歌变奏")
        ]
        var groups=Groups()
        func add(_ kit:String,_ label:String,_ num:Int,_ den:Int,_ bpm:Int,_ bars:Int){
            let group="\(num)/\(den) · \(label) · \(bpm) BPM"
            let tag="\(num)_\(den) \(bpm) bpm"
            let folder=root.appendingPathComponent(tag+" "+kit)
            let grid=NativeGrid(numerator:num,denominator:den,bars:bars,bpm:Double(bpm))
            var items=[Groove]()
            for (section,title) in sections{
                let url=folder.appendingPathComponent("\(kit) \(section) \(tag).alc.ogg")
                guard FileManager.default.isReadableFile(atPath:url.path) else{continue}
                items.append(Groove(group:group,title:title,source:"Drum Booth · 原厂预听",
                                    url:url,bpmOverride:Double(bpm),native:grid))
            }
            if !items.isEmpty{groups.append((group,items))}
        }
        add("Straight Five Rock","摇滚",5,4,177,4)
        add("Straight Seven Rock","摇滚",7,8,84,4)
        add("Simple Seven","简约",7,8,190,8)
        return groups
    }()
}
