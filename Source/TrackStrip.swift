import SwiftUI
import AppKit

/// Read each track directly so that dragging one dial never writes a stale
/// copy of the other. Linked pitch edits always go to the leader.
struct TrackStrip: View {
    @ObservedObject var m: Player
    let second: Bool

    @State private var targeted = false
    @State private var showCuts = false
    @State private var showSpeed = false
    @State private var hoveringLibrary = false

    private var p: Player { second ? m.layerB : m }
    private var letter: String { second ? "B" : "A" }
    private var selected: Bool { second == m.editB }
    private var tint: Color {
        second ? Color(red: 0.35, green: 0.85, blue: 0.73) : Color(red: 1, green: 0.48, blue: 0.34)
    }
    private var edge: Color { second ? teal : red }
    private var canLoad: Bool { m.cooking == .idle && !m.dubArmed && !m.busy && !p.busy }
    private var title: String {
        if p.busy { return "正在读取…" }
        if !p.ready { return "未载入" }
        if p.cookActive { return "Quick Cook / " + (p.cookSound == .voice ? "人声切片" : p.name) }
        if let item = p.worldItem { return LibraryIndex.shared.name(for:item) }
        return p.name
    }
    private var technique:String? {
        guard p.ready,!p.busy,!p.cookActive else{return nil}
        return p.worldItem?.technique
    }
    private var detail: String {
        if !canLoad { return "读取或录音结束后可以换素材" }
        if !p.ready { return "从律动库选择或拖入音频" }
        if p.cookActive && p.cookSound == .voice {
            return p.voice?.savedURL == nil ? "人声暂存，退出前可保存" : "人声已保存"
        }
        if let technique {return title+"  "+technique+"。点按打开"+letter+" 轨律动库"}
        return "打开"+letter+" 轨律动库"
    }

