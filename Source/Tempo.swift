import AppKit
import SwiftUI

// Handle the entire down/drag/up sequence on the display. A drag must
// never steal focus into a field editor or select text.
final class TempoField: NSTextField,NSTextFieldDelegate {
    weak var player:Player?
    var pitch=false
    static weak var bpmField:TempoField?
    static weak var pitchField:TempoField?
    static weak var otherPitchField:TempoField?
    var transport:Player?{player?.leader ?? player}
    static weak var tracking:TempoField?
    // AppKit places its field editor on top of an NSTextField. Capture a
    // drag before that editor can turn it into a text selection instead.
    static func route(_ event:NSEvent)->Bool {
        switch event.type {
        case .leftMouseDown:
            tracking=nil
            for field in [bpmField,pitchField,otherPitchField].compactMap({$0}) {
                guard event.window === field.window,!field.isHiddenOrHasHiddenAncestor,
                      field.isEnabled,field.bounds.contains(field.convert(event.locationInWindow,from:nil)) else{continue}
                tracking=field
                field.mouseDown(with:event)
                return true
            }
        case .leftMouseDragged:
            guard let field=tracking else{return false}
            field.mouseDragged(with:event)
            return true
        case .leftMouseUp:
            guard let field=tracking else{return false}
            tracking=nil
            field.mouseUp(with:event)
            return true
        default:break
        }
        return false
    }
    private var start:NSPoint?
    private var original=96.0
    private var moved=false
    private var editing=false
    private var cancelled=false
    override var acceptsFirstResponder:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override init(frame frameRect:NSRect) {
        super.init(frame:frameRect)
        isBordered=false;drawsBackground=false;focusRingType = .none
        isEditable=true;isSelectable=true
        alignment = .center
        font = .monospacedDigitSystemFont(ofSize:22,weight:.bold)
        textColor = NSColor(calibratedWhite:0.09,alpha:1)
        lineBreakMode = .byClipping
        usesSingleLineMode=true
        cell?.isScrollable=true
        delegate=self
        toolTip="点击输入 BPM，回车确认，Esc 取消。上下拖动，按住 Shift 微调。"
        setAccessibilityLabel("BPM 速度，点按输入或拖动")
        setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    }
    required init?(coder:NSCoder){fatalError("init(coder:) is not used")}
    override func resetCursorRects(){
        addCursorRect(bounds,cursor:editing ? .iBeam:.resizeUpDown)
    }
    func sync(){
        guard let p=player,!editing else{return}
        let text=pitch ? String(format:p.pitch==0 ? "%.1f":"%+.1f",p.pitch):String(format:"%.1f",p.bpm)
        if stringValue != text{stringValue=text}
    }
    func begin(){
        guard !editing else{return}
        cancelled=false;editing=true;transport?.editBPM=true
        transport?.releaseMomentary()
        window?.makeFirstResponder(self)
        selectText(nil)
        window?.invalidateCursorRects(for:self)
    }
    func controlTextDidBeginEditing(_ obj:Notification){
        editing=true;transport?.editBPM=true
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector)->Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)){
            cancelled=true
            window?.makeFirstResponder(nil)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.insertTab(_:)){
            window?.makeFirstResponder(nil);return true
        }
        return false
    }
    func controlTextDidEndEditing(_ obj:Notification){
        if !cancelled,let p=player{
            if pitch{transport?.notice=p.typePitch(stringValue) ? "":"Pitch 请输入 −12 到 +12 半音"}
            else{p.notice=p.typeBPM(stringValue) ? "":"BPM 请输入 40–240，最多保留一位小数"}
        }
        editing=false;cancelled=false;transport?.editBPM=false
        window?.invalidateCursorRects(for:self);sync()
    }
    override func mouseDown(with event:NSEvent){
        if transport?.editBPM==true || window?.firstResponder is NSTextView {
            window?.makeFirstResponder(nil)
        }
        start=event.locationInWindow;moved=false
        original=pitch ? (player?.pitch ?? 0):(player?.bpm ?? 96)
    }
    override func mouseDragged(with event:NSEvent){
        guard let origin=start else{super.mouseDragged(with:event);return}
        let here=event.locationInWindow
        let vertical=Double(here.y-origin.y), horizontal=Double(here.x-origin.x)
        if !moved && hypot(vertical,horizontal)<3{return}
        moved=true
        let fine=event.modifierFlags.contains(.shift)
        let distance=abs(vertical)>=abs(horizontal) ? vertical:horizontal
        if pitch{player?.setPitch(original+(distance/6).rounded()*(fine ? 0.1:1))}
        else{player?.setBPM(original+(distance/3).rounded()*(fine ? 0.1:1))}
        if transport?.notice.isEmpty==false {transport?.notice=""}
        sync()
    }
    override func mouseUp(with event:NSEvent){
        guard start != nil else{super.mouseUp(with:event);return}
        start=nil
        if !moved{begin()}
        else{window?.makeFirstResponder(nil);transport?.editBPM=false;sync()}
    }
}
struct Tempo: NSViewRepresentable {
    @ObservedObject var player:Player
    var pitch=false
    var second=false
    @Environment(\.isEnabled) var enabled
    func makeNSView(context:Context)->TempoField{
        let field=TempoField(frame:.zero)
        field.player=player;field.pitch=pitch
        if pitch{
            if second{TempoField.otherPitchField=field}else{TempoField.pitchField=field}
            field.toolTip="点击输入半音数，或上下拖动。按住 Shift 微调到 0.1 半音。"
            field.appearance = NSAppearance(named:.darkAqua)
            field.font = .monospacedDigitSystemFont(ofSize:12.5,weight:.bold)
            field.textColor = .white
            field.setAccessibilityLabel("Pitch 音高，单位为半音")
        }else{TempoField.bpmField=field}
        field.sync()
        return field
    }
    func updateNSView(_ view:TempoField,context:Context){
        view.player=player
        if view.isEnabled != enabled{view.isEnabled=enabled}
        if pitch{
            let name=(player.leader ?? player).pitchLinked ? "A B 共用":(second ? "B 轨":"A 轨")
            view.setAccessibilityLabel(name+" Pitch，单位为半音")
        }
        view.sync()
    }
}
