import SwiftUI

struct ProjectButton: View {
    @ObservedObject var m: Player
    @State private var open = false
    private var id: Int { m.projects.selected }
    private var name: String {
        let text = m.projects.name(at: id)
        return text.isEmpty ? "未命名" : text
    }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 7) {
                Text(PlaybackProjects.numbers[id]).font(mono(12, .bold))
                    .frame(width: 23, height: 22)
                    .foregroundStyle(open ? ink : Color.white)
                    .background(open ? lime : teal, in: RoundedRectangle(cornerRadius: 5))
                Text(name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(open ? .white : ink)
            .padding(.horizontal, 9).frame(width: 135, height: 40)
            .background(open ? teal : ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!m.canUseProjects)
        .accessibilityLabel("工程 " + PlaybackProjects.numbers[id] + " " + name)
        .help(name + " · 保存、改名或切换播放工程")
        .popover(isPresented: $open) {
            ProjectShelf(m: m, index: id) { open = false }
                .preferredColorScheme(.light)
        }
    }
}

private struct ProjectShelf: View {
    @ObservedObject var m: Player
    @State var index: Int
    let close: () -> Void
    @State private var replacing = false
    @State private var restoring = false
    @State private var discarding = false
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var nameFocused: Bool
    private var choice: PlaybackProject? { m.projects.slots[index] }
    private var number: String { PlaybackProjects.numbers[index] }
    private var name: String { m.projects.name(at:index) }
    private var title: String { name.isEmpty ? "工程 " + number : number + " · " + name }
    private var cleaned: String? { PlaybackProjects.cleanName(draft) }
    private var invalid: Bool {
        cleaned == nil && (editing || !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
    }

    private func slot(_ id: Int) -> some View {
        let active = index == id
        let occupied = m.projects.slots[id] != nil
        let current = m.projects.selected == id
        let stored = m.projects.name(at:id)
        let label = occupied ? (stored.isEmpty ? "未命名" : stored) : "空位"
        let serial = PlaybackProjects.numbers[id]
        return Button {
            guard index != id else{return}
            nameFocused = false
            draft = ""
            index = id
        } label: {
            HStack(spacing: 6) {
                Text(serial).font(mono(12.5,.bold)).frame(width: 20)
                Text(label).font(.system(size:12.5,weight:occupied ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength:0)
                if current { Circle().fill(active ? lime : teal).frame(width: 6, height: 6) }
            }
            .padding(.horizontal,8).frame(maxWidth:.infinity).frame(height:31)
            .foregroundStyle(active ? .white : ink.opacity(occupied ? 1 : 0.48))
            .background(active ? teal : Color.white.opacity(occupied ? 0.9 : 0.35),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .accessibilityLabel("工程 " + serial + " " + label)
        .accessibilityValue(current ? "当前工程" : occupied ? "已保存" : "空位")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(occupied ? label + " · 点按预览" : "在 " + serial + " 保存当前双轨")
    }

    private func deck(_ item: ProjectTrack?, _ a: Bool) -> some View {
        HStack(spacing: 8) {
            Text(a ? "A" : "B").font(mono(12, .bold)).foregroundStyle(ink)
                .frame(width: 22, height: 21)
                .background((a ? red : teal).opacity(0.17), in: RoundedRectangle(cornerRadius: 5))
            Text(item.map { LibraryIndex.shared.name(for:$0,player:m) } ?? "未载入").font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if let cycle=item?.sequence,cycle.count>3 {
                Text("交替 · "+String(cycle.count)+" 小节").font(.system(size:11.5,weight:.semibold))
                    .foregroundStyle(teal).fixedSize().help(BarChoice.preview(cycle))
            }else{
                Text(item?.fraction ?? "").font(mono(12, .bold)).fixedSize()
            }
            if let item {
                Text(String(Int(item.gain))+"%").font(mono(11)).foregroundStyle(ink.opacity(0.62))
                    .frame(width: 34, alignment: .trailing)
            }
        }
    }

    private func finishName() {
        guard !invalid else{return}
        if editing {
            if m.renameProject(index,to:draft) { cancelName() }
        } else if choice == nil && m.ready { save() }
    }

    private func cancelName() {
        nameFocused=false
        editing=false
        draft=""
    }

    private var field: some View {
        TextField(editing ? "工程名称" : "工程名称（选填）", text:$draft)
            .textFieldStyle(.plain).font(.system(size:13,weight:.semibold))
            .padding(.horizontal,8).frame(height:28)
            .background(Color.white,in:RoundedRectangle(cornerRadius:5))
            .overlay {
                RoundedRectangle(cornerRadius:5).strokeBorder(invalid ? red:teal.opacity(nameFocused ? 0.7:0.2))
            }
            .accessibilityLabel("工程 " + number + " 名称")
            .focused($nameFocused)
            .onSubmit { finishName() }
            .onExitCommand { if editing { cancelName() } else { close() } }
            .onAppear { if editing { nameFocused=true } }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let item = choice {
                HStack(spacing:7) {
                    if editing { field }
                    else {
                        Text(title).font(.system(size: 13, weight: .bold)).lineLimit(1).help(title)
                        Button {
                            draft=name
                            editing=true
                        } label: {
                            HStack(spacing:3){
                                Image(systemName:"pencil")
                                Text("改名")
                            }.font(.system(size:12,weight:.semibold)).fixedSize()
                                .padding(.horizontal,7).frame(height:24)
                                .background(teal.opacity(0.08),in:RoundedRectangle(cornerRadius:5))
                                .foregroundStyle(teal)
                        }.accessibilityLabel("改名").help("只修改工程名，保留已保存的双轨设置")
                        Spacer(minLength:0)
                    }
                    Text(item.tempo + " BPM").font(mono(12, .bold)).foregroundStyle(teal).fixedSize()
                }.frame(height:28)
                deck(item.a, true)
                deck(item.b, false)
            } else {
                Text("工程 " + number + " · 空位").font(.system(size: 13, weight: .bold))
                field
                Text("保存双轨、调性、播放参数和 Quick Cook 音频。").font(.system(size: 12))
            }
        }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .background(.white.opacity(0.53), in: RoundedRectangle(cornerRadius: 8))
    }

    private func save() {
        guard !invalid else{return}
        if m.saveProject(index, name:choice == nil ? cleaned:nil) { close() }
    }

    private func action(_ title:String,primary:Bool,_ run:@escaping ()->Void)->some View{
        Button(action:run){
            Text(title).font(.system(size:12.5,weight:.bold))
                .frame(maxWidth:.infinity).frame(height:34)
                .foregroundStyle(primary ? .white:teal)
                .background(primary ? teal:teal.opacity(0.1),in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }
    }

    private var heading:some View {
        HStack {
            Text("工程").font(.system(size: 16, weight: .bold))
            Spacer()
            if !editing && index == 0 && (choice != .first || name != PlaybackProjects.firstName) {
                Button("还原"+PlaybackProjects.firstName) { restoring = true }
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(teal)
            }
            Button(action: close) { Image(systemName: "xmark.circle").font(.system(size: 16)) }
                .accessibilityLabel("关闭")
        }
    }
    private var actions:some View {
        HStack(spacing:8){
            if editing {
                action("取消",primary:false,cancelName)
                action("确认改名",primary:true,finishName).disabled(invalid)
            } else {
                action(choice == nil ? "存入 " + number : "保存当前到 " + number,primary:choice == nil){
                    if choice == nil { save() } else { replacing = true }
                }.disabled(!m.ready || invalid)
                if choice != nil {
                    action("载入 " + number,primary:true) {
                        if m.quickAudioEdited { discarding = true }
                        else { m.recallProject(index); close() }
                    }
                }
            }
        }
    }
    private var caption:String {
        if invalid {return "名称请用 1–24 个字符，不能全是空格。"}
        if editing {return "只改名称，保留播放设置。回车确认，Esc 取消。"}
        if m.hasUnisonRecording && (choice == nil || m.quickAudioEdited) {
            return "保存工程会一起保存齐奏原声，无需另存 WAV。"
        }
        if choice == nil { return "录音保存在这台 Mac 上，A/B 素材仍需原文件。" }
        if choice?.quickMix?.hasUnisonRecording == true {
            return "已含齐奏原声，载入时一起恢复。"
        }
        let key = choice?.quickAudio ?? ""
        return key.isEmpty ? "此工程没有 Quick Cook 音频，载入后素材层为空。" : "含 Quick Cook 音频，载入时一起恢复。"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:11){
            heading
            LazyVGrid(columns:[GridItem(.flexible(),spacing:6),GridItem(.flexible())],spacing:5) {
                ForEach(PlaybackProjects.numbers.indices,id:\.self) { id in slot(id) }
            }.disabled(editing)
            preview
            actions
            Text(caption).font(.system(size:11)).foregroundStyle(invalid ? red:ink.opacity(0.74))
        }
        .frame(width: 344).padding(16).background(paper).foregroundStyle(ink).buttonStyle(.plain)
        .alert("覆盖「" + title + "」？", isPresented: $replacing) {
            Button("取消", role: .cancel) {}
            Button("覆盖", role: .destructive) { save() }
        } message: { Text("双轨、调性、播放参数和 Quick Cook 录音都会被替换。工程名保留。") }
        .alert("Quick Cook 还有未保存的改动", isPresented: $discarding) {
            Button("取消", role: .cancel) {}
            Button("仍然载入", role: .destructive) { m.recallProject(index); close() }
        } message: { Text("载入会替换当前录音。要保留这次改动，请先把当前内容存入工程。") }
        .alert("还原「\(PlaybackProjects.firstName)」？", isPresented: $restoring) {
            Button("取消", role: .cancel) {}
            Button("还原并载入", role: .destructive) {
                m.recallProject(0, restoreFirst: true)
                close()
            }
        } message: { Text("工程 1 将恢复初始双轨设置和 163 BPM。该工程已存的 Quick Cook 音频和当前未保存的录音都会移除。") }
    }
}
