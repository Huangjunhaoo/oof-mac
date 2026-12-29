import SwiftUI
import AppKit

let accentGold=Color(red:0.9,green:0.57,blue:0.04)

// A native menu still receives every click; only its presentation is custom.
struct AccentFace:ViewModifier {
    let value:String
    let current:Bool
    @State private var hover=false
    @Environment(\.isEnabled) private var enabled
    func body(content:Content)->some View{
        content.menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(maxWidth:.infinity).frame(height:38)
            .overlay{
                HStack(spacing:7){
                    Circle().fill(current ? accentGold:.clear).frame(width:10,height:10)
                        .overlay(Circle().strokeBorder(ink.opacity(current ? 0.38:0.34),lineWidth:current ? 0.6:1.5))
                    Text("风格").font(.system(size:13,weight:.bold)).fixedSize()
                    Spacer(minLength:0)
                    Text(value).font(.system(size:12.5,weight:.semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.82)
                        .foregroundStyle(current ? ink:ink.opacity(0.62))
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.bold)).foregroundStyle(ink.opacity(0.65))
                }.padding(.horizontal,12).frame(maxWidth:.infinity).frame(height:38)
                 .background(hover && enabled ? teal.opacity(0.055):.clear,in:RoundedRectangle(cornerRadius:5))
                 .opacity(enabled ? 1:0.5).background(parameterPaper)
                 .allowsHitTesting(false).accessibilityHidden(true)
            }
            .onHover{hover=$0}
            .accessibilityLabel("风格 "+value)
    }
}

let parameterPaper=Color(red:0.953,green:0.946,blue:0.916)
private struct LaneTag:View {
    let lane:String
    static let aColor=Color(red:0.73,green:0.22,blue:0.06)
    var body:some View{
        Text(lane).font(mono(14,.heavy)).foregroundStyle(.white)
            .frame(width:21,height:22)
            .background(lane=="A" ? Self.aColor:teal,
                        in:RoundedRectangle(cornerRadius:5))
    }
}
// One list for the fixed-meter menu and every measure in the cycle.
private struct Signatures:View {
    let selected:BarChoice?
    let pick:(BarChoice)->Void
    private func item(_ choice:BarChoice)->some View{
        Button{pick(choice)}label:{
            if choice==selected{Label(choice.title,systemImage:"checkmark")}
            else{Text(choice.title)}
        }
    }
    var body:some View{
        ForEach(BarChoice.sizes,id:\.self){n in
            if n==2{item(.two2)}
            else if n==3{item(.three)}
            else{
                Menu{
                    ForEach(BarChoice.allCases.filter{$0.beats==n && $0.unit==4},id:\.self){choice in item(choice)}
                    if n>4{
                        Divider()
                        ForEach(BarChoice.allCases.filter{$0.beats==n && $0.unit==2},id:\.self){choice in item(choice)}
                    }
                }label:{
                    if selected?.beats==n{Label("\(n) 拍",systemImage:"checkmark")}
                    else{Text("\(n) 拍")}
                }
            }
        }
    }
}
enum PatternLane:Int,Identifiable {
    case a,b
    var id:Int{rawValue}
}
// The menu always edits the underlying fixed signature. The adjacent
// live badge shows the actual alternating measure, never its fallback.
struct MeterMenu:View {
    @ObservedObject var root:Player
    let m:Player
    let lane:String
    let tint:Color
    private var owner:Player{root.meterLinked ? root:m}
    private var fixed:String{
        if m.fixedMeter != .recorded{return m.fixedMeter.fraction}
        return m.timedCook ? "自由":m.pool.sourceFraction
    }
    private var follow:String{
        if owner.timedCook{return "自由 · 按录音长度"}
        return (root.meterLinked && lane=="B" ? "跟随 A 素材 · ":"跟随素材 · ")+owner.pool.sourceFraction
    }
    private var hint:String{
        let linked=root.meterLinked && root.secondPlayer?.ready==true
        let target=linked ? "A 和 B":lane+" 轨"
        let detail="固定拍号 "+fixed+(m.fixedMeter.grouping.isEmpty ? "":"  "+m.fixedMeter.grouping)
        if m.patternEnabled{return detail+"。当前演奏 "+BarChoice.preview(m.patternDraft)+"。修改"+target+"的固定拍号，关掉交替拍后生效。"}
        return detail+"。点按选择"+target+"的拍号与分组，播放时下小节生效。"
    }
    private var choices:some View{
        Menu{
            if m.patternEnabled {
                Text("固定拍号将在结束交替时生效")
                Divider()
            }
            Button{m.setFixedMeter(.recorded)}label:{
                if owner.fixedMeter == .recorded{Label(follow,systemImage:"checkmark")}else{Text(follow)}
            }
            if owner.timedCook,let timing=owner.cookSlot?.recipe.timing{
                Button("恢复录音原速"){m.setFixedMeter(.recorded);root.setBPM(Double(timing.tempo10)/10)}
            }
            Divider()
            Signatures(selected:owner.fixedMeter){m.setFixedMeter($0)}
        }label:{Text("拍号")}
    }
    private var face:some View{
        let foreground:Color=m.patternEnabled ? Color.white.opacity(0.74):tint
        let icon:Color=m.meterPending ? lime:Color.white.opacity(0.8)
        let glyph:String=m.meterPending ? "clock":"chevron.down"
        let pointSize:CGFloat=m.meterPending ? 10:8
        return HStack(spacing:4){
            Text(fixed).font(mono(12,.bold)).lineLimit(1).minimumScaleFactor(0.84)
                .foregroundStyle(foreground)
            Image(systemName:glyph)
                .font(.system(size:pointSize,weight:.bold)).foregroundStyle(icon)
        }.frame(width:55,height:20)
         .background(Color(white:0.19))
         .allowsHitTesting(false).accessibilityHidden(true)
    }
    var body:some View{
        let label=lane+" 轨固定拍号 "+fixed+" "+m.fixedMeter.grouping
        let status:String=m.patternEnabled ? "交替拍关闭后生效":(m.meterPending ? "下小节生效":"当前使用")
        return choices.menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(width:55,height:20)
            .overlay{face}
            .disabled(m.busy || !m.ready)
            .accessibilityLabel(label)
            .accessibilityValue(status)
            .help(hint)
    }
}