    private func select() {
        if !selected { m.editB = second }
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 8) {
                HStack(spacing: 7) {
                    Button(action: select) {
                        Text(letter).font(mono(15, .bold))
                            .foregroundStyle(selected ? ink : tint)
                            .frame(width: 30, height: 26)
                            .background(tint.opacity(selected ? 1 : 0.13), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("选中轨道 \(letter)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help("选中轨道 \(letter)")
                    if p.ready {
                        library(empty: false).guideRing(!second && m.inspector==3 && m.guideStep==2)
                    } else {
                        Text(title).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.62))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        select()
                        m.selectTrackFile(second: second)
                    } label: {
                        Image(systemName: "folder").font(.system(size: 14, weight: .medium))
                            .frame(width: 28, height: 26)
                            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain).disabled(!canLoad)
                    .accessibilityLabel("为 \(letter) 轨打开音频文件")
                    .help("从电脑打开音频文件")
                    volume
                }
                .frame(height: 28)
                // The arrows have their own hit areas. Only the canvas width
                // participates in the first-beat preview and Option-click.
                HStack(spacing: 4) {
                    presetArrow(-1)
                    if p.ready {
                        GeometryReader { bounds in
                            Group {
                                if p.cookActive, let recipe = p.cookSlot?.recipe {
                                    SpokenGrid(model: p, recipe: recipe).scaleEffect(x: 1, y: 60.0 / 74)
                                } else {
                                    waveform
                                }
                            }
                            .frame(width: bounds.size.width, height: bounds.size.height)
                            .contentShape(Rectangle())
                            .modifier(BeatTarget(width: bounds.size.width, slices: p.pool.ranges.count,
                                                 enabled: p.canAlignBeat && canLoad && !targeted, lane: letter,
                                                 origin: p.canAlignBeat ? p.beatOrigin : 0, pending: p.originPending,
                                                 select: select, setOrigin: { p.tapBeatOrigin($0) }))
                        }
                    } else {
                        library(empty: true).guideRing(m.inspector==3 && m.guideStep==(second ? 1:2))
                    }
                    presetArrow(1)
                }
                .frame(height: 60)
                footer.frame(height: 20)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(width: 432, height: 132)
            .background(ink, in: RoundedRectangle(cornerRadius: 10))
            Group {
                if p.showDJ {
                    DJPage(track: letter, tint: tint, edge: edge,
                           value: Binding(get: { p.dj }, set: { next in
                               select()
                               if next != p.dj { p.dj = next }
                           }))
                } else {
                    performanceDials
                }
            }
            .frame(maxWidth: .infinity)
            .disabled(!p.ready).opacity(p.ready ? 1 : 0.43)
        }
        .padding(.leading, 5).padding(.trailing, 10)
        .frame(height: 142)
        .background(selected ? tint.opacity(0.09) : ink.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(targeted && canLoad ? edge : (selected ? edge.opacity(0.87) : ink.opacity(0.14)),
                              lineWidth: targeted && canLoad ? 3 : (selected ? 2 : 1))
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .overlay(alignment: .topTrailing) {
            if p.ready {
                FilterCorner(track: letter, isOpen: p.showDJ, filter: p.dj,
                             edge: edge, tint: tint) {
                    select()
                    p.showDJ.toggle()
                }
                .padding(2)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard canLoad, !urls.isEmpty else { return false }
            select()
            m.loadTrack(urls, second: second)
            return true
        } isTargeted: { targeted = $0 }
    }

    private var performanceDials: some View {
        HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { index in
                StripDial(
                    track: letter, title: ["密度", "打乱", "演变", "手感"][index],
                    hint: ["稀疏 ↔ 密集",
                           p.isLoop ? "决定底稿里换多少个鼓点。先换弱拍，保留每小节第一拍。打乱为 0 时，演变仍能加花。" : "0 保留原顺序，调高后重排更多声音。",
                           p.held ? "Q 已锁定，解锁后才会自动变化。" : (p.isLoop ? "0 固定。10 听轻重，35 听短音和错位，65 听两轨接句，90 以上听连击和收尾。亮格表示轮次，按 Q 锁定。" : "0 重复当前组合，调高后每轮变化更大。按 Q 锁定。"),
                           p.isLoop ? "同一拍里的轻重和松紧一起变化，临近重拍收紧。第一拍保持原位。" : "精准 ↔ 松散"][index],
                    clock: index == 2 && p.playing && !p.held ? p.turnClock : nil,
                    tint: tint, edge: edge, initial: p.dialDefaults[index],
                    value: Binding(get: { p.values[index] }, set: { next in
                        select()
                        if next != p.values[index] { p.values[index] = next }
                    })
                )
            }
        }
    }

    private func presetArrow(_ direction: Int) -> some View {
        let name = direction < 0 ? "上一个律动" : "下一个律动"
        return Button {
            m.stepLibrary(direction, second: second)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .frame(width: 24, height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(GrooveArrowStyle(tint: tint))
        .disabled(!canLoad || (second && !m.ready) || LibraryIndex.shared.entries.isEmpty)
        .accessibilityLabel("\(letter) 轨，\(name)")
        .help("\(letter) 轨 · \(name)（\(direction < 0 ? "←" : "→")）")
    }

    private func library(empty: Bool) -> some View {
        let prompt = second ? "选第二段律动" : "选第一段律动"
        return Button {
            select()
            GrooveWindow.shared.show(m,second:second)
        } label: {
            HStack(spacing: 6) {
                ViewThatFits(in:.horizontal) {
                    if let technique,!empty {
                        HStack(spacing:7) {
                            Text(title).font(.system(size:13,weight:.semibold))
                            Text(technique).font(.system(size:11,weight:.medium)).foregroundStyle(.white.opacity(0.72))
                        }.fixedSize()
                    }
                    Text(empty && !p.busy ? prompt : title)
                        .lineLimit(1).minimumScaleFactor(0.88).truncationMode(.tail)
                        .font(.system(size: empty ? 14 : 13, weight: .semibold))
                }.padding(.leading,empty ? 0:4)
                if !empty { Spacer(minLength: 0) }
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(empty ? ink : .white)
            .padding(.horizontal, empty ? 16 : 6)
            .frame(height: empty ? 36 : 26)
            .background(empty ? tint : tint.opacity(hoveringLibrary && canLoad ? 0.17 : 0.07),
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveringLibrary = $0 }
        .disabled(!canLoad)
        .accessibilityLabel("\(letter) 轨律动库，\(empty ? prompt : title)")
        .help(detail)
        .frame(maxWidth: .infinity)
    }

    private var volume: some View {
        HStack(spacing: 3) {
            Button {
                select()
                p.toggleTrackMute()
            } label: {
                Image(systemName: p.trackGain == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12)).foregroundStyle(p.trackGain == 0 ? tint : .white)
                    .frame(width: 23, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(p.trackGain == 0 ? "恢复原鼓音量" : "静音原鼓，继续触发 Quick Cook。")
            .accessibilityLabel("\(letter) 轨\(p.trackGain == 0 ? "恢复音量" : "静音")")
            Slider(value: Binding(get: { p.trackGain }, set: { next in
                select()
                p.trackGain = next.rounded()
            }), in: 0...100, onEditingChanged: p.trackFaderEditing)
            .controlSize(.small).frame(width: 71).tint(tint)
            .environment(\.colorScheme, .dark)
            .help("只调原鼓音量。拉到 0 仍会触发 Quick Cook。")
            .accessibilityLabel("\(letter) 轨音量")
            .accessibilityValue("\(Int(p.trackGain))%")
            Text("\(Int(p.trackGain))%").font(mono(11, .bold))
                .frame(width: 32, alignment: .trailing).accessibilityHidden(true)
        }.disabled(!p.ready)
    }

    // Reserve room for the current signature and count on the 408 pt footer.
    // The exact auto-detected slicing method is also shown in the popover.
    private var cutTitle: String {
        guard p.mode == .auto else { return p.mode.title }
        if p.mixedActive || p.meterPending || p.activeMeter.grouping.count > 5 { return "自动" }
        return "自动 · " + p.pool.kind.title
    }

    private var cutSelector: some View {
        Button {
            select()
            showCuts = true
        } label: {
            HStack(spacing: 5) {
                Text(cutTitle)
                    .foregroundStyle(.white)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.system(size: 11, weight: .semibold)).fixedSize()
            .padding(.horizontal, 7).frame(height: 20)
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!canLoad)
        .accessibilityLabel("\(letter) 轨切片方式")
        .accessibilityValue("\(p.mode.title)，\(p.pool.ranges.count) 片")
        .help(p.canAlignBeat ? "选择切片方式，调整第一拍的位置。" : "选择怎样切开这条轨的已有声音，目前 \(p.pool.ranges.count) 片")
        .popover(isPresented: $showCuts) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(letter) 轨 · 切片方式").font(.system(size: 14, weight: .bold))
                    Spacer()
                    Text("\(p.pool.ranges.count) 片").font(.system(size: 12, weight: .semibold)).foregroundStyle(teal)
                }.padding(.horizontal, 8).padding(.vertical, 6)
                if p.cookSlot == nil {
                    ForEach([Kind.auto, .loop, .field, .hits], id: \.rawValue) { kind in
                        cutRow(kind)
                    }
                }
                if p.pool.focusBand != 0 {
                    Divider().padding(.vertical, 4)
                    Toggle(p.pool.focusBand == 1 ? "低频聚焦" : "高频聚焦",
                           isOn:Binding(get:{p.focusOn},set:{p.setFocus($0)}))
                        .toggleStyle(.switch).controlSize(.small).tint(teal)
                        .font(.system(size:13,weight:.semibold))
                        .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,8)
                        .help("只收窄这条录音中有抵消的频段，补一点中间的声音。关闭可对比原始声场。")
                }
                if p.canAlignBeat {
                    Divider().padding(.vertical, 4)
                    beatControl
                } else {
                    Text("只切分已载入的声音，不会打开麦克风。")
                        .font(.system(size: 11)).foregroundStyle(ink.opacity(0.7)).padding(8)
                }
            }.padding(9).frame(width: 282).foregroundStyle(ink).background(parameterPaper)
                .preferredColorScheme(.light)
        }
    }

    private func stepBeat(_ delta: Int) -> some View {
        Button { p.setBeatOrigin(p.beatOrigin + delta) } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 25, height: 24)
                .background(ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
        }
        .accessibilityLabel(delta < 0 ? "第一拍向前移一格" : "第一拍向后移一格")
        .help("每格为一个十六分音符。")
    }

    private var beatControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text("第一拍").font(.system(size: 13, weight: .bold))
                Spacer(minLength: 0)
                stepBeat(-1)
                Text("第 \(p.beatOrigin + 1) 格")
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .frame(minWidth: 60).foregroundStyle(teal)
                stepBeat(1)
                Spacer(minLength: 0)
                Button("复位") { p.setBeatOrigin(0) }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(teal)
                    .disabled(p.beatOrigin == 0)
                    .accessibilityLabel("恢复原来的第一拍")
            }
            Text(p.originPending ? "下小节生效，点波形上的 1 取消。" : "按住 Option 点波形校准，点 1 复位。")
                .font(.system(size: 11)).foregroundStyle(ink.opacity(0.7))
        }
        .buttonStyle(.plain).disabled(!canLoad).padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func cutRow(_ kind: Kind) -> some View {
        let chosen = kind == p.mode
        let captions = [chosen ? "当前" + p.pool.kind.title : "由素材长度和文件数量决定",
                        "每个文件当作一个音，适合单个鼓声",
                        "把整段循环按拍子等分",
                        "找到每次敲击或发声的开头，逐个切开"]
        return Button {
            showCuts = false
            if canLoad && !chosen { p.change(kind) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(teal).opacity(chosen ? 1 : 0).frame(width: 15)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title).font(.system(size: 13, weight: .bold)).foregroundStyle(chosen ? teal : ink)
                    Text(captions[kind.rawValue]).font(.system(size: 11.5)).foregroundStyle(ink.opacity(0.76))
                }
                Spacer(minLength: 0)
            }.padding(8).background(chosen ? teal.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func speedText(_ speed: DeckSpeed) -> String {
        if m.freeCook { return speed.label }
        let value = (p.bpm * speed.factor).formatted(.number.precision(.fractionLength(0...2)))
        return speed.label + "   " + value + " BPM"
    }

    private var speedHint: String {
        if p.freeCook { return "自由循环按录音长度播放。选择固定拍号后可调倍率。" }
        if !m.canEditSpeed { return "录音结束后可调倍率。" }
        if p.speedBorrowed{return "临时变速 " + speedText(p.speedTarget) + "，松手后自动回到原来的拍点。"}
        let timing = p.speedPending ? "下小节生效。" : "播放中更改会等到本轨下小节。"
        let pitch = m.tape ? "音高跟随" : "保持音高"
        return letter + " 轨 " + speedText(p.speed) + "。" + timing + "只改变本轨速度，" + pitch + "。选中轨道后，按住 ⌥ 1–6 临时变速。"
    }

    private var speedControl: some View {
        let speed: DeckSpeed = p.freeCook ? .normal : p.speedTarget
        let pending = !p.freeCook && p.speedPending
        let enabled = m.canEditSpeed && !p.busy && !p.freeCook
        return Button {
            select()
            showSpeed=true
        } label: {
            HStack(spacing: 3) {
                Text(speed.label).font(.system(size: 12, weight: .bold)).monospacedDigit()
                    .foregroundStyle(speed == .normal ? .white.opacity(0.86) : tint)
                Image(systemName: pending ? "clock" : p.speedBorrowed ? "arrow.uturn.backward" : "chevron.down")
                    .font(.system(size: pending ? 10 : 8, weight: .bold))
                    .foregroundStyle(pending || p.speedBorrowed ? lime : .white.opacity(0.8))
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            .frame(width: 52, height: 20).background(Color(white: 0.19))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).clipShape(RoundedRectangle(cornerRadius: 5))
        .disabled(!enabled).opacity(enabled ? 1 : 0.48)
        .accessibilityLabel(letter + " 轨播放倍率")
        .accessibilityValue(p.freeCook ? "自由循环" : speedText(speed) + (p.speedBorrowed ? "，临时变速" : pending ? "，下小节生效" : ""))
        .help(speedHint)
        .popover(isPresented:$showSpeed){RateChoices(lane:p,letter:letter,isOpen:$showSpeed)}
    }

    private var pitchControl: some View {
        HStack(spacing: 0) {
            Text("Pitch").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.74)).padding(.leading, 7)
            // Keep each native field mounted while changing link state.
            Tempo(player: m.pitchLinked ? m : p, pitch: true, second: second)
                .frame(width: 45, height: 17)
                .disabled(!p.ready)
            LaneLink(label:letter+" 轨 Pitch",
                     hint:m.pitchLinked ? "Pitch 已联动，点按后分别调 A 和 B":"点按让两轨 Pitch 跟随 A 轨",
                     tint:tint,linked:$m.pitchLinked)
        }
        .fixedSize().background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
        .disabled(m.busy || p.busy).opacity(p.ready ? 1 : 0.48)
    }

    private var meterControl: some View {
        HStack(spacing:0) {
            MeterMenu(root:m,m:p,lane:letter,tint:tint)
            LaneLink(label:letter+" 轨固定拍号",
                     hint:m.meterLinked ? "固定拍号已联动，点按分开。交替拍不变。":"只同步固定拍号和分组，以 A 为准。已开的交替拍继续演奏，关闭后使用此拍号。",
                     tint:tint,linked:$m.meterLinked)
        }.fixedSize().background(Color(white:0.19))
         .clipShape(RoundedRectangle(cornerRadius:5))
         .disabled(m.busy || p.busy || m.dubArmed).guideRing(!second && m.inspector==3 && m.guideStep==3)
    }

    @ViewBuilder private var liveMeter:some View {
        if p.mixedActive || p.meterPending {
            HStack(spacing:3){
                if p.mixedActive {
                    Image(systemName:"repeat").font(.system(size:9,weight:.bold))
                }
                Text(p.freeCook ? "自由":p.meterText).font(mono(11,.bold))
            }
            .fixedSize().padding(.horizontal,4).frame(height:18)
            .foregroundStyle(ink).background(tint,in:RoundedRectangle(cornerRadius:4))
            .accessibilityLabel(letter+" 轨当前拍号 "+p.meterText)
            .help(p.meterPending ? "当前小节的拍号。换拍将在下一个小节生效。":"正在演奏 "+p.activeMeter.title+"。关闭交替拍后，使用左边的固定拍号。")
        } else if p.trackGain == 0 {
            Text("静音")
        } else if p.values[0] == 0 {
            Text("密度为零")
        } else if !p.activeMeter.grouping.isEmpty {
            ViewThatFits(in:.horizontal){
                Text(p.activeMeter.grouping).font(mono(10.5)).fixedSize()
                Text(p.activeMeter.grouping).font(mono(9)).fixedSize()
                Color.clear.frame(width:0)
            }.foregroundStyle(.white.opacity(0.76))
        }
    }

    private func measureRow(_ count: String) -> some View {
        HStack(spacing: 2) {
            liveMeter
            Spacer(minLength: 0)
            if !count.isEmpty {
                Text(count).font(mono(11, .bold)).fixedSize()
                    .accessibilityLabel(p.bars).layoutPriority(1)
            }
        }
    }

    private var measureInfo: some View {
        // Fit the pair as a unit. Do not sacrifice the live meter to make
        // room for spaces in the bar count, especially in alternating bars.
        let bars = p.bars
        let compact = bars.replacingOccurrences(of: " ", with: "")
        return ViewThatFits(in: .horizontal) {
            measureRow(bars)
            measureRow(compact)
            measureRow(compact.replacingOccurrences(of: "小节", with: ""))
        }
    }

    private var footer: some View {
        HStack(spacing:4) {
            if p.ready {
                if p.cookSlot == nil || p.canAlignBeat { cutSelector }
                meterControl
                measureInfo
                speedControl
            } else {
                Text("可拖入一段 Loop 或多个短采样").foregroundStyle(.white.opacity(0.7))
                Spacer(minLength:0)
            }
            pitchControl
        }.font(.system(size:11,weight:.medium)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.85)
    }

    private var waveform: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, mid = h/2
            let marks = max(1, p.displayCycle), bar = max(1, p.displayBarSize), unit = max(1, p.activeUnit)
            let slices = max(1, p.pool.ranges.count)
            let sourceBar = max(1, p.pool.sourceBar)
            let origin = p.displayOrigin
            if p.pool.kind == .loop {
                // Mark actual slice boundaries so an Option-click always
                // selects the grid line being pointed at, even in 4/4 → 5/4.
                let sourceUnit = sourceBar == bar ? unit : max(1, p.pool.sourceUnit)
                let spacing = slices > 128 ? sourceBar : slices > 64 ? sourceUnit : 1
                for i in stride(from: 0, to: slices, by: spacing) {
                    let x = w * CGFloat((i + origin) % slices) / CGFloat(slices)
                    let line = CGRect(x: x, y: 0, width: i%sourceBar == 0 ? 1.5 : 1, height: h)
                    ctx.fill(Path(line), with: .color(.white.opacity(i%sourceBar == 0 ? 0.24 : i%sourceUnit == 0 ? 0.13 : 0.05)))
                }
            } else {
                // The source positions of transients and file boundaries need not match the beat grid.
                var previous: CGFloat = -4
                for piece in p.pool.ranges {
                    let x = w * piece.lowerBound
                    guard x - previous >= 4 else { continue }
                    previous = x
                    ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: h)), with: .color(.white.opacity(0.17)))
                    ctx.fill(Path(CGRect(x: x, y: 0, width: 2, height: 3)), with: .color(.white.opacity(0.72)))
                }
            }
            let peaks = p.pool.peaks
            let active = p.pool.ranges.indices.contains(p.clip) ? p.pool.ranges[p.clip] : nil
            if let a = active {
                let strip = CGRect(x: w*a.lowerBound, y: 0, width: w*(a.upperBound-a.lowerBound), height: h)
                ctx.fill(Path(strip), with: .color(tint.opacity(0.23)))
            }
            // Pool supplies 360 peaks. Pair neighbours to preserve transients
            // without producing a dense solid band on a narrow display.
            let count = (peaks.count + 1)/2
            var bodyPeaks = Path(), litPeaks = Path()
            for i in 0..<count {
                let v = max(peaks[2*i], peaks[min(2*i+1, peaks.count-1)])
                let a = max(1, mid*v), point = Double(i)/Double(count)
                let line = CGRect(x: w*point, y: mid-a, width: max(1, w/CGFloat(count)-0.6), height: 2*a)
                if active?.contains(point) == true { litPeaks.addRect(line) }
                else { bodyPeaks.addRect(line) }
            }
            ctx.fill(bodyPeaks, with: .color(tint))
            ctx.fill(litPeaks, with: .color(.white))
            if p.pulse >= 0 {
                // Track the audible transport through the corresponding
                // source measure. The highlight shows the actual chosen clip.
                var fraction = CGFloat(p.pulse) / CGFloat(marks)
                if p.pool.kind == .loop, p.pool.ranges.indices.contains(p.displaySource) {
                    fraction = CGFloat(p.pool.ranges[p.displaySource].lowerBound)
                }
                let x = w * fraction
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1.7, height: h)), with: .color(.white.opacity(0.9)))
            }
            if p.pool.kind == .loop && (p.beatOrigin > 0 || p.originPending) {
                let x = w * CGFloat(p.beatOrigin) / CGFloat(slices)
                let colour = p.originPending ? accentGold : lime
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: h)), with: .color(colour.opacity(0.8)))
            }
        }
    }
}

