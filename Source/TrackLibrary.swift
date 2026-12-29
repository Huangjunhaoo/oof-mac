import SwiftUI
import AppKit

// A real resizable child window keeps the transport visible behind it and
// gives the search field its own keyboard focus, separate from the FX pads.
private final class LibraryPanel:NSWindow {
    override var canBecomeKey:Bool{true}
    override func cancelOperation(_ sender:Any?){close()}
    override func performKeyEquivalent(with event:NSEvent)->Bool{
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask)==[.command],
           event.charactersIgnoringModifiers=="w"{close();return true}
        return super.performKeyEquivalent(with:event)
    }
}

@MainActor final class GrooveWindow:NSObject,NSWindowDelegate {
    static let shared=GrooveWindow()
    // An inactive app may have neither mainWindow nor keyWindow. Keep
    // the deck as the owner even when focus has moved to a different app.
    weak var owner:NSWindow?
    private var panel:LibraryPanel?
    private let sizeKey="OOF.library.size"
    private var minimum:NSSize{NSSize(width:600,height:334)}
    private var saved:NSSize{
        let prefs=UserDefaults.standard
        let current=prefs.array(forKey:sizeKey) as? [Double]
        let prior=current != nil || Factory.isolatedTest ? nil : ["local.jiwan.OOF.v535","local.jiwan.OOF.v534","local.jiwan.OOF.v533","local.jiwan.OOF.v532","local.jiwan.OOF.v531","local.jiwan.OOF.v530","local.jiwan.OOF.v529","local.jiwan.OOF.v528","local.jiwan.OOF.v527","local.jiwan.OOF.v526","local.jiwan.OOF.v525","local.jiwan.OOF.v524","local.jiwan.OOF.v523","local.jiwan.OOF.v522","local.jiwan.OOF.v521","local.jiwan.OOF.v520","local.jiwan.OOF.v519","local.jiwan.OOF.v518","local.jiwan.OOF.v517","local.jiwan.OOF.v516","local.jiwan.OOF.v515","local.jiwan.OOF.v514","local.jiwan.OOF.v513","local.jiwan.OOF.v512","local.jiwan.OOF.v511","local.jiwan.OOF.v510","local.jiwan.OOF.v509","local.jiwan.OOF.v508","local.jiwan.OOF.v507","local.jiwan.OOF.v506","local.jiwan.OOF.v505","local.jiwan.OOF.v504","local.jiwan.OOF.v503","local.jiwan.OOF.v502","local.jiwan.OOF.v501","local.jiwan.OOF.v500","local.jiwan.OOF.v499","local.jiwan.OOF.v498","local.jiwan.OOF.v497","local.jiwan.OOF.v496","local.jiwan.OOF.v495","local.jiwan.OOF.v494","local.jiwan.OOF.v493","local.jiwan.OOF.v492","local.jiwan.OOF.v491","local.jiwan.OOF.v490","local.jiwan.OOF.v489","local.jiwan.OOF.v488","local.jiwan.OOF.v487","local.jiwan.OOF.v486","local.jiwan.OOF.v485","local.jiwan.OOF.v484","local.jiwan.OOF.v483","local.jiwan.OOF.v482","local.jiwan.OOF.v481","local.jiwan.OOF.v480","local.jiwan.OOF.v479","local.jiwan.OOF.v478","local.jiwan.OOF.v477","local.jiwan.OOF.v476","local.jiwan.OOF.v475","local.jiwan.OOF.v474","local.jiwan.OOF.v473","local.jiwan.OOF.v472","local.jiwan.OOF.v471","local.jiwan.OOF.v470","local.jiwan.OOF.v469","local.jiwan.OOF.v468","local.jiwan.OOF.v467","local.jiwan.OOF.v466","local.jiwan.OOF.v465","local.jiwan.OOF.v464","local.jiwan.OOF.v463","local.jiwan.OOF.v462","local.jiwan.OOF.v461","local.jiwan.OOF.v460","local.jiwan.OOF.v459","local.jiwan.OOF.v458","local.jiwan.OOF.v457","local.jiwan.OOF.v456","local.jiwan.OOF.v455","local.jiwan.OOF.v454","local.jiwan.OOF.v453","local.jiwan.OOF.v452","local.jiwan.OOF.v451","local.jiwan.OOF.v450","local.jiwan.OOF.v449","local.jiwan.OOF.v448","local.jiwan.OOF.v447","local.jiwan.OOF.share.v447","local.jiwan.OOF.v446","local.jiwan.OOF.v445"].lazy.compactMap{
            prefs.persistentDomain(forName:$0)?[self.sizeKey] as? [Double]
        }.first
        let dims=current ?? prior
        if let dims,dims.count==2,dims.allSatisfy({$0.isFinite && $0>0}){
            return NSSize(width:dims[0],height:dims[1])
        }
        return NSSize(width:760,height:552)
    }
    func show(_ model:Player,second:Bool){
        guard model.canSwitch else{return}
        close()
        guard let parent=owner ?? NSApp.mainWindow ?? NSApp.keyWindow else{return}
        let visible=parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? parent.frame
        let size=saved
        let width=min(max(minimum.width,size.width),visible.width-20)
        let height=min(max(minimum.height,size.height),visible.height-52)
        let rect=NSRect(x:0,y:0,width:width,height:height)
        let p=LibraryPanel(contentRect:rect,styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        panel=p
        p.delegate=self
        p.isReleasedWhenClosed=false
        p.title=second ? "B 轨律动库":"A 轨律动库"
        p.titlebarAppearsTransparent=true
        p.appearance=NSAppearance(named:.aqua)
        p.backgroundColor=NSColor(paper)
        p.isMovableByWindowBackground=false
        let root=TrackLibrary(m:model,second:second){[weak p] in p?.close()}
        let host=NSHostingView(rootView:root.preferredColorScheme(.light))
        host.sizingOptions=[]
        host.frame=rect
        host.autoresizingMask=[.width,.height]
        p.contentView=host
        p.contentMinSize=NSSize(width:min(minimum.width,width),height:min(minimum.height,height))
        p.setContentSize(rect.size)
        let w=p.frame.width,h=p.frame.height
        let x=min(visible.maxX-w,max(visible.minX,parent.frame.midX-w/2))
        let y=min(visible.maxY-h,max(visible.minY,parent.frame.midY-h/2))
        p.setFrameOrigin(NSPoint(x:floor(x),y:floor(y)))
        parent.addChildWindow(p,ordered:.above)
        p.makeKeyAndOrderFront(nil)
    }
    func close(){panel?.close()}
    func closeIfOutside(_ target:NSWindow?){
        if let panel,let target,target===panel.parent{panel.close()}
    }
    func rememberSize(){
        guard let panel else{return}
        let size=panel.contentRect(forFrameRect:panel.frame).size
        UserDefaults.standard.set([Double(size.width),Double(size.height)],forKey:sizeKey)
    }
    func windowWillClose(_ notification:Notification){
        guard let panel,let current=notification.object as? NSWindow,current===panel else{return}
        let parent=panel.parent
        rememberSize()
        parent?.removeChildWindow(panel)
        self.panel=nil
        if parent?.isVisible==true{parent?.makeKey()}
    }
}

// Native edges remain resizable. The larger corner target can also be
// dragged from inside the footer, preserving the window's top-left corner.
private struct ResizeGrip:NSViewRepresentable {
    final class Handle:NSView{
        private var start:NSPoint?
        private var frameAtStart=NSRect.zero
        override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
        override func resetCursorRects(){addCursorRect(bounds,cursor:.frameResize(position:.bottomRight,directions:.all))}
        override func draw(_ dirtyRect:NSRect){
            let lines=NSBezierPath()
            lines.lineCapStyle = .round
            lines.lineWidth=1.4
            let x=bounds.maxX-8,y=bounds.minY+8
            for n:CGFloat in [4,8,12] {
                lines.move(to:NSPoint(x:x-n,y:y))
                lines.line(to:NSPoint(x:x,y:y+n))
            }
            NSColor.labelColor.withAlphaComponent(0.38).setStroke()
            lines.stroke()
        }
        override func mouseDown(with event:NSEvent){
            guard let w=window else{return}
            start=w.convertPoint(toScreen:event.locationInWindow);frameAtStart=w.frame
        }
        override func mouseDragged(with event:NSEvent){
            guard let start,let w=window else{return}
            let at=w.convertPoint(toScreen:event.locationInWindow)
            let minFrame=w.frameRect(forContentRect:NSRect(origin:.zero,size:w.contentMinSize))
            let limit=w.screen?.visibleFrame ?? NSRect(x:0,y:0,width:8192,height:8192)
            let width=max(minFrame.width,min(limit.maxX-frameAtStart.minX,frameAtStart.width+at.x-start.x))
            let height=max(minFrame.height,min(frameAtStart.maxY-limit.minY,frameAtStart.height-at.y+start.y))
            w.setFrame(NSRect(x:frameAtStart.minX,y:frameAtStart.maxY-height,width:width,height:height),display:true)
        }
        override func mouseUp(with event:NSEvent){start=nil}
    }
    func makeNSView(context:Context)->Handle{
        let handle=Handle()
        handle.toolTip="拖动调整律动库大小"
        return handle
    }
    func updateNSView(_ view:Handle,context:Context){}
}

private struct TrackLibrary:View {
    let m:Player,second:Bool,close:()->Void
    private var index:LibraryIndex{LibraryIndex.shared}
    @State private var request:GrooveImportRequest?
    @State private var dropActive=false
    @State private var revision=0
    @State private var issue=""
    private func updateRows(){
        revision+=1
        m.objectWillChange.send()
    }
    private func review(_ urls:[URL]){
        var seen=Set<String>()
        let files=urls.filter{$0.isFileURL && seen.insert($0.standardizedFileURL.path).inserted}
        guard !files.isEmpty,request==nil else{return}
        typing=false
        request=GrooveImportRequest(files:files)
    }
    private func pickFiles(){
        let picker=NSOpenPanel()
        picker.allowedContentTypes=[.audio];picker.allowsMultipleSelection=true
        picker.prompt="分析律动"
        if picker.runModal() == .OK{review(picker.urls)}
    }
    private let selected:String?
    @State private var filter:LibraryFilter
    @State private var showingRegions=false
    @State private var hovered:String?
    @FocusState private var typing:Bool
    init(m:Player,second:Bool,close:@escaping ()->Void){
        self.m=m;self.second=second;self.close=close
        let lane=second ? m.layerB:m
        selected=lane.worldItem?.libraryID
        _filter=State(initialValue:lane.libraryFilter)
    }
    private var tint:Color{second ? teal:Color(red:0.70,green:0.23,blue:0.085)}
    private var lane:String{second ? "B":"A"}
    private func choose(_ entry:LibraryEntry){
        let p=second ? m.layerB:m
        guard m.canSwitch,!p.busy,!second || m.ready else{return}
        close()
        m.selectLibrary(entry,second:second,filter:filter)
    }
    private func reset(){
        filter=LibraryFilter()
    }
    private func tab(_ kind:GrooveCategory?)->some View {
        let active=filter.category==kind
        return Button{filter.category=kind}label:{
            Text(kind?.rawValue ?? "全部").font(.system(size:13,weight:.semibold))
                .foregroundStyle(active ? Color.white:ink.opacity(0.8))
                .fixedSize().padding(.horizontal,11).frame(height:30)
                .background(active ? tint:.clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.accessibilityAddTraits(active ? .isSelected:[])
    }
    private func toolbar(_ rows:[LibraryEntry])->some View {
        HStack(spacing:12){
            HStack(spacing:2){
                tab(nil)
                ForEach(index.categories,id:\.self){item in tab(item)}
            }.padding(3).background(ink.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
            Button{
                filter.meter = filter.meter=="奇数拍" ? "":"奇数拍"
            }label:{
                Text("奇数拍").font(.system(size:13,weight:.semibold)).fixedSize()
                    .foregroundStyle(filter.meter=="奇数拍" ? .white:tint)
                    .padding(.horizontal,11).frame(height:32)
                    .background(filter.meter=="奇数拍" ? tint:tint.opacity(0.08),in:RoundedRectangle(cornerRadius:7))
                    .contentShape(Rectangle())
            }.help("只看 5、7、9、11、13、15 拍，再点一次看全部拍号")
             .accessibilityAddTraits(filter.meter=="奇数拍" ? .isSelected:[])
            Spacer(minLength:0)
            HStack(spacing:6){
                TextField("搜索律动、地区或奏法",text:$filter.query)
                    .textFieldStyle(.plain).font(.system(size:13)).focused($typing)
                    .onSubmit{if let entry=rows.first{choose(entry)}}
                    .accessibilityLabel("搜索律动")
                if !filter.query.isEmpty{
                    Button("清除"){filter.query="";typing=true}.font(.system(size:12,weight:.medium)).foregroundStyle(tint)
                        .fixedSize().accessibilityLabel("清空搜索")
                }
            }.padding(.horizontal,11).frame(minWidth:170,maxWidth:320).frame(height:34)
                .background(.white.opacity(0.85),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(typing ? tint.opacity(0.65):ink.opacity(0.11),lineWidth:1))
        }.padding(.horizontal,18).frame(height:62)
    }
    // One click opens every available area. There are no nested submenus.
    private func place(_ value:String,area:Bool=false)->some View {
        let active=filter.region==value
        return Button{
            filter.region=value;showingRegions=false
        } label:{
            Text(value.isEmpty ? "全部地区":value)
                .font(.system(size:12.5,weight:area ? .bold:.medium))
                .lineLimit(1).foregroundStyle(active ? .white:area ? tint:ink)
                .frame(width:78,height:27)
                .background(active ? tint:area ? tint.opacity(0.07):.clear,in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
    }
    private var regionPicker:some View {
        ScrollView{
        VStack(alignment:.leading,spacing:7){
            place("",area:true)
            ForEach(index.areas){area in
                Divider()
                HStack(alignment:.top,spacing:10){
                    place(area.id,area:true)
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(78),spacing:5),count:4),alignment:.leading,spacing:3){
                        ForEach(area.places,id:\.self){name in place(name)}
                    }.frame(width:327)
                }
            }
        }.frame(width:415,alignment:.leading).padding(14)
        }.frame(width:450,height:420)
         .background(paper).preferredColorScheme(.light)
    }
    private var regionMenu:some View {
        Button{showingRegions.toggle()}label:{
            HStack(spacing:5){
                Text(filter.region.isEmpty ? "全部地区":filter.region)
                Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
            }.font(.system(size:12,weight:.semibold))
             .foregroundStyle(filter.region.isEmpty ? ink.opacity(0.7):tint)
             .frame(width:104,height:26)
             .background(filter.region.isEmpty ? .clear:tint.opacity(0.10),in:RoundedRectangle(cornerRadius:6))
             .contentShape(Rectangle())
        }.accessibilityLabel("按地区筛选").accessibilityValue(filter.region.isEmpty ? "全部地区":filter.region)
         .help("选择大区或具体地区，按律动风格和乐器传统归类")
         .popover(isPresented:$showingRegions,arrowEdge:.bottom){regionPicker}
    }
    private var meterMenu:some View {
        Menu{
            Button("全部拍号"){filter.meter=""}
            Divider()
            ForEach(index.meters,id:\.self){value in Button(value){filter.meter=value}}
        }label:{
            HStack(spacing:4){
                Text(filter.meter.isEmpty ? "全部拍号":filter.meter=="奇数拍" ? "选拍号":filter.meter)
                Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
            }.font(.system(size:12,weight:.semibold))
             .foregroundStyle(filter.meter.isEmpty ? ink.opacity(0.7):tint)
             .frame(width:92,height:26).background(filter.meter.isEmpty ? .clear:tint.opacity(0.10),in:RoundedRectangle(cornerRadius:6))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
         .accessibilityLabel("按拍号筛选").accessibilityValue(filter.meter.isEmpty ? "全部拍号":filter.meter)
    }
    private var columns:some View {
        HStack(spacing:14){
            Text("名称").frame(maxWidth:.infinity,alignment:.leading)
            regionMenu
            meterMenu
            Button{filter.order=filter.order.next}label:{
                HStack(spacing:4){
                    Text("BPM")
                    Image(systemName:filter.order == .normal ? "arrow.up.arrow.down":filter.order == .slow ? "arrow.up":"arrow.down")
                        .font(.system(size:10,weight:.semibold))
                }.foregroundStyle(filter.order == .normal ? ink.opacity(0.7):tint)
                  .frame(width:78,height:26,alignment:.trailing).contentShape(Rectangle())
            }.accessibilityLabel("按 BPM 排序").accessibilityValue(filter.order == .normal ? "原顺序":filter.order == .slow ? "从慢到快":"从快到慢")
             .help("按速度升序、降序或恢复原顺序")
        }.font(.system(size:12,weight:.semibold)).foregroundStyle(ink.opacity(0.65))
         .padding(.horizontal,30).frame(height:35)
    }
    private func row(_ entry:LibraryEntry)->some View{
        let current=selected==entry.id
        return Button{choose(entry)}label:{
            HStack(spacing:14){
                HStack(spacing:9) {
                    Text(entry.name).font(.system(size:14,weight:current ? .bold:.medium))
                        .lineLimit(1).truncationMode(.tail)
                    if let technique=entry.note {
                        Text(technique).font(.system(size:12,weight:.medium))
                            .foregroundStyle(ink.opacity(0.64)).lineLimit(1).frame(maxWidth:112,alignment:.leading)
                    }
                    if !entry.grouping.isEmpty {
                        Text("改拍").font(.system(size:11,weight:.medium)).fixedSize()
                            .foregroundStyle(ink.opacity(0.65))
                        Spacer(minLength:0)
                        Text(entry.grouping).font(mono(11,.medium))
                            .foregroundStyle(tint.opacity(0.85)).fixedSize()
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                Text(entry.region).font(.system(size:12.5,weight:.medium)).lineLimit(1)
                    .foregroundStyle(current ? tint:ink.opacity(0.65)).frame(width:104)
                Text(entry.meter).font(mono(12.5,.medium)).frame(width:92)
                Text(entry.tempo).font(mono(13,.medium)).frame(width:78,alignment:.trailing)
            }.padding(.horizontal,14).frame(height:36)
             .foregroundStyle(current ? tint:ink)
             .background(current ? tint.opacity(0.11):hovered==entry.id ? ink.opacity(0.055):Color.clear,
                         in:RoundedRectangle(cornerRadius:6))
             .overlay(alignment:.leading){
                if current{Capsule().fill(tint).frame(width:3,height:20)}
             }.contentShape(Rectangle())
        }.help(entry.help).accessibilityLabel(entry.spokenLabel)
         .contextMenu{
            if let u=entry.groove.userInfo{
                Button("编辑资料"){review([u.url])}
                Button("移出律动库，保留文件"){
                    do{try UserGrooves.remove(u.id);updateRows()}
                    catch{issue=error.localizedDescription}
                }
            }
         }
         .accessibilityAddTraits(current ? .isSelected:[])
         .onHover{inside in if inside{hovered=entry.id}else if hovered==entry.id{hovered=nil}}
    }
    private var listID:String {
        let parts=[String(revision),String(filter.mine),filter.category?.rawValue ?? "",filter.region,
                   filter.query,filter.meter,String(filter.order.rawValue)]
        return parts.joined(separator:"/")
    }
    private func list(_ rows:[LibraryEntry])->some View {
        Group{
            if rows.isEmpty{
                VStack(spacing:12){
                    Text("没有符合条件的律动").font(.system(size:14,weight:.medium)).foregroundStyle(ink.opacity(0.65))
                    Button("清除筛选",action:reset).font(.system(size:13,weight:.bold)).foregroundStyle(tint)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                ScrollViewReader{scroll in
                    ScrollView{
                        LazyVStack(spacing:1){
                            ForEach(rows){entry in row(entry).id(entry.id)}
                        }.padding(.horizontal,16).padding(.vertical,6)
                    }
                    .onAppear{
                        if let selected,filter == (second ? m.layerB:m).libraryFilter{
                            scroll.scrollTo(selected,anchor:.center)
                        }
                    }
                }.id(listID)
            }
        }.background(Color.white.opacity(0.82))
    }
    private func footer(_ count:Int)->some View{
        HStack(spacing:10){
            Button(action:pickFiles){
                Label("导入",systemImage:"plus").foregroundStyle(tint)
                    .font(.system(size:12.5,weight:.bold)).padding(.horizontal,9).frame(height:25)
                    .background(tint.opacity(0.10),in:RoundedRectangle(cornerRadius:6))
                    .contentShape(Rectangle())
            }.help("选择或拖入鼓循环，检查速度和拍号后加入律动库。")
             .accessibilityLabel("导入律动")
            Button{
                filter=LibraryFilter(mine:!filter.mine)
            }label:{
                Text("我的").foregroundStyle(filter.mine ? Color.white:tint)
                    .padding(.horizontal,10).frame(height:25)
                    .background(filter.mine ? tint:tint.opacity(0.07),in:RoundedRectangle(cornerRadius:6))
                    .contentShape(Rectangle())
            }.accessibilityAddTraits(filter.mine ? .isSelected:[]).help("查看自己导入的律动。右键可修改资料或移出。")
            Text("\(count) 项").monospacedDigit().foregroundStyle(ink.opacity(0.65))
            if filter != LibraryFilter(){
                Button("重置筛选",action:reset).foregroundStyle(tint)
            }
            Spacer()
            if second,m.secondPlayer?.ready==true{
                Button("清空 B 轨"){
                    guard m.canSwitch else{return}
                    close();m.clearSecondary()
                }.foregroundStyle(teal)
            }
            ResizeGrip().frame(width:28,height:28)
        }.font(.system(size:12,weight:.medium)).padding(.leading,22).frame(height:36)
    }
    var body:some View{
        let rows=filter.rows
        VStack(spacing:0){
            toolbar(rows)
            columns.background(.white.opacity(0.38))
            Divider()
            list(rows).frame(maxWidth:.infinity,maxHeight:.infinity)
            Divider()
            footer(rows.count)
        }.foregroundStyle(ink).background(paper).buttonStyle(.plain)
         .overlay{if dropActive {
             RoundedRectangle(cornerRadius:10).strokeBorder(tint,lineWidth:3).allowsHitTesting(false)
         }}
         .dropDestination(for:URL.self){urls,_ in
             guard request==nil,!urls.isEmpty else{return false}
             review(urls);return true
         }isTargeted:{dropActive=$0}
         .sheet(item:$request){current in
             GrooveImportView(request:current,tint:tint){
                 filter=LibraryFilter(mine:true);updateRows()
             }.buttonStyle(.automatic).preferredColorScheme(.light)
         }
         .alert("律动库",isPresented:Binding(get:{!issue.isEmpty},set:{if !$0{issue=""}})){
             Button("好"){issue=""}
         }message:{Text(issue)}
         .onExitCommand{if showingRegions{showingRegions=false}else if !filter.query.isEmpty{filter.query=""}else{close()}}
    }
}