// Each tab keeps its own unsaved sequence. Saving a disabled pattern
// changes its next recall, never its on/off switch.
private struct PatternEditor:View{
    @ObservedObject var m:Player
    @State private var lane:PatternLane
    @State private var draftA:[BarChoice]
    @State private var draftB:[BarChoice]
    @Environment(\.dismiss) private var dismiss
    private var split:Bool{!m.patternLinked && m.secondPlayer?.ready==true}
    private var second:Bool{split && lane == .b}
    private var track:Player{second ? m.layerB:m}
    private var draft:[BarChoice]{
        get{second ? draftB:draftA}
        nonmutating set{if second{draftB=newValue}else{draftA=newValue}}
    }
    init(m:Player,lane:PatternLane){
        self.m=m
        _lane=State(initialValue:lane)
        _draftA=State(initialValue:m.patternDraft)
        _draftB=State(initialValue:m.secondPlayer?.patternDraft ?? m.patternDraft)
    }
    private func laneButton(_ value:PatternLane)->some View{
        let on=lane==value
        return Button{lane=value}label:{
            Text(value == .b ? "B 轨":"A 轨").font(.system(size:12,weight:.semibold))
                .frame(width:48,height:24).foregroundStyle(on ? Color.white:ink.opacity(0.7))
                .background(on ? teal:Color.clear,in:RoundedRectangle(cornerRadius:5)).contentShape(Rectangle())
        }.accessibilityAddTraits(on ? .isSelected:[])
    }
    private func cell(_ i:Int)->some View{
        let choice=draft[i]
        return Menu{
            Signatures(selected:choice){value in
                if draft.indices.contains(i){draft[i]=value}
            }
        }label:{Text(choice.fraction)}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(maxWidth:.infinity).frame(height:75)
        .overlay{
            VStack(alignment:.leading,spacing:3){
                Text("第 \(i+1) 小节").font(.system(size:11,weight:.medium)).foregroundStyle(ink.opacity(0.63))
                HStack(spacing:2){
                    Text(choice.fraction).font(mono(18,.bold))
                    Spacer(minLength:0)
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.bold)).foregroundStyle(teal)
                }
                Text(choice.grouping.isEmpty ? "整小节":choice.grouping)
                    .font(.system(size:10,weight:.medium)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(teal)
            }.padding(.horizontal,9).frame(maxWidth:.infinity).frame(height:75)
             .background(Color.white.opacity(0.82),in:RoundedRectangle(cornerRadius:8))
             .background(paper).allowsHitTesting(false).accessibilityHidden(true)
        }
        .accessibilityLabel("第 \(i+1) 小节 "+choice.title)
        .help("点选第 \(i+1) 小节的拍号与分组")
    }
    private func countButton(_ add:Bool)->some View{
        Button{
            if add && draft.count<BarChoice.maxBars{draft.append(draft.last ?? .four)}
            else if !add && draft.count>2{draft.removeLast()}
        }label:{
            Image(systemName:add ? "plus":"minus").font(.system(size:12,weight:.semibold))
                .frame(width:29,height:25).background(ink.opacity(0.07),in:RoundedRectangle(cornerRadius:6))
        }.disabled(add ? draft.count>=BarChoice.maxBars:draft.count<=2)
         .accessibilityLabel(add ? "增加一小节":"删去末小节")
         .help(add ? "在末尾加一小节，最多 8 小节":"删去最后一小节")
    }
    private func save(){
        guard m.ready,!m.busy else{return}
        if draftA != m.patternDraft{m.savePatternDraft(draftA)}
        if split,let b=m.secondPlayer,draftB != b.patternDraft{b.savePatternDraft(draftB)}
        dismiss()
    }
    private var caption:String{
        if !track.patternEnabled{return "已关 · 保存后在主面板开启"}
        return m.playing ? "已开 · 修改从下小节生效":"已开 · 按小节顺序循环"
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text("交替拍设置").font(.system(size:16,weight:.bold))
                Spacer()
                if !split{
                    Text(m.secondPlayer?.ready==true ? "A + B 联动":"A 轨").font(.system(size:12,weight:.semibold)).foregroundStyle(teal)
                }else{
                    HStack(spacing:2){laneButton(.a);laneButton(.b)}
                        .padding(2).background(ink.opacity(0.06),in:RoundedRectangle(cornerRadius:7))
                }
            }
            HStack(spacing:7){
                Text("每格一小节，按顺序循环。").font(.system(size:12)).foregroundStyle(ink.opacity(0.7))
                Spacer()
                countButton(false)
                Text("\(draft.count) 小节").font(.system(size:12,weight:.semibold))
                countButton(true)
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:7),count:min(4,draft.count)),spacing:7){
                ForEach(draft.indices,id:\.self){i in cell(i)}
            }
            Divider()
            HStack(spacing:12){
                Text(caption).font(.system(size:12)).foregroundStyle(track.patternEnabled ? teal:ink.opacity(0.64))
                Spacer()
                Button("取消"){dismiss()}.foregroundStyle(ink.opacity(0.7))
                Button(action:save){
                    Text("保存").fontWeight(.semibold)
                        .padding(.horizontal,16).frame(height:30)
                        .foregroundStyle(Color.white).background(teal,in:RoundedRectangle(cornerRadius:7))
                }.disabled(m.busy || !m.ready)
            }.font(.system(size:12.5,weight:.medium))
        }.frame(width:362).padding(16).background(paper).foregroundStyle(ink).buttonStyle(.plain)
    }
}