private struct GrooveArrowStyle: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let active = enabled && hovering
        return configuration.label
            .foregroundStyle(configuration.isPressed ? ink : tint)
            .background(tint.opacity(configuration.isPressed ? 1 : active ? 0.22 : 0.08),
                        in: RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? 1 : 0.36)
            .onHover { hovering = $0 }
    }
}

// Keep hover updates local to the waveform. The target and the click use
// the same source grid even when playback is shuffled or in another meter.
private struct BeatTarget: ViewModifier {
    let width: CGFloat, slices: Int, enabled: Bool, lane: String
    let origin: Int, pending: Bool
    let select: () -> Void, setOrigin: (Int) -> Void
    private var marked: Bool { origin > 0 || pending }
    private var undoText: String {
        if !pending { return "恢复原来的第一拍" }
        return origin == 0 ? "取消复位" : "取消本次校准"
    }
    @State private var hover: Int?

    private func nearest(_ x: CGFloat) -> Int {
        let index = Int((x / max(1, width) * CGFloat(slices)).rounded())
        return max(0, min(slices - 1, index))
    }

    func body(content: Content) -> some View {
        if enabled && slices > 1 {
            content
                .onTapGesture(coordinateSpace: .local) { point in
                    select()
                    if NSEvent.modifierFlags.contains(.option) { setOrigin(nearest(point.x)) }
                }
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let point):
                        let index = nearest(point.x)
                        if hover != index { hover = index }
                    case .ended: hover = nil
                    }
                }
                .overlay {
                    if let hover, hover < slices {
                        preview(hover).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .onDisappear { hover = nil }
                .accessibilityHint("按住 Option 点波形校准第一拍，再点同一格或点标记可取消。")
                .overlay(alignment: .topLeading) {
                    if marked { marker }
                }
        } else {
            content.onTapGesture(perform: select)
                .help("点按波形选中 \(lane) 轨，拖入音频可替换素材。")
                .overlay(alignment: .topLeading) {
                    if marked && slices > 1 { marker.disabled(true) }
                }
        }
    }

    // A real button, outside the canvas tap gesture. Clamp its hit area
    // with the badge, not with the quantized grid point at the file edges.
    private var marker: some View {
        let x = width * CGFloat(origin) / CGFloat(max(1, slices))
        return Button {
            select()
            setOrigin(origin)
        } label: {
            HStack(spacing: 3) {
                Text("1").font(mono(11, .bold))
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(ink).frame(width: 25, height: 16)
            .background(pending ? accentGold : lime, in: RoundedRectangle(cornerRadius: 4))
            .frame(width: 29, height: 21, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pending ? "下小节生效，点按" + undoText + "。" : "已对齐到第 \(origin + 1) 格，点按复位。")
        .accessibilityLabel(lane + " 轨" + undoText)
        .accessibilityValue("第 \(origin + 1) 格")
        .offset(x: max(0, min(width - 29, x - 14.5)))
    }

    private func preview(_ index: Int) -> some View {
        let x = width * CGFloat(index) / CGFloat(slices)
        return Canvas { context, size in
            let lineX = min(size.width - 0.75, max(0.75, x))
            var line = Path()
            line.move(to: CGPoint(x: lineX, y: 1))
            line.addLine(to: CGPoint(x: lineX, y: size.height - 1))
            context.stroke(line, with: .color(ink.opacity(0.6)), lineWidth: 2.5)
            context.stroke(line, with: .color(lime), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
        }
        .overlay(alignment: x < width / 2 ? .bottomTrailing : .bottomLeading) {
            HStack(spacing: 6) {
                Text("⌥").font(mono(12, .bold)).foregroundStyle(ink)
                    .frame(width: 19, height: 15).background(lime, in: RoundedRectangle(cornerRadius: 3))
                Text(marked && index == origin ? "点按" + undoText : "点按设为第一拍")
                Rectangle().fill(.white.opacity(0.28)).frame(width: 1, height: 11)
                Text("第 \(index + 1) 格").monospacedDigit().foregroundStyle(lime)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .fixedSize().padding(.horizontal, 7).frame(height: 23)
            .background(ink.opacity(0.95), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.24)) }
            .padding(3)
        }
    }
}

// Each complete loop lights one square. On a wrap only the fourth
// square fades in place, without sweeping back through the middle.
private struct TurnMarks: View {
    @ObservedObject var clock: TurnClock
    let edge: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = clock.reading
        if state.number > 0 {
            HStack(spacing: 3) {
                ForEach(1...4, id: \.self) { i in
                    let previous = i % 4 + 1 == state.number
                    let fade = previous && !reduceMotion ? state.previous * 0.65 : 0
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(i == state.number ? edge : ink.opacity(0.19).mix(with: edge, by: fade))
                        .frame(width: 6, height: 6)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct StripDial: View {
    let track: String, title: String, hint: String
    let clock: TurnClock?
    private var turn: Int { clock?.reading.number ?? 0 }
    let tint: Color, edge: Color
    let initial: Double
    @Binding var value: Double
    var displayValue: String? = nil
    @State private var base: Double?
    @State private var fine = false

    var body: some View {
        VStack(spacing: 5) {
            Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
            ZStack {
                Canvas { ctx, size in
                    ctx.translateBy(x: size.width/2, y: size.height/2)
                    ctx.rotate(by: .degrees(-135))
                    for i in 0...24 {
                        let major = i%4 == 0
                        let mark = CGRect(x: major ? -1.2 : -0.75, y: -39, width: major ? 2.4 : 1.5, height: major ? 6 : 4)
                        let active = Double(i)*100 <= value*24
                        ctx.fill(Path(roundedRect: mark, cornerRadius: 1), with: .color(active ? edge : ink.opacity(0.24)))
                        ctx.rotate(by: .degrees(270.0/24))
                    }
                }
                Circle().fill(ink).frame(width: 60, height: 60)
                    .shadow(color: .black.opacity(0.24), radius: 2, y: 3)
                Circle().fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.12)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 56, height: 56).offset(y: -1.5)
                Capsule().fill(tint).frame(width: 3, height: 10).offset(y: -22)
                    .rotationEffect(.degrees(-135 + value*2.7)).offset(y: -1.5)
                Text(displayValue ?? "\(Int(value))").font(mono(displayValue == nil ? 16 : 14, .semibold)).foregroundStyle(.white).offset(y: -1)
                if let clock {
                    TurnMarks(clock:clock, edge:edge).offset(y:36)
                }
            }.frame(width: 80, height: 80)
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in
            if base == nil { base = value; fine = NSEvent.modifierFlags.contains(.shift) }
            let delta = Double(-g.translation.height*0.68 + g.translation.width*0.32)
            value = min(100, max(0, (base ?? value) + (fine ? delta*0.2 : delta))).rounded()
        }.onEnded { _ in base = nil })
        .onTapGesture(count: 2) { value = initial }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(track) 轨\(title)").accessibilityValue(turn > 0 ? "\(Int(value))，第 \(turn) 轮" : (displayValue ?? "\(Int(value))"))
        .accessibilityAdjustableAction { dir in
            value = max(0, min(100, value + (dir == .increment ? 1 : -1)))
        }
        .accessibilityAction(named: "恢复默认值") { value = initial }
        .help("\(hint) · 上下拖动，按住 Shift 再拖动可微调，双击复位")
    }
}

// The turn stays above the last dial's gesture area. A coloured flap on
// the rhythm page means that this lane is still filtered.
private struct FilterCorner: View {
    let track: String, isOpen: Bool, filter: DeckFilter
    let edge: Color, tint: Color
    let toggle: () -> Void
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = filter.active
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { toggle() }
        } label: {
            ZStack(alignment: .topTrailing) {
                Canvas { ctx, size in
                    let w = size.width
                    var cut = Path()
                    cut.move(to: .zero)
                    cut.addLine(to: CGPoint(x: w-12, y: 0))
                    cut.addQuadCurve(to: CGPoint(x: w, y: 12), control: CGPoint(x: w, y: 0))
                    cut.addLine(to: CGPoint(x: w, y: w))
                    cut.closeSubpath()
                    ctx.fill(cut, with: .color(active ? ink : over ? tint : ink.opacity(0.13)))
                    var fold = Path()
                    fold.move(to: .zero)
                    fold.addLine(to: CGPoint(x: w, y: w))
                    fold.addQuadCurve(to: CGPoint(x: w-17, y: 16), control: CGPoint(x: w-6, y: w-14))
                    fold.addQuadCurve(to: .zero, control: CGPoint(x: 9, y: 14))
                    ctx.fill(fold, with: .linearGradient(Gradient(colors: [active ? edge : ink.opacity(0.32), paper]), startPoint: CGPoint(x: w*0.5, y: 13), endPoint: CGPoint(x: w*0.5, y: 21)))
                }
                Group {
                    if isOpen {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 11, weight: .bold))
                    } else {
                        Text("EQ").font(mono(10, .bold))
                    }
                }
                .foregroundStyle(active ? tint : ink)
                .frame(width: 17, height: 14).padding(.top, 3).padding(.trailing, 3)
            }
            .frame(width: 34, height: 34)
            .scaleEffect(over ? 1.08 : 1, anchor: .topTrailing)
            .frame(width: 38, height: 38, alignment: .topTrailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .accessibilityLabel("\(track) 轨" + (isOpen ? "返回律动旋钮" : "打开 DJ 滤波 EQ"))
        .accessibilityValue(filter.summary)
        .help(isOpen ? "翻回密度、打乱、演变、手感。滤波继续生效。" : "\(track) 轨 \(filter.summary)。拖低中高三个点调均衡，底部左、右分别调低切和高切，右侧旋钮调底鼓消嗡。")
    }
}

