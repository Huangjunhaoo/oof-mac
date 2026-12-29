import Foundation

// Raw values are shared by the render graph, older banks and Q/R snapshots.
// Quick Cook has live controls and a route, but no preset selector.
enum FXKind:Int,CaseIterable {
    case thin,reply,unison,morph,onward,echo,space,room,eq,compress,resonate
    // 147 is already E's modulation rate. Never extend the old route span.
    var routeKey:Int {self == .resonate ? 162:137+rawValue}
    var numbered:Bool {self != .unison && self != .morph}
    static let presetEffects=allCases.filter{$0.numbered}
    var title:String {["留白","过门","齐奏","变形","切片与定格","回声","大混响","混响","均衡","压缩","共振"][rawValue]}
    var key:String {["S","G","U","C","F·V","E","D","","","","Z"][rawValue]}
    // The old reply ID and parameter indices are part of the project format.
    static let fillPatterns=["自动","连打","切分","留空","渐密"]
    // Entries 0...4 are stored in existing projects. Append new divisions.
    static let echoDivisions=["1/16","1/8T","1/8","1/8.","1/4T","1/16T","1/16.","1/4","1/4."]
    static let echoColors=["磁带饱和","失真","五度共振","声像摆动","高八度","Dub滤波","环形调制","低保真"]
    private static let shortEchoColors=["磁带","失真","五度","摆动","八度","Dub","环调","低保真"]
    private static func echoLabel(_ v:[Int])->String {
        let note=echoDivisions[v[2]]
        return v.count>=8 && v[6]>0 ? note+" "+shortEchoColors[v[7]]:note
    }
    static let resonateModes=["弹拨","低音","铜钟","竖琴","和弦","倒吸","点阵","弦乐","问答","失控"]
    static let resonateRoots=["C","C♯","D","E♭","E","F","F♯","G","A♭","A","B♭","B"]
    static let resonateScales=["小调五声","大调五声","自然小调","自然大调","多利亚","全音"]
    static let resonateDivisions=["1/4","1/8","1/16","1/8T"]
    static let resonateColors=["原声","弹簧","失真","环形调制","磁带"]
    static let fillHint="右键 G 选预设。播放时点 G，从当拍或下一拍开始，打到过门轨的小节末。再点可取消或在下一拍收回。"
    static let fillPairHint="A+B 智能分工。重拍稳的轨打底，另一轨过门。两轨相近时轮流过门。"
    var keys:[Int] {
        switch self {
        case .thin:return [125,126]
        case .reply:return [127,128,129]
        case .unison:return [131,132]
        case .morph:return [42,130]
        case .onward:return []
        case .echo:return [117,118,119,120,147,148,152,153]
        case .space:return [121,122,123,124,149,150,151]
        case .room:return [112,133,134]
        case .eq:return [113,114,115,116]
        case .compress:return [-1,135,136]
        case .resonate:return Array(154...161)+[164]
        }
    }
    static let ranges:[ClosedRange<Int>]=[
        -60...60,-60...60,-60...60,0...100,0...150,0...110,0...8,0...100,
        0...150,5...60,0...100,0...100,1...8,1...16,0...150,25...150,0...4,0...100,
        0...150,0...150,0...150,0...100,5...80,25...150,5...1200,0...100,0...7,0...100,0...7,
        0...100,0...7,
        0...9,0...11,0...5,0...100,1...3,0...3,0...4,0...150,-2...2]
    func range(_ i:Int)->ClosedRange<Int>{
        if self == .onward {return PedalBank.ranges[i]}
        let k=keys[i]
        if k==42 {return 0...(Player.scatterNames.count-1)}
        if k<113 {return 0...100}
        return Self.ranges[FXState.offset(k)]
    }
    func accepts(_ values:[Int])->Bool {
        values.count == (self == .onward ? PedalBank.ranges.count:keys.count) &&
            values.indices.allSatisfy{range($0).contains(values[$0])}
    }
    // Level, feedback, division, brightness, mod rate / depth, colour amount / type.
    static let echoPresets = [
        [100,100,3,50,45,0,0,0], [86,64,0,62,45,0,77,1], [89,79,1,49,45,0,78,2], [92,86,2,59,45,0,86,3],
        [94,93,7,34,45,0,85,5], [88,82,4,58,45,0,82,4], [80,71,6,57,45,0,72,6], [89,88,8,46,45,0,83,7]
    ]
    fileprivate static let legacyEcho = [
        [100,100,3,50],[77,57,0,64],[88,85,1,46],[84,82,2,66],
        [87,106,3,23],[90,96,4,48],[67,76,3,81],[80,109,2,32]
    ].map{$0+[45,0]}
    // Level, time, distance, brightness, space, colour amount, colour type.
    // The initial pairings reproduce the model-specific colours of 0.5.19.
    static let spacePresets:[[Int]] = [
        [100,27,50,50,0,66,0], [94,6,12,60,1,86,1], [104,22,87,30,2,82,2], [93,5,32,53,3,88,3],
        [100,46,72,44,4,88,4], [94,17,38,66,5,95,5], [92,19,43,65,6,88,6], [99,10,40,59,7,96,7]
    ]
    fileprivate static let legacySpace = [
        [100,27,50,50],[65,7,20,62],[78,19,35,34],[104,40,77,42],
        [84,24,57,85],[98,52,93,25],[116,10,68,56],[90,60,64,64]
    ]
    // Mode, root, scale, density, span, minimum interval, colour, wet level, octave shift.
    // Keep a common tonal centre when borrowing sounds in the middle of a bar.
    static let resonatePresets = [
        [0,0,0,75,2,2,0,60,0], [1,0,0,90,1,1,4,62,0], [2,0,4,64,2,1,1,49,0],
        [3,0,1,86,3,2,0,57,0], [4,0,2,72,2,1,4,52,0], [5,0,0,66,2,0,1,68,0],
        [6,0,0,78,2,1,4,58,0], [7,0,2,62,2,0,0,62,0], [8,0,4,90,3,3,0,64,0],
        [9,0,5,96,3,2,3,51,0]
    ]
    // Slot one reproduces the actual performance, including the bus and F/V.
    static let original:[[[Int]]] = [
        [[8,8],[2,4],[4,8],[6,12],[8,2],[5,16],[3,1],[8,16]],
        [[100,100,0],[70,55,0],[93,85,1],[90,90,2],[92,80,3],[94,110,4],[76,145,0],[115,52,2]],
        [], // The former unison row stays reserved so later IDs never shift.
        [], // Morph is an algorithm selector, not a tone bank.
        [[100,50,0,0,457,8,0,80,-12,34,1,127,66,84,0,41,82,2,0,1,1,1,1,120,0,-6,1,0,0,1,0,0,0,0,1,0,1,1,0,0,86,1,0,0,0]]
            + (1...7).map{PedalBank.defaults($0)},
        echoPresets,
        spacePresets,
        [[59,100,50],[0,100,50],[17,65,42],[30,85,59],[46,119,44],[55,128,72],[67,116,25],[81,150,56]],
        [[0,0,0,70],[27,4,-12,82],[-6,0,27,80],[0,-22,13,74],[-14,23,6,79],[31,-16,23,92],[-24,8,16,68],[12,-5,-30,70]],
        [[100,22,100],[0,22,100],[28,35,60],[46,12,86],[56,52,107],[75,28,118],[91,8,95],[100,65,145]],
        resonatePresets
    ]
    var factory:[[Int]]{Self.original[rawValue]}
    var labels:[String] {
        switch self {
        case .thin:return ["默认","轻减","减半","三拍","半拍","缓减","一格","四拍"]
        case .reply:return ["默认","轻敲","连打","切分","留空","渐密","密集","重切分"]
        case .unison:return []
        case .morph:return []
        case .onward:return ["默认"] + Array(PedalBank.names.dropFirst())
        case .echo:return ["默认"] + Self.echoPresets.dropFirst().map(Self.echoLabel)
        case .space:return ["默认","近场","远场","小房间","大厅","弹簧","钢板","门限"]
        case .room:return ["默认","干声","小房间","中房间","宽声场","偏亮","偏暗","最宽"]
        case .eq:return ["默认","加低频","加高频","减中频","加中频","提两端","减低频","减高频"]
        case .compress:return ["默认","直通","轻压","快压","慢压","中压","快起压","重压"]
        case .resonate:return Self.resonateModes
        }
    }
    // Keep the short description tied to the actual saved settings, even
    // when the user copies a sound to a different number.
    func describe(_ v:[Int])->String {
        guard !v.isEmpty else{return "空位"}
        if let i=factory.firstIndex(of:v),i>0 {return labels[i]}
        switch self {
        case .morph:return Player.scatterNames[v[0]]
        case .resonate:return Self.resonateModes[v[0]]
        case .onward:
            if v[6]>0{return "半速"}
            if v[26]>0{return "倒放"}
            if v[12]>88{return "高八度"}
            if v[12]<40{return "低八度"}
            if v[13]<44{return "降采样"}
            if v[14]==2{return "合唱"}
            return "切片"
        case .thin:return v[0]<4 ? "轻减":v[1]>10 ? "慢减":v[1]<4 ? "快减":"留白"
        case .reply:
            if v[2]>0 {return Self.fillPatterns[v[2]]}
            return v[1]>110 ? "密集":v[1]<72 ? "稀疏":Self.fillPatterns[0]
        case .unison:return ""
        case .echo:return Self.echoLabel(v)
        case .space:
            if v.count>=5,v[4]>0,labels.indices.contains(v[4]) {return labels[v[4]]}
            if let i=Self.legacySpace.firstIndex(of:Array(v.prefix(4))),i>0 {
                return ["默认","近场","偏暖","远场","偏亮","偏暗","快开","慢开"][i]
            }
            return v[1]>34 ? "慢开":v[1]<15 ? "快开":v[2]>60 ? "远场":v[2]<40 ? "近场":"混响"
        case .room:return v[0]==0 ? "干声":v[1]>110 ? "宽声场":v[2]<40 ? "偏暗":v[2]>60 ? "偏亮":"房间"
        case .eq:
            let i=(0..<3).max{abs(v[$0])<abs(v[$1])}!
            return v[i]==0 ? "平直":(v[i]>0 ? "加":"减")+["低频","中频","高频"][i]
        case .compress:return v[0]==0 ? "直通":v[1]>40 ? "慢起压":v[1]<15 ? "快起压":v[0]<45 ? "轻压":"压缩"
        }
    }
}
// The routing follows each processor, independently of both preset banks.
// The raw value is a lane mask shared with the audio callback.
enum FXRoute:Int,Codable,CaseIterable {
    case a=1,b=2,both=3
    var label:String{self == .a ? "A":self == .b ? "B":"A+B"}
    func includes(_ input:FXRoute)->Bool{(rawValue & input.rawValue)==input.rawValue}
}
struct FXState:Codable,Equatable {
    // Omitted by 0.4.32–33, which always processed the combined signal.
    var routes:[FXRoute]?=nil
    // Optional live override [root, scale]. The numbered tone and its
    // working copy keep their original key, including across Q/R recall.
    var resonanceKey:[Int]?=nil
    // 137...146 are the original route bits, including G and U.
    // 162 and 163 are Z's route and gate. Skip both in the saved controls.
    static let keys=Array(113...136)+Array(147...161)+[164]
    static func offset(_ k:Int)->Int{k>=164 ? k-164+39 : k>=147 ? k-147+24:k-113}
    var parameters=Self.keys.map{Int(sprout_fx_default(Int32($0)))}
    // A session's Q/R copies can be re-saved before either is recalled.
    // Keep their old wire format until we can consult the local bank.
    fileprivate var missingSpaceFields=0
    // Check saved rows against the original shape, before adding Z. This
    // distinguishes an old file from a truncated bank of current sounds.
    fileprivate private(set) var decodedRowCount=FXKind.allCases.count
    fileprivate private(set) var decodedWithoutOctave=false
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.routes==rhs.routes && lhs.parameters==rhs.parameters && lhs.resonanceKey==rhs.resonanceKey &&
        lhs.selected==rhs.selected && lhs.missingSpaceFields==rhs.missingSpaceFields
    }
    init(){
        // The bare DSP defaults to bypass. A new bank starts on D1.
        parameters[Self.offset(150)]=FXKind.spacePresets[0][5]
        lockCurrentKey()
    }
    mutating func lockCurrentKey(){
        resonanceKey=[parameters[Self.offset(155)],parameters[Self.offset(156)]]
    }
    enum CodingKeys:String,CodingKey{case routes,parameters,selected,resonanceKey}
    func encode(to encoder:Encoder)throws{
        var box=encoder.container(keyedBy:CodingKeys.self)
        let count=missingSpaceFields>0 ? FXKind.resonate.rawValue:selected.count
        try box.encodeIfPresent(missingSpaceFields>0 ? routes.map{Array($0.prefix(count))}:routes,forKey:.routes)
        let length=missingSpaceFields>0 ? Self.offset(152)-missingSpaceFields:parameters.count
        try box.encode(Array(parameters.prefix(length)),forKey:.parameters)
        try box.encode(Array(selected.prefix(count)),forKey:.selected)
        // Old unlocked sessions omitted this field. Write an explicit null
        // for manual unlocks so they survive future launches and Q/R.
        try box.encode(resonanceKey,forKey:.resonanceKey)
    }
    init(from decoder:Decoder)throws{
        let box=try decoder.container(keyedBy:CodingKeys.self)
        routes=try box.decodeIfPresent([FXRoute].self,forKey:.routes)
        parameters=try box.decode([Int].self,forKey:.parameters)
        selected=try box.decode([Int].self,forKey:.selected)
        resonanceKey=try box.decodeIfPresent([Int].self,forKey:.resonanceKey)
        decodedRowCount=selected.count
        let priorCount=FXKind.resonate.rawValue
        if parameters.count==24 {parameters += [45,0]}
        if (26...28).contains(parameters.count) {
            missingSpaceFields=Self.offset(152)-parameters.count
            parameters += Array(repeating:0,count:missingSpaceFields)
            // The sounding model may differ from the selected slot's model.
            parameters[Self.offset(151)]=parameters[Self.offset(149)]
        }
        // Projects and Q/R store performances, not references to factory tones.
        // Preserve the exact old echo, even if its slot in the bank is refreshed.
        if parameters.count==Self.offset(152) {parameters += [0,0]}
        // 0.5.25 and earlier have ten effect rows. Z is appended to both
        // arrays, not inserted after C: that would remap the bus presets.
        if parameters.count==Self.offset(154),decodedRowCount==priorCount,
           routes == nil || routes?.count==priorCount {
            parameters += FXKind.resonatePresets[0]
            selected.append(0)
            routes?.append(.both)
        }else if parameters.count==Self.offset(164),decodedRowCount==FXKind.allCases.count,
                 (0...100).contains(parameters[Self.offset(161)]) {
            // 0.5.26 and 0.5.27: a live or Q/R copy can differ from the
            // bank sound. Preserve its level and span, and transpose by zero.
            decodedWithoutOctave=true
            parameters.append(0)
        }
        // Upgrade only after Z controls have been added to older sessions.
        // Use the actual performance key, even if it differs from the preset.
        if !box.contains(.resonanceKey),parameters.count==Self.keys.count {
            lockCurrentKey()
        }
        // A session or a Q/R snapshot may refer to a former C or U preset.
        for fx in FXKind.allCases where !fx.numbered && selected.indices.contains(fx.rawValue){
            selected[fx.rawValue]=0
        }
    }
    var selected=Array(repeating:0,count:FXKind.allCases.count)
    var valid:Bool {
        if let k=resonanceKey {
            guard k.count==2,FXKind.resonateRoots.indices.contains(k[0]),
                  FXKind.resonateScales.indices.contains(k[1]) else{return false}
        }
        return (routes == nil || routes?.count==FXKind.allCases.count) &&
        selected.count==FXKind.allCases.count && selected.allSatisfy{FXBank.slots.contains($0)} &&
        parameters.count==FXKind.ranges.count && parameters.indices.allSatisfy{FXKind.ranges[$0].contains(parameters[$0])}
    }
}
struct FXBank:Codable,Equatable {
    static let storage="SproutFXBank1"
    static let slots=0..<10
    static let userSlots=8..<10
    var saved=FXKind.original.map{$0.isEmpty ? [] : $0 + Array(repeating:[],count:FXBank.slots.count-$0.count)}
    var live=FXState()
    var revisedVoices:Bool?=true
    // A missing entry follows the sound's automatic label, including old banks.
    var names:[String:String]?
    static func nameKey(_ fx:FXKind,_ slot:Int)->String{"\(fx.rawValue).\(slot)"}
    static let nameLimit=24
    static func cleanName(_ text:String)->String {
        let line=text.split(whereSeparator:{$0.isWhitespace || $0.isNewline}).joined(separator:" ")
        let name=String(line.prefix(nameLimit)).trimmingCharacters(in:.whitespaces)
        // Bound even multi-scalar characters so a full bank fits the 64 KiB reader.
        guard name.utf8.count<=256,!name.unicodeScalars.contains(where:{$0.properties.generalCategory == .control}) else{return ""}
        return name
    }
    var valid:Bool {
        live.valid && saved.count==FXKind.allCases.count && FXKind.allCases.allSatisfy{fx in
            let row=saved[fx.rawValue]
            if !fx.numbered {return row.isEmpty && live.selected[fx.rawValue]==0}
            return row.count==Self.slots.count && !row[live.selected[fx.rawValue]].isEmpty &&
                row.indices.allSatisfy{i in
                    (!fx.factory.indices.contains(i) && row[i].isEmpty) || fx.accepts(row[i])
                }
        }
    }
    private mutating func upgradeEchoBank(){
        let e=FXKind.echo.rawValue,keys=FXKind.echo.keys
        for i in saved[e].indices {
            var row=saved[e][i]
            if row.count==4 {row += [45,0]}
            guard row.count==6 else{continue}
            row += [0,0]
            if FXKind.legacyEcho.indices.contains(i),names?[Self.nameKey(.echo,i)]==nil,
               row==FXKind.legacyEcho[i]+[0,0] {
                // Only replace the active bank sound if it also exactly matches.
                if live.selected[e]==i,keys.map({live.parameters[FXState.offset($0)]})==row {
                    for (k,v) in zip(keys,FXKind.echoPresets[i]) {live.parameters[FXState.offset(k)]=v}
                }
                row=FXKind.echoPresets[i]
            }
            saved[e][i]=row
        }
    }
    // Only pre-0.5.19 factory slots need the older colour amount migration.
    // 0.5.19 already stored all six values, including zero or custom amounts.
    private func previousSpace(_ slot:Int)->[Int]? {
        guard live.missingSpaceFields>1,FXKind.spacePresets.indices.contains(slot),
              names?[Self.nameKey(.space,slot)]==nil else{return nil}
        return live.missingSpaceFields==3 ? FXKind.legacySpace[slot]:Array(FXKind.spacePresets[slot].prefix(5))
    }
    private mutating func upgradeSpaceBank(){
        let missing=live.missingSpaceFields
        guard missing>0 else{return}
        let d=FXKind.space.rawValue
        for i in saved[d].indices where saved[d][i].count==FXKind.space.keys.count-missing {
            if saved[d][i]==previousSpace(i) {
                saved[d][i]=FXKind.spacePresets[i]
            }else{
                var row=saved[d][i]
                row+=Array(repeating:0,count:missing-1)
                row.append(row[4])
                saved[d][i]=row
            }
        }
        resolveSpaceState()
    }
    fileprivate mutating func resolveSpaceState(){
        guard live.missingSpaceFields>0 else{return}
        defer{live.missingSpaceFields=0}
        let d=FXKind.space.rawValue,slot=live.selected[d],keys=FXKind.space.keys
        guard let original=previousSpace(slot),saved[d].indices.contains(slot),
              saved[d][slot]==FXKind.spacePresets[slot],
              keys.prefix(original.count).map({live.parameters[FXState.offset($0)]})==original else{return}
        for (key,value) in zip(keys,FXKind.spacePresets[slot]) {live.parameters[FXState.offset(key)]=value}
    }
    private mutating func expandBank()->Bool {
        guard live.valid,saved.count==live.decodedRowCount else{return false}
        if saved.count==FXKind.resonate.rawValue {
            // The eight-slot format predates Z. Upgrade its original rows
            // first, otherwise Z's ten sounds defeat the old width check.
            let rows=FXKind.presetEffects.filter{$0 != .resonate}
            if rows.allSatisfy({saved[$0.rawValue].count==Self.userSlots.lowerBound}) {
                for fx in rows {saved[fx.rawValue] += [[],[]]}
            }
            saved.append(FXKind.resonatePresets)
        }else if live.decodedWithoutOctave {
            // Require the complete legacy shape. Never repair an isolated
            // truncated slot in a current bank by guessing the lost octave.
            let z=FXKind.resonate.rawValue
            guard saved[z].count==Self.slots.count,
                  saved[z].allSatisfy({$0.count==8 && (0...100).contains($0[7])}) else{return false}
            for i in saved[z].indices { saved[z][i].append(0) }
        }
        return saved.count==FXKind.allCases.count
    }
    static func read(_ data:Data)->FXBank?{
        guard data.count<=65536,var bank=try? JSONDecoder().decode(Self.self,from:data) else{return nil}
        guard bank.expandBank() else{return nil}
        // Keep the old live voice and drum levels, even when the user had
        // edited a numbered sound. No preset is applied during migration.
        for fx in FXKind.allCases where !fx.numbered {
            bank.saved[fx.rawValue]=[]
            bank.live.selected[fx.rawValue]=0
        }
        bank.upgradeEchoBank()
        bank.upgradeSpaceBank()
        if bank.revisedVoices != true {
            PedalBank.refreshFactory(&bank.saved[FXKind.onward.rawValue])
            bank.revisedVoices=true
        }
        return bank.valid ? bank:nil
    }
    // The portable file contains just the numeric rows and active controls.
    // A packaged bank is already migrated. Never replay legacy voice upgrades
    // on a user slot deliberately set to sound like an earlier factory voice.
    private struct Packed:Codable {
        let saved:[[[Int]]]
        let live:FXState
    }
    func packedData() throws -> Data {
        guard valid else{throw EncodingError.invalidValue(self,.init(codingPath:[],debugDescription:"Invalid FX bank"))}
        let encoder=JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(Packed(saved:saved,live:live))
    }
    static func readPacked(_ data:Data)->FXBank?{
        guard data.count<=65536,let pack=try? JSONDecoder().decode(Packed.self,from:data) else{return nil}
        var bank=FXBank(saved:pack.saved,live:pack.live)
        guard bank.expandBank() else{return nil}
        bank.upgradeEchoBank()
        bank.upgradeSpaceBank()
        return bank.valid ? bank:nil
    }
    static func bundledData()->Data?{
        guard let url=Bundle.main.url(forResource:"Tones",withExtension:"json"),
              let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=65536 else{return nil}
        return try? Data(contentsOf:url)
    }
    func persist(_ defaults:UserDefaults){
        if let data=try? JSONEncoder().encode(self){defaults.set(data,forKey:Self.storage)}
    }
}