struct PatternControl:View{
    @ObservedObject var m:Player
    @Binding var editor:PatternLane?
    private var second:Bool{!m.patternLinked && m.editB && m.secondPlayer?.ready==true}
    private func toggle(_ lane:PatternLane)->some View{
        let isB=lane == .b
        let name=isB ? "B":"A"
        let available=m.ready && (!isB || m.secondPlayer?.ready==true)
        let track=isB && !m.patternLinked ? m.layerB:m
        let on=available && track.patternEnabled
        let tint=isB ? teal:LaneTag.aColor
        let target=m.patternLinked && m.secondPlayer?.ready==true ? "A + B":name+" 轨"
        let preview=BarChoice.preview(track.patternDraft)
        return Button{track.setPatternEnabled(!on)}label:{
            HStack(spacing:5){
                Text(name).font(mono(14,.heavy))
                Text(available ? (on ? "开":"关"):"—").font(.system(size:12,weight:.semibold))
            }.foregroundStyle(on ? Color.white:ink.opacity(0.74))
             .frame(width:49,height:26)
             .background(on ? tint:ink.opacity(0.075),in:RoundedRectangle(cornerRadius:7))
             .frame(height:32).contentShape(Rectangle())
        }.disabled(!available).opacity(available ? 1:0.45)
         .accessibilityLabel(name+" 轨交替拍")
         .accessibilityValue(available ? (on ? "开，":"关，")+preview:"未载入")
         .help(available ? target+"  "+preview+(on ? "。点按关闭，回到原拍号。":"。点按开启交替拍。"):"请先载入 "+name+" 轨素材")
    }
    var body:some View{
        HStack(spacing:0){
            Text("交替拍").font(.system(size:14,weight:.bold)).frame(width:52)
            Spacer(minLength:4)
            toggle(.a)
            PatternLink(m:m)
            toggle(.b)
            Spacer(minLength:5)
            Button{editor=second ? .b:.a}label:{
                HStack(spacing:4){
                    Text("设置").font(.system(size:12.5,weight:.semibold))
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
                }.frame(width:50,height:32).foregroundStyle(ink.opacity(0.79)).contentShape(Rectangle())
            }.accessibilityLabel("交替拍设置")
             .help("查看或编辑每小节的拍号与分组，保存时保持开关状态。")
             .popover(item:$editor){target in PatternEditor(m:m,lane:target)}
        }.padding(.horizontal,5).frame(height:38)
         .buttonStyle(.plain).disabled(!m.ready || m.busy)
    }
}
// One position per sixteenth, even when the bar has fifteen beats.
// A fixed amber mark stays visible when the moving cursor passes it.
struct BeatLights:View{
    @ObservedObject var m:Player
    var lane:String?=nil
    var merge=false
    private func accents(_ p:Player)->UInt64{
        guard p.ready,p.profile>0,p.trackGain>0,!p.compare,p.values[0]>0 else{return 0}
        return p.displayAccents
    }
    var body:some View{
        let bar=min(64,max(1,m.displayBarSize))
        let meter=m.activeMeter,unit=max(1,m.activeUnit)
        let compact=lane != nil
        let isB=lane=="B"
        let label=lane.map{$0+" 轨"} ?? "共用"
        let head=m.pulse<0 ? -1:m.pulse%bar
        let other=merge && m.activeMeterLinked && !m.compare ? m.secondPlayer:nil
        let mask=accents(m) | (other.map{accents($0)} ?? 0)
        let hasMarks=mask != 0
        let cursor=isB ? teal:red
        let free:CookRecipe?=m.freeCook ? m.cookSlot?.recipe:nil
        let lights=BarLights(bar:bar,unit:unit,head:head,meter:meter,mask:mask,
                            compact:compact,isB:isB,cursor:cursor,free:free)
        HStack(spacing:4){
            if let lane{
                Text(lane).font(mono(10,.bold)).frame(width:14,height:16)
                    .foregroundStyle(isB ? teal:ink)
                    .background(cursor.opacity(0.18),in:RoundedRectangle(cornerRadius:4))
            }
            Canvas{ctx,size in lights.paint(&ctx,size)}
.frame(height:compact ? 18:hasMarks ? 30:23)
        }
        .padding(.horizontal,2)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(label+"节拍指示条 "+(meter == .recorded ? m.meterText:meter.fraction))
        .accessibilityValue(lights.markNames)
        .help("长格是分组开头，移动亮格是当前位置。金点标记重音，同一节拍条上会合并两轨的重音。")
    }
}

