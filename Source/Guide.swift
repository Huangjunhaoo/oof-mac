import AppKit
import SwiftUI

extension View {
    func guideRing(_ visible:Bool) -> some View {
        overlay {
            if visible {
                RoundedRectangle(cornerRadius:9).stroke(red,lineWidth:2.5)
                    .padding(-2).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private struct GuideReference:View {
    var body:some View {
                    ScrollView{VStack(alignment:.leading,spacing:9){
                        Text("操作速查").font(.title3.bold())
                        Text("空格播放或停止。点轨道内的素材名打开律动库，用中文名、英文原名、拍号或 BPM 搜索。拖动律动库右下角可以调整大小。点文件夹或直接拖入文件。点波形两侧的箭头换上一个或下一个律动。点波形选轨后也能用键盘左右键。A 定速度，固定拍号、交替拍和 Pitch 各有独立链环。点 A ⇄ B 仅互换两轨音频，拍号、Pitch 和旋钮留在原轨。")
                        Text("点顶部工程名查看 1–10。选中一个工程，点「改名」只修改名称，点「保存当前」才覆盖双轨设置。空位可在存入时直接命名。")
                        Text("点右上角 Quick Cook 录入声音。在「齐奏」里分别调原声和鼓声。鼓点自动对拍，保留三连音和开头的休止。「跟奏」100% 只打识别到的音，往左拧会从所选轨挑重音，在空位里加轻击和过门。选择 A、A+B 或 B 决定用哪边的鼓声。单选 B 跟 B 的拍号，其余跟 A。配鼓时原鼓和小声音让开，按 Q 锁住加花。Quick Cook 右侧小旋钮调节小声音、乐句和齐奏的总音量，悬停可看数值，0% 静音。")
                        Text("「小声音」用你的声音演奏原鼓点。叠录从 A 轨下一小节第一拍开始，每次录一层，满一小节自动停，也可提前结束。主打、点缀各四层。点组名选录入位置，两组可以分别调音量、静音。点方块再撤销，只处理选中那一层。独听左边的按钮单独播放或暂停小声音，恢复时跟上当前鼓点。")
                        Text("A/B 音量拉到 0，鼓点仍会触发 Quick Cook。想让某轨停止触发，把那条轨的密度调到 0。素材层的「分离」控制左右移动和叠加效果，「变形」加入反放、连击和变速。按 Q 锁住这一轮。")
                        Text("在「主打」里叠一声长哼和几下拍手，选「打散」。A、B 连打时优先用短音，后面有空时让长音铺开，最多两拍。")
                        Text("「打散」按轻重、长短和明暗选音。「重音」侧重强拍。「原版」轮换音色。三种模式共用一个密度旋钮，调到 0% 只停小声音，双击恢复 100%。")
                        Text("红灯亮时建议戴耳机。顶部输入菜单选通道。停止、切出应用或换素材都会关麦。")
                        Text("「乐句」独立循环一段录音。空格结束，自动分析直拍、摇摆和三连音，轻微修正偏差。密度控制留白，打乱交换片段，演变逐渐加入回应和收尾。亮起的波形跟着正在播放的片段跳，底部拍灯和右侧拍数跟随 A 轨。点「普通循环」切换错位 7/8、错位 3/4、Glitch 8 或 Glitch 6。长线表示左声道，橙色短线表示右声道。只作用于乐句。")
                        Text("「录齐奏」从参考轨下一小节第一拍开始。有原声时，黑框按落点写出节奏谱。保存工程会同时保存完整齐奏录音，无需另存 WAV。未播放时先走一小节，自由模式等下一轮。Esc 取消，空格结束。播放中按 U，齐奏从下一小节的第一拍加入，保留开头休止。按住模式要按到起拍，松开退出。保持模式再按一次退出。点「转为素材」让原鼓点触发这段录音。")
                        Text("「律动库」中的拉丁实录和原厂奇拍按原拍播放。筛选后选一条，箭头就按筛选结果循环。只有一条时改用全部律动。「原奏强调」拉开原有强弱，不挪动鼓点。打开「风格 → 爵士」，上面七项是奏法。「基础摇摆」调整轻重和松紧，「互动摇摆」配合演变让两轨接句。三拍的素材可以试「三拍摇摆」。")
                        Text("点 BPM 或波形右下方的 Pitch 输入，回车确认，Esc 取消。上下拖动，Shift 细调。BPM 每个四分音符闪一下。调速时选「保持音高」保留原调，选「音高跟随」则加速升调、减速降调。Pitch 可再偏移半音。小锁让 A 换段时沿用当前速度。")
                        Text("循环开头有弱起时，按住 Option 点波形上的重拍，把它对准第 1 拍。点金色的「1 ×」取消待生效的改动，点绿色的「1 ×」恢复原位。波形左下角的切片菜单可逐格微调。按文件把每个文件当成一个音。按节拍把循环均分。按起音会寻找每一下鼓声或音节的开头，找不到明显起音时自动等分。")
                        Text("每轨四个旋钮可上下拖动，按住 Shift 再拖动可微调，双击复位。密度控制鼓点多少，打乱先替换音色接近的弱拍。手感让弱拍稍松，临近重拍收紧。")
                        Text("在「风格 → 爵士」的分隔线下选一位乐手，试试灵性爵士。在律动库里搜乐手名就能找到相关鼓循环。解开 Q，把两轨演变开到 65 附近，听八小节。换素材保留风格，选「原样」退出。")
                        Text("密度管疏密，打乱管换鼓点。先让 B 的演变为 0，A 设密度 100、打乱 0。演变从 10 拧到 45，听轻重和重音位置。再把 A 拧到 95、B 拧到 60，听两边轮流接句、加花。四格表示轮次，按 Q 锁定。")
                        Text("点波形下的拍号选固定拍号和分组。旁边的链环只同步固定拍号，接上时以 A 为准。交替拍开启时，固定拍号留作关闭后的返回值，亮色循环标记显示正在演奏的拍号。")
                        Text("在「交替拍」点 A 或 B 开关，点「设置」编排 2–8 小节。中间的链环只联动交替开关和顺序。只有一轨开启时沿用它的顺序，否则以 A 为准。断开保留当前值。播放中从下小节换拍。")
                        Text("两轨拍号不同，节拍灯右边显示「汇合 当前拍 / 总拍数」。每数一拍闪一下，两轨第一拍重合时亮绿色并回到 1。悬停可以查看计拍单位和两轨各走多少小节。")
                        Text("左下角拨杆设全局按住或保持。点 FX 可给单个按键指定模式。键帽下有短线表示保持。Q 锁定，R 召回。按 C 触发变形（Morph），右键选算法。Shift + E 也能触发。E 回声和 D 大混响可单独叠加。回声的 Mod Rate 调滤波速度，Mod Depth 越大，扫频越明显。")
                        Text("数字和效果键谁先按都行。按住 3 再按 C，直接用「换位」。松开 3，回到原算法。1 到 9 对应前九项，0 选第十项。G、E、D、Z 会显示当前音色名。")
                        Text("播放时按住 Z，让鼓点带出有音高的共振，松开后余音自然消退。试试按住 2 再按 Z，让底鼓带出低音。到「效果设置」选 Z，按歌曲的调设置根音和音阶。")
                        Text("S 逐渐抽掉弱音。"+FXKind.fillHint+FXKind.fillPairHint)
                        Text("左边 F 切片，右边 V 定格，右键点任意一边就能换共用音色。先按 F 或 V，再按 E 或 D，路由覆盖 F/V 时只送效果声。")
                        Text("C 加 8 双击，第二下紧跟原鼓点。加 9 半速，4/4 每两拍回到原节奏。加 0 搓碟。慢速时少搓，六拍跟着 3+3 或 2+2+2 走，鼓点密时只做短回应。按 Q 锁住喜欢的节奏。")
                        Text("右键 G、E、D、F、V、Z 选常用音色，F 和 V 共用一组。按数字只临时切换。按住数字点 G，只给这次过门换音色，松手后会打完这次过门。在效果设置里，修改会自动存进当前音色。选空位可复制当前音色。点参数数值恢复初始值。切换工程时效果音色不变，根音和音阶按工程恢复。")
                        Text("右下角旋钮上下拖动，按住 Shift 细调。双击低、中、高频归零，双击混响或压缩关闭，双击总音量回到 75%。")
                        Text("按住 A 可在同一速度下对比原始 Loop。⌘S 保存刚播完的一轮，长循环按完整小节分段。包含留白、过门及所有效果，不受监听音量影响。")
                        Text("素材只在本机处理。每次最多 96 个文件，共 900 万帧，约 3 分钟。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(width:385).padding(20)}.frame(width:430,height:500)
    }
}

/// Self-paced, live instructions. Playing, editing, recording and saving
/// always use the instrument's existing controls and confirmation dialogs.
struct GuidePanel:View {
    @ObservedObject var m:Player
    @State private var reference=false
    @State private var manualError=false
    @State private var heard=false
    @State private var triedEcho=false
    static let titles=["先听一圈","听两条鼓什么时候碰头","换一条鼓，留一条","试试三拍和四拍","一小节四拍，下一小节五拍","让最后一下有回声","把身边的声音变成鼓","留下你喜欢的那一版"]
    private var i:Int{m.guideStep}
    private var last:Bool{i==Self.titles.count-1}
    private var pair:Bool{m.secondPlayer?.ready==true}
    private var empty:Int?{m.projects.slots.firstIndex(where:{$0==nil}).map{$0+1}}
    private var status:(String,String){
        switch i {
        case 0:
            if m.busy{return ("正在准备","等波形出现，再按空格。")}
            if !m.ready{return ("先选一条鼓","点 A 轨的选择按钮，载入一条律动。")}
            return (m.playing ? "正在播放":"空格",String(format:"%g",m.bpm)+" BPM   /   "+(m.playing ? "再按空格停止":"按一下开始播放"))
        case 1:
            if let c=m.convergence,c.reachable{
                return ("\(c.current) / \(c.total)","每拍一个"+c.beatName+"   ·   A 走 \(c.barsA) 小节，B 走 \(c.barsB) 小节")
            }
            return pair ? ("A  \(m.meterText)    B  \(m.secondPlayer?.meterText ?? "")","拍号不同，留意节拍灯旁的「汇合」。"):("先加 B 轨","点 B 轨的「选第二段律动」。")
        case 2:return (m.ready ? m.name:"律动库","A 轨当前素材")
        case 3:return ("A  "+m.meterText,m.patternEnabled ? "先关掉 A 的交替拍，再改固定拍号。":m.meterLinked ? "固定拍号已关联，改 A 会同步给 B。":"固定拍号已分开，可以单独改 A。")
        case 4:return ("4/4   →   5/4",m.patternEnabled ? "A 的交替拍已开启，点 A 可关掉。":"A 的交替拍已关闭，保存后记得开启。")
        case 5:return (m.echoing ? "回声开启":m.echoTail ? "听尾音":"E   回声",m.isToggle(2) ? "保持模式   /   点一下开，再点一下关":"按住模式   /   按下送入，松开留尾")
        case 6:return ("Quick Cook","试试拍手、口哨、琴弦，甚至揉纸声。")
        default:return (m.hasCapture ? "⌘S   存上轮":"保存工程",m.hasCapture ? "现在可以导出最近一轮的声音。":"想导出声音，先完整播放一轮。")
        }
    }
    private var lessons:[(String,String)]{
        switch i {
        case 0:return [("看左边的橙色框","先把音箱音量调小。点播放，或按一次空格。接下来的步骤可以边听边做。"),("听听哪一声最重","A 和 B 是两条可以一起演奏的鼓。看节拍灯回到开头，试着跟它点头。")]
        case 1:
            let example = m.convergence?.total==21 && m.meterText=="7/8" && m.secondPlayer?.meterText=="6/8" ?
                "现在 A 数七下，B 数六下，每下是半拍。A 走六小节，B 走七小节，就会一起回到第一拍。" :
                "比如 A 每 3 拍重来，B 每 4 拍重来。一起出发，过 12 拍又会同时落在第一拍。"
            return [("交错拍，两条轨各数各的",example),("看「汇合」怎么数","左边是当前拍，右边是这一轮总拍数。数满再回到 1，就是两条轨再次碰头。")]
        case 2:return [("点 A 轨的素材名","在律动库挑一个新节奏。波形左右的箭头也能换上一条、下一条。想先存一份，点顶部第 8 格。"),("一次只拧一个旋钮","上下拖「密度」听鼓点变疏或变密。「打乱」换顺序，「演变」让每轮都有变化。")]
        case 3:return [("先看拍号旁的链环","想只改 A，就把链环断开。如果上方「交替拍」显示 A 开，先点它切到 A 关。"),("点 A 波形下的拍号","试选 3/4，跟着数「一、二、三」。再选 4/4，多数一个「四」。播放时等到下小节再听。")]
        case 4:return [("点「交替拍」旁的「设置」","先断开交替拍自己的链环。在设置里选 A，用加减号调成 2 小节，依次选 4/4 和 5/4，再点「保存」。"),("打开 A，听它多走一拍","数完四拍，下一小节数五拍，再回到四拍。再点 A 就能回到固定拍号。")]
        case 5:return [("先选一个清楚的鼓点",m.isToggle(2) ? "播放时，在那一下之前点 E，鼓响过就再点 E。听回声自己慢慢消失。":"播放时，在那一下之前按住 E，鼓一响就松开。听回声自己慢慢消失。"),("再试一次，临时换音色","按住数字 3 再用 E，松开数字就回到原音色。想给下一小节加个过门，试试 G。")]
        case 6:return [("点右上角的 Quick Cook","选「小声音」，戴耳机、选输入。播放时点「叠录主打」，等 A 的下一小节拍两下手。若显示「覆盖」，请先换空层。"),("听鼓手怎么用你的拍手声","把「分离」和「变形」先放低。也可以在「乐句」循环一段旋律，在「齐奏」让鼓跟你打。")]
        default:return [("下次还想接着改","点顶部工程名。"+(empty.map{"选空位 \($0)，点「存入 \($0)」。"} ?? "目前没有空位，覆盖前先核对工程名。")+"工程能记住 Quick Cook 录音，效果音色全局共用。"),("只想发给朋友听","完整播放一轮后，点「存上轮」或按 ⌘S，导出立体声 WAV。外部导入的鼓文件要留在原处。")]
        }
    }
    private var hero:some View{
        let line=status
        return VStack(alignment:.leading,spacing:9){
            Text(line.0).font(.system(size:27,weight:.heavy,design:.rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.57).foregroundStyle(lime)
            Text(line.1).font(.system(size:13,weight:.medium)).foregroundStyle(Color.white)
                .lineLimit(2).minimumScaleFactor(0.85)
            if i==4{
                HStack(spacing:14){
                    ForEach([4,5],id:\.self){n in
                        HStack(spacing:4){ForEach(0..<n,id:\.self){j in
                            RoundedRectangle(cornerRadius:3).fill(j==0 ? lime:Color.white.opacity(0.32)).frame(height:9)
                        }}.frame(maxWidth:.infinity)
                    }
                }.accessibilityHidden(true)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).frame(height:109)
         .background(ink,in:RoundedRectangle(cornerRadius:15))
    }
    private var header:some View{
        VStack(spacing:12){
            HStack{
                Text("新手教程").font(.system(size:15,weight:.bold))
                Text("0\(i+1) / 08").font(mono(12,.bold)).foregroundStyle(teal)
                Spacer()
                Button(last ? "关闭 ×":"跳过 ×"){dismissGuide()}.font(.system(size:13,weight:.medium))
                    .help("关闭教程，随时点问号重看")
            }
            HStack(spacing:5){
                ForEach(Self.titles.indices,id:\.self){n in
                    Button{m.guideStep=n}label:{
                        Capsule().fill(n==i ? red:n<i ? teal:ink.opacity(0.12))
                            .frame(height:5).frame(height:16).contentShape(Rectangle())
                    }.accessibilityLabel("第 \(n+1) 步，"+Self.titles[n]).help(Self.titles[n])
                }
            }
        }
    }
    private func lesson(_ n:Int)->some View{
        let l=lessons[n]
        return HStack(alignment:.top,spacing:10){
            Text(String(n+1)).font(mono(13,.heavy)).foregroundStyle(.white)
                .frame(width:23,height:23).background(teal,in:Circle())
            VStack(alignment:.leading,spacing:6){
                Text(l.0).font(.system(size:16,weight:.bold)).fixedSize(horizontal:false,vertical:true)
                Text(l.1).font(.system(size:14)).lineSpacing(4).foregroundStyle(ink.opacity(0.84))
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    private func manual(){
        guard let url=Bundle.main.url(forResource:"OOF-快速上手",withExtension:"pdf"),NSWorkspace.shared.open(url)
        else{manualError=true;return}
    }
    private var footer:some View{
        VStack(spacing:13){
            HStack(spacing:10){
                Button{m.guideStep=max(0,i-1)}label:{
                    Text("上一步").frame(width:99,height:42).background(ink.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
                }.disabled(i==0)
                Button{if last{dismissGuide()}else{m.guideStep+=1}}label:{
                    Text(last ? "完成，开始玩":"下一步  →").frame(maxWidth:.infinity).frame(height:42)
                        .foregroundStyle(.white).background(teal,in:RoundedRectangle(cornerRadius:10))
                }
            }.font(.system(size:15,weight:.bold))
            HStack{
                Button{reference=true}label:{Label("操作速查",systemImage:"list.bullet")}
                    .popover(isPresented:$reference){GuideReference().preferredColorScheme(.light)}
                Spacer()
                Button(action:manual){Label("打开说明书",systemImage:"book")}
                    .alert("未能打开说明书",isPresented:$manualError){Button("好"){}}
                    message:{Text("请打开分享包里的 OOF-快速上手.pdf，或用左侧的操作速查。")}
            }.font(.system(size:13,weight:.semibold)).foregroundStyle(teal)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            header
            Text(Self.titles[i]).font(.system(size:23,weight:.heavy)).lineLimit(1).minimumScaleFactor(0.8)
            hero
            lesson(0).padding(.top,4)
            lesson(1)
            Spacer(minLength:0)
            if (i==0 && (heard || m.playing)) || (i==5 && (triedEcho || m.echoing)){
                Label(i==0 ? "已经开始了，试试下一步。":"回声已触发，再试试其他音色。",systemImage:"checkmark.circle.fill")
                    .font(.system(size:13,weight:.bold)).foregroundStyle(teal)
            }else if i==6{
                Text("录完点顶部「回到教程」，从这里继续。")
                    .font(.system(size:13,weight:.bold)).foregroundStyle(teal)
            }else if last{
                Text("想重看，随时点主界面的问号。").font(.system(size:13,weight:.bold)).foregroundStyle(teal)
            }
            footer
        }.buttonStyle(.plain).foregroundStyle(ink).padding(20)
         .frame(width:362,height:622).background(paper)
         .onChange(of:m.playing){_,on in if on{heard=true}}
         .onChange(of:m.echoing){_,on in if on && i==5{triedEcho=true}}
    }
}
