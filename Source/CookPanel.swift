import AVFoundation
import SwiftUI
import AppKit
import CoreAudio

let cookPaper=Color(red:0.885,green:0.916,blue:0.846)

private struct CookKey: ButtonStyle {
    var fill:Color = .white.opacity(0.78)
    var text:Color = ink
    var height:CGFloat=34
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration)->some View{
        configuration.label.font(.system(size:12.5,weight:.semibold))
            .lineLimit(1).minimumScaleFactor(0.90)
            .frame(maxWidth:.infinity).frame(height:height)
            .foregroundStyle(text)
            .background(fill,in:RoundedRectangle(cornerRadius:7))
            .overlay(RoundedRectangle(cornerRadius:7).stroke(ink.opacity(0.07),lineWidth:0.75))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.40:configuration.isPressed ? 0.68:1)
    }
}

// Read only the default device's stream layout. No tap or microphone
// authorization is needed just to open a menu. Both menus share one observer.
private final class CookInputChannels:ObservableObject {
    static let shared=CookInputChannels()
    @Published private(set) var count=QuickSettings.maxInput
    private var device=AudioDeviceID(kAudioObjectUnknown)
    private var current=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultInputDevice,
        mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    private var streams=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyStreamConfiguration,
        mScope:kAudioObjectPropertyScopeInput,mElement:kAudioObjectPropertyElementMain)
    private lazy var changed:AudioObjectPropertyListenerBlock={ [weak self] _,_ in self?.refresh() }
    private init(){
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&current,.main,changed)
        refresh()
    }
    private func refresh(){
        var next=AudioDeviceID(kAudioObjectUnknown)
        var size=UInt32(MemoryLayout<AudioDeviceID>.size)
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&current,0,nil,&size,&next) != noErr{
            next=AudioDeviceID(kAudioObjectUnknown)
        }
        if next != device{
            if device != kAudioObjectUnknown{AudioObjectRemovePropertyListenerBlock(device,&streams,.main,changed)}
            device=next
            if device != kAudioObjectUnknown{AudioObjectAddPropertyListenerBlock(device,&streams,.main,changed)}
        }
        // A disconnected interface must not rewrite a saved manual choice.
        let n=readCount() ?? QuickSettings.maxInput
        if count != n{count=n}
    }
    private func readCount()->Int?{
        var bytes:UInt32=0
        guard device != kAudioObjectUnknown,
              AudioObjectGetPropertyDataSize(device,&streams,0,nil,&bytes)==noErr,
              bytes>=MemoryLayout<AudioBufferList>.size else{return nil}
        let storage=UnsafeMutableRawPointer.allocate(byteCount:Int(bytes),alignment:MemoryLayout<AudioBufferList>.alignment)
        defer{storage.deallocate()}
        guard AudioObjectGetPropertyData(device,&streams,0,nil,&bytes,storage)==noErr else{return nil}
        let buffers=UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to:AudioBufferList.self))
        guard !buffers.isEmpty,
              Int(bytes)>=MemoryLayout<AudioBufferList>.size+(buffers.count-1)*MemoryLayout<AudioBuffer>.stride else{return nil}
        let total=buffers.reduce(0){$0+Int($1.mNumberChannels)}
        return total>0 ? min(total,QuickSettings.maxInput):nil
    }
}

struct CookInputItems:View {
    @ObservedObject var m:Player
    @ObservedObject private var channels=CookInputChannels.shared
    init(m:Player){self.m=m}
    var body:some View{
        Menu("输入增益"){
            ForEach(CookInputLevel.gainSteps,id:\.self){db in
                Button{m.setInputGainDB(db)}label:{
                    let title=db==0 ? "0 dB":"+\(db) dB"
                    if m.inputGainDB==db{Label(title,systemImage:"checkmark")}else{Text(title)}
                }
            }
        }.disabled(!m.canSetInputGain)
        Button("录音校准…"){m.offerInputCalibration()}
            .disabled(!m.canCalibrateInput)
        Divider()
        ForEach(1...channels.count,id:\.self){i in
            if i>1 && (i-1)%8==0{Divider()}
            Button{m.cookChannel=i}label:{
                let title="输入 \(i)"
                if m.cookChannel==i{Label(title,systemImage:"checkmark")}else{Text(title)}
            }
        }
    }
}

