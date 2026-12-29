import SwiftUI
import UniformTypeIdentifiers
import AppKit

let ink=Color(red:0.105,green:0.119,blue:0.112)
let paper=Color(cgColor: OOFMark.paper)
let teal=Color(red:0.04,green:0.35,blue:0.325)
let playGreen=Color(red:0.035,green:0.466,blue:0.267)
let stopRed=Color(red:0.81,green:0.155,blue:0.16)
let red=Color(red:0.98,green:0.31,blue:0.13)
let lime=Color(red:0.8,green:0.96,blue:0.51)
func mono(_ s:CGFloat,_ w:Font.Weight = .medium)->Font{.system(size:s,weight:w,design:.monospaced)}

struct KeyFace:View{
    var i:Int
    var on:Bool
    var tail=false
    var stage=0
    var progress:Double=0
    var sound:String=""
    var latched=false
    var fillLane=""
    var isSend:Bool {i>=4 || i==2}
    var rhythmic:Bool {[6,7,10].contains(i)}
    // F and V share one outer shape. Each side owns its gesture and feedback.
    var paired:Bool{i==5 || i==8}
    var faceColor:Color {
        if !isSend{return on ? ink:Color(white:0.99)}
        if on{return lime}
        return rhythmic ? Color(red:0.76,green:0.85,blue:0.79):teal
    }
    var dark:Bool{isSend ? !rhythmic && !on:on}