extension Player {
    func route(_ fx:FXKind)->FXRoute {tones.live.routes?[fx.rawValue] ?? .both}
    func setRoute(_ fx:FXKind,_ selected:FXRoute){
        guard selected != route(fx) else{return}
        var routes=tones.live.routes ?? Array(repeating:.both,count:FXKind.allCases.count)
        routes[fx.rawValue]=selected
        tones.live.routes=routes
        pool.set(fx.routeKey,selected.rawValue)
        warnRoute()
        if fx == .unison && unisonEnabled && missingUnisonSource {
            setUnisonEnabled(false)
            warnRoute("齐奏 · 请先载入 B 轨或选 A+B")
        }
        scheduleToneWrite()
    }
    func syncFX(){
        if tones.live.missingSpaceFields>0 {tones.resolveSpaceState()}
        let zKeys=FXKind.resonate.keys
        for (i,value) in tones.live.parameters.enumerated() where !zKeys.contains(FXState.keys[i]) {
            pool.set(FXState.keys[i],value)
        }
        if previewSlot(.resonate)==nil {publishPreview(.resonate)}
        for fx in FXKind.allCases {pool.set(fx.routeKey,route(fx).rawValue)}
        if unisonEnabled && missingUnisonSource {setUnisonEnabled(false)}
        syncPreviews()
    }
    func receivesCapture(_ fx:FXKind)->Bool {
        let source=route(.onward)
        return (source != .b || secondPlayer?.ready == true) && route(fx).includes(source)
    }
    func routedStatus(_ fx:FXKind,_ name:String)->String {
        let destination=route(fx)
        return destination == .both ? name:destination.label+" "+name
    }
    private var replyTrack:Player {
        let target=route(.reply)
        return target == .b || (target == .both && replyOnB) ? secondPlayer ?? self:self
    }
    var replyUnit:Int{replyTrack.activeUnit}
    var replySize:Int{replyTrack.displayBarSize}
    var fillStatus:String {
        guard replyStage != 0 else{return ""}
        let prefix=secondPlayer?.ready == true ? (replyTrack === self ? "A ":"B "):""
        switch replyStage {
        case 1:return prefix+"过门 · 等下一拍"
        case 2:
            if replyTrack.freeCook{return prefix+"过门中"}
            let beats=max(1,(replyLeft+replyUnit-1)/replyUnit)
            return prefix+"过门 · 还剩 \(beats) 拍"
        case 3:return prefix+"过门 · 下一拍收回"
        default:return prefix+"过门 · 没有可用的鼓点"
        }
    }