private struct InputChoices:View {
    @ObservedObject var m:Player
    var body:some View {
        Menu{
            CookInputItems(m:m)
        }label:{
            HStack(spacing:5){
                Image(systemName:"mic")
                Text(m.inputChannelTitle)
                Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
            }.font(.system(size:11,weight:.semibold)).padding(.horizontal,8).frame(height:25)
            .background(ink.opacity(0.07),in:RoundedRectangle(cornerRadius:6))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("麦克风输入通道").accessibilityValue(m.inputChannelTitle).disabled(m.cooking != .idle || m.dubArmed || m.followPending)
        .help("监听和三种录音共用所选通道和输入增益。切换通道时增益归零。")
    }
}

private struct PhraseWaveform:View{
    @ObservedObject var head:PhraseSourceHead
    let take:PhraseTake
    let rearranging:Bool
    var body:some View{
        let values=take.peaks,point=head.point
        let tint=Color(red:0.55,green:0.84,blue:0.79)
        return Canvas{ctx,size in
            let width=size.width,height=size.height
            let w=width/CGFloat(values.count)
            let active=point?.active==1
            let start=width*CGFloat(point?.start ?? 0)
            let end=width*CGFloat(point?.end ?? 0)
            let x=width*CGFloat(point?.position ?? 0)
            if rearranging && active && end-start<width-0.5{
                let strip=CGRect(x:start,y:0,width:min(width-start,max(2,end-start)),height:height)
                ctx.fill(Path(strip),with:.color(tint.opacity(0.24)))
            }
            for (i,v) in values.enumerated(){
                let h=max(1,height*CGFloat(v)),offset=CGFloat(i)*w
                let rect=CGRect(x:offset,y:(height-h)/2,width:max(1,w-0.5),height:h)
                let selected=active && offset<end && offset+w>start && end-start<width-0.5
                let color=rearranging ? (selected ? Color.white:tint):(offset<x ? lime:tint)
                ctx.fill(Path(rect),with:.color(color))
            }
            if active{
                let line=CGRect(x:max(0,min(width-2,x-1)),y:0,width:2,height:height)
                ctx.fill(Path(line),with:.color(rearranging ? lime:.white))
                if let point,point.dual != 0 {
                    let right=CGFloat(point.second)*width
                    let cursor=CGRect(x:max(0,min(width-2,right-1)),y:height*0.46,width:2,height:height*0.54)
                    ctx.fill(Path(cursor),with:.color(Color(red:1,green:0.62,blue:0.33)))
                }
            }
        }.frame(height:48).accessibilityLabel("乐句波形，\(take.bars) 小节")
        .help("亮起的波形是当前片段。错位和 Glitch 模式下，长线是左声道，橙色短线是右声道。拍灯跟随 A 轨。")
    }
}

private struct CookClockStrip:View{
    @ObservedObject var m:Player
    private var clockLabel:String{
        guard m.leader != nil else{return m.cookClockText}
        return m.freeCook ? "B  自由循环":"B  \(m.cookBar)/\(m.cookBarCount) 小节   \(m.cookBeat)/\(m.cookBeatCount) 拍"
    }
    private var startLabel:String{m.leader?.unisonStartLabel ?? m.recordStartLabel}
    var body:some View{
        HStack(spacing:9){
            if m.ready && !m.freeCook{
                HStack(spacing:3){
                    ForEach(1...m.cookBeatCount,id:\.self){i in
                        let lit=m.playing && m.pulse>=0 && i==m.cookBeat
                        Capsule().fill(lit ? lime:Color.white.opacity(i==1 ? 0.42:0.19))
                            .frame(height:lit ? 7:4)
                    }
                }.frame(maxWidth:.infinity)
                Text("\(m.cookBeat)/\(m.cookBeatCount) 拍").fixedSize()
            }else{
                // Free loops have no reliable beat count. Show phase only.
                GeometryReader{g in
                    let width=g.size.width
                    let fraction=CGFloat(max(0,m.pulse))/CGFloat(max(1,m.displayCycle))
                    Capsule().fill(Color.white.opacity(0.19)).frame(height:4)
                        .overlay(alignment:.leading){
                            if m.ready && m.playing && m.pulse>=0{
                                Capsule().fill(lime).frame(width:16,height:7)
                                    .offset(x:(width-16)*min(1,fraction))
                            }
                        }
                }.frame(height:4)
            }
        }.padding(.horizontal,15).frame(height:30)
            .font(.system(size:12,weight:.bold)).monospacedDigit().foregroundStyle(lime)
            .overlay(alignment:.top){Rectangle().fill(.white.opacity(0.13)).frame(height:1).padding(.horizontal,15)}
            .accessibilityElement(children:.ignore).accessibilityLabel(clockLabel)
            .help(clockLabel+"。录音从"+startLabel+"开始。")
    }
}

private struct PhraseDial:View{
    let name:String
    @Binding var value:Int
    let initial:Int
    let hint:String
    @State private var anchor:Int?
    private func change(_ n:Int){value=max(0,min(100,n))}
    var body:some View{
        VStack(spacing:4){
            CookDialFace(value:value,size:55,active:value>0)
            HStack(spacing:5){
                Text(name).font(.system(size:12.5,weight:.bold))
                Text("\(value)%").font(mono(12,.bold)).foregroundStyle(teal)
            }.lineLimit(1)
        }.frame(maxWidth:.infinity).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global).onChanged{g in
            if anchor==nil{anchor=value}
            let dx=g.translation.width,dy=g.translation.height
            let scale:CGFloat=NSEvent.modifierFlags.contains(.shift) ? 0.2:1
            change((anchor ?? value)+Int(((abs(dx)>abs(dy) ? dx : -dy)*scale).rounded()))
        }.onEnded{_ in anchor=nil})
        .onTapGesture(count:2){change(initial)}
        .accessibilityElement(children:.ignore).accessibilityLabel((name=="跟奏" ? "齐奏":"乐句")+name)
        .accessibilityValue("\(value)%")
        .accessibilityAdjustableAction{d in change(value+(d == .increment ? 1:-1))}
        .help(hint+" 按住 Shift 微调，双击恢复到 \(initial)%。")
    }
}

// Keep the macOS fader continuous. Each existing binding rounds its
// value, without drawing a tick for every percentage point.
private struct CookFader:View {
    @Binding var value:Double
    let label:String
    var limits:ClosedRange<Double> = 0...100
    var initial:Int=100
    var pending=false
    var body:some View{
        HStack(spacing:7){
            Slider(value:$value,in:limits)
                .controlSize(.regular).tint(teal).frame(minWidth:52,maxWidth:.infinity)
                .accessibilityLabel(label).accessibilityValue("\(Int(value.rounded()))%")
            Button{value=Double(initial)}label:{
                Text(pending ? "…" : "\(Int(value.rounded()))%")
                    .font(mono(11.5,.semibold)).lineLimit(1)
                    .frame(width:44,height:24)
                    .foregroundStyle(ink)
                    .background(teal.opacity(0.085),in:RoundedRectangle(cornerRadius:6))
            }.buttonStyle(.plain)
                .accessibilityLabel("复位"+label)
                .help("点按恢复到 \(initial)%")
        }.frame(height:25)
    }
}

private struct InputMonitorStrip:View{
    @ObservedObject var m:Player
    var body:some View{
        let on=m.inputMonitor>0
        let level=Binding<Double>(get:{Double(m.inputMonitor)},set:{m.setInputMonitor(Int($0.rounded()))})
        return HStack(spacing:7){
            Button{m.toggleInputMonitor()}label:{
                HStack(spacing:5){
                    Image(systemName:"headphones").font(.system(size:12,weight:.bold))
                    Text("监听").font(.system(size:12,weight:.bold))
                }.frame(width:60,height:25).foregroundStyle(on ? .white:ink.opacity(0.74))
                    .background(on ? teal:ink.opacity(0.065),in:RoundedRectangle(cornerRadius:6))
            }.accessibilityLabel("输入监听").accessibilityValue(on ? "开":"关")
                .help("请戴耳机。点按或拉高推子立即监听，录音前也能听。点按关闭，收起面板时自动关闭。")
            CookFader(value:level,label:"输入监听音量",initial:0,pending:m.monitorPending)
                .help("只调耳机里听到的输入，不影响录音、乐句或导出。点百分比关闭监听。")
        }.frame(height:26)
        .overlay(alignment:.bottomLeading){
            if on{
                GeometryReader{g in
                    Capsule().fill(m.monitorPeak>=CookInputLevel.nearClip ? red:teal)
                        .frame(width:g.size.width*m.monitorPeak,height:2)
                }.frame(height:2).padding(.leading,68).padding(.trailing,51).allowsHitTesting(false)
            }
        }
    }
}

private struct PhraseLevel:View {
    @ObservedObject var m:Player
    var body:some View{
        let level=Binding<Double>(get:{Double(m.phraseSettings.volume)},set:{m.phraseSettings.volume=Int($0.rounded())})
        return HStack(spacing:6){
            Text("音量").font(.system(size:12,weight:.semibold)).fixedSize()
            CookFader(value:level,label:"乐句音量",limits:0...200)
                .help("只调乐句。100% 是正常音量，200% 再加 6 dB。静音时循环照走。")
        }
    }
}

// The monitor always follows the selected recording.

