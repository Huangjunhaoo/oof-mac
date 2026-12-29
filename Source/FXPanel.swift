import SwiftUI
import AppKit

private extension FXKind {
    var tab:String {
        if self == .onward {return "F / V 切片定格"}
        return key.isEmpty ? title:key+" "+title
    }
    var hint:String{
        switch self {
        case .thin:return "逐渐抽去弱音，保留律动的重心。渐入越长，节奏腾出空间的速度越慢。"
        case .reply:return Self.fillHint
        case .unison:return ""
        case .morph:return "C + 数字临时切换，松开数字还原。第 10 项按 0。\n力度控制变化量。半速和搓碟跟着拍号走。"
        case .onward:return "F 和 V 共用音色。"
        case .echo:return "按住 E 和数字临时换音色，松开数字还原。"
        case .space:return "按住数字再按 D，松开数字就回到原音色。"
        case .resonate:return "按 Z 和数字临时换音色，松开数字还原。第 10 号按 0。"
        case .room:return "给选中的轨道加上房间感。主面板的混响旋钮同步控制混响量。"
        case .eq:return "三个频段居中时原声直通。智能补偿只在提升频段时回收一部分响度，减弱音量跳变。"
        case .compress:return "放在均衡之后，轻轻收拢选中轨道的动态。起压时间拉长会多保留一些鼓点的冲击力。"
        }
    }
}

private enum EchoModel {
    static let index=2,colorIndex=6,colorTypeIndex=7
    // Match echo_frames. The first five IDs are fixed by older projects.
    static let lengths=[150,200,300,450,400,100,225,600,900]
    static let order=lengths.indices.sorted{lengths[$0]<lengths[$1]}
    static let names=FXKind.echoDivisions.map{note in
        if note.hasSuffix("T"){return String(note.dropLast())+" 三连音"}
        if note.hasSuffix("."){return String(note.dropLast())+" 附点"}
        return note
    }
    static func time(_ division:Int,_ bpm:Double)->String {
        let bpm10=min(2400,max(400,(bpm*10).rounded()))
        let ms=Double(lengths[division])*1000/bpm10
        return "\(Int(ms.rounded())) ms"
    }
    static let colorHints=[
        "让回声更厚、更圆润。","让回声带一点粗粝感。",
        "让鼓点带上五度泛音。","听回声在左右摆动。",
        "给回声叠一层高八度。","第二声起逐渐变暗、变薄。",
        "让回声带金属颤音。","给回声加上颗粒感。"
    ]
    static func hint(_ values:[Int])->String {
        guard values.indices.contains(colorTypeIndex) else{return FXKind.echo.hint}
        let type=values[colorTypeIndex]
        let pair=names[values[index]]+" ＋ "+FXKind.echoColors[type]
        return pair+"，"+(values[colorIndex]==0 ? "推高染色量即可听到变化。":colorHints[type])
    }
}

