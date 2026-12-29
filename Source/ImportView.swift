import SwiftUI
import AppKit

struct GrooveImportRequest:Identifiable {
    let id=UUID()
    let files:[URL]
}

// Inspect each recording independently. A bad file never cancels earlier saves.
struct GrooveImportView:View {
    let request:GrooveImportRequest
    let tint:Color
    let changed:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var position=0
    @State private var record:ImportedGroove?
    @State private var problem=""
    @State private var existing=false
    private var more:Bool{position+1<request.files.count}
    private func advance(){
        if more{record=nil;problem="";existing=false;position+=1}
        else{dismiss()}
    }
    private func inspect() async {
        let url=request.files[position]
        let id=url.standardizedFileURL.resolvingSymlinksInPath().path
        if let item=UserGrooves.find(id){
            existing=true;record=item
            return
        }
        do{
            let item=try await Task.detached(priority:.userInitiated){
                try UserGrooves.inspect(url)
            }.value
            if !Task.isCancelled{record=item}
        }catch{if !Task.isCancelled{problem=error.localizedDescription}}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack {
                Text(existing ? "编辑律动":"导入律动").font(.system(size:18,weight:.bold))
                Spacer()
                if request.files.count>1{Text("\(position+1) / \(request.files.count)").monospacedDigit()}
            }
            Text(request.files[position].lastPathComponent)
                .font(.system(size:12)).foregroundStyle(ink.opacity(0.65))
                .truncationMode(.middle).lineLimit(1)
            if let record {
                ImportFields(original:record,tint:tint,existing:existing,more:more,skip:advance){
                    changed();advance()
                }.id(position)
            }else{
                if problem.isEmpty{ProgressView("正在分析节拍…").frame(maxWidth:.infinity,minHeight:78)}
                else{Text(problem).foregroundStyle(ink)}
                HStack {
                    Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                    Spacer()
                    if more{Button("跳过"){advance()}}
                }
            }
        }.padding(22).frame(width:472,alignment:.leading)
         .foregroundStyle(ink).background(paper).tint(tint)
         .task(id:position){await inspect()}
    }
}

private struct ImportFields:View {
    let original:ImportedGroove
    let tint:Color,existing:Bool,more:Bool
    let skip:()->Void,done:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var item:ImportedGroove
    @State private var speed:String
    @State private var error=""
    static func text(_ bpm:Double)->String{bpm>0 ? String(format:"%g",bpm):""}
    init(original:ImportedGroove,tint:Color,existing:Bool,more:Bool,skip:@escaping ()->Void,done:@escaping ()->Void){
        self.original=original;self.tint=tint;self.existing=existing;self.more=more;self.skip=skip;self.done=done
        _item=State(initialValue:original)
        _speed=State(initialValue:Self.text(original.bpm))
    }
    private var candidate:ImportedGroove{
        var result=item
        let text=speed.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:",",with:".").replacingOccurrences(of:"。",with:".")
        result.bpm=Double(text) ?? 0
        if result.bpm != original.bpm || result.meter != original.meter{
            result.estimated=false;result.uncertain=false
        }
        return result.normalized()
    }
    private func field(_ label:String,_ value:Binding<String>,_ placeholder:String)->some View {
        HStack(spacing:10){
            Text(label).frame(width:40,alignment:.leading)
            TextField(placeholder,text:value).accessibilityLabel(label)
        }
    }
    private func changeSpeed(_ multiplier:Double)->some View {
        let target=candidate.bpm*multiplier
        return Button(multiplier<1 ? "÷2":"×2"){speed=Self.text((target*10).rounded()/10)}
            .disabled(!(40...240).contains(target))
    }
    private var barMenu:some View {
        let value=candidate
        let choices=(1...102).compactMap{n in value.tempoForBars(n).map{(n,$0)}}
        return Menu {
            ForEach(choices,id:\.0){entry in
                Button("\(entry.0) 小节    \(Self.text(entry.1)) BPM"){
                    speed=Self.text(entry.1)
                }
            }
        }label:{
            Text(value.grid.map{"\($0.bars) 小节"} ?? "选小节数")
        }.frame(width:108).disabled(choices.isEmpty).accessibilityLabel("按小节数计算 BPM")
            .help("选择录音实际有几小节，按时长和拍号重新计算速度。")
    }
    private var timing:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:9){
                Text("BPM").frame(width:41,alignment:.leading)
                TextField("速度",text:$speed).frame(width:68).accessibilityLabel("素材 BPM")
                changeSpeed(0.5);changeSpeed(2)
                Spacer()
                Picker("拍号",selection:$item.meter){
                    ForEach(ImportedGroove.meters,id:\.self){Text($0).tag($0)}
                }.frame(width:128)
            }
            HStack(spacing:8){
                let current=candidate
                barMenu
                if current.grid != nil {
                    if current.estimated {Text("速度为估算值")}
                    if current.uncertain {Text("请核对拍号和速度")}
                }else if original.bpm==0 {Text("请按实际小节数计算或手动填入速度")}
            }.font(.system(size:12)).foregroundStyle(tint).frame(height:24)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            field("名称",$item.title,"律动名称")
            timing
            Divider()
            HStack(spacing:12){
                field("地区",$item.region,"选填")
                Picker("分类",selection:$item.category){
                    ForEach(GrooveCategory.allCases,id:\.self){Text($0.rawValue).tag($0.rawValue)}
                }.frame(width:148)
            }
            field("奏法",$item.technique,"选填")
            field("备注",$item.notes,"选填，可搜索")
            let issue=candidate.validation
            if let message=error.isEmpty ? issue:error {
                Text(message).font(.system(size:12)).foregroundStyle(Color(red:0.69,green:0.2,blue:0.06))
            }else{
                Text(existing ? "重新点选这条律动后，播放会采用新的速度和拍号。":"只保存文件位置和资料，请保留原音频。")
                    .font(.system(size:12)).foregroundStyle(ink.opacity(0.7))
            }
            HStack(spacing:12) {
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if more{Button("跳过",action:skip)}
                Button(existing ? "保存":(more ? "加入并继续":"加入律动库")){
                    do{try UserGrooves.save(candidate);done()}
                    catch{self.error=error.localizedDescription}
                }.keyboardShortcut(.defaultAction).disabled(issue != nil)
                 .buttonStyle(.borderedProminent)
            }
        }.textFieldStyle(.roundedBorder).font(.system(size:13))
    }
}