private struct VoiceReadout:View{
    @ObservedObject var m:Player
    let page:CookPage
    private var unisonPage:Bool{page == .unison}
    private var meter:Player{unisonPage ? m.unisonMeterSource:m}
    private var lane:String{unisonPage ? m.unisonLane:"A"}
    private var loopPage:Bool{page == .phrase}
    private let titles=["厚实","短促","明亮","长音"]
    private let colors=[lime,Color(red:1,green:0.58,blue:0.36),Color(red:0.49,green:0.86,blue:0.81),Color(red:0.82,green:0.74,blue:1)]
    private var total:Int{m.voiceRoles.reduce(0,+)}
    private var recording:Bool{m.followListening || m.cooking == .listening}
    private var hasPhrase:Bool{loopPage ? m.phraseLoop != nil:m.hasUnisonRecording}
    private var summary:String{
        if loopPage,let take=m.phraseLoop{
            return String(format:"%d 小节   ·   %.1f 秒",take.bars,take.sample.duration)
        }
        if !hasPhrase && page != .small{return meter.freeCook ? "下一轮开始录音":"下一小节第一拍开始录音"}
        if unisonPage{
            if let u=m.unison{return "\(u.plan.bars) 小节   ·   \(u.eventCount) 个落点"}
            if let r=m.cookSlot?.recipe{return "\(r.hits.count) 个落点"}
            return "录音时原鼓继续播放"
        }
        return total==0 ? (m.freeCook ? "下一轮开始叠录":"下一小节开始，叠录一小节"):"\(total) 个切片"
    }
    private var roles:some View{
        HStack(spacing:0){
            ForEach(titles.indices,id:\.self){i in
                let lit=m.playing && (i==3 ? m.longSounding : m.dubPulse && m.voiceRole==i)
                if i>0{Rectangle().fill(.white.opacity(0.16)).frame(width:1,height:34)}
                VStack(spacing:2){
                    Text(total==0 ? "–":"\(m.voiceRoles[i])").font(mono(20,.bold)).foregroundStyle(colors[i])
                    Text(titles[i]).font(.system(size:11.5,weight:.medium))
                }.frame(maxWidth:.infinity).frame(height:48)
                    .background(lit ? colors[i].opacity(0.26):Color.clear,in:RoundedRectangle(cornerRadius:6))
                    .accessibilityElement(children:.combine)
            }
        }
        .help("数字是识别到的切片数。长音响起时紫色格会持续亮着，最长两拍。")
    }
    // The clock under the monitor stays visible before, during and after a take.
    private var timing:some View{
        Canvas{ctx,size in
            let h=size.height,w=size.width
            let n=max(1,meter.displayBarSize),beat=max(1,meter.activeUnit)
            let head=meter.playing && meter.pulse>=0 ? meter.pulse%n : -1
            let step=w/CGFloat(n)
            for i in 0..<n{
                let active=i==head
                let height=h*(active ? 0.88:i%beat==0 ? 0.57:0.26)
                let width=min(8,step*0.64)
                let rect=CGRect(x:(CGFloat(i)+0.5)*step-width/2,y:(h-height)/2,width:width,height:height)
                let color=active ? lime:Color.white.opacity(i%beat==0 ? 0.46:0.20)
                ctx.fill(Path(roundedRect:rect,cornerRadius:min(2,width/2)),with:.color(color))
            }
        }.frame(height:48).accessibilityLabel(lane+" 轨节拍")
    }
    private var levelMeter:some View{
        let level=min(1,max(0,m.followListening ? m.followLevel:Double(m.cookLevel)))
        return HStack(spacing:12){
            GeometryReader{g in
                ZStack(alignment:.leading){
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(level>=CookInputLevel.nearClip ? red:lime).frame(width:g.size.width*CGFloat(level))
                }
            }.frame(height:6).accessibilityLabel("输入电平").accessibilityValue("\(Int(level*100))%")
            if m.dubArmed{Text("\(Int(m.dubProgress*100))%")}
            else{Text(String(format:"%.1f / 12 s",m.cookElapsed))}
        }.font(mono(11,.medium))
    }
    var body:some View{
        VStack(spacing:page == .small ? 5:16){
            HStack(spacing:6){
                Spacer(minLength:2)
                Text(meter.freeCook ? "FREE":lane+"  "+meter.meterText)
                Text("·").opacity(0.45)
                Text(String(format:"%.1f BPM",m.deckBPM))
            }.font(mono(11,.semibold))
            if unisonPage && m.hasUnisonRecording && !recording && !m.recordWaiting{
                UnisonScore(m:m).frame(height:54)
                    .contentShape(Rectangle())
                    .contextMenu{
                        if m.canReviewUnison{
                            Button("重新识别"){m.reviewUnison()}
                                .disabled(m.busy || m.dubArmed || m.cooking != .idle)
                        }
                    }
                    .help(m.canReviewUnison ? "右键重新识别原录音的节奏，保留录音和原速度。":"齐奏节奏谱")
            }else if loopPage,let take=m.phraseLoop,!recording,!m.recordWaiting{
                PhraseWaveform(head:m.phraseHead,take:take,
                               rearranging:m.phraseSettings.playback != .normal || m.phraseSettings.shuffle>0 || m.phraseSettings.evolution>0)
            }else if page != .small || m.recordWaiting{timing}else{roles}
            Group{
                if m.recordWaiting{
                    HStack{
                        Text(m.recordStartLine).font(.system(size:12.5,weight:.bold))
                        Spacer()
                    }.foregroundStyle(lime).lineLimit(1)
                }else if recording{levelMeter}
                else{
                    HStack{
                        Text(summary).font(.system(size:11.5,weight:.medium))
                        Spacer()
                        if page != .small && !hasPhrase{Text("最长 12 秒")}
                    }.font(.system(size:11.5)).foregroundStyle(.white.opacity(0.79))
                }
            }.frame(height:16)
        }.foregroundStyle(.white).padding(.horizontal,15).frame(height:page == .small ? 102:150)
    }
}

private struct ArrangementDial:View {
    enum Control:String {case spread="分离",variation="变形",density="密度"}
    @ObservedObject var m:Player
    let control:Control
    @State private var anchor:Int?
    private var value:Int{
        switch control{
        case .spread:return m.materialSpread
        case .variation:return m.materialVariation
        case .density:return m.materialDensity
        }
    }
    private var chosen:Bool{value>0}
    private var hint:String{
        switch control {
        case .spread:return "每一下随机组合声像、合唱、颤音和双轨。长音有时会从一侧滑到另一侧。下一击生效，双击归零。"
        case .variation:return "按音色和乐句加入反向、连击、刹停、颗粒和变调。越往上拖越夸张。按 Q 锁定，双击归零。"
        case .density:return "三个模式共用密度。向右或向上增加落点，0% 只停小声音，双击恢复 100%。"
        }
    }
    private func change(_ v:Int){
        let amount=min(100,max(0,v))
        switch control{
        case .spread:m.materialSpread=amount
        case .variation:m.materialVariation=amount
        case .density:m.materialDensity=amount
        }
    }
    var body:some View{
        HStack(spacing:2){
            CookDialFace(value:value,size:control == .density ? 34:31,active:chosen)
            VStack(alignment:.leading,spacing:1){
                Text(control.rawValue).font(.system(size:11.5,weight:.bold))
                    .lineLimit(1).minimumScaleFactor(0.92)
                Text("\(value)%").font(mono(11,.bold))
            }.frame(width:32,alignment:.leading)
        }.foregroundStyle(chosen ? teal:ink.opacity(0.62))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global).onChanged{g in
            if anchor==nil{anchor=value}
            let dx=g.translation.width,dy=g.translation.height
            change((anchor ?? value)+Int((abs(dx)>abs(dy) ? dx : -dy).rounded()))
        }.onEnded{_ in anchor=nil})
        .onTapGesture(count:2){change(control == .density ? 100:0)}
        .accessibilityElement(children:.ignore).accessibilityLabel("小声音"+control.rawValue)
        .accessibilityValue("\(value)%")
        .accessibilityAdjustableAction{d in change(value+(d == .increment ? 1:-1))}
        .help(hint)
    }

}