    // Commit both notes together, before the new Q snapshot or any latched
    // gate is restored. Do not call editFX: loading a song is not an edit
    // of the shared preset. An unlocked preset change still recalls its key.
    func applySongKey(_ key:SongKey){
        guard key.valid else{return}
        if resonanceKeyLocked {
            tones.live.resonanceKey=[key.root,key.scale]
        }else{
            let keys=FXKind.resonate.keys
            tones.live.parameters[FXState.offset(keys[1])]=key.root
            tones.live.parameters[FXState.offset(keys[2])]=key.scale
        }
        publishPreview(.resonate)
    }
    var resonanceKeyLocked:Bool{tones.live.resonanceKey != nil}
    func setResonanceKeyLocked(_ locked:Bool){
        guard locked != resonanceKeyLocked else{return}
        if locked {tones.live.lockCurrentKey()} else {tones.live.resonanceKey=nil}
        publishPreview(.resonate)
        scheduleToneWrite()
    }
    func fxValue(_ fx:FXKind,_ i:Int)->Int {
        if fx == .onward{return pedal.active[i]}
        if fx == .resonate,(1...2).contains(i),let key=tones.live.resonanceKey{return key[i-1]}
        switch fx.keys[i] {
        case 42:return scatterMode
        case 112:return room2016
        case -1:return glue
        case let k:return tones.live.parameters[FXState.offset(k)]
        }
    }
    func setFX(_ fx:FXKind,_ i:Int,_ value:Int){
        let range=fx.range(i), v=min(max(value,range.lowerBound),range.upperBound)
        if fx == .onward {editPedal(i,v);return}
        if fx == .resonate,(1...2).contains(i),resonanceKeyLocked {
            tones.live.resonanceKey?[i-1]=v
            publishPreview(.resonate)
            return
        }
        switch fx.keys[i]{
        case 42:scatterMode=v
        case 112:room2016=v
        case -1:glue=v
        case let k:
            tones.live.parameters[FXState.offset(k)]=v
            if previewSlot(fx)==nil{pool.set(k,v)}
        }
    }
    func currentFX(_ fx:FXKind)->[Int] {
        if fx == .onward{return pedal.active}
        return fx.keys.indices.map{fxValue(fx,$0)}
    }
    func selectedTone(_ fx:FXKind)->Int {fx == .onward ? pedal.slot:tones.live.selected[fx.rawValue]}
    func storedTone(_ fx:FXKind,_ slot:Int)->[Int]{
        let row=tones.saved[fx.rawValue]
        return row.indices.contains(slot) ? row[slot]:[]
    }
    func hasTone(_ fx:FXKind,_ slot:Int)->Bool {
        FXBank.slots.contains(slot) && !storedTone(fx,slot).isEmpty
    }
    func toneName(_ fx:FXKind,_ slot:Int)->String{
        guard hasTone(fx,slot) else{return "空位"}
        if let custom=tones.names?[FXBank.nameKey(fx,slot)] {return custom}
        if slot==0 && fx != .resonate{return "默认"}
        return fx.describe(storedTone(fx,slot))
    }
    func renameTone(_ fx:FXKind,_ slot:Int,_ text:String,defaults:UserDefaults = .standard){
        guard fx.numbered,hasTone(fx,slot) else{return}
        let name=FXBank.cleanName(text),key=FXBank.nameKey(fx,slot)
        var names=tones.names ?? [:]
        names[key]=name.isEmpty ? nil:name
        guard names != (tones.names ?? [:]) else{return}
        tones.names=names.isEmpty ? nil:names
        tones.persist(defaults)
    }
    func initialValue(_ fx:FXKind,_ i:Int)->Int{
        if fx == .morph{return i==0 ? 3:100}
        if fx == .unison{return 100}
        let index=selectedTone(fx)
        return fx.factory[fx.factory.indices.contains(index) ? index:0][i]
    }
    // While locked, editing the wet level or writing a copy must never
    // overwrite the destination's own root and scale with the song key.
    private func valuesForTone(_ fx:FXKind,_ slot:Int)->[Int]{
        var values=currentFX(fx)
        if fx == .resonate,resonanceKeyLocked {
            let target=storedTone(fx,slot)
            values[1]=target[1]; values[2]=target[2]
        }
        return values
    }
    // Only explicit user edits write through. Project changes, opening old
    // sessions and Q/R recall never overwrite a stored sound.
    func editFX(_ fx:FXKind,_ i:Int,_ value:Int){
        guard fxValue(fx,i) != value else{return}
        setFX(fx,i,value)
        let lockedKeyEdit=fx == .resonate && resonanceKeyLocked && (1...2).contains(i)
        if fx.numbered && !lockedKeyEdit {
            let slot=selectedTone(fx)
            var values=valuesForTone(fx,slot)
            if fx == .resonate {
                // A recalled song can sound in a different key. Editing
                // the fader or octave must not retune the shared sound.
                let stored=storedTone(fx,slot)
                for k in 1...2 where k != i {values[k]=stored[k]}
            }
            tones.saved[fx.rawValue][slot]=values
            tones.live.selected[fx.rawValue]=slot
        }
        scheduleToneWrite()
    }
    func scheduleToneWrite(){
        #if !CHECK
        toneWrite?.cancel()
        let write=DispatchWorkItem{[weak self] in
            guard let self else{return}
            self.toneWrite=nil
            if self.ready {self.persist()}
            else {self.tones.persist(.standard)}
        }
        toneWrite=write
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35,execute:write)
        #endif
    }
    // An empty position starts with a copy. Choosing a filled position
    // retrieves its sound, without writing any other position.
    func chooseTone(_ fx:FXKind,_ slot:Int){
        guard fx.numbered,FXBank.slots.contains(slot) else{return}
        if hasTone(fx,slot){recallTone(fx,slot)}
        else if FXBank.userSlots.contains(slot){
            let copy=currentFX(fx)
            guard fx.accepts(copy) else{return}
            tones.saved[fx.rawValue][slot]=copy
            applyTone(fx,slot,copy)
        }
        scheduleToneWrite()
    }
    func resetCurrentTone(_ fx:FXKind){
        let slot=selectedTone(fx)
        guard fx.factory.indices.contains(slot) else{return}
        tones.saved[fx.rawValue][slot]=fx.factory[slot]
        applyTone(fx,slot,fx.factory[slot])
        scheduleToneWrite()
    }
    func toneDirty(_ fx:FXKind)->Bool{
        let slot=selectedTone(fx)
        return fx.numbered && valuesForTone(fx,slot) != storedTone(fx,slot)
    }
    private func applyTone(_ fx:FXKind,_ slot:Int,_ values:[Int]){
        tones.live.selected[fx.rawValue]=slot
        if fx == .onward {
            var p=pedal.expanded
            p.slot=slot;p.voices[slot]=values;pedal=p
        }else if fx == .resonate {
            guard fx.accepts(values) else{return}
            for (k,v) in zip(fx.keys,values){tones.live.parameters[FXState.offset(k)]=v}
            if previewSlot(fx)==nil {publishPreview(fx)}
        }else{
            for (i,v) in values.enumerated(){setFX(fx,i,v)}
        }
    }
    func recallTone(_ fx:FXKind,_ slot:Int){
        guard hasTone(fx,slot) else{return}
        applyTone(fx,slot,storedTone(fx,slot))
    }
    func originalTone(_ fx:FXKind){
        let i=selectedTone(fx)
        guard fx.factory.indices.contains(i) else{return}
        applyTone(fx,i,fx.factory[i])
    }
    func saveTone(_ fx:FXKind,_ slot:Int,defaults:UserDefaults = .standard){
        guard fx.numbered,FXBank.slots.contains(slot) else{return}
        let values=valuesForTone(fx,slot)
        guard fx.accepts(values) else{return}
        tones.saved[fx.rawValue][slot]=values
        applyTone(fx,slot,values)
        tones.persist(defaults)
        // Keep the selected destination in the session on next launch, too.
        if defaults === UserDefaults.standard {scheduleToneWrite()}
    }
    func restoreTones(_ defaults:UserDefaults,packagedData:Data?=nil){
        // A musician's saved bank always wins, including after an upgrade.
        var personal=defaults.data(forKey:FXBank.storage).flatMap(FXBank.read)
        if personal==nil && Factory.canMigrate(defaults) {
            personal=Self.previousSetting(FXBank.storage).flatMap(FXBank.read)
            personal?.persist(defaults)
        }
        let useBundle=defaults === UserDefaults.standard || packagedData != nil
        if personal==nil && useBundle {scatterMode=3}
        if let restored=personal ?? (useBundle ? (packagedData ?? FXBank.bundledData()).flatMap(FXBank.readPacked):nil) {
            tones=restored
            let i=restored.live.selected[FXKind.onward.rawValue]
            applyTone(.onward,i,restored.saved[FXKind.onward.rawValue][i])
            // Unlike the other bus controls, these levels have no FXState
            // entry. Restore just those missing controls until a session
            // (if present) supplies the exact live performance.
            for fx in [FXKind.room,.compress] {
                setFX(fx,0,storedTone(fx,selectedTone(fx))[0])
            }
            syncFX()
        }else if useBundle {
            tones=FXBank()
            for fx in FXKind.presetEffects {recallTone(fx,0)}
            syncFX()
        }
    }
}