private struct BarLights {
    let bar:Int,unit:Int,head:Int
    let meter:BarChoice,mask:UInt64
    let compact:Bool,isB:Bool,cursor:Color,free:CookRecipe?
    var markNames:String{
        if mask==0{return "无重音标记"}
        var result=[String]()
        for i in 0..<bar where mask & (UInt64(1)<<i) != 0{result.append(String(i+1))}
        return "重音格 "+result.joined(separator:"、")
    }
    func paint(_ ctx:inout GraphicsContext,_ size:CGSize){
        let hasMarks=mask != 0
        let hue=accentGold
        let w=size.width,h=size.height
        if let free{
            let mid=h*0.56
            ctx.fill(Path(CGRect(x:0,y:mid,width:w,height:1.5)),with:.color(ink.opacity(0.18)))
            for event in free.hits{
                let height=(0.24+CGFloat(event.level)*0.60)*h
                ctx.fill(Path(CGRect(x:CGFloat(event.position)*w,y:mid-height/2,width:2,height:height)),with:.color(teal))
            }
            if head>=0{ctx.fill(Path(CGRect(x:w*CGFloat(head)/CGFloat(FreeSteps),y:1,width:2,height:h-2)),with:.color(cursor))}
            return
        }
        let cell=w/CGFloat(bar)
        let gap:CGFloat=min(2.3,cell*0.19)
        let reserve:CGFloat=hasMarks ? (compact ? 5:7):0
        let mid=(h+reserve)/2,avail=h-reserve
        for i in 0..<bar{
            let beat=i%unit==0
            let group=i==0 || (beat && meter.group(i/unit))
            let on=i==head
            let marked=(mask & (UInt64(1)<<i)) != 0
            let x=(CGFloat(i)+0.5)*cell
            let scale:CGFloat=on ? 1:(group ? 0.87:(beat ? 0.69:0.46))
            let bh=avail*scale
            let width=max(0.5,cell-gap)
            let rect=CGRect(x:x-width/2,y:mid-bh/2,width:width,height:bh)
            let fill=on ? cursor:group ? teal.opacity(0.46):ink.opacity(beat ? 0.43:0.19)
            ctx.fill(Path(roundedRect:rect,cornerRadius:min(1.6,width/3)),with:.color(fill))
            if marked{
                let diameter:CGFloat=min(compact ? 4.2:5.8,cell*0.86)
                let spot=CGRect(x:x-diameter/2,y:(reserve-diameter)/2,width:diameter,height:diameter)
                ctx.fill(Path(ellipseIn:spot),with:.color(hue))
                ctx.stroke(Path(ellipseIn:spot),with:.color(ink.opacity(0.38)),lineWidth:0.55)
            }
            if on && (isB || i==0){
                ctx.fill(Path(CGRect(x:rect.minX,y:rect.maxY-1.7,width:width,height:1.7)),with:.color(ink))
            }
        }
    }
}