// NSButton tracks the up event even if the pointer leaves the square.
// A completed hold must never also select an overwrite destination.
private struct LayerPress:NSViewRepresentable {
    let m:Player
    let group:Int
    let slot:Int
    let enabled:Bool
    final class Key:NSButton {
        weak var player:Player?
        var group=0,slot=0
        private var pending:DispatchWorkItem?
        private var pressed=false,held=false
        override func draw(_ dirtyRect:NSRect){}
        override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
        @objc func choose(){if isEnabled{player?.selectDubSlot(group,slot)}}
        @objc func changeParticipation(){player?.toggleDubVariation(group,slot)}
        private func cancelPress(){
            pending?.cancel();pending=nil
            if held,let p=player,p.auditionAddress==group*Player.groupSize+slot{p.endDubAudition()}
            pressed=false;held=false
        }
        override func viewWillMove(toWindow next:NSWindow?){
            if next==nil{cancelPress()}
            super.viewWillMove(toWindow:next)
        }
        override func mouseDown(with e:NSEvent){
            cancelPress()
            guard isEnabled,let p=player else{return}
            if e.modifierFlags.contains(.control){rightMouseDown(with:e);return}
            pressed=true
            guard p.dubOccupied(group,slot) else{return}
            let work=DispatchWorkItem{[weak self] in
                guard let self,self.pressed,self.isEnabled,self.window?.isVisible==true,NSApp.isActive else{return}
                self.held=true
                self.player?.beginDubAudition(self.group,self.slot)
            }
            pending=work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.28,execute:work)
        }
        override func mouseDragged(with e:NSEvent){
            if !held && !bounds.insetBy(dx:-4,dy:-4).contains(convert(e.locationInWindow,from:nil)){cancelPress()}
        }
        override func mouseUp(with e:NSEvent){
            let click=pressed && !held && bounds.contains(convert(e.locationInWindow,from:nil))
            cancelPress()
            if click{choose()}
        }
        override func rightMouseDown(with e:NSEvent){
            cancelPress()
            guard isEnabled,let p=player,p.dubOccupied(group,slot) else{return}
            let menu=NSMenu()
            let item=menu.addItem(withTitle:"参与音效",action:#selector(changeParticipation),keyEquivalent:"")
            item.target=self;item.state=p.dubIsDry(group,slot) ? .off:.on
            NSMenu.popUpContextMenu(menu,with:e,for:self)
        }
    }
    func makeNSView(context:Context)->Key{
        let k=Key(frame:.zero)
        k.title="";k.isBordered=false;k.target=k;k.action=#selector(Key.choose)
        k.setContentHuggingPriority(.defaultLow,for:.horizontal)
        return k
    }
    func updateNSView(_ k:Key,context:Context){
        k.player=m;k.group=group;k.slot=slot;k.isEnabled=enabled
        let name=Player.dubNames[group]+" "+String(slot+1)
        let filled=m.dubOccupied(group,slot)
        let selected=m.dubTarget==group && m.dubSlot==slot
        let state=filled ? (m.dubIsDry(group,slot) ? "已录，保持原声":"已录，参与音效"):"空位"
        k.setAccessibilityLabel(name)
        k.setAccessibilityValue(state+(selected ? "，已选":""))
        let tap=selected ? "再点一次取消选中":filled ? "点按选中后可覆盖":"点按指定录音位置"
        k.toolTip=name+" · "+tap+(filled ? "。长按试听，右键设置是否参与分离和变形。":"。")
    }
}

private struct CookTransferPicker:View{
    @ObservedObject var m:Player
    let source:CookPage
    let close:()->Void
    @State private var chosen:Int?
    private var title:String{
        guard let chosen else{return "确认覆盖"}
        return "覆盖"+Player.dubNames[chosen/Player.groupSize]+" "+String(chosen%Player.groupSize+1)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            if m.materialSource(source)==nil{
                Text("请先录制或导入"+source.rawValue).font(.system(size:14,weight:.bold))
                Text("有了录音，就能把声音切成素材交给鼓点演奏。")
                    .font(.system(size:12)).foregroundStyle(.secondary)
            }else{
                Text("八层已满，选择要覆盖的位置").font(.system(size:14,weight:.bold))
                ForEach(Player.dubNames.indices,id:\.self){group in
                    HStack(spacing:7){
                        Text(Player.dubNames[group]).font(.system(size:13,weight:.semibold))
                            .frame(width:37)
                        ForEach(0..<Player.groupSize,id:\.self){slot in
                            let address=group*Player.groupSize+slot
                            let selected=chosen==address
                            Button(String(slot+1)){chosen=address}
                                .buttonStyle(CookKey(fill:selected ? teal:ink.opacity(0.08),text:selected ? .white:ink,height:30))
                                .accessibilityLabel(Player.dubNames[group]+" "+String(slot+1))
                                .accessibilityValue(selected ? "已选":"未选")
                        }
                    }
                }
                Text("原"+source.rawValue+"保留。覆盖后可选中该格撤销。")
                    .font(.system(size:12)).foregroundStyle(.secondary)
                HStack{
                    Button("取消",action:close)
                    Spacer()
                    Button(title){
                        guard let chosen else{return}
                        close()
                        m.useCookInGroove(source,replacing:chosen)
                    }.disabled(chosen==nil || m.busy || m.dubArmed || m.cooking != .idle)
                }
            }
        }.frame(width:264,alignment:.leading).padding(16)
    }
}