private struct DJPage: View {
    let track: String, tint: Color, edge: Color
    @Binding var value: DeckFilter
    // 0...2 are the bells. The lower strip has its own resonance.
    @State private var selected = 3
    @State private var base: DeckFilter?
    @State private var grip: DeckFilter.Grip = .band
    @State private var fine = false
    @State private var widthBase: Double?
    private var boom: Binding<Double> {
        Binding(get: { Double(value.boom) }, set: { value.boom = Int($0.rounded()) })
    }
    private var qLabel: String {
        String(format:"Q %.2f", selected == 3 ? value.resonance : value.nodes[selected].q)
    }
    private var readout: String {
        if selected == 3 { return "低切 " + value.lowLabel + "    高切 " + value.highLabel }
        let node=value.nodes[selected]
        let hz=node.hz < 1000 ? "\(node.hz) Hz" : String(format:"%.2f kHz",Double(node.hz)/1000)
        return TonePoint.names[selected]+"   "+hz+String(format:"   %+.1f dB",node.db)
    }
    private func adjustQ(_ band:Int, _ start:Double, _ distance:Double) {
        var next=value
        if band==3 {
            next.q = Int(min(100,max(0,start+distance)).rounded())
        } else {
            let q = min(1000,max(30,start*exp2(distance/24)))
            next.nodes[band].width = Int(q.rounded())
        }
        if value != next {value=next}
    }
    private func currentQ(_ band:Int) -> Double {
        band==3 ? Double(value.q) : Double(value.nodes[band].width)
    }
    private var widthControl: some View {
        Text(qLabel)
            .font(mono(11,.bold)).foregroundStyle(ink)
            .frame(width:68,height:20)
            .background(tint.opacity(0.46),in:RoundedRectangle(cornerRadius:5))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { g in
                if widthBase==nil {widthBase=currentQ(selected)}
                let change=Double(g.translation.width-g.translation.height)
                adjustQ(selected,widthBase ?? currentQ(selected),change*(NSEvent.modifierFlags.contains(.shift) ? 0.16:0.9))
            }.onEnded{ _ in widthBase=nil })
            .onTapGesture(count:2){adjustQ(selected,selected==3 ? 15:100,0)}
            .accessibilityLabel("\(track) 轨"+(selected==3 ? "扫频共振":"\(TonePoint.names[selected])频带宽")+" Q")
            .accessibilityValue(qLabel)
            .accessibilityAdjustableAction{dir in adjustQ(selected,currentQ(selected),dir == .increment ? 1:-1)}
            .help("拖动调 Q，双击复位。选低、中、高时 Q 越大范围越窄。选下方滑条时调低切和高切共用的共振。")
    }
    var body: some View {
        HStack(spacing:6) {
            VStack(spacing:4) {
                HStack(spacing:4) {
                    Text(readout).font(.system(size:12,weight:.bold,design:.rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength:0)
                    widthControl
                }.foregroundStyle(ink).padding(.horizontal,3)
                VStack(spacing:0) {
                    chart.frame(height:72)
                    sweepBar.frame(height:25)
                }.background(ink,in:RoundedRectangle(cornerRadius:10))
            }.padding(.leading,6)
            StripDial(track:track,title:"底鼓消嗡",hint:"自动找持续的低频嗡声，保留敲击开头。先试 30，长音贝斯多时少加",
                      clock:nil,tint:tint,edge:edge,initial:0,value:boom)
                .frame(width:94)
        }
    }
    private var chart: some View {
        GeometryReader { region in
            let width=max(1,region.size.width-26)
            ZStack(alignment:.topLeading) {
                DJCurve(value:value,tint:tint)
                ForEach(0..<3,id:\.self) { i in
                    let node=value.nodes[i]
                    let active=selected==i
                    Text(TonePoint.names[i]).font(.system(size:10,weight:.heavy))
                        .foregroundStyle(active ? ink : .white)
                        .frame(width:18,height:18)
                        .background(active ? tint : ink,in:Circle())
                        .overlay(Circle().stroke(tint,lineWidth:1.5))
                        .position(x:EQPad.x(node.hz,width),y:36-node.db*2)
                        .accessibilityLabel("\(track) 轨\(TonePoint.names[i])频")
                        .accessibilityValue(node.label)
                        .accessibilityAdjustableAction{ dir in
                            selected=i
                            value.nodes[i].gain = max(-120,min(120,node.gain+(dir == .increment ? 5:-5)))
                        }
                        .accessibilityAction(named:"选中"){selected=i}
                        .accessibilityAction(named:"复位"){value.nodes[i]=TonePoint.neutral[i]}
                }
            }
            .overlay(EQPad(value:$value,selected:$selected,adjustQ:{ i,delta in
                selected=i;adjustQ(i,currentQ(i),delta)
            }))
        }
        .help("拖低、中、高三个点。左右选频率，上下调增益。滚轮、双指滚动或按住 Option 拖动调 Q。Shift 微调，双击复位这一段。")
    }
    private func endLabel(_ low:Bool) -> some View {
        let active=low ? value.lowCut>0 : value.highCut>0
        return Text(low ? "低切":"高切")
            .font(.system(size:10.5,weight:.bold)).frame(width:34,height:25)
            .foregroundStyle(active ? tint : .white.opacity(0.78))
            .accessibilityLabel(track+" 轨"+(low ? "低切":"高切"))
            .accessibilityValue(low ? value.lowLabel:value.highLabel)
            .accessibilityAdjustableAction { dir in
                selected=3
                let step:Double=dir == .increment ? 0.01 : -0.01
                value=value.moved(low ? .low:.high,by:low ? step : -step)
            }
            .accessibilityAction(named:"复位"){reset(low ? .low:.high)}
    }
    private func reset(_ handle:DeckFilter.Grip) {
        selected=3
        var next=value
        if handle != .high {next.lowCut=0}
        if handle != .low {next.highCut=0}
        value=next
    }
    private func hit(_ x:CGFloat,_ width:CGFloat) -> DeckFilter.Grip {
        let left=40+width*value.leftEdge,right=40+width*value.rightEdge
        if x < 36 {return .low}
        if x > 44+width {return .high}
        if x<=left+10 || x>=right-10 {
            return abs(x-left)<=abs(x-right) ? .low:.high
        }
        return .band
    }
    private var sweepBar: some View {
        GeometryReader { f in
            let w=max(1,f.size.width-80)
            HStack(spacing:0) {
                endLabel(true)
                Canvas { ctx, size in
                    let y=size.height/2
                    let left=6+w*value.leftEdge,right=6+w*value.rightEdge
                    let passColor=tint.opacity(value.lowCut>0 || value.highCut>0 ? 1:0.5)
                    ctx.fill(Path(roundedRect:CGRect(x:6,y:y-1.5,width:w,height:3),cornerRadius:1.5),with:.color(.white.opacity(0.23)))
                    ctx.fill(Path(CGRect(x:left,y:y-1.5,width:max(0,right-left),height:3)),with:.color(passColor))
                    if right-left>38 {
                        let center=(right+left)/2
                        ctx.fill(Path(roundedRect:CGRect(x:center-9,y:y-5,width:18,height:10),cornerRadius:4),with:.color(ink))
                        for x in [center-4,center,center+4] {
                            ctx.fill(Path(roundedRect:CGRect(x:x-0.8,y:y-3.5,width:1.6,height:7),cornerRadius:0.8),with:.color(passColor))
                        }
                    }
                    for (x,on) in [(left,value.lowCut>0),(right,value.highCut>0)] {
                        ctx.fill(Path(roundedRect:CGRect(x:x-4,y:y-7.5,width:8,height:15),cornerRadius:3),with:.color(on ? tint:.white))
                        ctx.fill(Path(CGRect(x:x-0.7,y:y-4,width:1.4,height:8)),with:.color(ink))
                    }
                }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(track+" 轨同时移动低切和高切")
                .accessibilityValue(readout)
                .accessibilityAdjustableAction{ dir in
                    selected=3
                    value=value.moved(.band,by:dir == .increment ? 0.01:-0.01)
                }
                .accessibilityAction(named:"两端复位"){reset(.band)}
                endLabel(false)
            }
            .contentShape(Rectangle())
            .gesture(sweep(w))
            .simultaneousGesture(SpatialTapGesture(count:2).onEnded{tap in
                reset(hit(tap.location.x,w))
            })
            .onTapGesture{selected=3}
        }
        .help("左端调低切，右端调高切。拖中间一起扫，按 Option 横拖同时收窄或放宽。上下调 Q，Shift 微调。双击一端单独关闭，双击中间关闭两端。")
    }
    private func sweep(_ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance:1,coordinateSpace:.local)
            .onChanged { g in
                if base==nil {
                    selected=3
                    let mods=NSEvent.modifierFlags
                    grip=mods.contains(.option) ? .width:hit(g.startLocation.x,width)
                    fine=mods.contains(.shift)
                    base=value
                }
                guard let start=base else{return}
                let scale=fine ? 0.18:1.0
                let dx=Double(g.translation.width),dy=Double(-g.translation.height)
                let distance=abs(dx)<(fine ? 1:2) ? 0:dx*scale/Double(width)
                var next=start.moved(grip,by:distance)
                let delta=max(0.0,abs(dy)-(fine ? 2:8))*(dy<0 ? -1:1)
                next.q=max(0,min(100,start.q+Int((delta*scale).rounded())))
                if next != value {value=next}
            }.onEnded{ _ in base=nil }
    }
}

