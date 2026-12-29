import Foundation
import AVFoundation

// Only previously synced files. No network calls, storefront previews, audio
// copies or placeholder entries. The list deliberately leaves out one-shots,
// mixed performances, cymbal-only breaks and alternate versions.
enum SignatureDrums {
    static let source="Splice Signature WAV"
    struct Take {
        let file:String, title:String, feel:SpiritualShelf, beats:Int
        init(_ file:String,_ title:String,_ feel:SpiritualShelf,beats:Int=4) {
            self.file=file
            self.title=title
            self.feel=feel
            self.beats=beats
        }
        var pack:String {file.hasPrefix("SIG_PTMJ_") ? "Pastime Modal Jazz":"Shapes Avant Garde Jazz"}
        var tempo:Double {Double(file.split(separator:"_")[2])!}
        func groove(_ url:URL)->Groove? {
            guard let f=try? AVAudioFile(forReading:url), f.fileFormat.streamDescription.pointee.mFormatID==kAudioFormatLinearPCM,
                  (1...2).contains(f.processingFormat.channelCount), (8000...384000).contains(f.processingFormat.sampleRate),
                  (16...9_000_000).contains(f.length) else{return nil}
            let seconds=Double(f.length)/f.processingFormat.sampleRate
            let bar=60*Double(beats)/tempo
            let bars=Int((seconds/bar).rounded())
            guard (1...32).contains(bars), abs(seconds-Double(bars)*bar)<0.01 else{return nil}
            let grid=NativeGrid(numerator:beats,denominator:4,bars:bars,bpm:tempo)
            return Groove(group:pack,title:title,source:source,url:url,bpmOverride:tempo,native:grid)
        }
    }
    static let picks:[Take]=[
        Take("SIG_PTMJ_62_drum_kit_likethewaves.wav","Like the Waves",.sanders),
        Take("SIG_PTMJ_66_drum_kit_brushes_mountainplateau.wav","Mountain Plateau",.alice),
        Take("SIG_PTMJ_100_drum_kit_nevertoolate.wav","Never Too Late",.sanders),
        Take("SIG_PTMJ_150_drum_kit_manynights.wav","Many Nights",.john),
        Take("SIG_SAG_60_drum_first_brushes_nostanding.wav","No Standing",.alice),
        Take("SIG_SAG_62_drum_brushes_second_minimumwage.wav","Minimum Wage",.alice),
        Take("SIG_SAG_112_drum_kit_1_pignewton.wav","Pig Newton",.sanders),
        Take("SIG_SAG_150_drum_kit_8_bishshih_3_4.wav","Bishshih",.john,beats:3)
    ]
    static func installed()->World.Groups {
        #if CHECK
        if Factory.isolatedTest{return []}
        if let root=ProcessInfo.processInfo.environment["OOF_TEST_SIGNATURE"] {
            return scan([URL(fileURLWithPath:root,isDirectory:true)])
        }
        #endif
        let home=FileManager.default.homeDirectoryForCurrentUser
        return scan(["Music/Ableton/User Library/Samples/Splice","Splice/Sounds","Music/Splice/Sounds","Music/OOF/Splice"]
                    .map{home.appendingPathComponent($0,isDirectory:true)})
    }
    static func scan(_ roots:[URL])->World.Groups {
        var hits=[String:Groove]()
        let wanted=Dictionary(uniqueKeysWithValues:picks.map{($0.file.lowercased(),$0)})
        for root in roots where hits.count<wanted.count {
            guard let it=FileManager.default.enumerator(at:root,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey],
                    options:[.skipsHiddenFiles,.skipsPackageDescendants],errorHandler:{_,_ in true}) else{continue}
            for case let url as URL in it {
                let name=url.lastPathComponent.lowercased()
                guard let take=wanted[name],hits[name]==nil,
                      let meta=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
                      meta.isRegularFile==true, meta.isSymbolicLink != true,let item=take.groove(url) else{continue}
                hits[name]=item
                if hits.count==wanted.count{break}
            }
        }
        var groups=World.Groups()
        for pick in picks {
            guard let item=hits[pick.file.lowercased()] else{continue}
            if let i=groups.firstIndex(where:{$0.0==item.group}){groups[i].1.append(item)}
            else{groups.append((item.group,[item]))}
        }
        return groups
    }
}
