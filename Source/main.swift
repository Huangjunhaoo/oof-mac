import Foundation
import SwiftUI
import AppKit
import AVFoundation
// Command-line verification of the installed payload. This path does not
// instantiate NSApplication, open audio devices or write user preferences.
if CommandLine.arguments.contains("--verify-package"){
    guard let root=Bundle.main.resourceURL,
          Bundle.main.url(forResource:"OOF-快速上手",withExtension:"pdf") != nil,
          let data=FXBank.bundledData(),let bank=FXBank.readPacked(data),
          LocalRoom.shared != nil else{print("Cannot read the bundled tone bank or convolution filters");exit(1)}
    let tones=bank.saved.joined().filter{!$0.isEmpty}.count
    let drums=World.fieldIDs.map{"NativeOdd/"+String($0)+".wav"} +
        ["792544_1_16_1742","792544_2_32_1661","792544_3_64_1743","792544_4_16_842","792545_1_16_1547","792545_2_32_1690","792545_3_64_1687"].map{"Lion/"+$0+".wav"}
    guard tones>=FXKind.presetEffects.reduce(0,{$0+$1.factory.count}),drums.allSatisfy({file in
        let source=root.appendingPathComponent(file)
        guard let track=try? AVAudioFile(forReading:source) else{return false}
        return track.length>0 && track.processingFormat.sampleRate==48000
    }) else{print("Incomplete sound library");exit(1)}
    print("PASS: bundled sounds",tones,"recordings",drums.count,"room kernels",2)
    exit(0)
}
let app=NSApplication.shared
let snapshot=CommandLine.arguments.contains("--snapshot")
app.setActivationPolicy(snapshot ? .accessory:.regular)
let model=Player()
// Optional offline UI fixture. No audio device or capture session.
if snapshot && CommandLine.arguments.contains("--long-labels"){
    if let source=World.direct.first {
        let bank=Bank.read([source.url])
        model.install(bank,Pool(bank.files,.auto),.auto,true)
    }
    model.meter = .fifteen
    model.setFeel("Swing Waltz · 3/4")
}
let view=NSHostingView(rootView:Face(m:model).preferredColorScheme(.light))
let size=view.fittingSize
let window=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
window.title="OOF!"
window.autorecalculatesKeyViewLoop=false
window.appearance=NSAppearance(named:.aqua)
// Keep the performance view alive while opening the inspector.
let deck=NSView(frame:NSRect(origin:.zero,size:size))
view.sizingOptions=[]
view.frame=deck.bounds;view.autoresizingMask=[]
deck.addSubview(view)
window.contentView=deck
MainActor.assumeIsolated { GrooveWindow.shared.owner=window }
window.isReleasedWhenClosed=false
window.center()
if snapshot{
    if CommandLine.arguments.contains("--factory") || CommandLine.arguments.contains("--pair"){
        model.restoreFactory()
        let until=Date().addingTimeInterval(6)
        while model.busy && Date()<until {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
        precondition(model.ready && !model.playing && !model.followListening)
        if CommandLine.arguments.contains("--pair"),let item=World.latin.first {
            model.layerB.choose(item)
            while model.busy && Date()<until {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
            precondition(model.layerB.ready && !model.playing && !model.followListening)
            model.layerB.values=[75,14,27,12]
            if CommandLine.arguments.contains("--split") {
                model.pitchLinked=false;model.meterLinked=false
                model.layerB.setPitch(-3);model.layerB.meter = .seven8
            }
        }
        if CommandLine.arguments.contains("--cuts"){
            model.showDJ=true;model.layerB.showDJ=true
            model.dj=DeckFilter(lowCut:248,highCut:235,q:24)
            model.dj.boom=35
            model.layerB.dj=DeckFilter()
        }
        model.inspector=2
    }
    // Render the waiting state for visual regression without permission,
    // live input or an output device.
    let args=Set(CommandLine.arguments)
    if args.contains("--speed-labels"){
        model.speed = .threeQuarter
        model.layerB.speed = .oneAndQuarter
    }
    // Offline layout check for both the ten-key inspector and long preset labels.
    let hPanel=args.contains("--resonate-panel")
    if hPanel || args.contains("--morph-panel"){
        model.fxPage = hPanel ? .resonate:.morph
        model.scatterMode=1
        if hPanel {
            if model.ready{model.fxEdge(11,true)}
        }else if model.ready{
            model.fxDigit(28,true);model.fxEdge(2,true)
            model.fxEdge(4,true);model.fxEdge(9,true);model.fxDigit(29,true)
        }
        let panel=NSHostingView(rootView:PanelRoot(m:model,selection:SoundSelection()).preferredColorScheme(.light))
        panel.frame=NSRect(x:0,y:0,width:362,height:622)
        panel.layoutSubtreeIfNeeded()
        let png=panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
        panel.cacheDisplay(in:panel.bounds,to:png)
        try! png.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:hPanel ? "resonate.png":"morph.png"))
    }
    let waiting = !args.isDisjoint(with:["--waiting-dub","--waiting-voice","--waiting-phrase"])
    if waiting || !args.isDisjoint(with:["--small-page","--phrase-page","--phrase-preview","--unison-page"]){
        let isDub=args.contains("--waiting-dub") || args.contains("--small-page")
        let phrase=args.contains("--waiting-phrase") || args.contains("--phrase-page") || args.contains("--phrase-preview")
        model.cookPage = isDub ? .small:phrase ? .phrase:.unison
        if args.contains("--phrase-preview"),let sample=model.bank.files.first(where:{$0.duration<=MicCapture.maximum}){
            model.acceptPhrase(sample,bars:2)
        }
        if waiting{
            model.phraseCapturing=phrase
            model.dubArmed=isDub;model.followListening=isDub
            model.cooking=isDub ? .idle:.listening
            model.recordWaiting=true
            model.recordingBPM=model.bpm
            model.playing=true
            model.pulse=8
        }
        let panel=NSHostingView(rootView:CookPanel(m:model).preferredColorScheme(.light))
        panel.frame=NSRect(x:0,y:0,width:362,height:622)
        panel.layoutSubtreeIfNeeded()
        let png=panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
        panel.cacheDisplay(in:panel.bounds,to:png)
        try! png.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"waiting.png"))
    }
    if CommandLine.arguments.contains("--guide"){
        model.inspector=3
        for i in GuidePanel.titles.indices{
            model.guideStep=i
            let panel=NSHostingView(rootView:GuidePanel(m:model).preferredColorScheme(.light))
            panel.frame=NSRect(x:0,y:0,width:362,height:622)
            panel.layoutSubtreeIfNeeded()
            let png=panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
            panel.cacheDisplay(in:panel.bounds,to:png)
            try! png.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"guide\(i).png"))
        }
        model.guideStep=0
    }
    view.layoutSubtreeIfNeeded()
    let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
    view.cacheDisplay(in:view.bounds,to:rep)
    try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"screen.png"))
    print(size)
    exit(0)
}
// Both tools occupy the same host. Switching between them must not resize
// the window, replace Face, or interrupt the current performance.
struct InspectorContent:View {
    @ObservedObject var m:Player
    let selection:SoundSelection
    var body:some View {
        Group{
            if m.inspector==1{PanelRoot(m:m,selection:selection)}
            else if m.inspector==2{CookPanel(m:m)}
            else if m.inspector==3{GuidePanel(m:m)}
        }.frame(width:362,height:622).frame(maxHeight:.infinity).background(m.inspector==2 ? cookPaper:paper)
    }
}
let selection=SoundSelection()
let inspectorKey="OOF.inspector.0.5.36"
let compactWidth=window.frame.width
let inspectorWidth:CGFloat=362
let inspectorView=NSHostingView(rootView:InspectorContent(m:model,selection:selection)
    .overlay(alignment:.leading){Rectangle().fill(ink.opacity(0.14)).frame(width:1).allowsHitTesting(false)}.preferredColorScheme(.light))