// AppKit receives wheel events locally, including with a trackpad. Never
// install a window-level handler that could consume another control's scroll.
private struct EQPad: NSViewRepresentable {
    @Binding var value: DeckFilter
    @Binding var selected: Int
    let adjustQ: (Int,Double) -> Void
    static func x(_ hz:Int,_ w:CGFloat) -> CGFloat {13+w*log10(Double(hz)/20)/3}
    func makeNSView(context:Context) -> Handler { Handler() }
    func updateNSView(_ nsView:Handler,context:Context) {nsView.pad=self;nsView.isEnabled=context.environment.isEnabled}
    final class Handler: NSView {
        var pad: EQPad?
        private var start: (Int,CGPoint,TonePoint,Bool,Double)?
        private var scrollRemainder=0.0
        private var lastWheel = -1
        override var isFlipped:Bool {true}
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
        override func resetCursorRects(){addCursorRect(bounds,cursor:.openHand)}
        private var w:CGFloat {max(1,bounds.width-26)}
        private func index(_ p:CGPoint,_ pad:EQPad) -> Int {
            let nodes=pad.value.nodes
            func distance(_ i:Int)->Double {
                let dx=EQPad.x(nodes[i].hz,w)-p.x
                let dy=36-nodes[i].db*2-p.y
                return dx*dx+dy*dy*0.45
            }
            return (0..<3).min{distance($0)<distance($1)} ?? 0
        }
        override func mouseDown(with e:NSEvent){
            guard isEnabled,let pad else{return}
            let p=convert(e.locationInWindow,from:nil)
            let i=index(p,pad)
            pad.selected=i
            if e.clickCount==2 {
                pad.value.nodes[i]=TonePoint.neutral[i]
                start=nil
                return
            }
            start=(i,p,pad.value.nodes[i],e.modifierFlags.contains(.option),e.modifierFlags.contains(.shift) ? 0.16:1)
        }
        override func mouseDragged(with e:NSEvent){
            guard isEnabled,let pad,let (i,begin,node,bandwidth,scale)=start else{return}
            let p=convert(e.locationInWindow,from:nil)
            let dx=Double(p.x-begin.x)*scale,dy=Double(begin.y-p.y)*scale
            var next=node
            if bandwidth {
                next.width=Int(min(1000,max(30,Double(node.width)*exp2((dy+dx)/24))).rounded())
            } else {
                let list=pad.value.nodes, range=TonePoint.ranges[i]
                let lo=i>0 ? max(range.lowerBound,Int(ceil(Double(list[i-1].hz)*1.7))) : range.lowerBound
                let hi=i<2 ? min(range.upperBound,Int(floor(Double(list[i+1].hz)/1.7))) : range.upperBound
                let hz=Double(node.hz)*pow(1000,dx/Double(w))
                next.hz=Int(min(Double(hi),max(Double(lo),hz)).rounded())
                next.gain=min(120,max(-120,node.gain+Int((dy*5).rounded())))
                if scale==1 && abs(next.gain)<=3 {next.gain=0}
            }
            if next != pad.value.nodes[i] {pad.value.nodes[i]=next}
        }
        override func mouseUp(with e:NSEvent){start=nil}
        override func scrollWheel(with e:NSEvent){
            guard isEnabled,let pad,e.momentumPhase.isEmpty else{return}
            let i=index(convert(e.locationInWindow,from:nil),pad)
            if i != lastWheel {lastWheel=i;scrollRemainder=0}
            let speed=e.hasPreciseScrollingDeltas ? 0.26:3.0
            scrollRemainder += Double(e.scrollingDeltaY)*speed*(e.modifierFlags.contains(.shift) ? 0.2:1)
            let delta=scrollRemainder.rounded(.towardZero)
            if delta != 0 {pad.adjustQ(i,delta);scrollRemainder-=delta}
        }
        var isEnabled=true
    }
}

