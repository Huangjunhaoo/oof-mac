import Foundation
import AVFoundation

// All entries resolve against the owner's installed audio libraries. The
// catalogue carries titles, not drum patterns. An absent pack is skipped.
struct Groove: Identifiable {
    let group:String, title:String
    var source:String
    let url:URL
    var regionalMeter:BarChoice?=nil
    var id:String {regionalMeter == nil ? url.path:group+"/"+title}
    var menuTitle:String {
        if url.path.contains("/Lion/"){return title+"    ≈ "+tempo+" BPM"}
        if let grid=native{return title+"    "+grid.fraction+" · "+String(format:"%g",grid.bpm)}
        guard let preset=regionalMeter else{return title+"   ·   "+tempo}
        if preset == .recorded{return title+"   ·   原拍"}
        return title+"   ·   "+preset.fraction+"    "+preset.grouping
    }
    var preview:Bool {url.pathExtension=="ogg"}
    var bpmOverride:Double?=nil
    var caf:CAFRegion?=nil
    var native:NativeGrid?=nil
    var userInfo:ImportedGroove?=nil
    var tempo:String {
        if let b=bpmOverride{return String(format:"%.1f",b)}
        guard let b=Pool.namedTempo(url.lastPathComponent) else{return ""}
        return String(Int(b))
    }
}
enum World {
    private static let fm=FileManager.default
    static let core:URL = {
        #if CHECK
        if Factory.isolatedTest{return URL(fileURLWithPath:"NoCore",isDirectory:true)}
        #endif
        let root=URL(fileURLWithPath:"/Applications")
        let names=(try? fm.contentsOfDirectory(atPath:root.path)) ?? []
        let apps=names.filter{$0.hasPrefix("Ableton Live ") && $0.hasSuffix(".app")}.sorted(by:>)
        for app in apps {
            let candidate=root.appendingPathComponent(app+"/Contents/App-Resources/Core Library")
            if fm.fileExists(atPath:candidate.path){return candidate}
        }
        return root.appendingPathComponent("Ableton Live 12 Suite.app/Contents/App-Resources/Core Library")
    }()
    static let packs:URL = {
        #if CHECK
        if Factory.isolatedTest{return URL(fileURLWithPath:"NoPacks",isDirectory:true)}
        #endif
        return fm.homeDirectoryForCurrentUser.appendingPathComponent("Music/Ableton/Factory Packs")
    }()
    static let decoder:URL? = {
        #if CHECK
        if Factory.isolatedTest{return nil}
        #endif
        return [
        "/opt/homebrew/bin/ffmpeg","/usr/local/bin/ffmpeg",
        "/Applications/Ultimate Vocal Remover.app/Contents/Frameworks/ffmpeg"
    ].first(where:{fm.isExecutableFile(atPath:$0)}).map{URL(fileURLWithPath:$0)}
    }()
    typealias Groups=[(String,[Groove])]
    private static let library:Groups = {
        var tables=[(String,[Groove])]()
        func add(_ area:String, _ rows:[(String,String,String)]) {
            var items=[Groove]()
            for (title,folder,file) in rows {
                let u:URL, credit:String
                switch folder {
                case "lp","dr":
                    guard decoder != nil else{continue}
                    let pack=folder=="lp" ? "Latin Percussion":"Session Drums Studio"
                    u=packs.appendingPathComponent(pack+"/Ableton Folder Info/Previews/Clips/"+file+".alc.ogg")
                    credit=pack+" · 采样预听"
                case "demo":
                    #if CHECK
                    let demo=URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")
                    #else
                    guard let demo=LocalExtras.resource("Sprout-Reggae-96bpm.wav") else{continue}
                    #endif
                    u=demo;credit="Sprout · 剪辑"
                case "direct":
                    u=core.appendingPathComponent("Samples/Loops/Drums/"+file)
                    credit=u.pathExtension=="wav" ? "WAV":"AIFF"
                default: continue
                }
                if fm.isReadableFile(atPath:u.path) {
                    var entry=Groove(group:area,title:title,source:credit,url:u)
                    if folder=="direct",let hint=Pool.namedTempo(file),let stored=try? AVAudioFile(forReading:u){
                        let depth=stored.fileFormat.streamDescription.pointee.mBitsPerChannel
                        if depth>0 {entry.source="\(depth) bit · "+credit}
                        let seconds=Double(stored.length)/stored.fileFormat.sampleRate
                        let meter=file.contains("3-4") ? 3.0:4.0
                        let bars=(seconds*hint/(60*meter)).rounded()
                        guard seconds>0,bars>=1 else{continue}
                        let speed=(600*meter*bars/seconds).rounded()/10
                        if abs(speed-hint)>0.049 {entry.bpmOverride=speed}
                    }
                    items.append(entry)
                }
            }
            if !items.isEmpty{tables.append((area,items))}
        }
        add("非洲手鼓",[
            ("西非 · Djembe","direct","Percussion/Djembe 120 bpm.wav"),
            ("安哥拉 · Semba 合奏","direct","Percussion/Semba Percussion 100 bpm.wav"),
            ("安哥拉 · Semba 打击乐","direct","Percussion/Perc Semba 100 bpm.wav")
        ])
        add("巴西",[
            ("Agogô 与 Atabaques","direct","Percussion/Agogo Atabaques 112 bpm.wav"),
            ("Pandeiro · 框鼓","direct","Percussion/Pandeiro 110 bpm.wav"),
            ("拍手与 Caixa","direct","Percussion/Claps and Caixa 184 bpm.wav"),
            ("Pandeiro · 快板","direct","Percussion/Pandeiro 184 bpm.wav"),
            ("Agogô · 双铃","direct","Percussion/Agogo Bells 90 bpm.aif")
        ])
        add("拉丁打击乐",[
            ("邦戈鼓 · 手击","direct","Percussion/Bongos 121 bpm.wav"),
            ("康加鼓 · 松拍","direct","Percussion/Conga 100 bpm.wav"),
            ("Latin Tops · 3/4","direct","Top/Tops Latin 3-4 123 bpm.wav"),
            ("康加鼓与铃鼓","direct","Percussion/Conga and Tambourine 106 bpm.aif"),
            ("康加鼓 · 快板","direct","Percussion/Congas 128 bpm.aif"),
            ("邦戈鼓 · 干声","direct","Percussion/Bongos 130 bpm.aif"),
            ("刮瓜","direct","Percussion/Guiro 110 bpm.aif")
        ])
        add("手鼓与合奏",[
            ("Akeem Groove","direct","Percussion/Akeem Groove 120 bpm.wav"),
            ("打击乐合奏","direct","Percussion/Percussion Ensemble 92 bpm.aif"),
            ("响棒与鼓组","direct","Full/Break Claves 92 bpm.aif"),
            ("Hip Hop Congas","direct","Full/Hip Hop Congas 100 bpm.aif")
        ])
        add("爵士与灵魂乐",[
            ("Jazz Brushes · 鼓刷","direct","Full/Jazz Brushes 70 bpm.wav"),
            ("Soul Funk","direct","Full/Soul Funk No Dice 110 bpm.wav"),
            ("Jazz Break","direct","Full/Jazz Break 125 bpm.aif"),
            ("钟声与鼓刷","direct","Top/Bell Brush 70 bpm.wav")
        ])
        add("南亚",[
            ("印度 · Tabla","direct","Percussion/Tabla 130 bpm.aif"),
            ("Tabla 与 Dholak","direct","Percussion/Tabla and Dolak 85 bpm.aif"),
            ("南亚 · Dholak","direct","Percussion/Dolak 85 bpm.aif")
        ])
        add("加勒比",[
            ("牙买加 · Reggae Dub","direct","Full/Reggae Dub 77 bpm.aif"),
            ("Reggae · 快板","direct","Full/Reggae 140 bpm.aif"),
            ("Reggae · 上一版剪辑","demo","")
        ])
        add("西班牙",[
            ("Flamenco · 拍手","direct","Percussion/Clapping Flamenco 120 bpm.aif")
        ])
        add("律动鼓组",[
            ("Ghosts · 弱音","direct","Full/Break Ghosts 90 bpm.wav"),
            ("Round Break","direct","Full/Break 3 Round 95 bpm.aif"),
            ("Funky · 八小节","direct","Full/Break Funky 102 bpm.aif"),
            ("Funk · 松拍","direct","Full/Funk 111 bpm.aif"),
            ("Funk · 快板","direct","Full/Funk 122 bpm.aif"),
            ("Rock · 慢板","direct","Full/Rock 72 bpm.aif"),
            ("Drum & Bass · Live","direct","Full/Drum and Bass Live 170 bpm.aif"),
            ("Games You Play","direct","Full/Break Games You Play 100 bpm.wav")
        ])
        add("摇奏与铃鼓",[
            ("铃鼓","direct","Percussion/Tambourine 110 bpm.wav"),
            ("沙锤 · 八小节","direct","Percussion/Shaker 100 bpm.wav"),
            ("沙锤 · 空间","direct","Percussion/Shaker Ambient 80 bpm.wav"),
            ("沙锤 · 松拍","direct","Percussion/Shaker 102 bpm.aif"),
            ("沙锤 · 快板","direct","Percussion/Shaker 134 bpm.aif"),
            ("沙锤 · 短循环","direct","Percussion/Shaker 87 bpm.aif")
        ])
        add("金属打击乐",[
            ("Ride · 叮叮镲","direct","Top/Ride 140 bpm.wav"),
            ("Hi-hat · 开合","direct","Top/Hihat Acoustic 160 bpm.wav"),
            ("三角铁","direct","Percussion/Triangle 118 bpm.aif")
        ])
        add("爵士小打击",[
            ("Shaker and Stick","direct","Percussion/Shaker and Stick 130 bpm.aif"),
            ("Hi-Hat Mega Swing","direct","Top/Hihat Mega Swing 140 bpm.aif")
        ])
        // A sustained hit has no intrinsic downbeat. Expose an explicit
        // four-bar grid only for the verified 12.8-second local recording.
        let bowl = core.appendingPathComponent("Samples/Loops/Texture/Singing Bowl D.aif")
        if let f=try? AVAudioFile(forReading:bowl),
           abs(Double(f.length)/f.fileFormat.sampleRate-12.8)<0.002 {
            let grid=NativeGrid(numerator:4,denominator:4,bars:4,bpm:75)
            tables.append(("延音",[Groove(group:"延音",title:"Singing Bowl",source:"AIFF",url:bowl,bpmOverride:75,native:grid)]))
        }
        add("古巴",[
            ("Songo · 合奏","lp","Songo 1 A-96bpm"),
            ("Afro Cuban","lp","Afro Cuban-120bpm"),
            ("Bembé","lp","Bembe-110bpm"),
            ("Cha-cha-chá","lp","Cha-cha-cha 1-127bpm"),
            ("Guajira","lp","Guajira-85bpm"),
            ("Son Montuno","lp","Son Montuno-150bpm"),
            ("Guaguancó","lp","Guaguanco 2-190bpm"),
            ("Descarga","lp","Descarga A-118bpm"),
            ("Songo · 变化","lp","Songo 2-96bpm"),
            ("Charanga","lp","Charanga Cha-cha-cha-106bpm")
        ])
        add("巴西",[
            ("Samba · 合奏","lp","Samba 1-120bpm"),
            ("Afoxé","lp","Afoxe A-107bpm"),
            ("Baião","lp","Baion B-120bpm"),
            ("Bossa Nova","lp","Bossa Nova-100bpm"),
            ("Samba · 深鼓","lp","Samba 2-120bpm"),
            ("Pandeiro · 框鼓","lp","Samba 1 Tambourim Pandeiro-120bpm"),
            ("Surdo · 低音鼓","lp","Samba 1 Surdo-120bpm"),
            ("Agogô · 双铃","lp","Afoxe Agogo-107bpm")
        ])
        add("非洲与融合",[
            ("Afrobeat · 击边","dr","Afrobeat-Sidestick CopStyle 113bpm"),
            ("Afrobeat · 军鼓","dr","Afrobeat-Snare CopStyle 113bpm"),
            ("Afro Jazz · 合奏","lp","Afro Jazz-115bpm"),
            ("Afro Jazz · 康加","lp","Afro Jazz Quinto Conga Tumba-115bpm"),
            ("Afrobeat · 开场","dr","Afrobeat-Intro CopStyle 113bpm")
        ])
        add("南美洲",[
            ("哥伦比亚 · Cumbia","lp","Cumbia-100bpm"),
            ("乌拉圭 · Candombe","lp","Candombe A-120bpm"),
            ("拉普拉塔河 · Murga","lp","Murga A-90bpm"),
            ("Cumbia · 康加","lp","Cumbia Conga Tumba-100bpm"),
            ("Cumbia · 刮瓜与牛铃","lp","Cumbia Guiro Cowbell-100bpm"),
            ("Candombe · 变化","lp","Candombe B-120bpm")
        ])
        add("加勒比",[
            ("特立尼达 · Calypso","lp","Calypso A-113bpm"),
            ("波多黎各 · Plena","lp","Plena-100bpm"),
            ("多米尼加 · Merengue","lp","Merengue-120bpm"),
            ("波多黎各 · Bomba","lp","Bomba 1-199bpm"),
            ("Salsa","lp","Salsa-200bpm"),
            ("Calypso · 变化","lp","Calypso B-113bpm")
        ])
        add("北美与爵士",[
            ("Soul","lp","Soul A-97bpm"),
            ("Funk · 轻打","lp","Funk 2-111bpm"),
            ("Jazz Funk","lp","Jazz Funk A-120bpm"),
            ("Latin Jazz","lp","Latin Jazz-149bpm"),
            ("Soul · 变化","lp","Soul B-97bpm")
        ])
        add("单件与小合奏",[
            ("牛铃","lp","Afro Cuban Cowbell-120bpm"),
            ("天巴鼓与响棒","lp","Songo 1 A Timbales Claves-96bpm"),
        ])
        return tables
    }()
    // The arrows travel across groups before trying their other variations.
    private static func collection(_ previews:Bool)->Groups{
        library.compactMap{group in
            let items=group.1.filter{$0.preview==previews && $0.group != "延音"}
            return items.isEmpty ? nil:(group.0,items)
        }
    }
    static let groups=collection(false)
    static let previewGroups=collection(true)
    private static func order(_ groups:Groups)->[Groove]{
        var result=[Groove]()
        for n in 0..<(groups.map{$0.1.count}.max() ?? 0) {
            for (_,items) in groups where n<items.count {result.append(items[n])}
        }
        return result
    }
    static let direct=order(groups)
    static let previews=order(previewGroups)
    // Retired entries remain resolvable only for old saved paths and exact CAF cropping.
    static let appleGroups=installedApple.filter{$0.0 != "爵士乐器"}
    static let apple=order(appleGroups)
    private static let retiredApple=installedApple.filter{$0.0=="爵士乐器"}.flatMap{$0.1}
    static let projectDirect=direct+library.filter{$0.0=="延音"}.flatMap{$0.1}
    static let signatureGroups=SignatureDrums.installed()
    static let signature=signatureGroups.flatMap{$0.1}
    static let all=direct+apple+previews+signature
    private static let sources=projectDirect+apple+previews+retiredApple+signature
    static let files=Dictionary((sources+booth+latin).map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
    static func decodeLocal(_ url:URL)->Sample?{
        guard let ff=decoder,let item=files[url.path],item.preview || item.caf != nil else{return nil}
        let hz=item.preview ? 48000:44100
        let format=item.preview ? "ogg":"caf"
        let proc=Process(),pipe=Pipe()
        proc.executableURL=ff
        proc.arguments=["-v","error","-nostdin","-protocol_whitelist","file,pipe","-f",format,"-i",url.path,"-map","0:a:0","-t","32","-ac","2","-ar",String(hz),"-f","f32le","pipe:1"]
        proc.standardOutput=pipe;proc.standardError=FileHandle.nullDevice
        do{try proc.run()}catch{return nil}
        // Read on the loader queue. No subprocess or decoding in the audio callback.
        let bytes=pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let count=bytes.count/8
        guard proc.terminationStatus==0,bytes.count==8*count else{return nil}
        let n=item.caf?.valid ?? count
        var start=0
        if let region=item.caf,count != n {
            // Decoder versions differ on whether they consume AAC priming.
            guard count==region.total || count==region.priming+n else{return nil}
            start=region.priming
        }
        guard n>15, start+n<=count,
              let fmt=AVAudioFormat(standardFormatWithSampleRate:Double(hz),channels:2),
              let pcm=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(n)) else{return nil}
        pcm.frameLength=AVAudioFrameCount(n)
        bytes.withUnsafeBytes { raw in
            let pair=raw.bindMemory(to:Float.self)
            let l=pcm.floatChannelData![0],r=pcm.floatChannelData![1]
            for i in 0..<n{l[i]=pair[(start+i)*2];r[i]=pair[(start+i)*2+1]}
        }
        return Sample(data:pcm,name:url.lastPathComponent+(item.preview ? "":" "+item.tempo+"bpm"),native:item.native)
    }
}