struct CookPanel:View{
    @ObservedObject var m:Player
    @State private var askClear=false
    @State private var askRemove=false
    private var idle:Bool{m.cooking == .idle && m.ready && !m.busy}
    private var recording:Bool{m.cooking == .listening}
    private var waiting:Bool{recording && m.recordWaiting}
    private var dubTitle:String{
        if m.dubArmed{return m.recordWaiting || m.followPending ? "取消叠录":"结束叠录"}
        if !m.canDub{return "已录满"}
        return (m.replacingDub ? "覆盖":"叠录")+m.dubTargetName
    }
    private var hasLayers:Bool{idle && m.dubLayers>0 && !m.dubArmed}
    @State private var transferPage:CookPage?
    private func transfer(_ source:CookPage){
        if m.materialSource(source)==nil || m.dubFull{transferPage=source}
        else{m.useCookInGroove(source)}
    }
    private var transferHint:String{
        if m.cooking != .idle || m.dubArmed{return "录音结束后可转为素材。"}
        if m.busy{return "请等音频处理完成。"}
        if !m.ready{return "请先载入 A 轨。"}
        if m.materialSource(page)==nil{return "请先录制或导入"+page.rawValue+"。"}
        if m.dubFull{return "八层已满，点按选择位置，确认后覆盖。"}
        return "把"+page.rawValue+"原声切成素材，放入「小声音」空位。保留原录音。"
    }
    private var hasTake:Bool{m.hasUnisonRecording}
    private var playingTake:Bool{m.unison != nil ? m.unisonEnabled:m.cookActive}
    private var page:CookPage{
        if m.dubArmed{return .small}
        if m.cooking != .idle{return m.phraseCapturing ? .phrase:.unison}
        return m.cookPage
    }
    private let styles=["原版","打散","重音"]
    private let tips=["按顺序轮换音色，跟着原鼓点走。","按鼓点轻重搭配音色，留出空隙放长音。","优先跟随强拍、重击和每组的第一下。"]
    private var header:some View{
        HStack(spacing:8){
            CookBadge(m:m)
            Text("Quick Cook").font(.system(size:21,weight:.black,design:.rounded)).fixedSize()
            Spacer(minLength:1)
            InputChoices(m:m)
            Button{showCookPanel()}label:{
                Image(systemName:"xmark").font(.system(size:12,weight:.bold)).frame(width:25,height:25)
                    .background(ink.opacity(0.065),in:Circle())
            }.help("收起 Quick Cook").accessibilityLabel("收起 Quick Cook")
        }.frame(height:32)
    }
    private func tab(_ target:CookPage)->some View{
        let selected=page==target
        let hint=target == .phrase ? "按小节循环录音，用密度、打乱、演变改变乐句。":target == .unison ? "按录音的节奏配鼓，按 U 演奏。":"让原鼓点演奏你的声音。"
        return Button{m.endDubAudition();m.cookPage=target}label:{
            Text(target.rawValue).font(.system(size:14,weight:.bold))
                .frame(maxWidth:.infinity).frame(height:36)
                .foregroundStyle(selected ? .white:ink.opacity(0.78))
                .background(selected ? teal:Color.clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(!selected && (m.cooking != .idle || m.dubArmed || m.busy))
            .accessibilityLabel(target.rawValue+"录制页")
            .accessibilityValue(selected ? "已选":"未选")
            .help(hint)
    }
    private var pages:some View{
        HStack(spacing:3){
            ForEach(CookPage.allCases,id:\.self){target in tab(target)}
        }.padding(4).background(ink.opacity(0.085),in:RoundedRectangle(cornerRadius:11))
    }
    private func card<Content:View>(_ height:CGFloat,gap:CGFloat=10,@ViewBuilder _ content:()->Content)->some View{
        VStack(alignment:.leading,spacing:gap,content:content)
            .padding(.horizontal,14).frame(maxWidth:.infinity,alignment:.leading).frame(height:height)
            .background(Color.white.opacity(0.46),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(ink.opacity(0.075)).allowsHitTesting(false))
    }
    private var arrangement:some View{
        card(108,gap:5){
            HStack(spacing:6){
                Text("律动编排").font(.system(size:14,weight:.bold)).fixedSize()
                Spacer(minLength:0)
                ArrangementDial(m:m,control:.density)
            }.frame(height:34)
            HStack(spacing:3){
                ForEach([1,2,0],id:\.self){i in
                    Button{m.grooveStyle=i}label:{Text(styles[i])}
                        .buttonStyle(CookKey(fill:m.grooveStyle==i ? teal:.clear,text:m.grooveStyle==i ? .white:ink,height:30))
                        .accessibilityLabel("律动编排 "+styles[i]).accessibilityValue(m.grooveStyle==i ? "已选":"未选")
                        .help(tips[i])
                }
            }.padding(3).background(ink.opacity(0.075),in:RoundedRectangle(cornerRadius:9))
            Text(m.materialDensity==0 ? "小声音已静音，调高密度恢复。":tips[m.grooveStyle])
                .font(.system(size:12)).foregroundStyle(ink.opacity(0.74))
        }
    }
    private func slotButton(_ group:Int,_ i:Int,_ color:Color,_ target:Bool)->some View{
        let selected=m.dubTarget==group && m.dubSlot==i
        let filled=m.dubOccupied(group,i)
        let listening=m.auditionAddress==group*Player.groupSize+i
        let mark=target ? Color.white:color
        let dry=filled && m.dubIsDry(group,i)
        return ZStack{
            RoundedRectangle(cornerRadius:2)
                .fill(listening ? (target ? lime:ink):mark.opacity(filled ? 1:target ? 0.28:0.17))
                .frame(width:9,height:11)
                .overlay{
                    if dry{
                        Capsule().fill(target ? color:paper).frame(width:6,height:1.6)
                    }
                    if selected{
                        RoundedRectangle(cornerRadius:3).stroke(lime,lineWidth:1.6).frame(width:13,height:16)
                    }
                }.allowsHitTesting(false).accessibilityHidden(true)
            LayerPress(m:m,group:group,slot:i,enabled:idle && !m.dubArmed)
        }.frame(width:16,height:29)
    }
    private func groupRow(_ group:Int)->some View{
        let title=Player.dubNames[group],count=m.dubCounts[group]
        let target=m.dubTarget==group && (m.canDub || m.dubArmed)
        let muted=m.dubMuted[group],full=count==Player.groupSize
        let color=group==0 ? teal:Color(red:0.68,green:0.27,blue:0.12)
        let level=Binding<Double>(get:{Double(m.dubLevels[group])},
                                  set:{m.setDubLevel(group,Int($0.rounded()))})
        return HStack(spacing:7){
            HStack(spacing:0){
                Button{m.selectDubGroup(group)}label:{
                    Text(title).font(.system(size:12.5,weight:.bold))
                        .foregroundStyle(target ? Color.white:color)
                        .frame(width:38,height:29).contentShape(Rectangle())
                }
                .disabled(!idle || m.dubArmed || (full && !target))
                .accessibilityLabel(title+"录入组")
                .accessibilityValue("\(count)/4"+(target ? "，已选":""))
                .help(full ? "点方块可覆盖其中一层。":group==0 ? "录到主打，优先演奏重拍和整拍。":"录到点缀，优先演奏弱拍和细分。")
                ForEach(0..<Player.groupSize,id:\.self){i in
                    slotButton(group,i,color,target)
                }
            }
            .padding(.horizontal,4)
            .background(target ? color:color.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
            CookFader(value:level,label:title+"音量",initial:group==0 ? 100:75)
                .opacity(muted ? 0.5:1)
            Button{m.muteDubGroup(group)}label:{
                Image(systemName:muted ? "speaker.slash.fill":"speaker.wave.2.fill")
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(muted ? Color.white:color)
                    .frame(width:29,height:27)
                    .background(muted ? ink:color.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
                    .contentShape(Rectangle())
            }.accessibilityLabel(title+"静音").accessibilityValue(muted ? "开":"关")
                .help(muted ? "恢复"+title:"只静音"+title+"，保留录好的素材。")
        }.frame(height:29)
    }
    private var layers:some View{
        card(204,gap:7){
            HStack(spacing:7){
                Text("素材层").font(.system(size:14,weight:.bold))
                Text("\(m.dubLayers)/8").font(mono(12,.bold)).foregroundStyle(teal)
                Spacer(minLength:4)
                ArrangementDial(m:m,control:.spread)
                ArrangementDial(m:m,control:.variation)
                Rectangle().fill(ink.opacity(0.14)).frame(width:1,height:20)
                    .accessibilityHidden(true)
                Button("清空"){askClear=true}
                    .font(.system(size:12,weight:.medium)).foregroundStyle(hasLayers ? ink:ink.opacity(0.38))
                    .disabled(!hasLayers)
                    .accessibilityLabel("清空全部叠录")
                    .confirmationDialog("清空已录的所有层？",isPresented:$askClear){
                        Button("清空全部叠录",role:.destructive){m.clearDub()}
                        Button("取消",role:.cancel){}
                    }
            }.frame(height:32)
            groupRow(0)
            groupRow(1)
            HStack(spacing:7){
                Button{m.toggleDub()}label:{
                    HStack(spacing:6){
                        Image(systemName:m.dubArmed ? (m.recordWaiting || m.followPending ? "xmark":"stop.fill"):m.replacingDub ? "arrow.triangle.2.circlepath":"plus.circle.fill")
                        Text(dubTitle).font(.system(size:14,weight:.bold))
                    }
                }.buttonStyle(CookKey(fill:m.dubArmed ? (m.recordWaiting || m.followPending ? lime:red):teal,text:m.dubArmed ? ink:.white,height:38))
                    .overlay(alignment:.bottomLeading){
                        if m.dubArmed && !m.recordWaiting && !m.followPending{
                            GeometryReader{g in Capsule().fill(.white).frame(width:g.size.width*m.dubProgress,height:3)}
                                .frame(height:3).padding(.horizontal,7).padding(.bottom,4).allowsHitTesting(false)
                        }
                    }
                    .disabled(!m.dubArmed && (!idle || !m.canDub))
                    .accessibilityLabel(dubTitle)
                    .help(m.recordWaiting ? "取消等待，不占用录音层。":"从"+m.recordStartLabel+"开始叠录，录满一小节自动停。未播放时先走一小节。")
                    .contextMenu{
                        Button(m.replacingDub ? "从文件覆盖"+m.dubTargetName+"…":"从音频文件叠一层…"){m.importDub()}.disabled(m.dubArmed || !m.canDub)
                        Button("将乐句转为素材"){transfer(.phrase)}.disabled(!idle || m.dubArmed)
                        Button("将齐奏转为素材"){transfer(.unison)}.disabled(!idle || m.dubArmed)
                        Divider()
                        Button(m.dubUndoName){m.undoDub()}.disabled(!m.canUndoDub)
                        Button("清空全部叠录",role:.destructive){askClear=true}.disabled(!hasLayers)
                    }
                Button(m.replacingDub ? "导入覆盖":"导入素材"){m.importDub()}.buttonStyle(CookKey(height:38)).frame(width:111)
                    .disabled(!idle || m.dubArmed || !m.canDub)
                    .help(m.replacingDub ? "用音频文件替换"+m.dubTargetName:"导入人声、乐器或环境声，自动区分长短音。")
            }
            HStack(spacing:7){
                Button{m.toggleMaterialPlayback()}label:{
                    Image(systemName:m.materialPlaying ? "pause.fill":"play.fill")
                        .font(.system(size:13,weight:.bold))
                }.buttonStyle(CookKey(fill:m.materialPlaying ? stopRed:playGreen,text:.white,height:31))
                    .frame(width:36).disabled(!hasLayers)
                    .accessibilityLabel(m.materialPlaying ? "暂停小声音":"播放小声音")
                    .help(m.materialPlaying ? "只暂停小声音，鼓和乐句照常走。":"跟着下一下鼓点加入。总播放停止时会一起启动。")
                Button{m.toggleDubSolo()}label:{
                    Label(m.dubSolo ? "结束独听":"独听素材",systemImage:"headphones")
                }.buttonStyle(CookKey(fill:m.dubSolo ? ink:.white.opacity(0.62),text:m.dubSolo ? paper:ink,height:31))
                    .disabled(!hasLayers)
                    .accessibilityValue(m.dubSolo ? "开":"关").help("只改变监听。导出时原鼓音量跟随 A/B 推子。")
                Button{m.undoDub()}label:{
                    Label(m.dubUndoName,systemImage:"arrow.uturn.backward")
                }.buttonStyle(CookKey(fill:.white.opacity(0.62),height:31))
                    .disabled(!m.canUndoDub).help(m.dubUndoHint)
            }
        }
    }
    private var recordTitle:String{
        if waiting{return "取消等待"}
        if recording{return "结束录音"}
        if m.cooking == .permission{return "等待授权"}
        if m.cooking == .working{return "整理中"}
        return page == .phrase ? "录乐句":"录齐奏"
    }
    private var phrasePlayTitle:String{
        if !m.playing{return "播放乐句"}
        if m.phrasePending && m.phraseOn{return "取消进入"}
        return m.phraseOn ? "关闭乐句":"开启乐句"
    }
    private var recordingHeader:some View{
        let loop=page == .phrase
        let name=loop ? "乐句":"齐奏"
        let exists=loop ? m.phraseLoop != nil:hasTake
        let duration=loop ? m.phraseLoop?.sample.duration:m.voice?.original.duration
        return HStack(spacing:7){
            Text("录音").font(.system(size:14,weight:.bold))
            if loop{
                PhraseLevel(m:m).padding(.horizontal,10)
            }else{
                if let seconds=duration{
                    Text(String(format:"%.1f 秒",seconds)).font(mono(12,.semibold)).foregroundStyle(teal)
                }
                Spacer()
            }
            Button("清除"){askRemove=true}.font(.system(size:12,weight:.medium))
                .disabled(!idle || !exists || m.dubArmed)
                .accessibilityLabel("清除"+name+"录音")
                .confirmationDialog("清除这段"+name+"录音？",isPresented:$askRemove){
                    Button("清除"+name,role:.destructive){
                        if loop{m.clearPhraseLoop()}else{m.clearUnison()}
                    }
                    Button("取消",role:.cancel){}
                }
        }.frame(height:34)
    }
    private var recordingRow:some View{
        let loop=page == .phrase
        let name:String=loop ? "乐句":"齐奏"
        let exists=loop ? m.phraseLoop != nil:hasTake
        let helpRecord:String=waiting ? "取消等待，保留原录音。":"从\(loop ? m.recordStartLabel:m.unisonStartLabel)开始，空格结束，Esc 取消。"
        let replacement:String=exists && !waiting ? "录好后替换原\(name)。":""
        let helpImport:String=recording ? "取消本次录音，保留之前的\(name)。":"读取前 12 秒的声音。"
        let label:String=recording && !waiting ? "取消录音":"导入\(name)"
        let icon:String=waiting ? "xmark":recording ? "stop.fill":"mic.fill"
        let disabled = !recording && (!idle || m.dubArmed)
        let style=CookKey(fill:waiting ? lime:recording ? red:teal,text:recording ? ink:.white,height:38)
        return HStack(spacing:7){
            Button{
                if waiting{m.cancelCook()}else if loop{m.pressPhrase()}else{m.pressCook()}
            }label:{
                HStack(spacing:6){
                    Image(systemName:icon)
                    Text(recordTitle).font(.system(size:14,weight:.bold))
                }
            }.buttonStyle(style).disabled(disabled).help(helpRecord+replacement)
            Button(label){
                if recording{m.cancelCook()}else if loop{m.importPhrase()}else{m.importSpeech()}
            }.buttonStyle(CookKey(height:38)).frame(width:111)
                .disabled(waiting || disabled).help(helpImport)
        }
    }
    private var recordingCard:some View{
        // Match the two action rows in the eight-layer card, including
        // their shared baseline, gaps and the import button's width.
        card(144,gap:7){
            recordingHeader.padding(.bottom,8)
            recordingRow
            HStack(spacing:7){
                if page == .phrase{
                    let active=m.playing && m.phraseOn
                    Button{m.togglePhrase()}label:{
                        Label(phrasePlayTitle,systemImage:active ? "stop.fill":"play.fill")
                    }.buttonStyle(CookKey(fill:active ? red:lime,text:ink,height:31))
                        .disabled(!idle || m.dubArmed || m.phraseLoop==nil)
                        .help("单独开关乐句循环，保留录音。从"+m.recordStartLabel+"加入，不影响齐奏。")
                }else{
                    Button{m.saveVoice()}label:{Label("保存齐奏",systemImage:"arrow.down.to.line")}
                        .buttonStyle(CookKey(fill:.white.opacity(0.62),height:31))
                        .disabled(!idle || m.voice==nil).help("另存齐奏原声为 WAV，不含鼓声。保存工程时会自动包含原声。")
                }
                Button{transfer(page)}label:{Label("转为素材",systemImage:"square.stack.3d.up")}
                    .buttonStyle(CookKey(fill:.white.opacity(0.62),height:31))
                    .disabled(!idle || m.dubArmed).help(transferHint)
            }
        }
    }
    private var playbackMenu:some View{
        let current=m.phraseSettings.playback
        return Menu{
            ForEach(PhrasePlayback.allCases,id:\.self){mode in
                Button{m.phraseSettings.playback=mode}label:{
                    if current==mode{Label(mode.title,systemImage:"checkmark")}
                    else{Text(mode.title)}
                }.help(mode.hint)
            }
        }label:{
            HStack(spacing:6){
                Text(current.title).font(.system(size:12,weight:.semibold))
                Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
            }.lineLimit(1).padding(.horizontal,9).frame(height:23)
                .foregroundStyle(current == .normal ? teal:Color.white)
                .background(current == .normal ? teal.opacity(0.095):teal,in:RoundedRectangle(cornerRadius:6))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("乐句循环模式").accessibilityValue(current.title)
            .help(current.hint)
    }
    private var phraseKnobs:some View{
        card(120,gap:6){
            HStack{
                Text("乐句变化").font(.system(size:15,weight:.bold))
                playbackMenu
                Spacer(minLength:1)
                Button("还原"){m.phraseSettings=PhraseSettings(enabled:m.phraseSettings.enabled,volume:m.phraseSettings.volume)}
                    .font(.system(size:12,weight:.medium)).foregroundStyle(teal)
                    .help("切回普通循环，密度回到 100%，打乱和演变归零。")
            }.frame(height:22)
            HStack(spacing:6){
                PhraseDial(name:"密度",value:$m.phraseSettings.density,initial:100,hint:"往下拧让乐句留白，优先留住重音。")
                PhraseDial(name:"打乱",value:$m.phraseSettings.shuffle,initial:0,hint:"只交换片段的位置，保留原来的落点和音高。")
                PhraseDial(name:"演变",value:$m.phraseSettings.evolution,initial:0,hint:"四小节内渐渐换句、呼应和收尾。Glitch 模式下超过 50% 会偶尔半速。")
            }
        }
    }
    private var takeHint:String{
        if m.cooking == .permission{return "允许使用麦克风后，从"+m.unisonStartLabel+"开始录音。"}
        if m.cooking == .working{return "正在匹配鼓点，原鼓继续播放。"}
        if m.missingUnisonSource{return "只选了 B，请先载入 B 轨或切到 A+B。"}
        if !hasTake{return "录一段再按 U。鼓点会自动对拍。"}
        if !m.canUnison{return "鼓点不够清晰，试试换一段律动。"}
        if m.voiceMix==0{return "调高 Quick Cook 右侧的小旋钮 才能听到齐奏。"}
        if m.fxValue(.unison,0)==0 && m.fxValue(.unison,1)==0{return "原声和鼓声都已静音，点数值可复位。"}
        if m.unisonWaiting{return "等"+m.unisonStartLabel+"进入，"+(m.isToggle(10) ? "再按 U 取消。":"松开 U 取消。")}
        if playingTake && !m.playing{return "按空格开始播放，齐奏从第一拍加入。"}
        if playingTake && m.unison?.plan.played != nil {
            if m.unisonFollow==100{return "鼓点自动对拍，保留休止、连击和三连音。"}
            if m.unisonFollow>=65{return "保留你的节奏，在空位里挑几下原鼓重音。"}
            if m.unisonFollow>=35{return "跟着你的轻重，在空拍里加重音和轻击。"}
            return "有空位时接着你的节奏加花，弹得密就让开。"
        }
        if playingTake{return m.isToggle(10) ? "齐奏中，再按 U 退出。":"齐奏中，松开 U 退出。"}
        return (m.isToggle(10) ? "按 U，":"按住 U，")+m.unisonStartLabel+"加入，保留开头休止。"
    }
    private func stem(_ label:String,_ index:Int)->some View{
        let range=FXKind.unison.range(index)
        let level=Binding<Double>(get:{Double(m.fxValue(.unison,index))},
                                  set:{m.setFX(.unison,index,Int($0.rounded()))})
        return HStack(spacing:10){
            Text(label).font(.system(size:13,weight:.semibold))
            CookFader(value:level,label:"齐奏"+label+"音量",
                      limits:Double(range.lowerBound)...Double(range.upperBound))
        }.frame(height:27)
    }
    private var balance:some View{
        card(120,gap:8){
            HStack{
                Text("齐奏比例").font(.system(size:15,weight:.bold))
                Spacer()
                RoutePicker(m:m,fx:.unison).disabled(!idle)
            }
            HStack(spacing:12){
                VStack(spacing:5){
                    stem("原声",0)
                    stem("鼓声",1)
                }
                PhraseDial(name:"跟奏",value:$m.unisonFollow,initial:100,
                           hint:"鼓点自动对拍，100% 只打识别到的音。往左拧，鼓手会从所选轨挑重音，再用轻击和短过门填空。原声和鼓声的比例用左边的推子调。")
                    .frame(width:76)
            }
        }
    }
    private var footer:String{
        if m.monitorPending{return "请允许 OOF! 使用麦克风。"}
        if m.monitorReturn{return "检测到伴奏回送，已跳过。请检查输入通道。"}
        if m.inputMonitor>0 && m.volume==0{return "总音量为 0%，调高后才能听见输入。"}
        if m.recordWaiting{
            if m.dubArmed && m.dubSlot != nil{return "等待录入"+m.dubTargetName+"，按 Esc 取消。"}
            return "按 Esc 取消等待，之前的录音会保留。"
        }
        if recording{return "请戴耳机。空格结束录音，Esc 取消。"}
        if m.followPending{return "等待麦克风授权，按 Esc 取消。"}
        if m.dubArmed{return m.dubSlot==nil ? "戴耳机录音，避免录进伴奏。":"正在录入"+m.dubTargetName+"，按 Esc 取消。"}
        if page == .unison{return takeHint}
        if page == .phrase{
            if m.cooking == .permission{return "等待麦克风授权，按 Esc 取消。"}
            if m.cooking == .working{return ""}
            if m.phraseLoop==nil{return "再按一次录音键或按空格结束。"}
            if m.phraseSettings.volume==0{return "乐句已静音，点音量百分比恢复。"}
            if m.voiceMix==0{return "调高 Quick Cook 右侧的音量才能听到乐句。"}
            if m.dubSolo{return "正在独听小声音，关闭独听可听到乐句。"}
            if m.phrasePending{return ""}
            return "按 Q 锁定变化，双击旋钮恢复原值。"
        }
        if let a=m.auditionAddress{return "试听"+Player.dubNames[a/4]+" "+String(a%4+1)+"，松开返回。"}
        if m.selectedDubRestorable{return "撤销可恢复"+m.dubTargetName+" 覆盖前的录音。"}
        if m.dubSlot != nil{return "已选"+m.dubTargetName+"，再点一次方块取消。"}
        if m.dubLayers>0 && m.materialPaused{return "小声音已暂停，点播放跟上下一下鼓点。"}
        if m.dubLayers>0 && m.voiceMix==0{return "调高 Quick Cook 右侧的小旋钮 才能听到素材。"}
        if m.dubLayers>0 && (0..<2).allSatisfy({m.dubCounts[$0]==0 || m.dubMuted[$0] || m.dubLevels[$0]==0}){
            return "素材已静音，请打开对应组的音量。"
        }
        if m.dubLayers>0{return "点方块选层，长按试听，右键设置音效。"}
        return "点组名叠录，点方块指定录音位置。"
    }
    var body:some View{
        VStack(spacing:6){
            header
            InputMonitorStrip(m:m)
            pages
            VStack(spacing:0){
                VoiceReadout(m:m,page:page)
                CookClockStrip(m:page == .unison ? m.unisonMeterSource:m)
            }.background(ink,in:RoundedRectangle(cornerRadius:12))
            if page == .small{
                layers
                arrangement
            }else{
                recordingCard
                if page == .phrase{phraseKnobs}else{balance}
            }
            Text(footer).font(.system(size:11.5,weight:.medium))
                .foregroundStyle(ink.opacity(0.68)).frame(height:18)
        }.frame(width:326,height:602)
            .frame(width:362,height:622).foregroundStyle(ink).background(cookPaper).buttonStyle(.plain)
            .popover(isPresented:Binding(get:{transferPage != nil},set:{if !$0{transferPage=nil}})){
                if let source=transferPage{
                    CookTransferPicker(m:m,source:source){transferPage=nil}
                }
            }
    }
}

extension Player {
    var canCalibrateInput:Bool {
        !playing && !busy && canSetInputGain && followInput==nil && auditionAddress==nil
    }
    func offerInputCalibration(){
        guard canCalibrateInput else{return}
        guard let route=InputTiming.Route.current(cookChannel),let settings=InputTiming.preferences else{
            calibrationMessage("没有找到可用的输入和输出","请先在 Mac 声音设置里选好设备。")
            return
        }
        let previous=InputTiming.read(route,in:settings)
        let panel=NSAlert()
        panel.messageText="录音校准 · 输入 \(route.channel)"
        let current=previous.map{String(format:"当前补偿 %+.2f ms。",$0*1000)} ?? ""
        panel.informativeText=current+"将播放三声短音。让麦克风靠近音箱，或使用声卡回送。请用较小音量，关闭声卡直通监听。检测约两秒，声音不会保存。"
        panel.addButton(withTitle:"开始检测")
        panel.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        if previous != nil{panel.addButton(withTitle:"清除补偿")}
        let answer=panel.runModal()
        if answer == .alertThirdButtonReturn {
            notice=InputTiming.store(nil,for:route,in:settings) ? "已清除当前设备的录音补偿":"无法清除补偿"
            return
        }
        guard answer == .alertFirstButtonReturn else{return}
        switch AVCaptureDevice.authorizationStatus(for:.audio){
        case .authorized: runInputCalibration(route,settings)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for:.audio){[weak self] ok in
                DispatchQueue.main.asyncAfter(deadline:.now()+0.2){
                    guard let self else{return}
                    guard ok && NSApp.isActive else{self.notice="请允许麦克风权限后重新校准";return}
                    self.runInputCalibration(route,settings)
                }
            }
        default:notice="请在系统设置中允许 OOF! 使用麦克风。"
        }
    }
    private func calibrationMessage(_ title:String,_ details:String){
        let panel=NSAlert()
        panel.messageText=title;panel.informativeText=details
        panel.addButton(withTitle:"好")
        panel.runModal()
    }
    private func runInputCalibration(_ route:InputTiming.Route,_ settings:UserDefaults){
        guard canCalibrateInput, NSApp.isActive, InputTiming.Route.current(cookChannel)==route else{
            notice="设备或播放状态已改变，请重新校准。";return
        }
        let monitor=inputMonitor
        setInputMonitor(0)
        defer{if monitor>0 && NSApp.isActive && inspector==2 {setInputMonitor(monitor)}}
        let session=InputCalibrationSession()
        let result=session.measure(route.channel)
        if session.cancelled{return}
        guard let offset=result,InputTiming.Route.current(cookChannel)==route,
              InputTiming.store(offset,for:route,in:settings) else{
            calibrationMessage("未能确认延迟","请检查所选通道能否听到三声短音，再重新检测。原来的补偿已保留。")
            return
        }
        calibrationMessage(String(format:"已校准 · %+.2f ms",offset*1000),
                           "小声音、乐句和齐奏从下次录音起生效。切换设备或缓冲大小后会匹配各自的记录。")
    }
}

// Run a separate test only on explicit confirmation with transport stopped.
// Neither the output nor the microphone data enters the project or monitor.
private final class InputCalibrationSession:NSObject {
    private var queue:OpaquePointer?
    private var anchors=[Double]()
    private var started=0.0
    private var complete=false
    private(set) var cancelled=false
    @objc private func poll(_ sender:Timer){
        guard let queue else{return}
        let frame=sprout_presented_frame(queue)
        let now=RecordGate.now
        if !NSApp.isActive || now-started>4 || sprout_output_failed(queue) != 0{
            sender.invalidate()
            cancelled = !NSApp.isActive
            NSApp.stopModal()
            return
        }
        if frame>=0,let host=InputTiming.presentationTime(queue,now:now){
            anchors.append(host-Double(frame)/48000)
        }
        if frame>=72000 {
            sender.invalidate()
            complete=true
            NSApp.stopModal()
        }
    }
    func measure(_ channel:Int)->Double? {
        let panel=NSAlert()
        panel.messageText="正在测量录音延迟"
        panel.informativeText="请保持安静，等三声短音结束。"
        panel.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        let signal=InputTiming.signal(rate:48000)
        let mic=MicCapture(),gate=RecordGate()
        do{try mic.begin(channel:channel,gate:gate)}catch{return nil}
        defer{mic.close()}
        started=RecordGate.now
        gate.schedule(RecordWindow(host:started,step:0.125,bar:16,unit:4))
        guard let device=sprout_probe_open(signal,Int32(signal.count)) else{return nil}
        queue=device
        let timer=Timer(timeInterval:0.015,target:self,selector:#selector(poll(_:)),userInfo:nil,repeats:true)
        RunLoop.main.add(timer,forMode:.modalPanel)
        let response=panel.runModal()
        timer.invalidate()
        sprout_close(device);queue=nil
        if !complete && response == .alertFirstButtonReturn{cancelled=true}
        guard complete,anchors.count>=16,let sample=mic.take() else{return nil}
        anchors.sort()
        // Refuse queue discontinuities and timing jumps during measurement.
        let center=anchors[anchors.count/2]
        guard anchors[anchors.count*9/10]-anchors[anchors.count/10]<0.002 else{return nil}
        return withExtendedLifetime(sample){
            InputTiming.measure(UnsafeBufferPointer(start:sample.l,count:sample.n),
                                rate:sample.sr,origin:center-started)
        }
    }
}