private struct DJCurve: View {
    let value: DeckFilter
    let tint: Color
    // Magnitude of the three TPT bells followed by the DJ filter. Dynamic
    // resonance removal varies with the input and is not a static EQ curve.
    private func response(_ width: CGFloat) -> Path {
        // Use both independent filter responses, including their partial
        // wet/dry transition close to bypass and shared resonance guard.
        let cuts=[value.lowCut,-value.highCut].filter{$0 != 0}.map { amount -> (cutoff:Double,q:Double,wet:Double,trim:Double,low:Bool) in
            let x=Double(abs(amount)),mix=min(1.0,x/65)
            let q=0.5*exp2((15+Double(value.q-15)*min(1,x/170))/30)
            let hz=Double(sprout_dj_hz(Int32(amount)))
            return (tan(Double.pi*hz/48000),q,mix*mix*(3-2*mix),1/(1+0.11*max(0,q-1)),amount>0)
        }
        let cutGain=Double(sprout_dj_trim(Int32(value.lowCut),Int32(value.highCut),Int32(value.q)))
        let trimDB=20*log10(max(0.001,cutGain))
        let points=value.nodes.filter{$0.gain != 0}.map { p in
            (tan(Double.pi*Double(p.hz)/48000),p.q,pow(10,p.db/20))
        }
        var path=Path()
        for i in 0...240 {
            let pos=Double(i)/240
            let omega=tan(Double.pi*20*pow(1000.0,pos)/48000)
            var db=0.0
            for (center,bq,a2) in points {
                let ratio=omega/center
                let re=1-ratio*ratio, im=ratio/bq
                db+=10*log10((re*re+im*im*a2)/(re*re+im*im/a2))
            }
            db+=trimDB
            for cut in cuts {
                let t=omega/cut.cutoff
                let re=1-t*t,im=t/cut.q
                let numerator=cut.low ? -t*t : 1.0
                let gain=cut.wet*cut.trim*numerator/(re*re+im*im)
                db+=20*log10(max(0.001,hypot(1-cut.wet+gain*re,gain*im)))
            }
            let point=CGPoint(x:13+width*pos,y:36-2*min(16,max(-16,db)))
            if i==0 {path.move(to:point)} else {path.addLine(to:point)}
        }
        return path
    }
    var body: some View {
        Canvas { ctx, bounds in
            let w=max(1,bounds.width-26)
            for i in 0...9 {
                let x=13+w*CGFloat(i)/9
                ctx.fill(Path(CGRect(x:x-0.5,y:7,width:1,height:58)),with:.color(.white.opacity(i%3==0 ? 0.16:0.07)))
            }
            for y in [12,24,36,48,60] {
                ctx.fill(Path(CGRect(x:13,y:CGFloat(y),width:w,height:1)),with:.color(.white.opacity(y==36 ? 0.25:0.06)))
            }
            let line=response(w)
            var fill=line
            fill.addLine(to:CGPoint(x:w+13,y:70))
            fill.addLine(to:CGPoint(x:13,y:70))
            fill.closeSubpath()
            ctx.fill(fill,with:.linearGradient(Gradient(colors:[tint.opacity(0.4),tint.opacity(0)]),
                                                   startPoint:.zero,endPoint:CGPoint(x:0,y:70)))
            ctx.stroke(line,with:.color(tint),style:StrokeStyle(lineWidth:1.8,lineCap:.round,lineJoin:.round))
        }
    }
}