    var replyLabel:String {
        switch stage {
        case 1:return fillLane.isEmpty ? "等拍":fillLane+" 等拍"
        case 2:return fillLane.isEmpty ? "过门中":fillLane+" 过门"
        case 3:return fillLane.isEmpty ? "待收回":fillLane+" 收回"
        case -1:return "无鼓点"
        default:return "过门"
        }
    }
    var body:some View{
        HStack(spacing:paired ? 5:(sound.isEmpty ? 10:6)){
            Text(["Q","","E","R","D","F","S","G","V","C","U","Z"][i]).font(mono(paired ? 16:17,.bold)).frame(width:paired ? 25:29,height:29)
                .background((dark ? Color.white:ink).opacity(dark ? 0.18:0.09),in:RoundedRectangle(cornerRadius:6))
                .overlay(alignment:.topTrailing){
                    if paired && tail && !on {Circle().fill(lime).frame(width:5,height:5)}
                }
                .overlay(alignment:.bottom){
                    if latched {
                        Capsule().fill(dark ? lime:ink.opacity(0.73)).frame(width:11,height:2)
                            .padding(.bottom,3).accessibilityHidden(true)
                    }
                }
            VStack(alignment:.leading,spacing:2){
                Text([on ? "解锁":"锁定","","回声","召回","大混响","切片","留白",replyLabel,"定格","变形","齐奏","共振"][i]).font(.system(size:14,weight:.bold))
                HStack(spacing:4){
                    Text([on ? "UNLOCK":"LOCK","","ECHO","RECALL","REVERB","GLITCH","THIN","FILL","FREEZE","MORPH","UNISON","RESONATE"][i]).font(mono(paired ? 9:10,.semibold)).opacity(0.76)
                    if isSend && !paired && tail && !on {Circle().fill(lime).frame(width:5,height:5)}
                }
            }
            if !sound.isEmpty{
                Text(sound).font(.system(size:11,weight:.semibold)).lineLimit(2)
                    .minimumScaleFactor(0.86).multilineTextAlignment(.center).truncationMode(.tail)
                    .layoutPriority(-1)
                    .padding(.horizontal,6).padding(.vertical,4)
                    .background((dark ? Color.white:ink).opacity(dark ? 0.14:0.08),in:RoundedRectangle(cornerRadius:5))
            }
        }.frame(maxWidth:.infinity).frame(height:49)
            .foregroundStyle(dark ? Color.white:ink)
            .background(faceColor,in:RoundedRectangle(cornerRadius:paired ? 0:9))
            .overlay(alignment:.bottom){
                if on && [4,5,6,7,8].contains(i) {
                    GeometryReader{geo in
                        Capsule().fill(teal.opacity(0.89)).frame(width:geo.size.width*min(1,max(0,progress)),height:2)
                    }.frame(height:2).padding(.horizontal,12).padding(.bottom,4)
                }
            }
            .compositingGroup()
            .shadow(color:paired ? .clear:ink.opacity(0.21),radius:0,y:on ? 1:2).offset(y:on && !paired ? 2:0)
            .contentShape(Rectangle())
    }
}
// DragGesture can deliver many changes per press. Toggle only at the
// first edge, even if the pointer moves or a modifier is released.
struct FXPress:ViewModifier {
    let m:Player
    let pad:Int
    @State private var down=false
    @GestureState private var touching=false
    func body(content:Content)->some View{
        content.gesture(DragGesture(minimumDistance:0)
            .updating($touching){_,state,_ in state=true}
            .onChanged{_ in
                guard !down else{return}
                down=true
                m.fxEdge(pad,true,shift:NSEvent.modifierFlags.contains(.shift),pointer:true)
            }
            .onEnded{_ in finish()})
        .onChange(of:touching){_,active in if !active{finish()}}
        .accessibilityElement(children:.combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction{m.fxEdge(pad,true,pointer:true);m.fxEdge(pad,false,pointer:true)}
    }
    private func finish(){if down{down=false;m.fxEdge(pad,false,pointer:true)}}
}
private struct ToneChoices:View {
    @ObservedObject var m:Player
    let fx:FXKind
    var body:some View{
        // A held digit changes the sound but not the checked preset.
        ForEach(FXBank.slots.filter{m.hasTone(fx,$0)},id:\.self){i in
            Button{m.chooseTone(fx,i)}label:{
                let item="\(i+1) · "+m.toneName(fx,i)
                if m.selectedTone(fx)==i{Label(item,systemImage:"checkmark")}else{Text(item)}
            }
        }
    }
}
private struct OnwardPair:View {
    @ObservedObject var m:Player
    private func side(_ pad:Int)->some View{
        let ice=pad==8
        let pressed=ice ? m.freezing:m.cutting
        let tail=(ice ? m.freezeStage:m.cutStage)>0
        let latched=m.isToggle(pad)
        return KeyFace(i:pad,on:pressed,tail:tail,progress:Double(m.onwardMeter)/100,latched:latched)
            .modifier(FXPress(m:m,pad:pad))
            .contextMenu{ToneChoices(m:m,fx:.onward)}
            .help((latched ? "点按保持，再点关闭。":"按住生效，松开退出。")+"按数字临时换音色，松开数字还原。右键更换 F 和 V 的共用音色。")
    }
    var body:some View{
        HStack(spacing:0){
            side(5)
            side(8)
        }
        .overlay {
            Rectangle().fill(Color.white.opacity(0.27)).frame(width:1,height:27)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .frame(maxWidth:.infinity).frame(height:49)
        .background(teal)
        .clipShape(RoundedRectangle(cornerRadius:9))
        .shadow(color:ink.opacity(0.21),radius:0,y:2)
    }
}
// A separate non-key utility panel keeps the performance shortcuts live.
final class SoundPanelWindow:NSPanel {
    override var canBecomeKey:Bool{false}
    override var canBecomeMain:Bool{false}
}
final class SoundSelection:ObservableObject {
    @Published var page=0
}
struct PedalLine:View{
    @ObservedObject var m:Player
    let i:Int
    let label:String
    let tip:String
    var choices:[String]=[]
    var value:Int{m.pedal.active[i]}
    var range:ClosedRange<Int>{PedalBank.ranges[i]}
    var initial:Int{m.initialValue(.onward,i)}
    private static let translations=[
        "MIX":"干湿","BALANCE":"平衡","HOLD GLITCH":"锁定切片","HOLD FREEZE":"锁定定格",
        "SIZE":"片长","1/2 SPEED":"半速","SENSITIVITY":"灵敏度","SUSTAIN":"延音","FADE":"淡入淡出",
        "USER FADE":"自定淡化","OCTAVE":"八度","TEXTURE":"质感","ANIMATE":"调制","EQ":"均衡",
        "ERROR":"出错率","TYPE":"出错类型","ERROR BLEND":"出错混合","SHAPE →":"包络路由",
        "EFFECTS →":"效果路由","ERROR →":"出错路由","SIZE MODE":"时值模式","KILL DRY":"关闭干声",
        "OUTPUT":"总输出","REVERSE":"倒放","SPREAD":"立体声扩展","SIDECHAIN":"侧链",
        "DUCK":"避让","DUCK DEPTH":"避让深度","TRAILS":"尾音","BOUNCE":"往返","SWEEP":"扫动方向",
        "RAMP SPEED":"扫动速度","RAMP":"自动扫动","MANUAL":"手动触发","INPUT":"输入电平","FREEZE":"定格电平"
    ]
    private var cn:String{Self.translations[label] ?? label}
    var readout:String{
        if i==0 || i==1{return "\(value)%"}
        if i==4{return "\(value) ms"}
        if [8,25,43,44].contains(i){return "\(value) dB"}
        if i==9 && value==127{return "∞"}
        return String(value)
    }
    var body:some View{
        HStack(spacing:5){
            VStack(alignment:.leading,spacing:0){
                Text(cn).font(.system(size:11.5,weight:.semibold))
                Text(label).font(mono(9.5,.medium)).foregroundStyle(ink.opacity(0.64)).lineLimit(1).minimumScaleFactor(0.86)
            }.frame(width:98,alignment:.leading).accessibilityElement(children:.combine)
            if choices.isEmpty && range.upperBound>1{
                Slider(value:Binding(get:{Double(value)},set:{m.editFX(.onward,i,Int($0.rounded()))}),
                       in:Double(range.lowerBound)...Double(range.upperBound))
                    .controlSize(.small).tint(teal).accessibilityLabel(cn+" "+label)
                Button{m.editFX(.onward,i,initial)}label:{
                    Text(readout).font(mono(11,.semibold)).frame(width:63,height:23)
                        .foregroundStyle(initial==value ? ink:teal)
                        .background(ink.opacity(0.055),in:RoundedRectangle(cornerRadius:5))
                }.help("点数值复位").accessibilityLabel("复位 "+label)
            }else if choices.count>3{
                Menu{
                    ForEach(choices.indices,id:\.self){j in Button(choices[j]){m.editFX(.onward,i,j)}}
                }label:{Text(choices[value]+"    ·    "+String(format:"%.1f BPM",m.bpm)).font(mono(12,.bold))}
                .menuStyle(.borderlessButton).padding(.horizontal,8)
            }else{
                let names=choices.isEmpty ? ["OFF","ON"]:choices
                HStack(spacing:3){
                    ForEach(names.indices,id:\.self){j in
                        Button{m.editFX(.onward,i,j)}label:{
                            Text(names[j]).font(mono(10,.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                               .frame(maxWidth:.infinity).frame(height:23)
                               .foregroundStyle(value==j ? Color.white:ink.opacity(0.7))
                               .background(value==j ? teal:ink.opacity(0.055),in:RoundedRectangle(cornerRadius:5))
                        }.accessibilityLabel(label+" "+names[j])
                    }
                }
            }
        }.frame(height:28).help(tip)
    }
}
struct PedalFace:View{
    @ObservedObject var m:Player
    @ObservedObject var selection:SoundSelection
    let tabs=["主面板","隐藏","开关","RAMP","电平"]
    func row(_ i:Int,_ name:String,_ tip:String,_ items:[String]=[])->some View{
        PedalLine(m:m,i:i,label:name,tip:tip,choices:items)
    }
    var main:some View{
        Group{
            row(0,"MIX","50% 以下保持原鼓电平，超过 50% 开始减少干声，100% 只听效果。")
            row(22,"SIZE MODE","自由毫秒或跟随当前速度。",["FREE","SYNC"])
            if m.pedal.active[22]==0{
                row(4,"SIZE","Glitch 窗口长度，也控制 Shape 和 Error 的时间。")
            }else{
                row(5,"SIZE","附点 D，三连音 T。跟随主速度。",["1/1","1/2D","1/2","1/4D","1/4","1/8D","1/8","1/8T","1/16"])
            }
            row(16,"ERROR","改变出错的概率和强度。")
            row(17,"TYPE","时值变化、静音与降采样、播放方向与速度。",["TIMING","CONDITION","PLAYBACK"])
            row(9,"SUSTAIN","持续长度。127 一直保持到下一次触发。")
            row(10,"FADE","控制淡入淡出。USER 的时间在隐藏页设置。",["SLOW","USER","FAST"])
            row(12,"OCTAVE","64 原声，往左混入低八度，往右混入高八度。")
            row(13,"TEXTURE","64 干净。往左降采样，往右加过载。")
            row(14,"ANIMATE","颤音、关闭、合唱。",["VIBRATO","NONE","CHORUS"])
        }
    }
    var hidden:some View{
        let route=["GLITCH","BOTH","FREEZE"]
        return Group{
            row(1,"BALANCE","左边 Glitch，右边 Freeze。")
            row(8,"SENSITIVITY","数值越低，越容易被轻声触发。手动模式下不自动抓音。")
            row(11,"USER FADE","主面板 FADE 选择 USER 时生效。")
            row(18,"ERROR BLEND","混入另外两类 Error。")
            row(15,"EQ","64 平直。左侧低通，右侧高通。")
            row(31,"DUCK DEPTH","调节 Duck 和 Sidechain 的深度。")
            Divider().padding(.vertical,5)
            row(21,"ERROR →","Error 的作用通道。",route)
            row(19,"SHAPE →","Sustain、Fade 的作用通道。",route)
            row(20,"EFFECTS →","Octave、Texture、Animate、EQ 的作用通道。",route)
        }
    }
    var switches:some View{
        Group{
            row(6,"1/2 SPEED","半速播放 Glitch。")
            row(26,"REVERSE","反向播放 Glitch。")
            row(27,"SPREAD","扩展立体声。")
            row(29,"SIDECHAIN","让 Freeze 跟随 Glitch 的周期起伏。")
            row(30,"DUCK","原声响起时，自动压低效果。")
            row(32,"TRAILS","关闭通道后让尾音自然衰减。")
            row(42,"MANUAL","开启后按 F 或 V 手动触发相应通道。")
            row(2,"HOLD GLITCH","锁住当前 Glitch，停止自动重抓。")
            row(3,"HOLD FREEZE","锁住当前 Freeze，停止自动重抓。")
            row(24,"KILL DRY","开启通道时只听 Onward，关掉通道后恢复原鼓。")
        }
    }
    var ramp:some View{
        Group{
            row(41,"RAMP","打开后选择下面至少一个参数。")
            row(40,"RAMP SPEED","自动扫动速度。")
            row(39,"SWEEP","从下限或上限扫向设定值。",["BOTTOM","TOP"])
            row(38,"BOUNCE","往返扫动。")
            ForEach(0..<5,id:\.self){j in
                row(33+j,["SIZE","ERROR","SUSTAIN","TEXTURE","OCTAVE"][j],"把这个旋钮加入自动扫动。")
            }
        }
    }
    var body:some View{
        VStack(spacing:6){
            HStack(spacing:2){
                ForEach(tabs.indices,id:\.self){i in
                    Button{selection.page=i}label:{
                        Text(tabs[i]).font(.system(size:12,weight:.semibold))
                        .frame(maxWidth:.infinity).frame(height:25)
                        .foregroundStyle(selection.page==i ? .white:ink)
                        .background(selection.page==i ? ink:ink.opacity(0.06),in:RoundedRectangle(cornerRadius:5))
                    }
                }
            }
            VStack(spacing:2){
                switch selection.page{
                case 1:hidden
                case 2:switches
                case 3:ramp
                case 4:
                    row(43,"INPUT","调整送入切片与定格的输入电平。")
                    row(44,"FREEZE","单独调整定格的返回电平。")
                    row(25,"OUTPUT","调节两路效果最后的输出电平。")
                default:main
                }
            }
            Divider()
            Text(["按 F 或 V 试听，两路共用一套参数。\n点数值还原。MIX 超过 50% 会收小原鼓。","三组路由可独立选 Glitch、两路或 Freeze。\nFADE 选 USER 后，USER FADE 才生效。","默认随输入动态触发。MANUAL 改为手动。\n先让通道响起来，再用 HOLD 保留当前声音。","开启 RAMP 并选择下面的目标。\nBOUNCE 开启后会在起点和设定值之间往返。","INPUT 控制进入效果的电平，FREEZE 单独调定格。\nOUTPUT 同时作用于 F 和 V。"][selection.page])
              .font(.system(size:11)).lineSpacing(3).foregroundStyle(ink.opacity(0.68))
              .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
        }
    }
}
struct MasterDial:View {
    let title:String
    @Binding var value:Int
    var reset=0
    var hint:String
    var bipolar=false
    @State private var start:Int?
    private var level:String{
        if bipolar{return value == 0 ? "0.0":String(format:"%+.1f",Double(value)/10)}
        return value==0 && reset==0 ? "关":"\(value)%"
    }
    private func bounded(_ n:Int)->Int{bipolar ? min(60,max(-60,n)):min(100,max(0,n))}
    private var instructions:String{
        let action=bipolar ? "双击归零。":(reset==0 ? "双击关闭。":"双击恢复 \(reset)%。")
        return hint+(bipolar ? "范围 ±6 dB。":"")+"上下拖动调节，Shift 细调，"+action
    }
    var body:some View{
        HStack(spacing:3){
            CookDialFace(value:value,size:36,active:value != 0,bipolar:bipolar)
            VStack(alignment:.leading,spacing:1){
                Text(title).font(.system(size:12,weight:.bold)).fixedSize()
                Text(level).font(mono(10.5,.bold)).foregroundStyle(value==0 ? ink.opacity(0.65):teal)
            }.frame(minWidth:31,alignment:.leading)
        }.frame(height:38).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global).onChanged{g in
            if start==nil{start=value}
            let dx=g.translation.width,dy=g.translation.height
            let scale:CGFloat=NSEvent.modifierFlags.contains(.shift) ? 0.15:0.65
            let delta=(abs(dx)>abs(dy) ? dx : -dy)*scale
            let next=bounded((start ?? 0)+Int(delta.rounded()))
            if next != value{value=next}
        }.onEnded{_ in start=nil})
        .onTapGesture(count:2){value=reset;start=nil}
        .accessibilityElement(children:.ignore).accessibilityLabel(title)
        .accessibilityValue(bipolar ? level+" dB":"\(value)%")
        .accessibilityAdjustableAction{d in value=bounded(value+(d == .increment ? 1:-1))}
        .help(instructions)
    }
}
struct Face: View{
    @ObservedObject var m:Player
    @State private var patternEditor:PatternLane?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let clock=Timer.publish(every:1/60,on:.main,in:.common).autoconnect()
    var brand:some View{
        HStack(spacing:8){
            Canvas { context, size in
                context.withCGContext { OOFMark.draw(in: CGRect(origin: .zero, size: size), context: $0) }
            }
            .frame(width: 105, height: 37)
            .accessibilityElement(children: .ignore).accessibilityLabel("OOF!")
            .allowsHitTesting(false)
            ProjectButton(m:m).padding(.leading,14).guideRing(m.inspector==3 && m.guideStep==7)
            Button{m.export()}label:{
                HStack(spacing:4){
                    Text(m.pool.cycle>m.pool.takeSteps ? "存 \(m.pool.takeSteps/m.pool.barSize) 小节":"存上轮").font(.system(size:12,weight:.semibold))
                    Text("⌘S").font(mono(11,.bold)).opacity(0.68)
                }.lineLimit(1).fixedSize().padding(.horizontal,10).frame(height:40)
                    .background(m.hasCapture ? ink : ink.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
                    .foregroundStyle(m.hasCapture ? paper:ink.opacity(0.56))
            }.disabled(!m.hasCapture || m.dubArmed || m.cooking != .idle)
            .help("保存最近一整轮，长循环按完整小节分段。48 kHz、24 位立体声 WAV。")
            Button{showGuide()}label:{
                if m.guidePaused{
                    Text("回到教程").font(.system(size:12,weight:.bold)).fixedSize()
                        .padding(.horizontal,8).frame(height:32).foregroundStyle(teal)
                        .background(lime,in:RoundedRectangle(cornerRadius:8))
                }else{
                    Image(systemName:m.inspector==3 ? "questionmark.circle.fill":"questionmark.circle")
                        .font(.system(size:17,weight:.medium)).foregroundStyle(m.inspector==3 ? teal:ink.opacity(0.68))
                        .frame(width:32,height:40).contentShape(Rectangle())
                }
            }.accessibilityLabel(m.inspector==3 ? "关闭教程":m.guidePaused ? "回到教程":"新手教程与说明书")
             .help("新手教程、说明书与操作速查").disabled(m.cooking != .idle || m.dubArmed)
            Spacer(minLength:8)
            Button{showSoundPanel()}label:{
                HStack(spacing:5){
                    Image(systemName:"slider.horizontal.3").font(.system(size:12,weight:.bold))
                    Text("效果设置").font(.system(size:12,weight:.bold))
                }.lineLimit(1).fixedSize().padding(.horizontal,12).frame(height:40).background(m.inspector==1 ? teal:parameterPaper,in:RoundedRectangle(cornerRadius:8))
                 .foregroundStyle(m.inspector==1 ? Color.white:teal)
            }.accessibilityLabel("效果设置").help("调整效果和按键模式。参数自动存入当前音色，切换工程时保留。")
            QuickCookControl(m:m).guideRing(m.inspector==3 && m.guideStep==6)
        }
    }
    private func styleOptions(_ profiles:[Int])->some View {
        ForEach(profiles,id:\.self){ id in
            let title=Feel.displayTitle(id)
            Button{m.profile=id}label:{
                if m.profile==id{Label(title,systemImage:"checkmark")}
                else{Text(title)}
            }.help(Feel.guidance(id))
        }
    }
    private func styleMenu(_ family:StyleFamily)->some View {
        Menu{
            ForEach(family.sections.indices,id:\.self){index in
                if index>0 {Divider()}
                styleOptions(family.sections[index])
            }
        }label:{
            if family.profiles.contains(m.profile){Label(family.title,systemImage:"checkmark")}
            else{Text(family.title)}
        }
    }
    var catalogue:some View{
        HStack(spacing:10){
            SpeedMode(m:m).frame(width:269).disabled(m.dubArmed)
            Divider().frame(height:20)
            Menu{
                styleOptions([0,23])
                Divider()
                ForEach(StyleFamily.all,id:\.title){family in styleMenu(family)}
            }label:{
                Text("风格")
            }
             .modifier(AccentFace(value:Feel.displayTitle(m.profile),current:m.profile != 0))
             .disabled(!m.ready || m.busy)
             .help(Feel.guidance(m.profile))
             .frame(maxWidth:.infinity)
            Divider().frame(height:20)
            PatternControl(m:m,editor:$patternEditor).frame(width:269).disabled(m.dubArmed).guideRing(m.inspector==3 && m.guideStep==4)
        }.padding(.horizontal,9).frame(height:38)
         .background(parameterPaper,in:RoundedRectangle(cornerRadius:8))
    }
    @ViewBuilder var comparison:some View{
        Group{
            if m.cookSlot != nil{
                HStack(spacing:4){
                    Button{m.swapCook()}label:{
                        HStack(spacing:4){
                            Image(systemName:"arrow.left.arrow.right").font(.system(size:11,weight:.semibold))
                            Text(m.cookActive ? "原律动":"旧版录音").font(.system(size:12,weight:.semibold))
                        }.padding(.horizontal,9).frame(height:31)
                            .foregroundStyle(m.cookActive ? .white:ink)
                            .background(m.cookActive ? teal:lime,in:RoundedRectangle(cornerRadius:7))
                    }.help("来回比较原律动与录音的节奏。保留两边的旋钮设置。")
                }.disabled(m.busy || m.dubArmed)
            }else {
                HStack(spacing:6){
                    Image(systemName:"ear").font(.system(size:13,weight:.semibold))
                    Text(m.compare ? "原声中":"原声").font(.system(size:12,weight:.semibold))
                }.padding(.horizontal,11).frame(width:76,height:32)
                    .foregroundStyle(m.compare ? paper:ink)
                    .background(m.compare ? ink:ink.opacity(0.08),in:RoundedRectangle(cornerRadius:7))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged{_ in m.original(true)}.onEnded{_ in m.original(false)})
                    .disabled(!m.anyLoop).opacity(m.anyLoop ? 1:0.45)
                    .help("按住 A，听当前速度的原声。松手回到变化。")
            }
        }
    }
    var transport:some View{
        HStack(spacing:9){
            Button{m.toggle()}label:{
                HStack(spacing:8){
                    Image(systemName:m.playing ? "stop.fill":"play.fill")
                    Text(m.playing ? "停止":"播放").font(.system(size:14,weight:.bold))

                }.frame(width:105,height:40)
                    .background(m.playing ? stopRed:playGreen,in:RoundedRectangle(cornerRadius:9))
                    .foregroundStyle(Color.white)
            }.disabled(m.busy && !m.playing).guideRing(m.inspector==3 && m.guideStep==0)
            HStack(spacing:4){
                Tempo(player:m).frame(width:72,height:27)
                Text("BPM").font(mono(11,.bold)).fixedSize()
                    .foregroundStyle(m.bpmFlash ? teal:ink.opacity(0.75))
                Button{m.lockTempo.toggle()}label:{
                    Image(systemName:m.lockTempo ? "lock.fill":"lock.open")
                        .font(.system(size:13,weight:.semibold)).frame(width:25,height:28)
                        .foregroundStyle(m.lockTempo ? teal:ink.opacity(0.6))
                }.accessibilityLabel(m.lockTempo ? "已锁速":"未锁速，换律动跟随原速")
                 .help(m.lockTempo ? "已锁速，点按后下次更换 A 会跟随原速":"更换 A 时跟随原速，点按锁定当前 BPM")
            }.padding(.horizontal,7).frame(height:40).disabled(m.dubArmed)
             .background{
                 RoundedRectangle(cornerRadius:8).fill(Color.white.opacity(0.67))
                 RoundedRectangle(cornerRadius:8).fill(lime)
                    .opacity(m.bpmFlash ? (reduceMotion ? 0.46:1):0)
                    .animation(m.bpmFlash || reduceMotion ? nil:.easeOut(duration:0.085),value:m.bpmFlash)
             }
            BeatDisplay(m:m).padding(.horizontal,8).guideRing(m.inspector==3 && m.guideStep==1)
            Button{m.swapFiles()}label:{
                HStack(spacing:5){
                    Text("A").foregroundStyle(Color(red:0.64,green:0.23,blue:0.11))
                    Image(systemName:"arrow.left.arrow.right").font(.system(size:12,weight:.semibold))
                    Text("B").foregroundStyle(teal)
                }.font(mono(13,.bold)).frame(width:72,height:32)
                    .background(ink.opacity(0.07),in:RoundedRectangle(cornerRadius:7))
                    .contentShape(Rectangle())
            }.disabled(!m.canSwapFiles)
             .accessibilityLabel("互换 A 和 B 的文件")
             .help("只互换音频文件，拍号、Pitch、音量和其他设置留在原轨。播放中互换会从头开始。")
            comparison
        }.frame(height:40)
    }
    @ViewBuilder func pad(_ i:Int)->some View{
        if i==10{
            KeyFace(i:i,on:m.unisonPadOn,sound:m.canUnison ? (m.voiceMix==0 ? "静音":m.unisonWaiting ? "待入":""):"录入",latched:m.isToggle(i))
                .modifier(FXPress(m:m,pad:10))
                .disabled(m.dubArmed || m.busy)
                .help(m.canUnison ? (m.isToggle(i) ? "点 U，"+m.unisonStartLabel+"开始齐奏，再点取消或退出。":"按住 U 到"+m.unisonStartLabel+"开始齐奏，松开取消或退出。"):"打开 Quick Cook 的齐奏页，先录制或导入齐奏。")
        }else if i==6{
            KeyFace(i:i,on:m.sparse,progress:Double(m.thin)/8,sound:m.previewNumber(.thin),latched:m.isToggle(i))
                .modifier(FXPress(m:m,pad:i))
                .help(m.isToggle(i) ? "点 S 渐进留白，再点恢复。":"触发 S 逐渐抽掉弱音，松手恢复。")
        }else if i==7{
            KeyFace(i:i,on:m.replyStage>0,stage:m.replyStage,
                    progress:Double(m.replyLeft)/Double(m.replySize),sound:m.performanceName(.reply),
                    fillLane:m.secondPlayer?.ready == true ? (m.replyOnB ? "B":"A"):"")
                .modifier(FXPress(m:m,pad:i))
                .contextMenu{ToneChoices(m:m,fx:.reply)}
                .help("「"+m.performanceName(.reply)+"」按住数字点 G，只为这次过门换音色。"+FXKind.fillHint)
        }else if i==9{
            KeyFace(i:i,on:m.scattering,sound:Player.scatterNames[m.performanceScatter],latched:m.isToggle(i))
                .modifier(FXPress(m:m,pad:i))
                .contextMenu{MorphChoices(m:m)}
                .help(m.isToggle(i) ? "点 C 保持变形，再点恢复。数字 1–9、0 临时换算法，右键选常用算法。":"按住 C 变形。数字 1–9、0 临时换算法，松开数字还原。右键选常用算法。")
        }else if i==11{
            KeyFace(i:i,on:m.resonate,sound:m.performanceName(.resonate),latched:m.isToggle(i))
                .modifier(FXPress(m:m,pad:i))
                .contextMenu{ToneChoices(m:m,fx:.resonate)}
                .help("「"+m.performanceName(.resonate)+"」"+(m.isToggle(i) ? "点 Z 让鼓点触发共振，再点退出。":"按住 Z 让鼓点触发共振，松开留尾。")+"右键选音色，数字 1–9、0 临时切换，松开数字还原。")
        }else if i==2{
            KeyFace(i:i,on:m.echoing,tail:m.echoTail,sound:m.performanceName(.echo),latched:m.isToggle(i))
                .modifier(FXPress(m:m,pad:i))
                .contextMenu{ToneChoices(m:m,fx:.echo)}
                .help("「"+m.performanceName(.echo)+"」"+(m.isToggle(i) ? "点 E 保持回声，再点退出。":"按住 E 送入回声，松开留尾。")+"右键选音色，按数字临时切换，松开数字还原。Shift + E 触发变形。")
        }else if i==4{
            KeyFace(i:i,on:m.reverberating,tail:m.reverbTail,progress:Double(m.space)/100,sound:m.performanceName(.space),latched:m.isToggle(i))
                .modifier(FXPress(m:m,pad:i))
                .contextMenu{ToneChoices(m:m,fx:.space)}
                .help("「"+m.performanceName(.space)+"」"+(m.isToggle(i) ? "点 D 保持大混响，再点退出。":"按住 D 送入大混响，松开留尾。")+"右键选音色，按数字临时切换，松开数字还原。")
        }else{
            Button{m.act(i)}label:{KeyFace(i:i,on:i==0 ? m.held : m.flash==i)}
                .disabled(!m.ready || (i==3 && (m.memory==nil || m.dubArmed)))
                .opacity(i==3 && m.memory==nil ? 0.49:1)
        }
    }
    private var performance:some View{
        VStack(spacing:9){
            HStack(spacing:9){
                ForEach([0,3,6,7,10],id:\.self){i in pad(i)}
            }
            HStack(spacing:9){
                ForEach([2,4,9],id:\.self){i in pad(i).guideRing(i==2 && m.inspector==3 && m.guideStep==5)}
                OnwardPair(m:m)
                pad(11)
            }
        }.frame(height:109)
    }
    private func toneDial(_ name:String,_ index:Int,_ hint:String)->some View{
        let gain=Binding(get:{m.fxValue(.eq,index)},set:{m.editFX(.eq,index,$0)})
        return MasterDial(title:name,value:gain,hint:hint,bipolar:true)
    }
    private var bus:some View{
        HStack(spacing:9){
            FXSelector(m:m).disabled(m.cooking != .idle)
            SharedStatus(m:m)
            HStack(spacing:7){
                MasterDial(title:"混响",value:Binding(get:{m.room2016},set:{m.editFX(.room,0,$0)}),hint:"给所选轨道加房间混响，D 可单独叠加大空间。")
                toneDial("低频",0,"调节底鼓的厚度。")
                toneDial("中频",1,"调节鼓腔和手鼓的存在感。")
                toneDial("高频",2,"调节沙锤、镲片和敲击的明亮度。")
                MasterDial(title:"压缩",value:Binding(get:{m.glue},set:{m.editFX(.compress,0,$0)}),hint:"在均衡之后轻压所选轨道，左右同步，保留鼓点开头的力度。")
                MasterDial(title:"总音量",value:Binding(get:{Int(m.volume.rounded())},set:{m.volume=Double($0)}),
                           reset:Int(Factory.volume.rounded()),hint:"只调监听总音量，不影响导出。")
            }.fixedSize()
        }.frame(height:38)
    }
    var body:some View{
        VStack(spacing:10){
            brand.frame(height:44)
            transport.disabled(m.cooking != .idle)
            catalogue.disabled(m.cooking != .idle)
            // Keep the live A/B waveforms mounted and their cursors moving.
            // Input, stop and cancel stay in the Quick Cook panel.
            Group{
                TrackStrip(m:m,second:false)
                TrackStrip(m:m,second:true)
            }.allowsHitTesting(m.cooking == .idle).accessibilityHidden(m.cooking != .idle)
            performance.disabled(m.cooking != .idle)
            bus
        }.padding(.horizontal,24).padding(.vertical,16)
        .frame(width:866).foregroundStyle(ink).background(paper).buttonStyle(.plain)
        .onReceive(clock){_ in m.refresh()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in
            if !m.monitorPending{m.setInputMonitor(0)}
            m.endDubAudition()
            if m.followListening{m.setFollow(0,discard:true)}
            if m.cooking == .listening{m.cancelCook(resume:false)}
            m.releaseMomentary();m.persist()
        }
    }
}

// Feedback belongs to the shared signal path, never to a specific waveform.
struct SharedStatus:View{
    @ObservedObject var m:Player
    private var sends:String{
        var names=[String]()
        if m.compare{return "原声对比"}
        if m.unisonPadOn{names.append(m.routedStatus(.unison,m.voiceMix==0 ? "齐奏静音":m.unisonWaiting ? "齐奏待入":"齐奏"))}
        if m.sparse{names.append(m.routedStatus(.thin,"留白"))}
        if m.replyStage != 0 {names.append(m.fillStatus)}
        if m.scattering{names.append(m.routedStatus(.morph,"变形"))}
        if m.cutting{names.append(m.routedStatus(.onward,"切片"))}
        if m.freezing{names.append(m.routedStatus(.onward,"定格"))}
        if m.resonate{names.append(m.routedStatus(.resonate,"共振"))}
        if m.echoing{names.append(m.routedStatus(.echo,m.echoOnward && m.receivesCapture(.echo) ? "F/V → E":"回声"))}
        if m.reverberating{names.append(m.routedStatus(.space,m.roomOnward && m.receivesCapture(.space) ? "F/V → D":"大混响"))}
        if names.isEmpty{
            if m.echoTail{names.append(m.routedStatus(.echo,"回声余音"))}
            if m.reverbTail{names.append(m.routedStatus(.space,"混响余音"))}
        }
        return names.joined(separator:" · ")
    }
    var body:some View{
        let label=sends
        Group{
            if m.followListening{
                FollowStatus(m:m)
            }else if m.followPending{
                Text("等待麦克风授权")
            }else if !m.routeWarning.isEmpty{
                Text(m.routeWarning).foregroundStyle(Color(red:0.61,green:0.2,blue:0.08))
            }else if !m.notice.isEmpty && label.isEmpty{
                Button{m.notice=""}label:{
                    Text(m.notice).foregroundStyle(Color(red:0.61,green:0.2,blue:0.08))
                }.help(m.notice+" · 点按收起")
            }else if !label.isEmpty{
                Text(label).foregroundStyle(teal).help(label).accessibilityLabel("总线效果 "+label)
            }else if m.cutStage<0 || m.freezeStage<0{
                Text("Onward 暂不可用")
            }else if m.dubSolo{Text("独听声音素材")}
            else{Color.clear}
        }.font(.system(size:11.5,weight:.semibold)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
        .frame(maxWidth:.infinity).frame(height:36)
    }
}