// Read only the local timing and dynamics envelopes. No pitches, note
// generation or retriggering. Missing packs use independent OOF gain curves.
// Old template names and slot numbers remain valid on import.
// These profiles are rendered from the loop's own attacks on both lanes.
enum JazzFeel:Int,CaseIterable {
    case swing=24, bop, brush, trade
    case sanders=28, john, alice
    static let spiritual: [Self] = [.sanders,.john,.alice]
    var isSpiritual: Bool { Self.spiritual.contains(self) }
    var title:String {
        switch self {
        case .swing:return "摇摆 · Swing"
        case .bop:return "比波普 · Bebop"
        case .brush:return "刷奏 · Ballad"
        case .trade:return "四小节轮奏"
        case .sanders:return SpiritualShelf.sanders.rawValue
        case .john:return SpiritualShelf.john.rawValue
        case .alice:return SpiritualShelf.alice.rawValue
        }
    }
    var hint:String {
        switch self {
        case .swing:return "Swing　打开演变，两轨会在对方留空时接句。速度越快，摆幅越小。"
        case .bop:return "Bebop　用短切分回应另一轨，留意句尾的重音。"
        case .brush:return "Ballad　保留扫奏的长尾，突出轻点。用鼓刷素材最清楚。"
        case .trade:return "Trading Fours　两轨都打开演变。A 先领四小节，B 在第四小节末接话。异拍各数四小节。"
        case .sanders:return "低音保持稳定，打击乐逐渐加重，第八小节回落。演变试试 A 35、B 80。"
        case .john:return "重音每三拍交替，短音靠近三连音的位置。试试 A 用 4/4，B 用 3/4，演变 75 和 85。"
        case .alice:return "让低音和镲片自然收尾，挑明亮的一下轻敲。试试鼓刷配手鼓，演变 A 40、B 65。"
        }
    }
}
struct Feel {
    static func name(_ id:Int)->String? {
        if id==23{return "原奏强调"}
        if let jazz=JazzFeel(rawValue:id){return jazz.title}
        return byID[id]?.title
    }
    static func guidance(_ id:Int)->String{
        if let style=GrooveStyle(rawValue:id){return style.hint}
        if let jazz=JazzFeel(rawValue:id){
            let prefix=jazz.isSpiritual ? "Spiritual Jazz　":""
            return prefix+jazz.hint+" 适用于按节拍循环。"
        }
        return id==23 ? "保留原来的落点，只拉开素材本身的轻重。":"两轨共用风格，各自跟随拍号。金点表示重音。原样保留素材的轻重和落点。"
    }
    let title:String,late:[Float],gain:[Float],tint:[Float],style:GrooveStyle
    static let byID = Dictionary(uniqueKeysWithValues:list.map{($0.style.rawValue,$0)})
    static let list:[Feel] = {
        let names=[
            ("Highlife · 西非","Highlife Clave Accent 16ths"),
            ("Gqom · 南非","Gqom Kick Accent 16ths 125 bpm"),
            ("Kuduro · 安哥拉","Kuduro Perc Accent 16ths 130 bpm"),
            ("Calypso","Calypso Accent 16ths"),
            ("Soca","Soca Accent 16ths"),
            ("Dancehall","Dancehall Perc Accent 16ths 101 bpm"),
            ("Biguine","Beguine Accent 16ths"),
            ("2-Step · 英国","2 Step Shuffled 16ths"),
            ("Boom Bap","Hip Hop Boom Bap 16ths 90 bpm"),
            ("Funk","Funk Late On The One 16ths"),
            ("Disco","Disco Live Feel 16ths"),
            ("Jazz Swing","Jazz Bemsha Swing Accent 16ths"),
            ("Reggae Swing","@Swing Reggae"),
            ("Bossa Nova","@Bossa Nova"),
            ("Blues Shuffle","@Blues Shuffle"),
            ("Hip Hop Swing","@Swing Hip Hop 2"),
            ("Twist","@Twist"),
            ("Country","@Country"),
            ("Motorik","@Motorik"),
            ("Driving Rock","@Driving Rock"),
            ("Swing Waltz · 3/4","@Swing Waltz 3_4"),
            ("Rock · 6/8","@Straight Six Rock 6_8")
        ]
        func installed(_ file:String)->([Float],[Float])?{
            let u=file.hasPrefix("@") ? World.packs.appendingPathComponent("Drum Booth/Grooves/"+String(file.dropFirst())+".agr"):World.core.appendingPathComponent("Grooves/Style/"+file+".agr")
            guard let stat=try? u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),stat.isRegularFile==true,
                  let size=stat.fileSize,(1..<1_000_000).contains(size),
                  let raw=try? Data(contentsOf:u),raw.count==size,raw.first==60,
                  raw.range(of:Data("<!DOCTYPE".utf8))==nil,
                  let xml=try? XMLDocument(data:raw,options:[.nodeLoadExternalEntitiesNever]),
                  let entries=try? xml.nodes(forXPath:"//MidiNoteEvent") as? [XMLElement],
                  let end=try? xml.nodes(forXPath:"//LoopEnd/@Value").first?.stringValue,
                  let beats=Double(end),beats>0,beats<=16.05 else{return nil}
            let slots=Int((beats*4).rounded())
            let n=entries.count
            guard (n==slots || n*2==slots),n>0,slots<=64 else{return nil}
            let distance=slots/n
            var times=Array(repeating:Float.nan,count:n),levels=times
            for e in entries{
                guard let t=Float(e.attribute(forName:"Time")?.stringValue ?? ""), t.isFinite, abs(t)<128,
                      let vel=Float(e.attribute(forName:"Velocity")?.stringValue ?? ""),(0...127).contains(vel) else{return nil}
                let point=t*4/Float(distance)
                let at=(Int(point.rounded())%n+n)%n
                guard times[at].isNaN else{return nil}
                times[at]=point-point.rounded();levels[at]=vel
            }
            // Centre the measured envelope in log gain. A single velocity
            // outlier must not squash the rest of a performance. The DSP
            // balances this curve against the energy of the audible slices.
            // Subtract the typical pulse, not the earliest outlier.
            let anchors=stride(from:0,to:n,by:4/distance).map{times[$0]}.sorted()
            let center=anchors[anchors.count/2],mean=levels.reduce(0,+)/Float(n)
            let variance=levels.reduce(Float(0)){$0+($1-mean)*($1-mean)}/Float(n)
            let scale=0.43/max(10,sqrt(variance))
            // Zero marks an unmeasured position on eighth-note templates.
            // The built-in style supplies the missing subdivisions.
            var late=[Float](repeating:0,count:slots)
            var gain=[Float](repeating:0,count:slots)
            for i in 0..<n{
                late[i*distance]=(times[i]-center)*Float(distance)
                gain[i*distance]=exp(max(-0.85,min(0.62,(levels[i]-mean)*scale)))
            }
            return (late,gain)
        }
        precondition(names.count==22)
        return GrooveStyle.allCases.map{ style in
            if let title=style.newTitle {return style.profile(title,local:nil)}
            let pair=names[style.rawValue-1]
            return style.profile(pair.0,local:installed(pair.1))
        }
    }()
    static func install(_ core:OpaquePointer){
        for f in list{
            _=sprout_style(core,Int32(f.style.rawValue),Int32(f.style.period),Int32(f.late.count),f.late,f.gain,f.tint)
        }
    }
}