// Compare the two ordered meter plans from a common downbeat.
private struct RateChoices:View {
    @ObservedObject var lane:Player
    let letter:String
    @Binding var isOpen:Bool
    private var hasPair:Bool{lane.speedMeeting(.normal) != nil}
    var body:some View{
        VStack(alignment:.leading,spacing:3){
            HStack(spacing:0){
                Text(letter+" 轨倍率")
                Spacer()
                if hasPair{Text("同时起拍 · 汇合小节数").font(.system(size:11,weight:.medium)).foregroundStyle(ink.opacity(0.68))}
            }.font(.system(size:13,weight:.bold)).padding(.horizontal,7).padding(.vertical,5)
            ForEach(DeckSpeed.allCases,id:\.rawValue){rate in
                RateRow(lane:lane,rate:rate,meeting:lane.speedMeeting(rate)){
                    lane.setSpeed(rate)
                    isOpen=false
                }
            }
            Divider().padding(.vertical,3)
            Text("点选固定 · 按住临时变速 · ⌥ 1–6")
                .font(.system(size:11)).foregroundStyle(ink.opacity(0.72))
                .padding(.horizontal,7).padding(.bottom,3)
        }
        .frame(width:hasPair ? 246:194).padding(9)
        .foregroundStyle(ink).background(parameterPaper)
        .onDisappear{lane.releaseSpeed(Player.speedPointer)}
    }
}
private struct RateRow:View {
    @ObservedObject var lane:Player
    let rate:DeckSpeed
    let meeting:Convergence?
    let choose:()->Void
    @State private var hover=false
    @State private var pressedAt:TimeInterval?
    @GestureState private var touching=false
    @State private var temporary=false
    private var chosen:Bool{lane.speedTarget==rate}
    private var bpm:String{
        if (lane.leader ?? lane).freeCook{return ""}
        return (lane.bpm*rate.factor).formatted(.number.precision(.fractionLength(0...3)))+" BPM"
    }
    private var label:String{
        var text=bpm.isEmpty ? rate.label : rate.label+"，"+bpm
        if let c=meeting{text+="，同时起步后 A 走 "+String(c.barsA)+" 小节，B 走 "+String(c.barsB)+" 小节汇合"}
        return text
    }
    private func begin(){
        guard pressedAt==nil else{return}
        let stamp=ProcessInfo.processInfo.systemUptime
        pressedAt=stamp
        guard lane.playing else{return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.22){
            guard pressedAt==stamp,NSApp.isActive else{return}
            temporary=true
            lane.holdSpeed(rate,key:Player.speedPointer)
        }
    }
    private func finish(_ inside:Bool){
        guard pressedAt != nil else{return}
        pressedAt=nil
        if temporary{
            temporary=false
            lane.releaseSpeed(Player.speedPointer)
        }else if inside{choose()}
    }
    var body:some View{
        HStack(spacing:5){
            Image(systemName:"checkmark").font(.system(size:10,weight:.bold)).frame(width:12)
                .foregroundStyle(teal).opacity(chosen ? 1:0)
            Text(rate.label).font(.system(size:14,weight:.bold)).frame(width:42,alignment:.leading)
            Text(bpm).font(.system(size:12,weight:.medium)).foregroundStyle(ink.opacity(0.74))
            Spacer(minLength:2)
            if let c=meeting{
                Text("A "+String(c.barsA)).foregroundStyle(red)
                Text("·").foregroundStyle(ink.opacity(0.45))
                Text("B "+String(c.barsB)).foregroundStyle(teal)
            }
        }.font(.system(size:12,weight:.semibold)).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.85)
        .padding(.horizontal,7).frame(height:29)
        .background(teal.opacity(pressedAt != nil ? 0.21:hover ? 0.13:chosen ? 0.08:0),in:RoundedRectangle(cornerRadius:6))
        .contentShape(Rectangle())
        .onHover{hover=$0}
        .gesture(DragGesture(minimumDistance:0)
            .updating($touching){_,state,_ in state=true}
            .onChanged{_ in begin()}.onEnded{event in
            finish(abs(event.translation.height)<18 && abs(event.translation.width)<90)
        })
        .onChange(of:touching){_,down in if !down && temporary{finish(false)}}
        .onDisappear{finish(false)}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in finish(false)}
        .accessibilityElement(children:.ignore).accessibilityLabel(label)
        .accessibilityAddTraits(chosen ? [.isButton,.isSelected]:.isButton)
        .accessibilityAction{choose()}
    }
}