private struct FXParameterMenu:View {
    @ObservedObject var m:Player
    let fx:FXKind
    let index:Int
    var body:some View {
        let division=fx == .echo && index==EchoModel.index
        let color=index==(fx == .echo ? EchoModel.colorTypeIndex:SpaceModel.colorTypeIndex)
        let choices=fx == .echo ? (color ? FXKind.echoColors:EchoModel.names):(color ? SpaceModel.colors:SpaceModel.names)
        let order=division ? EchoModel.order:Array(choices.indices)
        let current=m.fxValue(fx,index)
        let label=division ? "时值":color ? "染色类型":"空间类型"
        let target=fx == .echo ? "时值":"空间"
        Menu{
            ForEach(order,id:\.self){i in
                Button{m.editFX(fx,index,i)}label:{
                    if i==current{Label(choices[i],systemImage:"checkmark")}
                    else{Text(choices[i])}
                }
            }
        }label:{Text(choices[current]).font(.system(size:13,weight:.semibold))}
        .menuStyle(.borderlessButton)
        .frame(width:94,height:color ? 22:27).padding(.horizontal,9)
        .background(teal.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
        .accessibilityLabel(label+" "+choices[current])
        .help(color ? "只换染色类型，保留"+target+"和染色量。":"只换"+label+"，保留染色和其他参数。")
    }
}

private struct SpaceModel:View {
    @ObservedObject var m:Player
    static let index=4 // FXSpaceMode follows the four continuous controls.
    static let colorIndex=5
    static let colorTypeIndex=6
    static let names=["渐开"] + FXKind.space.labels.dropFirst()
    static let colors=["饱和","失真","五度共振","箱体共振","高八度","弹簧过载","环形调制","低频环调"]
    static let colorHints=[
        "加厚尾音，向两侧展开。","给鼓点加一道短促的回击。",
        "让泛音左右起伏。","短促回弹，试试连续的手鼓。",
        "让高八度泛音飘在余音里。","给反拍加一层金属回弹。",
        "两侧带有不同的金属颤音。","低频颤动跟随 BPM。"
    ]
    static let hints=[
        "过门时按住 D，听饱和的混响向两侧展开。",
        "短反射带失真。只点一下重拍，突出鼓头。",
        "五度共振缓慢起伏。试着回应上一记近场鼓声。",
        "箱体共振带短促回弹。试试连续的手鼓。",
        "句尾点一下镲声，让高八度泛音留在长尾里。",
        "弹簧过载后回弹。试试反拍上的军鼓。",
        "立体声环形调制。听拍手声两侧的金属颤音。",
        "强失真叠低频环形调制。门长设半拍，收紧军鼓。"
    ]
    static func hint(_ values:[Int])->String {
        guard values.indices.contains(colorTypeIndex) else{return FXKind.space.hint}
        let model=values[index],type=values[colorTypeIndex]
        let pair=names[model]+" ＋ "+colors[type]
        if values[colorIndex]==0{return pair+"，推高染色量即可听到变化。"}
        return model==type ? hints[model]:pair+"，"+colorHints[type]
    }
    var body:some View {
        HStack(spacing:7){
            Text("空间类型").font(.system(size:13,weight:.semibold))
            Text("Model").font(.system(size:11.5,weight:.medium)).foregroundStyle(ink.opacity(0.63))
            Spacer(minLength:0)
            FXParameterMenu(m:m,fx:.space,index:SpaceModel.index)
        }
    }
}

private struct ResonanceEditor:View {
    @ObservedObject var m:Player
    private static let hints=[
        "记住一小段拨弦旋律，下一遍换个弹法。",
        "跟着底鼓的落点，弹出低音线。",
        "钟声跟着鼓点一问一答。",
        "沿着音阶往上拨，到高处再往回走。",
        "和弦随小节转位，弱拍只奏单音。",
        "从鼓点开始渐强，迎向下一个重音。",
        "附点八分的回声在左右声道交错。",
        "换和弦时留住共同音，让弦乐连起来。",
        "选 A+B，两轨接着对方上一小节的旋律演奏。",
        "短音粒跳着八度走，回声逐渐衰减。"
    ]
    static func hint(_ values:[Int])->String {
        guard let mode=values.first,hints.indices.contains(mode) else{return ""}
        return hints[mode]
    }
    private var keyLock:some View {
        let locked=m.resonanceKeyLocked
        return Button{m.setResonanceKeyLocked(!locked)}label:{
            Image(systemName:locked ? "lock.fill":"lock.open")
                .font(.system(size:12,weight:.semibold))
                .frame(width:27,height:27)
                .foregroundStyle(locked ? Color.white:teal)
                .background(locked ? teal:teal.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
         .accessibilityLabel("锁定根音和音阶")
         .accessibilityValue(locked ? "开":"关")
         .accessibilityAddTraits(locked ? .isSelected:[])
         .help(locked ? "换音色保持当前调性，换工程跟随工程保存的根音和音阶。点按解锁，恢复音色自己的调性。":"锁定根音和音阶，切换音色或按数字试听时保持同一调性。")
    }
    private func menu(_ index:Int,_ title:String,_ english:String,_ choices:[String],_ tip:String)->some View {
        let current=m.fxValue(.resonate,index)
        let initial=m.initialValue(.resonate,index)
        let base=FXKind.resonate.range(index).lowerBound
        return HStack(spacing:7){
            Text(title).font(.system(size:13,weight:.semibold))
            Text(english).font(.system(size:11.5,weight:.medium)).foregroundStyle(ink.opacity(0.63))
            Spacer(minLength:0)
            if index==1 {keyLock}
            Menu{
                ForEach(choices.indices,id:\.self){i in
                    Button{m.editFX(.resonate,index,i+base)}label:{
                        if current==i+base {Label(choices[i],systemImage:"checkmark")}
                        else{Text(choices[i])}
                    }
                }
                if current != initial {
                    Divider()
                    Button("恢复到 "+choices[initial-base]){m.editFX(.resonate,index,initial)}
                }
            }label:{Text(choices[current-base]).font(.system(size:13,weight:.semibold))}
            .menuStyle(.borderlessButton)
            .frame(width:94,height:27).padding(.horizontal,9)
            .background(teal.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
            .accessibilityLabel(title+" "+choices[current-base]).help(tip)
        }
    }
    private var octave:some View {
        let current=m.fxValue(.resonate,8)
        return HStack(spacing:7){
            Text("八度").font(.system(size:13,weight:.semibold))
            Text("Octave").font(.system(size:11.5,weight:.medium)).foregroundStyle(ink.opacity(0.63))
            Spacer(minLength:0)
            HStack(spacing:2){
                ForEach(-2...2,id:\.self){shift in
                    let label=shift == 0 ? "0":(shift < 0 ? "−":"+")+String(abs(shift))
                    let selected=current == shift
                    Button{m.editFX(.resonate,8,shift)}label:{
                        Text(label).font(mono(12,.semibold))
                            .frame(width:35,height:23)
                            .foregroundStyle(selected ? Color.white:ink)
                            .background(selected ? teal:Color.clear,in:RoundedRectangle(cornerRadius:5))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(shift == 0 ? "八度 原位":"八度 "+label)
                    .accessibilityAddTraits(selected ? .isSelected:[])
                }
            }.padding(2)
             .background(teal.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
             .help("整体升降共振音高。选 0 回到原位，原鼓音高不变。")
        }
    }
    var body:some View{
        VStack(spacing:6){
            menu(0,"模式","Mode",FXKind.resonateModes,"只换演奏方式，保留调性、节奏和染色。")
            menu(1,"根音","Root",FXKind.resonateRoots,"选择歌曲的主音。")
            menu(2,"音阶","Scale",FXKind.resonateScales,"将新触发的音符限制在所选音阶内。")
            octave
            menu(4,"音域","Range",["1 个八度","2 个八度","3 个八度"],"控制音符可跨越的范围。选 1 个八度更集中，选 3 个八度高低起伏更大。")
            menu(5,"最短间隔","Min Interval",FXKind.resonateDivisions.map{$0=="1/8T" ? "1/8 三连音":$0},"限制连续触发的速度。选 1/4 留出更多空间，选 1/16 跟上密集鼓点。")
            menu(6,"染色","Color",FXKind.resonateColors,"只改变共振声，保留原鼓声。")
            FXParameter(m:m,fx:.resonate,index:3)
            FXParameter(m:m,fx:.resonate,index:7)
        }
    }
}

private struct FXParameter:View {
    @ObservedObject var m:Player
    let fx:FXKind
    let index:Int
    var k:Int{fx.keys[index]}
    var value:Int{m.fxValue(fx,index)}
    var initial:Int{m.initialValue(fx,index)}
    var names:(String,String) {
        switch k {
        case -1:return ("压缩量","Compression")
        case 112,121:return ("混响量","Reverb Level")
        case 113:return ("低频","Low")
        case 114:return ("中频","Mid")
        case 115:return ("高频","High")
        case 116:return ("智能补偿","Auto Gain")
        case 117:return ("回声量","Echo Level")
        case 118:return ("反馈","Feedback")
        case 119:return ("时值","Division")
        case 120,124,134:return ("明亮度","Brightness")
        case 122:
            switch m.fxValue(.space,SpaceModel.index){
            case 0:return ("展开时间","Swell Time")
            case 7:return ("门长","Gate")
            default:return ("尾音","Decay")
            }
        case 123:return ("远近","Distance")
        case 125:return ("深度","Depth")
        case 126:return ("渐入","Fade In")
        case 127:return ("力度","Dynamics")
        case 128:return ("密度","Density")
        case 129:return ("句型","Pattern")
        case 130:return ("力度","Amount")
        case 133:return ("宽度","Width")
        case 135:return ("起压时间","Attack")
        case 136:return ("力度","Intensity")
        case 147:return ("调制速率","Mod Rate")
        case 148:return ("调制深度","Mod Depth")
        case 150,152:return ("染色","Color")
        case 157:return ("密度","Density")
        case 161:return ("共振量","Wet")
        default:return ("","")
        }
    }
    var label:String {names.0+" "+names.1}
    var options:[String]{
        switch k{
        case 129:return FXKind.fillPatterns
        default:return []
        }
    }
    func readout(_ v:Int)->String{
        switch k {
        case 113...115:return v==0 ? "0 dB":String(format:"%+.1f dB",Double(v)/10)
        case 119:return EchoModel.time(v,m.bpm)
        case 122:
            if m.fxValue(.space,SpaceModel.index)==7{
                return String(format:"%.3g 拍",Double(v)/20)
            }
            return String(format:"%.1f s",Double(v)/10)
        case 125:return "\(v) / 8"
        case 126:return "\(v) 格"
        case 135:return "\(v) ms"
        case 147:return String(format:"%.2f Hz",Double(v)/100)
        case 148:return v==0 ? "关":"\(v)%"
        default:return options.isEmpty ? "\(v)%":options[v]
        }
    }
    var caption:String{
        switch k {
        case 122 where m.fxValue(.space,SpaceModel.index)==7:return "1 拍为四分音符"
        case 126:return "1 格 = 1/16"
        case 113:return "180 Hz"
        case 114:return "宽频段"
        case 115:return "4.2 kHz"
        default:return ""
        }
    }
    private var tip:String{
        switch k {
        case 123:return "向左靠近，向右拉远。"
        case 127:return "调整过门时每一下鼓点的力度。"
        case 128:return "向右加花，开满仍保留句型的停顿。"
        case 129:return "自动跟着拍号分组。连打交替轻重，切分抢在拍前，留空拉开间隔，渐密在句尾加快。"
        case 147:return "滤波扫动速度。0.05 Hz 每 20 秒扫一轮，12 Hz 每秒扫 12 轮。"
        case 148:return "从原版回声逐渐过渡到强烈的共振扫频。只处理回声，原声不变。"
        case 150:return "只改变大混响的音色。调到 0% 关闭染色，保留原有混响。"
        case 152:return "只改变回声的音色。调到 0% 关闭染色，保留回声和调制。"
        case 157:return "向右让更多鼓点触发音符，向左留出更多停顿。"
        case 161:return "只调共振声的音量。偏轻的音色可以推过 100%，最高 150%。"
        default:return label
        }
    }
    @ViewBuilder private var slider:some View{
        if k==147{
            // A logarithmic control leaves useful travel for slow sweeps.
            Slider(value:Binding(get:{log(Double(value))},
                set:{m.editFX(fx,index,Int(exp($0).rounded()))}),in:log(5.0)...log(1200.0))
        }else{
            let range=fx.range(index)
            Slider(value:Binding(get:{Double(value)},set:{m.editFX(fx,index,Int($0.rounded()))}),
                   in:Double(range.lowerBound)...Double(range.upperBound))
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:fx == .echo || fx == .resonate ? 2:4){
            HStack(spacing:7){
                Text(names.0).font(.system(size:13,weight:.semibold)).fixedSize()
                Text(names.1).font(.system(size:11.5,weight:.medium)).foregroundStyle(ink.opacity(0.63)).fixedSize()
                if !caption.isEmpty{
                    Text(caption).font(.system(size:10.5)).foregroundStyle(ink.opacity(0.56))
                        .lineLimit(1).minimumScaleFactor(0.88)
                }
                Spacer(minLength:0)
                if k==119 {FXParameterMenu(m:m,fx:fx,index:index)}
                if k==150 {FXParameterMenu(m:m,fx:fx,index:SpaceModel.colorTypeIndex)}
                if k==152 {FXParameterMenu(m:m,fx:fx,index:EchoModel.colorTypeIndex)}
                Button{m.editFX(fx,index,initial)}label:{
                    Text(readout(value)).font(mono(11.5,.semibold)).foregroundStyle(value==initial ? ink:teal)
                        .frame(width:76,height:22)
                        .background(value==initial ? ink.opacity(0.055):teal.opacity(0.10),in:RoundedRectangle(cornerRadius:5))
                }.help("恢复到 "+readout(initial)).accessibilityLabel("恢复"+label+"到"+readout(initial))
            }
            if k != 119 && options.isEmpty {
                slider.controlSize(.regular).tint(teal).accessibilityLabel(label)
                    .accessibilityValue(readout(value)).help(tip)
            }else if !options.isEmpty{
                HStack(spacing:3){
                    ForEach(options.indices,id:\.self){j in
                        Button{m.editFX(fx,index,j)}label:{
                            Text(options[j]).font(.system(size:12,weight:.semibold))
                                .frame(maxWidth:.infinity).frame(height:24)
                                .foregroundStyle(value==j ? Color.white:ink)
                                .background(value==j ? teal:ink.opacity(0.07),in:RoundedRectangle(cornerRadius:5))
                        }.accessibilityLabel(label+" "+options[j])
                         .accessibilityAddTraits(value==j ? .isSelected:[])
                    }
                }.help(tip)
            }
        }.frame(height:k==119 ? 27:fx == .echo || fx == .resonate ? 44:fx == .space ? 50:54)
    }
}

private struct FXEditor:View {
    @ObservedObject var m:Player
    let fx:FXKind
    private var guidance:String {
        let target=m.route(fx)
        if target == .b && m.secondPlayer?.ready != true {return "当前只处理 B 轨。载入 B 轨素材后生效。"}
        if fx == .space || fx == .echo || fx == .resonate {
            // Follow the sounding model here. Controls still edit the saved slot.
            let slot=m.previewSlot(fx)
            let values=slot.map{m.storedTone(fx,$0)} ?? m.currentFX(fx)
            let action=slot == nil ? fx.hint:"试听「"+m.performanceName(fx)+"」，松开数字还原。"
            let detail=fx == .resonate ? ResonanceEditor.hint(values):fx == .echo ? EchoModel.hint(values):SpaceModel.hint(values)
            return detail+"\n"+action
        }
        guard fx == .reply else{return fx.hint}
        let routing=target == .both ? FXKind.fillPairHint:target.label+" 轨过门，另一轨照常打。"
        return routing+"\n"+fx.hint
    }
    var body:some View {
        VStack(alignment:.leading,spacing:fx == .morph ? 6:10){
            if fx == .morph {MorphList(m:m)}
            VStack(spacing:fx == .echo ? 5:fx == .space ? 7:11){
                if fx == .resonate {
                    ResonanceEditor(m:m)
                }else{
                    if fx == .space {SpaceModel(m:m)}
                    if fx == .echo {FXParameter(m:m,fx:fx,index:EchoModel.index)}
                    ForEach(fx.keys.indices,id:\.self){i in
                        if ![42,119,149,151,153].contains(fx.keys[i]) {FXParameter(m:m,fx:fx,index:i)}
                    }
                }
            }.padding(.horizontal,12).padding(.vertical,fx == .morph ? 7:fx == .echo ? 9:11)
             .background(Color.white.opacity(0.56),in:RoundedRectangle(cornerRadius:10))
            Text(guidance)
                .font(.system(size:11.5)).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                .foregroundStyle(ink.opacity(0.72))
            Spacer(minLength:0)
        }
    }
}

// Keep the saved choice checked while the highlight follows the keyboard.
private struct MorphList:View{
    @ObservedObject var m:Player
    @State private var hover:Int?
    private func note(_ i:Int)->String{
        switch i{
        case 0:return "随机减音、换位或倒放，偶尔补一击"
        case 1:return "抽掉前半拍或后半拍的弱音"
        case 2:return "同一小节内替换弱音，落点不动"
        case 3:return "缩短弱音，偶尔连敲两下"
        case 4:return "反向播放弱音，让尾音先响"
        case 5:return "随机选片，按原速连打 2–4 下"
        case 6:return "加速整片，一格内重复 2–4 次"
        case 7:return "保留原落点，紧跟清晰的第二击"
        case 8:return "把一拍拉成两拍，音高降八度"
        case 9:return "抓鼓头，跟拍回拉、切分和双推，Q 锁定"
        default:return ""
        }
    }
    private func row(_ i:Int)->some View{
        let selected=m.scatterMode==i,active=m.performanceScatter==i
        let key=String((i+1)%10),name=Player.scatterNames[i],detail=note(i)
        return Button{m.editFX(.morph,0,i)}label:{
            HStack(spacing:7){
                Text(key).font(mono(12,.bold))
                    .frame(width:20,height:19)
                    .foregroundStyle(active ? ink:teal)
                    .background(active ? lime:teal.opacity(0.09),in:RoundedRectangle(cornerRadius:4))
                Text(name).font(.system(size:13,weight:.bold)).fixedSize()
                Text(detail).font(.system(size:12)).lineLimit(1).minimumScaleFactor(0.92)
                    .foregroundStyle(active ? Color.white:ink.opacity(0.76))
                    .frame(maxWidth:.infinity,alignment:.leading)
                if selected {Image(systemName:"checkmark").font(.system(size:11,weight:.bold))}
            }.padding(.horizontal,7).frame(height:26)
             .foregroundStyle(active ? Color.white:ink)
             .background(active ? teal:hover==i ? teal.opacity(0.08):Color.clear,in:RoundedRectangle(cornerRadius:6))
             .contentShape(Rectangle())
        }.onHover{inside in hover=inside ? i:nil}
         .accessibilityLabel("第 \(i+1) 项，"+name+"，数字键 "+key+"，"+detail)
         .accessibilityValue(active && !selected ? "临时使用":"")
         .accessibilityAddTraits(selected ? .isSelected:[])
    }
    var body:some View{
        VStack(spacing:1){
            ForEach(Player.scatterNames.indices,id:\.self){i in row(i)}
        }.padding(4)
         .background(Color.white.opacity(0.56),in:RoundedRectangle(cornerRadius:10))
    }
}

struct RoutePicker:View {
    @ObservedObject var m:Player
    let fx:FXKind
    private func routeButton(_ value:FXRoute)->some View{
        let on=m.route(fx)==value
        let tint:Color=value == .a ? Color(red:0.65,green:0.24,blue:0.11):value == .b ? teal:ink
        let action=fx == .unison ? "用 "+value.label+" 轨的鼓声齐奏":
            value == .both ? (fx == .reply ? "智能分工，一轨留重拍，另一轨过门":"同时处理 A 和 B"):"只处理 "+value.label+" 轨"
        let hint=fx == .reply ? (value == .both ? FXKind.fillPairHint:value.label+" 轨过门，另一轨照常打。"):action+"。"
        return Button{m.setRoute(fx,value)}label:{
            Text(value.label).font(mono(12,.bold))
                .foregroundStyle(on ? Color.white:ink.opacity(0.68))
                .frame(width:value == .both ? 48:32,height:27)
                .background(on ? tint:Color.clear,in:RoundedRectangle(cornerRadius:5))
                .contentShape(Rectangle())
        }.accessibilityLabel(fx.title+"路由，"+action)
         .accessibilityAddTraits(on ? .isSelected:[])
         .help(hint+"切换音色或工程时保留。")
    }
    var body:some View{
        HStack(spacing:1){
            routeButton(.a);routeButton(.both);routeButton(.b)
        }.font(.system(size:12,weight:.semibold)).padding(2)
         .background(ink.opacity(0.07),in:RoundedRectangle(cornerRadius:7))
    }
}

// The context menu also shows how to play each choice on the keyboard.
struct MorphChoices:View {
    @ObservedObject var m:Player
    var body:some View{
        ForEach(Player.scatterNames.indices,id:\.self){i in
            let title="\(i+1)   "+Player.scatterNames[i]+(i==9 ? "（按 0）":"")
            Button{m.editFX(.morph,0,i)}label:{
                if m.scatterMode==i{Label(title,systemImage:"checkmark")}
                else{Text(title)}
            }
        }
    }
}
private struct FXSlots:View{
    @ObservedObject var m:Player
    let fx:FXKind
    private var slot:Int{m.selectedTone(fx)}
    private func name(_ i:Int)->String{"\(i+1) · "+m.toneName(fx,i)}
    private var current:String{name(slot)}
    private func rename(){
        let index=slot,original=m.toneName(fx,index)
        let alert=NSAlert()
        alert.messageText="重命名\(fx.title)预设 \(index+1)"
        alert.informativeText="最多 \(FXBank.nameLimit) 个字。清空后恢复自动命名。"
        let field=NSTextField(string:original)
        field.frame=NSRect(x:0,y:0,width:286,height:24)
        field.usesSingleLineMode=true
        field.setAccessibilityLabel("预设名称")
        alert.accessoryView=field
        alert.addButton(withTitle:"确定")
        alert.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        alert.window.initialFirstResponder=field
        alert.beginSheetModal(for:window){response in
            guard response == .alertFirstButtonReturn,field.stringValue != original else{return}
            m.renameTone(fx,index,field.stringValue)
        }
    }
    // Choosing a destination here must never recall its sound first.
    private func write(to target:Int){
        guard m.hasTone(fx,target) else{m.saveTone(fx,target);return}
        let alert=NSAlert()
        alert.messageText="覆盖\(fx.title)预设「\(name(target))」？"
        let keyNote=fx == .resonate && m.resonanceKeyLocked ? "调性已锁定，将保留目标音色原有的根音和音阶。":""
        alert.informativeText="写入当前参数并切换到 \(target+1) 号。保留该编号的自定义名称和 A/B 路由。"+keyNote
        alert.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        alert.addButton(withTitle:"覆盖").hasDestructiveAction=true
        alert.beginSheetModal(for:window){response in
            if response == .alertSecondButtonReturn {m.saveTone(fx,target)}
        }
    }
    @ViewBuilder private func item(_ i:Int)->some View{
        Button{m.chooseTone(fx,i)}label:{
            if i==slot {Label(name(i),systemImage:"checkmark")}
            else{Text(m.hasTone(fx,i) ? name(i):"\(i+1) · 空位（复制当前）")}
        }
    }
    private var menu:some View {
        Menu{
            ForEach(FXBank.slots,id:\.self){i in item(i)}
            Divider()
            Menu("将当前音色写入"){
                ForEach(FXBank.slots,id:\.self){i in
                    let saved=i==slot && !m.toneDirty(fx)
                    Button(name(i)+(saved ? "（当前，自动保存）":"")){write(to:i)}
                        .disabled(saved)
                }
            }
            if slot > 0 && fx.factory.indices.contains(slot){
                Button("恢复 \(slot+1) 号初始值"){m.resetCurrentTone(fx)}
                    .disabled(!m.toneDirty(fx) && m.storedTone(fx,slot)==fx.factory[slot])
            }
        }label:{Text(current).lineLimit(1)}
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(minWidth:0,maxWidth:.infinity).frame(height:31)
        .overlay{
            HStack(spacing:6){
                Text(current).font(.system(size:13,weight:.semibold)).lineLimit(1)
                Spacer(minLength:0)
                Image(systemName:"chevron.down").font(.system(size:10,weight:.bold))
            }.padding(.horizontal,10).frame(maxWidth:.infinity).frame(height:31)
             .background(Color.white.opacity(0.78),in:RoundedRectangle(cornerRadius:7))
             .background(paper).allowsHitTesting(false).accessibilityHidden(true)
        }
         .accessibilityLabel("音色 "+current)
         .help(current+"。修改自动保存。选「将当前音色写入」可覆盖 1–10 号。")
    }
    var body:some View{
        HStack(spacing:9){
            if fx == .morph{
                Text("算法").font(.system(size:13,weight:.semibold))
                Text("Algorithm").font(.system(size:11.5,weight:.medium)).foregroundStyle(ink.opacity(0.63))
                Spacer(minLength:0)
            }else{
                HStack(spacing:4){
                    menu
                    Button(action:rename){
                        Image(systemName:"pencil").font(.system(size:14,weight:.semibold))
                            .frame(width:29,height:31).foregroundStyle(teal)
                            .background(teal.opacity(0.08),in:RoundedRectangle(cornerRadius:7))
                            .contentShape(Rectangle())
                    }.accessibilityLabel("重命名\(fx.title)预设 \(slot+1)")
                     .help("重命名「\(current)」。清空后恢复自动命名。")
                }
            }
            RoutePicker(m:m,fx:fx)
        }.frame(height:33)
    }
}
struct PanelRoot:View{
    @ObservedObject var m:Player
    @ObservedObject var selection:SoundSelection
    private func tab(_ item:FXKind)->some View{
        let current=m.fxPage==item
        return Button{m.fxPage=item}label:{
            Text(item.tab).font(.system(size:12,weight:.bold)).lineLimit(1).minimumScaleFactor(0.82)
                .frame(maxWidth:.infinity).frame(height:28)
                .foregroundStyle(current ? Color.white:ink)
                .background(current ? teal:ink.opacity(0.07),in:RoundedRectangle(cornerRadius:6))
        }.accessibilityLabel(item.title).accessibilityAddTraits(current ? .isSelected:[])
    }
    var body:some View{
        VStack(spacing:8){
            HStack(spacing:10){
                Text("效果设置").font(.system(size:16,weight:.bold))
                Spacer()
                TriggerButton(m:m,compact:false)
                Button{showSoundPanel()}label:{Image(systemName:"xmark.circle").font(.system(size:17))}
                    .accessibilityLabel("收起效果设置")
            }.frame(height:23)
            VStack(spacing:4){
                HStack(spacing:4){tab(.thin);tab(.reply);tab(.morph);tab(.resonate)}
                HStack(spacing:4){tab(.echo);tab(.space);tab(.onward)}
                HStack(spacing:4){tab(.room);tab(.eq);tab(.compress)}
                    .padding(4)
                    .overlay(RoundedRectangle(cornerRadius:9)
                        .strokeBorder(ink.opacity(0.36),style:StrokeStyle(lineWidth:1,dash:[4,3]))
                        .allowsHitTesting(false))
                    .padding(.top,2)
                    .accessibilityElement(children:.contain).accessibilityLabel("总线效果")
            }
            FXSlots(m:m,fx:m.fxPage).id(m.fxPage.rawValue)
            Divider()
            if m.fxPage == .onward {PedalFace(m:m,selection:selection)}
            else {FXEditor(m:m,fx:m.fxPage).id(m.fxPage.rawValue)}
        }.padding(.horizontal,15).padding(.vertical,12)
            .frame(width:362,height:622,alignment:.top).foregroundStyle(ink).background(paper).buttonStyle(.plain)
    }
}