// Metadata only. Each pair points to the same performance in two pack
// layouts. Keep the original packet table boundaries before converting to 48k.
struct CAFRegion { let valid:Int, priming:Int, total:Int }
extension World {
    private static let installedApple:Groups = {
        guard decoder != nil else{return []}
        let system=URL(fileURLWithPath:"/Library/Audio/Apple Loops/Apple")
        let logic=fm.homeDirectoryForCurrentUser.appendingPathComponent("Music/Logic Pro Library.bundle/Apple Loops")
        var result=Groups()
        func add(_ group:String,_ rows:[(String,String,String,Double,Int,Int,Int)]) {
            var clips=[Groove]()
            for (name,path,library,bpm,valid,priming,total) in rows {
                let a=(system.appendingPathComponent(path),"Apple · CAF/AAC")
                let b=(logic.appendingPathComponent(library),"Logic · CAF/AAC")
                let useLogic=library.hasPrefix("z_Legacy/World/") || library.hasPrefix("z_Legacy/Jam Pack") || library.hasPrefix("Session Player/")
                let options=useLogic ? [b,a] : [a,b]
                guard let (url,credit)=options.first(where:{fm.isReadableFile(atPath:$0.0.path)}) else{continue}
                let region=CAFRegion(valid:valid,priming:priming,total:total)
                clips.append(Groove(group:group,title:name,source:credit,url:url,bpmOverride:bpm,caf:region))
            }
            if !clips.isEmpty{result.append((group,clips))}
        }
        add("非洲 · 鼓与罐",[
            ("Talking Drum","Apple Loops for GarageBand/African Talking Drum 05.caf","z_Legacy/World/African Talking Drum 05.caf",80.0,264600,2112,267264),
            ("Kpanlogo","Apple Loops for GarageBand/African Mist Kpanlogo 01.caf","z_Legacy/World/African Mist Kpanlogo 01.caf",102.0,103765,2112,106496),
            ("King Ensemble 01","Apple Loops for GarageBand/African King Ensemble 01.caf","z_Legacy/World/African King Ensemble 01.caf",110.0,96218,2112,99328),
            ("King Ensemble 02","Apple Loops for GarageBand/African King Ensemble 02.caf","z_Legacy/World/African King Ensemble 02.caf",110.0,192436,2112,194560),
            ("Tsonshi","Apple Loops for GarageBand/African King Tsonshi 01.caf","z_Legacy/World/African King Tsonshi 01.caf",110.0,192436,2112,194560),
            ("Udu · 陶鼓","Apple Loops for GarageBand/African Udu Drum 01.caf","z_Legacy/World/African Udu Drum 01.caf",100.0,211657,2112,214016),
            ("Caxixi · 篮铃","Apple Loops for GarageBand/African Rain Caxixi 01.caf","z_Legacy/World/African Rain Caxixi 01.caf",100.0,211680,2112,214016),
        ])
        add("埃及 · Darbouka",[
            ("Nile 01","Apple Loops for GarageBand/Egyptian Nile Darbouka 01.caf","z_Legacy/World/Egyptian Nile Darbouka 01.caf",100.8,210050,2112,212992),
            ("Nile 02","Apple Loops for GarageBand/Egyptian Nile Darbouka 02.caf","z_Legacy/World/Egyptian Nile Darbouka 02.caf",100.8,210066,2112,212992),
            ("Nile 03","Apple Loops for GarageBand/Egyptian Nile Darbouka 03.caf","z_Legacy/World/Egyptian Nile Darbouka 03.caf",100.6,210357,2112,212992),
        ])
        add("印度 · 双面鼓",[
            ("Pakhawaj","Apple Loops for GarageBand/Indian Pakawaj Drum 04.caf","z_Legacy/World/Indian Pakawaj Drum 04.caf",70.0,302417,2112,305152),
            ("Dholak 03","Apple Loops for GarageBand/Indian Dholak Drum 03.caf","z_Legacy/World/Indian Dholak Drum 03.caf",110.0,192497,2112,195584),
            ("Dholak 13","Apple Loops for GarageBand/Indian Dholak Drum 13.caf","z_Legacy/World/Indian Dholak Drum 13.caf",142.0,74553,2112,76800),
            ("Khol 01","Apple Loops for GarageBand/Indian Khol Drum 01.caf","z_Legacy/World/Indian Khol Drum 01.caf",110.0,192473,2112,195584),
            ("Khol 02","Apple Loops for GarageBand/Indian Khol Drum 02.caf","z_Legacy/World/Indian Khol Drum 02.caf",109.9,192568,2112,195584),
        ])
        add("古巴与巴西",[
            ("Timba Conga 01","Apple Loops for GarageBand/Cuban Timba Conga 01.caf","z_Legacy/World/Cuban Timba Conga 01.caf",90.0,117599,2112,119808),
            ("Timba Conga 06","Apple Loops for GarageBand/Cuban Timba Conga 06.caf","z_Legacy/World/Cuban Timba Conga 06.caf",90.0,117601,2112,119808),
            ("Timba Conga 10","Apple Loops for GarageBand/Cuban Timba Conga 10.caf","z_Legacy/World/Cuban Timba Conga 10.caf",90.0,117599,2112,119808),
            ("Caixa · 巴西军鼓","Apple Loops for GarageBand/Brazilian Caxia 01.caf","z_Legacy/World/Brazilian Caxia 01.caf",110.0,192436,2112,194560),
            ("Bembé · 牛铃","Apple Loops for GarageBand/Latin Bembe Cowbell.caf","z_Legacy/World/Latin Bembe Cowbell.caf",85.0,124517,2112,126976),
        ])
        add("拉丁 · 合奏",[
            ("Dulce 01","Apple Loops for GarageBand/Latin Dulce Percussion 01.caf","z_Legacy/World/Latin Dulce Percussion 01.caf",103.3,204852,2112,207872),
            ("Fire 01","Apple Loops for GarageBand/Latin Fire Percussion 01.caf","z_Legacy/World/Latin Fire Percussion 01.caf",80.0,264600,2112,267264),
            ("Fire 03","Apple Loops for GarageBand/Latin Fire Percussion 03.caf","z_Legacy/World/Latin Fire Percussion 03.caf",80.0,264600,2112,267264),
            ("Spice","Apple Loops for GarageBand/Latin Spice Percussion 01.caf","z_Legacy/World/Latin Spice Percussion 01.caf",113.3,373553,2112,375808),
            ("Danza 01","Apple Loops for GarageBand/Latin Danza Drumset 01.caf","z_Legacy/World/Latin Danza Drumset 01.caf",105.0,201600,2112,203776),
            ("Danza 03","Apple Loops for GarageBand/Latin Danza Drumset 03.caf","z_Legacy/World/Latin Danza Drumset 03.caf",105.0,201600,2112,203776),
        ])
        add("拉丁 · 手鼓",[
            ("Day Bongo 07","Apple Loops for GarageBand/Latin Day Bongo 07.caf","z_Legacy/World/Latin Day Bongo 07.caf",150.0,141121,2112,143360),
            ("Day Bongo 05","Apple Loops for GarageBand/Latin Day Bongo 05.caf","z_Legacy/World/Latin Day Bongo 05.caf",150.0,141121,2112,143360),
            ("Day Conga 01","Apple Loops for GarageBand/Latin Day Conga 01.caf","z_Legacy/World/Latin Day Conga 01.caf",150.0,282240,2112,284672),
            ("Day Conga 03","Apple Loops for GarageBand/Latin Day Conga 03.caf","z_Legacy/World/Latin Day Conga 03.caf",150.0,282239,2112,284672),
            ("Bongo Groove","Apple Loops for GarageBand/Bongo Groove 02.caf","z_Legacy/Apple Loops for GarageBand/Bongo Groove 02.caf",96.0,110259,2112,112640),
            ("Conga 02","Apple Loops for GarageBand/Conga Groove 02.caf","z_Legacy/Apple Loops for GarageBand/Conga Groove 02.caf",109.3,96809,2112,99328),
            ("Conga 04","Apple Loops for GarageBand/Conga Groove 04.caf","z_Legacy/Apple Loops for GarageBand/Conga Groove 04.caf",120.0,176400,2112,179200),
            ("Conga 07","Apple Loops for GarageBand/Conga Groove 07.caf","z_Legacy/Apple Loops for GarageBand/Conga Groove 07.caf",95.4,110903,2112,113664),
            ("Conga 08","Apple Loops for GarageBand/Conga Groove 08.caf","z_Legacy/Apple Loops for GarageBand/Conga Groove 08.caf",96.0,220500,2112,223232),
            ("Conga 11","Apple Loops for GarageBand/Conga Groove 11.caf","z_Legacy/Apple Loops for GarageBand/Conga Groove 11.caf",100.0,211680,2112,214016),
        ])
        add("沙锤与响棒",[
            ("Maracas","Apple Loops for GarageBand/Big Maracas 05.caf","z_Legacy/Jam Pack Rhythm Section/Big Maracas 05.caf",110.0,192436,2112,194560),
            ("Claves","Apple Loops for GarageBand/Clave 03.caf","z_Legacy/Apple Loops for GarageBand/Clave 03.caf",96.0,220500,2112,223232),
            ("Cowbell","Apple Loops for GarageBand/Cowbell Groove 01.caf","z_Legacy/Apple Loops for GarageBand/Cowbell Groove 01.caf",96.0,220500,2112,223232),
            ("Güiro","Apple Loops for GarageBand/Latin Day Guiro 04.caf","z_Legacy/World/Latin Day Guiro 04.caf",150.0,282239,2112,284672),
            ("Shaker 01","Apple Loops for GarageBand/Shaker 01.caf","z_Legacy/Apple Loops for GarageBand/Shaker 01.caf",93.9,225385,2112,228352),
            ("Shaker 05","Apple Loops for GarageBand/Shaker 05.caf","z_Legacy/Apple Loops for GarageBand/Shaker 05.caf",106.5,198837,2112,201728),
            ("Tambourine","Apple Loops for GarageBand/Tambourine 01.caf","z_Legacy/Apple Loops for GarageBand/Tambourine 01.caf",130.0,162802,2112,165888),
        ])
        add("爵士乐器",[
            ("Breathless Harp","04 Modern RnB/Breathless Harp.caf","z_Legacy/04 Modern RnB/Breathless Harp.caf",109.0,388403,2112,391168),
            ("Jazz Hustle Flute 01","Apple Loops for GarageBand/Jazz Hustle Flute 01.caf","z_Legacy/Jam Pack Remix Tools/Jazz Hustle Flute 01.caf",120.0,176400,2112,179200),
            ("Jazz Hustle Sax 01","Apple Loops for GarageBand/Jazz Hustle Sax 01.caf","z_Legacy/Jam Pack Remix Tools/Jazz Hustle Sax 01.caf",120.0,176400,2112,179200),
            ("Jazz Hustle Sax 02","Apple Loops for GarageBand/Jazz Hustle Sax 02.caf","z_Legacy/Jam Pack Remix Tools/Jazz Hustle Sax 02.caf",120.0,176400,2112,179200),
            ("Upright Funk Bass 01","Apple Loops for GarageBand/Upright Funk Bass 01.caf","z_Legacy/Apple Loops for GarageBand/Upright Funk Bass 01.caf",100.0,423360,2112,425984)
        ])
        add("爵士与布鲁斯",[
            ("Brush Train 27","Apple Loops for GarageBand/Brush Train Drumset 27.caf","z_Legacy/Jam Pack Rhythm Section/Brush Train Drumset 27.caf",120.0,176400,2112,179200),
            ("Brush Train 01","Apple Loops for GarageBand/Brush Train Drumset 01.caf","z_Legacy/Jam Pack Rhythm Section/Brush Train Drumset 01.caf",120.0,88200,2112,91136),
            ("Brush Train 05","Apple Loops for GarageBand/Brush Train Drumset 05.caf","z_Legacy/Jam Pack Rhythm Section/Brush Train Drumset 05.caf",120.0,176400,2112,179200),
            ("Bebop 08","Apple Loops for GarageBand/Bebop Drumset 08.caf","z_Legacy/Jam Pack Rhythm Section/Bebop Drumset 08.caf",135.0,313600,2112,316416),
            ("Bebop 09","Apple Loops for GarageBand/Bebop Drumset 09.caf","z_Legacy/Jam Pack Rhythm Section/Bebop Drumset 09.caf",135.0,313600,2112,316416),
            ("Chicago Blues","Apple Loops for GarageBand/Chicago Blues Drumset 01.caf","z_Legacy/Jam Pack Rhythm Section/Chicago Blues Drumset 01.caf",125.0,169344,2112,172032),
            ("60s Shuffle","Apple Loops for GarageBand/60s Shuffle Drumset 01.caf","z_Legacy/Jam Pack Rhythm Section/60s Shuffle Drumset 01.caf",125.0,169344,2112,172032),
        ])
        add("Funk 与鼓组",[
            ("Funky Shuffle 01","Apple Loops for GarageBand/Funky Shuffle Drumset 01.caf","z_Legacy/Jam Pack Rhythm Section/Funky Shuffle Drumset 01.caf",98.0,216000,2112,218112),
            ("Funky Shuffle 21","Apple Loops for GarageBand/Funky Shuffle Drumset 21.caf","z_Legacy/Jam Pack Rhythm Section/Funky Shuffle Drumset 21.caf",98.0,108000,2112,110592),
            ("Half Time Funk","Apple Loops for GarageBand/Half Time Funk Drumset 01.caf","z_Legacy/Jam Pack Rhythm Section/Half Time Funk Drumset 01.caf",105.0,201600,2112,203776),
            ("Funked Out","Apple Loops for GarageBand/Funked Out Drumset 02.caf","z_Legacy/Jam Pack Rhythm Section/Funked Out Drumset 02.caf",105.0,201600,2112,203776),
            ("Sidestick","Apple Loops for GarageBand/Sidestick Drumset 03.caf","z_Legacy/Jam Pack Rhythm Section/Sidestick Drumset 03.caf",120.0,176400,2112,179200),
            ("Solid 70s 04","Apple Loops for GarageBand/Solid 70s Drumset 04.caf","z_Legacy/Jam Pack Rhythm Section/Solid 70s Drumset 04.caf",95.0,111410,2112,113664),
            ("Solid 70s 37","Apple Loops for GarageBand/Solid 70s Drumset 37.caf","z_Legacy/Jam Pack Rhythm Section/Solid 70s Drumset 37.caf",95.0,222821,2112,225280),
            ("Roots Songwriter","Session Player/Roots Songwriter Drums 05.caf","Session Player/Roots Songwriter Drums 05.caf",95.0,891284,2112,893952),
        ])
        add("Vintage Breaks",[
            ("Freestyle Conga","10 Vintage Breaks/Freestyle Conga Topper.caf","Vintage Breaks/Freestyle Conga Topper.caf",127.0,1333418,2112,1336320),
            ("Bongo Classic","10 Vintage Breaks/Bongo Classic Break.caf","Vintage Breaks/Bongo Classic Break.caf",110.0,769746,2112,772096),
            ("Conga Madness","10 Vintage Breaks/Conga Madness Break.caf","Vintage Breaks/Conga Madness Break.caf",120.0,352800,2112,355328),
            ("Clave Funk","Apple Loops for GarageBand/Clave Funk Break.caf","Vintage Breaks/Clave Funk Break.caf",92.0,460174,2112,462848),
            ("Funky Bell","10 Vintage Breaks/Funky Bell Break.caf","Vintage Breaks/Funky Bell Break.caf",110.0,384873,2112,387072),
            ("Güiro Funk","10 Vintage Breaks/Guiro Funk Break.caf","Vintage Breaks/Guiro Funk Break.caf",120.0,705600,2112,708608),
            ("Little Conga","10 Vintage Breaks/Little Conga Break.caf","Vintage Breaks/Little Conga Break.caf",82.0,516293,2112,519168),
            ("Freestyle Conga Break","10 Vintage Breaks/Freestyle Conga Break.caf","Vintage Breaks/Freestyle Conga Break.caf",120.0,352800,2112,355328),
        ])
        return result
    }()
}