// Physical down order is independent of gate order. An effect adopts
// already-held digits on entry. A new digit targets only the most recent
// effect. Releasing a gate detaches its assignments, not the physical keys.
// Nothing in this list is written to the tone bank, projects or Q/R.
struct FXDigit {
    let code:UInt16
    let slot:Int
    var owners=Set<Int>()
    func controls(_ fx:FXKind)->Bool{owners.contains{Self.pads[$0]==fx}}
    static let codes:[UInt16:Int] = [
        18:0,19:1,20:2,21:3,23:4,22:5,26:6,28:7,25:8,29:9,
        83:0,84:1,85:2,86:3,87:4,88:5,89:6,91:7,92:8,82:9
    ]
    static let pads:[Int:FXKind] = [
        2:.echo,4:.space,5:.onward,6:.thin,7:.reply,8:.onward,9:.morph,11:.resonate
    ]
}

extension Player {
    func previewSlot(_ fx:FXKind)->Int?{fxDigits.last(where:{$0.controls(fx)})?.slot}
    var performanceScatter:Int{previewSlot(.morph) ?? scatterMode}
    func performanceName(_ fx:FXKind)->String {
        toneName(fx,previewSlot(fx) ?? selectedTone(fx))
    }
    func previewNumber(_ fx:FXKind)->String {
        guard let slot=previewSlot(fx) else{return ""}
        return String(slot+1)
    }
    // Send parameter values only. Re-sending the gate would re-capture F/V
    // or change which bus E/D is processing. The live controls stay editable.
    private func publishPreview(_ fx:FXKind){
        if fx == .morph {pool.set(42,performanceScatter);return}
        if fx == .onward {syncPedal();return}
        let slot=previewSlot(fx)
        let values=slot.map{storedTone(fx,$0)} ?? currentFX(fx)
        if fx == .resonate {
            var controls=values.map{Int32($0)}
            if let key=tones.live.resonanceKey {
                controls[1]=Int32(key[0]); controls[2]=Int32(key[1])
            }
            sprout_resonate_preset(pool.core,Int32(slot ?? selectedTone(fx)),controls,Int32(controls.count))
            return
        }
        if fx == .reply,slot != nil,values.count==3 {
            // The next beat may fall after both keys have been released.
            // Hold the chosen G sound independently of the live controls.
            sprout_fill_preset(pool.core,Int32(values[0]),Int32(values[1]),Int32(values[2]))
        }
        for (key,value) in zip(fx.keys,values){pool.set(key,value)}
    }
    private var previewKinds:Set<FXKind>{
        Set(fxDigits.flatMap{$0.owners}.compactMap{FXDigit.pads[$0]})
    }
    func syncPreviews(){
        for fx in previewKinds{publishPreview(fx)}
    }
    private func playableSlot(_ fx:FXKind,_ slot:Int)->Bool{
        fx == .morph ? Self.scatterNames.indices.contains(slot):hasTone(fx,slot)
    }
    func focusTonePad(_ pad:Int,_ active:Bool){
        guard let fx=FXDigit.pads[pad] else{return}
        toneTargets.removeAll{$0==pad}
        if active{toneTargets.append(pad)}
        guard !fxDigits.isEmpty else{return}
        let previous=previewSlot(fx)
        var keys=fxDigits
        for i in keys.indices{
            if active && playableSlot(fx,keys[i].slot){keys[i].owners.insert(pad)}
            else{keys[i].owners.remove(pad)}
        }
        fxDigits=keys
        if previous != previewSlot(fx){publishPreview(fx)}
    }
    func clearToneDigits(){
        guard !fxDigits.isEmpty else{return}
        let kinds=previewKinds
        fxDigits.removeAll()
        for fx in kinds{publishPreview(fx)}
    }
    @discardableResult func fxDigit(_ code:UInt16,_ down:Bool)->Bool {
        guard let slot=FXDigit.codes[code] else{return false}
        if let i=fxDigits.firstIndex(where:{$0.code==code}){
            if !down{
                let released=fxDigits.remove(at:i)
                // F and V use one panel. Publish the remaining chord once.
                for fx in Set(released.owners.compactMap({FXDigit.pads[$0]})){publishPreview(fx)}
            }
            return true
        }
        guard down,ready,!compare,cooking == .idle else{return false}
        var digit=FXDigit(code:code,slot:slot)
        if let pad=toneTargets.last,let fx=FXDigit.pads[pad],playableSlot(fx,slot){
            digit.owners.insert(pad)
            fxDigits.append(digit)
            publishPreview(fx)
        }else{
            // A held empty E slot can still be a valid C algorithm later.
            fxDigits.append(digit)
        }
        return true
    }
}