// One stable line on stage. Bar totals belong in the hover detail.
private struct MeetingReadout:View {
    let c:Convergence
    let flash:Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var hint:String {
        guard c.reachable else{return "两轨第一拍当前无法汇合。停止后重新播放可一起起步。"}
        let beat=c.beatName
        let detail="每个\(beat)数一拍。两次汇合之间，A 走 \(c.barsA) 小节，B 走 \(c.barsB) 小节。"
        if c.barsA==c.cycleA && c.barsB==c.cycleB{return detail}
        return detail+"完整交替循环为 A \(c.cycleA) 小节、B \(c.cycleB) 小节。"
    }
    var body:some View{
        HStack(spacing:6) {
            if c.reachable {
                Text("汇合").font(.system(size:12,weight:.semibold))
                // Reserve the widest numerator so the slash never jumps.
                ZStack(alignment:.trailing) {
                    Text("\(c.total)/\(c.total)").hidden()
                    Text("\(c.current)/\(c.total)")
                }
                .font(.system(size:18,weight:.bold,design:.rounded)).monospacedDigit()
                .foregroundStyle(ink)
            } else {
                Text("当前错拍").font(.system(size:12,weight:.semibold))
            }
        }
        .foregroundStyle(flash ? ink:teal)
        .lineLimit(1).minimumScaleFactor(0.72)
        .padding(.horizontal,5)
        .frame(width:c.total>999 ? 128:c.total>99 ? 114:98,height:34)
        .background{
            RoundedRectangle(cornerRadius:7).fill(teal.opacity(0.065))
            RoundedRectangle(cornerRadius:7).fill(c.current==1 ? lime:Color(red:0.54,green:0.86,blue:0.75))
                .opacity(flash ? (reduceMotion ? 0.44:1):0)
                .animation(flash || reduceMotion ? nil:.easeOut(duration:0.075),value:flash)
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("双轨汇合")
        .accessibilityValue(c.reachable ? "第 \(c.current) 拍，共 \(c.total) 拍。"+hint:hint)
        .help(hint)
    }
}

struct BeatDisplay:View{
    @ObservedObject var m:Player
    // A Link request can precede the audible join by up to a bar.
    private var together:Bool{
        guard let b=m.secondPlayer,b.ready else{return true}
        guard m.activeMeterLinked, m.activeSpeed==b.activeSpeed else{return false}
        guard m.playing else{return true}
        // Equal rates can still be out of phase until the next linked
        // downbeat. Compare audible boundaries, not rounded UI phases.
        guard m.cursor?.gridTick==b.cursor?.gridTick else{return false}
        let length=max(1,m.displayBarSize)
        return length==b.displayBarSize && m.activeUnit==b.activeUnit &&
            m.pulse%length==b.pulse%length && m.barInPattern==b.barInPattern &&
            m.mixedActive==b.mixedActive && (m.activeMeter == b.activeMeter || (m.activeMeter.grouping.isEmpty && b.activeMeter.grouping.isEmpty))
    }
    var body:some View{
        Group{
            if together{
                BeatLights(m:m,merge:true)
            }else{
                HStack(spacing:7){
                    VStack(spacing:3){
                        BeatLights(m:m,lane:"A")
                        BeatLights(m:m.layerB,lane:"B").opacity(m.layerB.ready ? 1:0.32)
                    }
                    if let counter=m.convergence {MeetingReadout(c:counter,flash:m.meetingFlash(counter))}
                }
            }
        }.frame(minWidth:98,maxWidth:.infinity).frame(height:40)
    }
}

// The full scale, including the pointer at zero, stays visible when muted.
// Labels, gestures and accessibility belong to the surrounding control.
struct CookDialFace:View {
    let value:Int
    let size:CGFloat
    let active:Bool
    var bipolar=false
    var darkSurface=false
    private var ring:Color {darkSurface ? lime:teal}
    private var track:Color {darkSurface ? Color.white:ink}
    private var fraction:CGFloat {
        bipolar ? CGFloat(min(60,max(-60,value))+60)/120:CGFloat(min(100,max(0,value)))/100
    }
    private var origin:CGFloat {bipolar ? 0.5:0}
    private var arcStart:CGFloat {min(origin,fraction)}
    private var arcEnd:CGFloat {max(origin,fraction)}
    private func tick(_ i:Int)->Color{
        let position=CGFloat(i)/10
        if active && position >= arcStart && position <= arcEnd{return ring}
        return track.opacity(i%5==0 ? 0.68:0.39)
    }
    private var cap:LinearGradient {
        LinearGradient(colors:active
            ? [Color(red:0.06,green:0.42,blue:0.37),Color(red:0.025,green:0.20,blue:0.19)]
            : [Color(white:0.30),ink],startPoint:.top,endPoint:.bottom)
    }
    var body:some View {
        ZStack {
            ForEach(0...10,id:\.self){i in
                Capsule().fill(tick(i))
                    .frame(width:size*0.032,height:size*(i%5==0 ? 0.075:0.047))
                    .offset(y:-size*0.465)
                    .rotationEffect(.degrees(-135+27*Double(i)))
            }
            Circle().trim(from:0,to:0.75)
                .stroke(track.opacity(0.23),style:StrokeStyle(lineWidth:size*0.058,lineCap:.round))
                .rotationEffect(.degrees(135)).padding(size*0.112)
            if arcEnd>arcStart {
                Circle().trim(from:0.75*arcStart,to:0.75*arcEnd)
                    .stroke(active ? ring:track.opacity(0.47),style:StrokeStyle(lineWidth:size*0.064,lineCap:.round))
                    .rotationEffect(.degrees(135)).padding(size*0.112)
            }
            Circle().fill(cap)
                .overlay(Circle().strokeBorder(ink.opacity(0.68),lineWidth:0.7))
                .shadow(color:.black.opacity(0.25),radius:1.3,y:1.2)
                .padding(size*0.168)
            Capsule().fill(active ? lime:Color.white)
                .frame(width:size*0.071,height:size*0.24)
                .offset(y:-size*0.169)
                .rotationEffect(.degrees(-135+270*Double(fraction)))
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

// One continuous surface, with separate hit areas for opening the panel
// and mixing. The temporary value reuses the subtitle without moving it.
struct QuickCookControl:View{
    @ObservedObject var m:Player
    @State private var adjusting=false
    var body:some View{
        HStack(spacing:0){
            QuickButton(m:m,adjusting:adjusting)
            BlendDial(m:m,adjusting:$adjusting)
        }
        .background(m.inspector==2 ? teal:parameterPaper,in:RoundedRectangle(cornerRadius:8))
        .fixedSize()
    }
}

private struct BlendDial:View{
    @ObservedObject var m:Player
    @Binding var adjusting:Bool
    @State private var base:Int?
    @State private var hover=false
    var body:some View{
        CookDialFace(value:m.voiceMix,size:28,active:m.voiceMix>0,darkSurface:m.inspector==2)
        .frame(width:42,height:40).contentShape(Rectangle())
        .onHover{hover=$0}
        .onChange(of:hover || base != nil){_,active in adjusting=active}
        .gesture(DragGesture(minimumDistance:3,coordinateSpace:.global).onChanged{g in
            if base==nil{base=m.voiceMix}
            let dx=g.translation.width,dy=g.translation.height
            let offset=Int(((abs(dx)>abs(dy) ? dx : -dy)*0.8).rounded())
            m.setVoiceMix((base ?? m.voiceMix)+offset)
        }.onEnded{_ in base=nil})
        .accessibilityElement(children:.ignore).accessibilityLabel("Quick Cook 音量")
        .accessibilityValue("\(m.voiceMix)%")
        .accessibilityHint("调节小声音、乐句和齐奏的音量")
        .accessibilityAdjustableAction{d in m.setVoiceMix(m.voiceMix+(d == .increment ? 1:-1))}
        .help("拖动调节小声音、乐句和齐奏的音量，独立于 A/B 音量。调到零静音，播放和录音照常。")
    }
}

extension Player {
    var recordStartLabel:String{freeCook ? "A 轨下一轮":"A 轨下一小节第一拍"}
    var recordStartHint:String{recordStartLine+"，Esc 取消。"}
    var recordStartLine:String{
        let action=dubArmed ? "叠录":"录音"
        return "从"+(dubArmed || phraseCapturing ? recordStartLabel:unisonStartLabel)+"开始"+action
    }
}

struct FollowStatus:View{
    @ObservedObject var m:Player
    var body:some View{
        HStack(spacing:5){
            if m.recordWaiting{
                Button{m.setFollow(0,discard:true)}label:{
                    Label(m.cookClockText+"  ·  等录  Esc 取消",systemImage:"hourglass")
                        .foregroundStyle(teal).fontWeight(.bold)
                        .padding(.horizontal,9).frame(height:24).background(lime,in:Capsule())
                }.help(m.recordStartHint)
            }else{
            Circle().fill(Color.red).frame(width:7,height:7)
            Text("叠录中").fontWeight(.bold).fixedSize()
            ZStack(alignment:.leading){
                Capsule().fill(ink.opacity(0.12))
                Capsule().fill(m.followLevel>=CookInputLevel.nearClip ? red:teal)
                    .frame(width:34*CGFloat(min(1,max(0,m.followLevel))))
            }.frame(width:34,height:6)
            .accessibilityElement(children:.ignore).accessibilityLabel("输入电平")
            .accessibilityValue("\(Int(m.followLevel*100))%")
            if m.notice.isEmpty{
                Text("\(m.followHits) 片").monospacedDigit().frame(minWidth:34,alignment:.leading)
                Text(m.cookClockText).monospacedDigit().lineLimit(1).minimumScaleFactor(0.9)
            }else{
                Text(m.notice).lineLimit(2).foregroundStyle(Color(red:0.67,green:0.17,blue:0.05))
            }
            }
        }.font(.system(size:11,weight:.medium)).frame(height:26)
    }
}

// Badge inside the docked or floating inspector.
struct CookBadge:View {
    @ObservedObject var m:Player
    private var recording:Bool{!m.recordWaiting && (m.followListening || m.cooking == .listening)}
    var body:some View{
        Image(systemName:m.recordWaiting ? "hourglass":recording ? "record.circle.fill":"waveform")
            .font(.system(size:16,weight:.bold))
            .foregroundStyle(recording ? Color.white:lime)
            .frame(width:30,height:30)
            .background(recording ? red:ink,in:Circle())
            .accessibilityHidden(true)
    }
}

private struct QuickButton:View{
    @ObservedObject var m:Player
    let adjusting:Bool
    private var opened:Bool{m.inspector==2}
    private var recording:Bool{!m.recordWaiting && (m.followListening || m.cooking == .listening)}
    private var status:String{
        let source=m.recordingMeterSource
        if m.recordWaiting{return source.freeCook ? "等下一轮":"等录 \(source.cookBar)节 \(source.cookBeat)拍"}
        if adjusting{return (recording ? "录音中  ":"音量  ")+String(m.voiceMix)+"%"}
        if m.cooking == .permission || m.followPending{return "等待授权"}
        if m.cooking == .working{return "分析中"}
        if recording{return source.freeCook ? "录音中":"录 \(source.cookBar)节 \(source.cookBeat)拍"}
        if m.unisonPadOn{return m.unisonWaiting ? "齐奏待入":"齐奏已开"}
        if m.phraseOn{return !m.playing ? "乐句就绪":m.phrasePending ? "乐句待入":"乐句循环"}
        if m.dubLayers>0{return "叠录 "+String(m.dubLayers)+"/8"}
        if m.unison != nil && m.hasUnisonRecording{return m.canUnison ? "齐奏就绪":"已录齐奏"}
        if m.cookSlot != nil && m.hasUnisonRecording{return m.cookActive ? "齐奏":"已有原句"}
        return "小声音 · 乐句"
    }
    var body:some View{
        Button{showCookPanel()}label:{
            HStack(spacing:8){
                Image(systemName:m.recordWaiting ? "hourglass":recording ? "record.circle.fill":"waveform")
                    .font(.system(size:15,weight:.bold))
                    .foregroundStyle(recording ? red:opened ? lime:teal)
                    .frame(width:19).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:1){
                    Text("Quick Cook").font(.system(size:13,weight:.bold)).fixedSize()
                    HStack(spacing:5){
                        Text(status).font(.system(size:10.5,weight:.medium)).lineLimit(1).fixedSize()
                        if !m.recordWaiting && !recording && !adjusting && (m.dubLayers>0 || m.dubArmed) {
                            VStack(spacing:2){
                                ForEach(0..<2,id:\.self){group in
                                    HStack(spacing:2){
                                        ForEach(0..<Player.groupSize,id:\.self){i in
                                            let full=m.dubOccupied(group,i)
                                            let color=group==0 ? (opened ? lime:teal):(opened ? Color.white:red)
                                            Capsule().fill(full ? color:(opened ? Color.white:ink).opacity(0.20))
                                                .frame(width:4,height:3)
                                        }
                                    }.opacity(m.dubMuted[group] || m.dubLevels[group]==0 ? 0.36:1)
                                }
                            }.accessibilityHidden(true)
                        }
                    }.foregroundStyle(opened ? Color.white.opacity(0.88):ink.opacity(0.68))
                }
                Spacer(minLength:0)
            }.padding(.leading,10).padding(.trailing,3).frame(width:130,height:40)
             .foregroundStyle(opened ? Color.white:ink)
             .contentShape(Rectangle())
        }
        .accessibilityLabel("Quick Cook 专区")
        .accessibilityValue((opened ? "已展开，":"已收起，")+status)
        .contextMenu{
            if m.recordWaiting{
                Button("取消等待"){if m.dubArmed{m.setFollow(0,discard:true)}else{m.cancelCook()}}
            }else if m.cooking == .idle{
                Button("导入乐句…"){m.importPhrase()}.disabled(m.dubArmed)
                Button("导入齐奏…"){m.cookUnisonPage=true;m.importSpeech()}.disabled(m.dubArmed)
                if m.voice != nil{Button("保存齐奏…"){m.saveVoice()}}
                Menu("麦克风通道"){
                    CookInputItems(m:m)
                }.disabled(m.dubArmed || m.followPending)
                if m.hasUnisonRecording{
                    Divider()
                    Button("清除齐奏"){m.clearUnison()}.disabled(m.dubArmed)
                }
            }else{Button("取消"){m.cancelCook()}}
        }
        .help(m.recordWaiting ? m.recordStartHint:"展开或收起 Quick Cook。录制小声音、乐句或齐奏。右键可直接导入或选通道。")
    }
}

struct SpokenGrid:View{
    @ObservedObject var model:Player
    let recipe:CookRecipe
    var body:some View{
        Canvas{ctx,size in
            let w=size.width,h=size.height,steps=model.displayCycle
            let bar=model.displayBarSize,accent=model.activeMeter,unit=model.activeUnit
            if !model.freeCook {
            for i in 0...steps{
                let g=i%bar==0 || (i%unit==0 && accent.group((i%bar)/unit))
                let ink:Color=g ? .white.opacity(0.42):.white.opacity(i%unit==0 ? 0.21:0.075)
                ctx.fill(Path(CGRect(x:w*CGFloat(i)/CGFloat(steps),y:0,width:g ? 1.8:1,height:h)),with:.color(ink))
            }
            }
            if let voice=model.pool.speech,model.cookSound != .drums{
                let peaks=voice.peaks
                for (i,peak) in peaks.enumerated(){
                    let x=w*CGFloat(i)/CGFloat(peaks.count)
                    let magnitude=max(0.6,h*CGFloat(peak)*0.45)
                    let stripe=CGRect(x:x,y:h/2-magnitude,width:max(1,w/CGFloat(peaks.count)-0.65),height:2*magnitude)
                    ctx.fill(Path(stripe),with:.color(lime.opacity(0.52)))
                }
            }
            for (j,hit) in recipe.hits.enumerated(){
                let x=CGFloat(hit.position)*w
                let near=j+1<recipe.hits.count ? w*CGFloat(recipe.hits[j+1].position-hit.position):w-x
                let height=max(8,CGFloat(hit.level)*h)
                let thick:CGFloat=model.cookSound == .drums ? 9:3
                let rect=CGRect(x:x,y:h-height,width:min(max(2,near-2),thick),height:height)
                ctx.fill(Path(roundedRect:rect,cornerRadius:2),with:.color(model.clip==j ? red:lime))
            }
            if model.pulse>=0{
                let x=w*CGFloat(model.pulse)/CGFloat(steps)
                ctx.fill(Path(CGRect(x:x,y:0,width:1.6,height:h)),with:.color(.white.opacity(0.8)))
            }
        }.frame(height:74)
        .accessibilityLabel("Quick Cook，\(model.cookSound.name)，\(recipe.hits.count) 个落点，\(model.freeCook ? "自由循环":model.bars)")
    }
}


// An independent switch for each parameter, mirrored on both tracks.
struct LaneLink:View {
    let label:String, hint:String
    let tint:Color
    @Binding var linked:Bool
    var body:some View {
        Rectangle().fill(.white.opacity(0.14)).frame(width:1,height:12)
        Button{linked.toggle()}label:{
            ZStack{
                Image(systemName:"link").font(.system(size:12,weight:.semibold))
                if !linked {
                    Capsule().frame(width:1.4,height:16)
                        .padding(.horizontal,1).background(Color(white:0.19))
                        .rotationEffect(.degrees(-37))
                }
            }.foregroundStyle(linked ? tint:.white.opacity(0.72))
             .frame(width:25,height:20).contentShape(Rectangle())
        }.buttonStyle(.plain)
         .accessibilityLabel(label+" Link").accessibilityValue(linked ? "已联动":"分开")
         .help(hint)
    }
}

private struct PatternLink:View {
    @ObservedObject var m:Player
    private var linked:Bool{m.patternLinked}
    private var hint:String{
        if linked{return "交替开关与顺序已联动。点按分开，保留当前设置。固定拍号不变。"}
        let fromB = !m.patternEnabled && m.secondPlayer?.patternEnabled==true
        let action = fromB ? "两轨一起用 B 正在演奏的交替拍。":
            m.patternEnabled ? "两轨一起用 A 的交替拍。":"两轨一起用 A 的交替顺序，保持关闭。"
        return "只联动交替开关与顺序。"+action+"固定拍号不变。"
    }
    var body:some View{
        Button{m.patternLinked.toggle()}label:{
            let surface=linked ? teal : Color(red:0.86,green:0.85,blue:0.81)
            ZStack{
                RoundedRectangle(cornerRadius:7).fill(surface).frame(width:32,height:26)
                Image(systemName:"link").font(.system(size:16,weight:.bold))
                    .foregroundStyle(linked ? .white:ink)
                if !linked {
                    Capsule().fill(ink).frame(width:2.1,height:23)
                        .padding(.horizontal,1.5).background(surface).rotationEffect(.degrees(-37))
                }
            }.frame(width:43,height:32).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel("交替拍 Link").accessibilityValue(linked ? "已联动":"分开")
        .help(hint)
    }
}

struct SpeedMode:View {
    @ObservedObject var m:Player
    private func option(_ follow:Bool)->some View{
        let selected=m.tape==follow
        let title=follow ? "音高跟随":"保持音高"
        return Button{if !selected{m.tape=follow}}label:{
            Text(title).font(.system(size:12.5,weight:.semibold))
                .frame(maxWidth:.infinity).frame(height:26)
                .foregroundStyle(selected ? .white:ink.opacity(0.75))
                .background(selected ? teal:Color.clear,in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.accessibilityLabel("两轨变速时"+title).accessibilityAddTraits(selected ? .isSelected:[])
         .help(follow ? "原「磁带」模式。循环加速时升调，减速时降调。Pitch 在此基础上再移调。":"调整 BPM 时让循环保持当前音高。仍可用每轨的 Pitch 单独移调。")
    }
    var body:some View {
        HStack(spacing:12){
            Text("变速时").font(.system(size:13,weight:.bold))
            HStack(spacing:0){option(false);option(true)}
                .padding(2).background(ink.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
        }.padding(.horizontal,8).frame(height:38)
         .disabled(!m.anyLoop || m.busy).opacity(m.anyLoop ? 1:0.45)
    }
}

private struct TriggerPanel:View{
    @ObservedObject var m:Player
    private let keys=[6:"S  留白",10:"U  齐奏",2:"E  回声",4:"D  大混响",9:"C  变形",5:"F  切片",8:"V  定格",11:"Z  共振"]
    private func item(_ pad:Int,_ mode:TriggerMode)->some View{
        let name=mode == .follow ? "跟随":mode == .momentary ? "按住":"保持"
        let selected=m.triggerMode(pad)==mode
        let on=mode == .follow ? ink.opacity(0.12):teal
        return Button{m.setTriggerMode(pad,mode)}label:{
            Text(name).font(.system(size:12,weight:.semibold))
                .frame(width:51,height:25)
                .foregroundStyle(selected ? (mode == .follow ? ink:Color.white):ink.opacity(0.64))
                .background(selected ? on:Color.clear,in:RoundedRectangle(cornerRadius:5))
                .contentShape(Rectangle())
        }.accessibilityLabel((keys[pad] ?? "")+" "+name)
         .accessibilityAddTraits(selected ? .isSelected:[])
    }
    var body:some View{
        VStack(alignment:.leading,spacing:7){
            HStack{
                Text("按键模式").font(.system(size:15,weight:.bold))
                Spacer()
                Text(m.toggleFX ? "全局 · 保持":"全局 · 按住")
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(teal)
            }.padding(.bottom,4)
            ForEach(Player.triggerPads,id:\.self){pad in
                HStack(spacing:8){
                    Text(keys[pad] ?? "").font(mono(12.5,.semibold))
                    Spacer(minLength:0)
                    HStack(spacing:1){
                        ForEach(TriggerMode.allCases,id:\.self){mode in item(pad,mode)}
                    }.padding(2).background(ink.opacity(0.055),in:RoundedRectangle(cornerRadius:7))
                }
            }
            Divider().padding(.top,3)
            HStack{
                Text("键帽短线表示保持").foregroundStyle(ink.opacity(0.66))
                Spacer()
                Button("全部跟随"){
                    for pad in Player.triggerPads{m.setTriggerMode(pad,.follow)}
                }.foregroundStyle(teal).disabled(!Player.triggerPads.contains{m.triggerMode($0) != .follow})
            }.font(.system(size:12,weight:.medium))
        }.frame(width:252).padding(15).foregroundStyle(ink).background(paper).buttonStyle(.plain)
    }
}
struct TriggerButton:View{
    @ObservedObject var m:Player
    let compact:Bool
    @State private var open=false
    var body:some View{
        Button{open.toggle()}label:{
            HStack(spacing:4){
                Text(compact ? "FX":"按键模式").font(compact ? mono(13,.bold):.system(size:12,weight:.semibold))
                Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
            }.padding(.horizontal,compact ? 3:8).frame(height:compact ? 29:23)
                .foregroundStyle(teal)
                .background(teal.opacity(compact ? 0:0.08),in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("单独设置按键模式")
         .help("为 S、U、E、D、C、F、V、Z 单独设置跟随全局、按住或保持。")
         .popover(isPresented:$open){TriggerPanel(m:m)}
    }
}
struct FXSelector:View{
    @ObservedObject var m:Player
    private func mode(_ toggle:Bool)->some View{
        let active=m.toggleFX==toggle
        return Button{m.toggleFX=toggle}label:{
            Text(toggle ? "保持":"按住").font(.system(size:13,weight:.bold))
                .foregroundStyle(active ? teal:ink.opacity(0.57))
                .frame(width:34,height:32).contentShape(Rectangle())
        }.accessibilityAddTraits(active ? .isSelected:[])
    }
    var body:some View{
        HStack(spacing:5){
            TriggerButton(m:m,compact:true)
            mode(false)
            Button{m.toggleFX.toggle()}label:{
                Capsule().fill(teal)
                    .frame(width:42,height:20)
                    .overlay{
                        Circle().fill(Color.white).frame(width:16,height:16)
                            .shadow(color:ink.opacity(0.32),radius:1,y:1)
                            .offset(x:m.toggleFX ? 11 : -11)
                            .animation(.easeOut(duration:0.12),value:m.toggleFX)
                    }
                    .frame(height:32).contentShape(Rectangle())
            }.accessibilityLabel("效果触发方式").accessibilityValue(m.toggleFX ? "保持":"按住")
            mode(true)
        }.fixedSize().buttonStyle(.plain)
        .help("按住（Momentary）松手退出。保持（Toggle）再点一下关闭。只影响设为「跟随」的键。点 FX 可单独设置。")
    }
}