// Region presets are views of the user's existing recordings. The region
// describes the meter reference only. Keep the actual source visible.
extension World {
    private static let backupDrum:[String:String]=[
        "Bendir":"381443", "Tef":"381440", "Darbuka":"381442",
        "打击乐合奏":"381441", "Khol 01":"381442", "Khol 02":"381444",
        "Dholak 13":"381443", "Nile 01":"17884", "Nile 02":"381442",
        "Nile 03":"17886", "西非 · Djembe":"17887", "Pandeiro · 框鼓":"381440"
    ]
    static let regionGroups:Groups = {
        let sources=direct+apple
        let field=fieldGroups.flatMap{$0.1}
        var sets=Groups()
        func add(_ group:String,_ rows:[(String,BarChoice,String)]) {
            var choices=[Groove]()
            for (name,meter,donor) in rows{
                // Missing local packs must not hide the meter recipes. Use
                // the same included drum for all variants of one donor.
                let alternate=meter == .recorded ? nil:field.first{
                    $0.url.deletingPathExtension().lastPathComponent == backupDrum[donor]
                }
                guard let source=sources.first(where:{$0.title==donor}) ?? alternate else{continue}
                let label=meter == .recorded ? "原录音":"改拍 · 非原生"
                let instrument=source.group=="埃及 · Darbouka" ? "Darbouka "+source.title:source.title
                var g=Groove(group:group,title:name,source:label+" · "+instrument,url:source.url,
                        bpmOverride:source.bpmOverride,caf:source.caf,native:source.native)
                g.regionalMeter=meter
                choices.append(g)
            }
            if !choices.isEmpty{sets.append((group,choices))}
        }
        add("保加利亚",[
            ("Paidushko",.shortFive8,"打击乐合奏"),
            ("Rachenitsa",.seven8,"Khol 01"),
            ("七拍 · 长起",.longSeven8,"Khol 02"),
            ("九拍 · 长收",.nineShort8,"Dholak 13"),
            ("Kopanitsa",.eleven8,"Nile 03"),
            ("十三拍",.thirteen8,"西非 · Djembe"),
            ("Buchimish · 十五拍",.fifteen8,"Pandeiro · 框鼓")
        ])
        add("新疆",[
            ("帕米尔 · 五拍",.five8,"Pandeiro · 框鼓"),
            ("帕米尔 · 七拍",.longSeven8,"Pandeiro · 框鼓"),
            ("赛乃姆 · 四拍",.fourSplit,"Nile 02"),
            ("九拍 · 三组",.nine8,"Khol 01")
        ])
        add("土耳其",[
            ("五拍 · 短起",.shortFive8,"Nile 02"),
            ("七拍 · 长收",.seven8,"Pandeiro · 框鼓"),
            ("Aksak · 九拍",.nineShort8,"Nile 01"),
            ("九拍 · 长起",.nineLong8,"Pandeiro · 框鼓"),
            ("九拍 · 长在第三组",.nineMiddle8,"Nile 03")
        ])
        add("北非",[
            ("埃及 · Nile 01",.recorded,"Nile 01"),
            ("埃及 · Nile 02",.recorded,"Nile 02"),
            ("埃及 · Nile 03",.recorded,"Nile 03"),
            ("摩洛哥 · 六拍",.six8,"Nile 02"),
            ("突尼斯 · 六拍",.six8,"Pandeiro · 框鼓")
        ])
        // Stable portable arrangements for signatures otherwise found only
        // in optional packs. No event or timing data from those recordings.
        add("通用",[
            ("Bendir 二拍",.two2,"Bendir"),
            ("Tef 三拍",.three,"Tef"),
            ("Darbuka 五拍",.five,"Darbuka")
        ])
        return sets
    }()
    static let regions=regionGroups.flatMap{$0.1}
}