inspectorView.sizingOptions=[]
inspectorView.autoresizingMask=[]
var soundEditor:SoundPanelWindow?
var homeX:CGFloat=0
var inspectorScreen:NSRect?{window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame}
var canDock:Bool{(inspectorScreen?.width ?? 0)>=compactWidth+inspectorWidth}
func selectInspector(_ kind:Int){
    if kind != 2{model.setInputMonitor(0);model.endDubAudition()}
    if model.inspector==3 && kind != 3{model.guidePaused=kind != 0}
    model.inspector=kind
    if kind != 3{UserDefaults.standard.set(kind,forKey:inspectorKey)}
}
func hideInspector(){
    if inspectorView.superview === deck{
        inspectorView.removeFromSuperview()
        var frame=window.frame
        frame.size.width=compactWidth
        frame.origin.x+=homeX
        if let screen=inspectorScreen{
            frame.origin.x=min(screen.maxX-frame.width,max(screen.minX,frame.minX))
        }
        homeX=0
        window.setFrame(frame,display:true)
    }else{
        soundEditor?.orderOut(nil)
        soundEditor?.contentView=nil
    }
    selectInspector(0)
}
func showInspector(_ kind:Int,openOnly:Bool){
    let title=kind==3 ? "新手教程":kind==1 ? "效果设置":"Quick Cook"
    if model.inspector != 0{
        if model.inspector==kind && !openOnly{hideInspector();return}
        if model.inspector != kind{selectInspector(kind)}
        if inspectorView.superview !== deck{
            soundEditor?.title=title
            soundEditor?.orderFront(nil)
        }
        return
    }
    selectInspector(kind)
    if let screen=inspectorScreen,canDock{
        var frame=window.frame
        let oldX=frame.minX
        frame.size.width=compactWidth+inspectorWidth
        frame.origin.x=min(screen.maxX-frame.width,max(screen.minX,oldX))
        window.setFrame(frame,display:true)
        // Retain only the displacement needed to fit on this screen. A user
        // drag while expanded is preserved when the inspector closes.
        homeX=oldX-window.frame.minX
        inspectorView.frame=NSRect(x:size.width,y:0,width:inspectorWidth,height:size.height)
        deck.addSubview(inspectorView)
        return
    }
    let bounds=NSRect(x:0,y:0,width:inspectorWidth,height:622)
    if soundEditor==nil {
        let panel=SoundPanelWindow(contentRect:bounds,
              styleMask:[.titled,.closable,.nonactivatingPanel,.utilityWindow],
              backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false;panel.isFloatingPanel=true
        panel.appearance=NSAppearance(named:.aqua)
        panel.becomesKeyOnlyIfNeeded=true;panel.hidesOnDeactivate=true
        soundEditor=panel
    }
    guard let panel=soundEditor else{return}
    panel.title=title
    inspectorView.frame=bounds
    panel.contentView=inspectorView
    if let screen=inspectorScreen{
        let f=window.frame,width=panel.frame.width,gap:CGFloat=10
        let rightX=f.maxX+gap,leftX=f.minX-gap-width
        // When neither side fits, keep the upper-right launcher and Blend reachable.
        let x=rightX+width<=screen.maxX ? rightX:max(screen.minX,leftX)
        panel.setFrameTopLeftPoint(NSPoint(x:x,y:min(screen.maxY,max(f.maxY,screen.minY+panel.frame.height))))
    }
    panel.orderFront(nil)
}
func dismissGuide(){
    guard model.inspector==3 else{return}
    let back=model.guideReturn
    if back==1 || back==2{showInspector(back,openOnly:true)}else{hideInspector()}
    model.guidePaused=false
    model.guideStep=0
}
func showGuide(){
    guard model.cooking == .idle && !model.dubArmed else{return}
    if model.inspector==3{dismissGuide();return}
    if !model.guidePaused{model.guideStep=0}
    model.guideReturn=model.inspector
    model.guidePaused=false
    showInspector(3,openOnly:true)
}
func showSoundPanel(openOnly:Bool=false){showInspector(1,openOnly:openOnly)}
func showCookPanel(openOnly:Bool=false){showInspector(2,openOnly:openOnly)}
// The floating panel's system close button bypasses the SwiftUI buttons.
let inspectorClose=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:nil,queue:.main){note in
    guard let panel=note.object as? SoundPanelWindow,panel === soundEditor,
          panel.contentView === inspectorView else{return}
    panel.contentView=nil
    selectInspector(0)
}
let bar=NSMenu()
let main=NSMenuItem();bar.addItem(main)
let menu=NSMenu();main.submenu=menu
menu.addItem(withTitle:"隐藏 OOF!",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
menu.addItem(withTitle:"退出 OOF!",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
// Give project-name fields in popovers native text editing shortcuts.
// Performance letter keys remain scoped to the deck window.
let editItem=NSMenuItem()
bar.addItem(editItem)
let editMenu=NSMenu(title:"编辑")
editItem.submenu=editMenu
editMenu.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
editMenu.addItem(withTitle:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
editMenu.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
editMenu.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
app.mainMenu=bar
let close=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main){_ in
    model.cancelCook(resume:false);model.stop();app.terminate(nil)
}
let saveOnExit=NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main){_ in
    MainActor.assumeIsolated { GrooveWindow.shared.rememberSize() }
    model.setInputMonitor(0);model.cancelCook(resume:false);model.persist();model.stop()
}
let mini=NotificationCenter.default.addObserver(forName:NSWindow.willMiniaturizeNotification,object:window,queue:.main){_ in
    MainActor.assumeIsolated { GrooveWindow.shared.close() }
    model.setInputMonitor(0);model.endDubAudition();model.setFollow(0,discard:true);model.cancelCook(resume:false)
}
let hidden=NotificationCenter.default.addObserver(forName:NSApplication.didHideNotification,object:nil,queue:.main){_ in
    model.setInputMonitor(0)
}
// Only release a keyboard gesture that actually started on the deck.
// A matching letter typed in a field (or used with Command) must not
// end a mouse audition. AppKit's menu tracking loop can swallow key-up
// without changing the key window, including for right-click tone menus.
private final class PerformanceKeys {
    var pressed=Set<UInt16>()
    let pads:[UInt16:Int]=[5:7,32:10,1:6,8:9,9:8,3:5,2:4,14:2,6:11]
    func interrupt(_ player:Player){
        pressed.removeAll()
        player.releaseMomentary()
    }
}
private let performanceKeys=PerformanceKeys()
let released=NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main){_ in
    performanceKeys.interrupt(model)
}
let menuTracking=NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main){_ in
    if !performanceKeys.pressed.isEmpty || !model.fxDigits.isEmpty || model.speedBorrowed || model.secondPlayer?.speedBorrowed==true {
        performanceKeys.interrupt(model)
    }
}
func finishTempo(){
    if model.editBPM {window.makeFirstResponder(nil)}
}
// Mouse events must never reach keyCode or isARepeat. AppKit raises an
// exception before dispatching the click if we ask for keyboard-only data.
let mouse=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged,.leftMouseUp]){e in
    if e.type == .leftMouseDown { MainActor.assumeIsolated { GrooveWindow.shared.closeIfOutside(e.window) } }
    guard window.isKeyWindow, e.window === window else{return e}
    if TempoField.route(e){return nil}
    if e.type == .leftMouseDown, model.editBPM, let tv=window.firstResponder as? NSTextView,
       !tv.bounds.contains(tv.convert(e.locationInWindow,from:nil)){finishTempo()}
    return e
}
let keys=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]){e in
    guard window.isKeyWindow else{return e}
    if let w=e.window, w !== window && w !== soundEditor{return e}
    if e.type == .keyUp {
        // A user can focus BPM or a name field before letting go.
        if model.speedKey(e.keyCode,false){return nil}
        if model.fxDigit(e.keyCode,false){return nil}
        guard performanceKeys.pressed.remove(e.keyCode) != nil else{return e}
        if let pad=performanceKeys.pads[e.keyCode]{model.fxEdge(pad,false)}
        else if e.keyCode==0{model.original(false)}
        return nil
    }
    if model.editBPM || window.firstResponder is NSTextView {
        if e.type == .keyDown && e.modifierFlags.contains(.command) {
            switch e.keyCode{
            case 0:NSApp.sendAction(#selector(NSText.selectAll(_:)),to:nil,from:nil)
            case 8:NSApp.sendAction(#selector(NSText.copy(_:)),to:nil,from:nil)
            case 9:NSApp.sendAction(#selector(NSText.paste(_:)),to:nil,from:nil)
            case 7:NSApp.sendAction(#selector(NSText.cut(_:)),to:nil,from:nil)
            default:return e
            }
            return nil
        }
        return e
    }
    if e.type == .keyDown && e.keyCode==53 && model.auditionAddress != nil{
        model.endDubAudition();return nil
    }
    if model.cooking != .idle && e.type == .keyDown && e.modifierFlags.intersection([.command,.control,.option]).isEmpty {
        if e.type == .keyDown && !e.isARepeat {
            if e.keyCode==53 {model.cancelCook()}
            if e.keyCode==49 && model.cooking == .listening {model.finishCook()}
        }
        return nil
    }
    if e.type == .keyDown && e.keyCode==53 && (model.followAmount>0 || model.dubArmed) && !model.editBPM{
        model.setFollow(0,discard:true);return nil
    }
    if e.type == .keyDown && e.keyCode==53 && model.inspector==3{
        dismissGuide();return nil
    }
    if e.modifierFlags.contains(.command) && (model.cooking != .idle || model.dubArmed) && (e.keyCode==31 || e.keyCode==1){return nil}
    if e.modifierFlags.contains(.command) && e.keyCode==31{if !e.isARepeat {model.selectTrackFile(second:model.editB)};return nil}
    if e.modifierFlags.contains(.command) && e.keyCode==1{if !e.isARepeat {model.export()};return nil}
    if e.modifierFlags.intersection([.command,.control,.option,.shift]) == .option,
       let slot=FXDigit.codes[e.keyCode],slot<6,model.playing {
        if !e.isARepeat{model.speedKey(e.keyCode,true)}
        return nil
    }
    guard e.modifierFlags.intersection([.command,.control,.option]).isEmpty else{return e}
    if FXDigit.codes[e.keyCode] != nil{
        if e.isARepeat{return model.fxDigits.contains(where:{$0.code==e.keyCode}) ? nil:e}
        return model.fxDigit(e.keyCode,true) ? nil:e
    }
    if let pad=performanceKeys.pads[e.keyCode]{
        if !e.isARepeat && performanceKeys.pressed.insert(e.keyCode).inserted{
            model.fxEdge(pad,true,shift:e.modifierFlags.contains(.shift))
        }
        return nil
    }
    guard [49,12,15,0,123,124].contains(e.keyCode) else{return e}
    if !e.isARepeat {
        switch e.keyCode{
        case 0:
            if !model.compare && model.anyLoop {
                performanceKeys.pressed.insert(e.keyCode)
                model.original(true)
            }
        case 49:if !model.busy || model.playing{model.toggle()}
        case 12:model.act(0)
        case 123:model.stepSelected(-1)
        case 124:model.stepSelected(1)
        case 15:if !model.dubArmed{model.act(3)}
        default:break
        }
    }
    return nil
}
let guideKey="OOF.guide.seen.1"
func newToOOF(_ prefs:UserDefaults)->Bool{
    [guideKey,inspectorKey,"OOFSessionV536",PlaybackProjects.key].allSatisfy{prefs.object(forKey:$0)==nil}
}
let firstVisit=newToOOF(.standard)
model.reopen()
// Restoring a panel is a view-only action. It never requests microphone access.
let savedInspector:Int? = {
    if let value=UserDefaults.standard.object(forKey:inspectorKey) as? Int{return value}
    guard Factory.canMigrate(.standard) else{return nil}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v535")?["OOF.inspector.0.5.35"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v534")?["OOF.inspector.0.5.34"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v533")?["OOF.inspector.0.5.33"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v532")?["OOF.inspector.0.5.32"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v531")?["OOF.inspector.0.5.31"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v530")?["OOF.inspector.0.5.30"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v529")?["OOF.inspector.0.5.29"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v528")?["OOF.inspector.0.5.28"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v527")?["OOF.inspector.0.5.27"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v526")?["OOF.inspector.0.5.26"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v525")?["OOF.inspector.0.5.25"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v524")?["OOF.inspector.0.5.24"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v523")?["OOF.inspector.0.5.23"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v522")?["OOF.inspector.0.5.22"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v521")?["OOF.inspector.0.5.21"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v520")?["OOF.inspector.0.5.20"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v519")?["OOF.inspector.0.5.19"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v518")?["OOF.inspector.0.5.18"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v517")?["OOF.inspector.0.5.17"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v516")?["OOF.inspector.0.5.16"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v515")?["OOF.inspector.0.5.15"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v514")?["OOF.inspector.0.5.14"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v513")?["OOF.inspector.0.5.13"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v512")?["OOF.inspector.0.5.12"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v511")?["OOF.inspector.0.5.11"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v510")?["OOF.inspector.0.5.10"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v509")?["OOF.inspector.0.5.9"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v508")?["OOF.inspector.0.5.8"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v507")?["OOF.inspector.0.5.7"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v506")?["OOF.inspector.0.5.6"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v505")?["OOF.inspector.0.5.5"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v504")?["OOF.inspector.0.5.4"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v503")?["OOF.inspector.0.5.3"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v502")?["OOF.inspector.0.5.2"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v501")?["OOF.inspector.0.5.1"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v500")?["OOF.inspector.0.5.0"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v499")?["OOF.inspector.0.4.99"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v498")?["OOF.inspector.0.4.98"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v497")?["OOF.inspector.0.4.97"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v496")?["OOF.inspector.0.4.96"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v495")?["OOF.inspector.0.4.95"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v494")?["OOF.inspector.0.4.94"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v493")?["OOF.inspector.0.4.93"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v492")?["OOF.inspector.0.4.92"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v491")?["OOF.inspector.0.4.91"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v490")?["OOF.inspector.0.4.90"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v489")?["OOF.inspector.0.4.89"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v488")?["OOF.inspector.0.4.88"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v487")?["OOF.inspector.0.4.87"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v486")?["OOF.inspector.0.4.86"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v485")?["OOF.inspector.0.4.85"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v484")?["OOF.inspector.0.4.84"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v483")?["OOF.inspector.0.4.83"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v482")?["OOF.inspector.0.4.82"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v481")?["OOF.inspector.0.4.81"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v480")?["OOF.inspector.0.4.80"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v479")?["OOF.inspector.0.4.79"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v478")?["OOF.inspector.0.4.78"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v477")?["OOF.inspector.0.4.77"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v476")?["OOF.inspector.0.4.76"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v475")?["OOF.inspector.0.4.75"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v474")?["OOF.inspector.0.4.74"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v473")?["OOF.inspector.0.4.73"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v472")?["OOF.inspector.0.4.72"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v471")?["OOF.inspector.0.4.71"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v470")?["OOF.inspector.0.4.70"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v469")?["OOF.inspector.0.4.69"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v468")?["OOF.inspector.0.4.68"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v467")?["OOF.inspector.0.4.67"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v466")?["OOF.inspector.0.4.66"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v465")?["OOF.inspector.0.4.65"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v464")?["OOF.inspector.0.4.64"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v463")?["OOF.inspector.0.4.63"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v462")?["OOF.inspector.0.4.62"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v461")?["OOF.inspector.0.4.61"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v460")?["OOF.inspector.0.4.60"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v459")?["OOF.inspector.0.4.59"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v458")?["OOF.inspector.0.4.58"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v457")?["OOF.inspector.0.4.57"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v456")?["OOF.inspector.0.4.56"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v455")?["OOF.inspector.0.4.55"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v454")?["OOF.inspector.0.4.54"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v453")?["OOF.inspector.0.4.53"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v452")?["OOF.inspector.0.4.52"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v451")?["OOF.inspector.0.4.51"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v450")?["OOF.inspector.0.4.50"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v449")?["OOF.inspector.0.4.49"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v448")?["OOF.inspector.0.4.48"] as? Int{return n}
    for domain in ["local.jiwan.OOF.v447","local.jiwan.OOF.share.v447"] {
        if let n=UserDefaults.standard.persistentDomain(forName:domain)?["OOF.inspector.0.4.47"] as? Int{return n}
    }
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v446")?["OOF.inspector.0.4.46"] as? Int{return n}
    if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v445")?["OOF.inspector.0.4.45"] as? Int{return n}
    for v in (26...44).reversed(){
        if let n=UserDefaults.standard.persistentDomain(forName:"local.jiwan.Sprout.v4\(v)")?["Sprout.inspector.0.4.\(v)"] as? Int{return n}
    }
    return nil
}()
let initialInspector=savedInspector ?? (canDock ? 2:0)
if firstVisit && savedInspector==nil{
    showGuide()
}else if initialInspector==1 || initialInspector==2{showInspector(initialInspector,openOnly:true)}
if UserDefaults.standard.object(forKey:guideKey)==nil{UserDefaults.standard.set(true,forKey:guideKey)}
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(nil)
app.activate(ignoringOtherApps:true)
app.run()
