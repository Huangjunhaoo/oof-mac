import SwiftUI

struct UnisonScore: View {
    @ObservedObject var m: Player
    @ObservedObject private var clock:PhraseHead
    init(m:Player){self.m=m;self.clock=m.scoreClock}
    @State private var selection = 0

    private var score: RhythmScore {
        let bar = min(64,max(1,m.unisonScoreBar))
        let bars: Int, positions: [Double]
        if let u = m.unison {
            bars = u.plan.bars
            positions = u.grid ?? u.plan.positions(barSize:bar)
        } else if let recipe = m.cookSlot?.recipe {
            // Older, unquantized clips only have normalized onset times.
            bars = recipe.bars
            positions = recipe.hits.map { Double($0.position) }
        } else {
            bars = 1
            positions = []
        }
        let source = m.unisonMeterSource
        let groups = source.activeMeter.groups
        return m.scoreLayout.score(bar: bar, bars: bars, unit: source.activeUnit,
                           groups: groups.isEmpty ? source.followMeter.groups : groups, positions: positions)
    }

    var body: some View {
        let book = score
        let step = m.unison == nil ? nil : m.unisonScoreStep.map{$0*6+Int((clock.phase*6).rounded())}
        let playing = step.flatMap { tick in book.pages.lastIndex { $0.entry<=tick } }
        let last = book.pages.count - 1
        let index = playing ?? min(selection,last)
        let page = book.pages[index]
        let source = m.unison.map(ObjectIdentifier.init) ?? m.cookSlot.map(ObjectIdentifier.init)
        let measure = "\(page.bar+1) / \(book.bars)"
        let part = "\(page.part+1)/\(page.parts) 页"
        let number = page.parts == 1 ? measure : book.bars == 1 ? part : measure + "   ·   " + part
        return HStack(spacing: 1) {
            if last > 0 { arrow(-1,index,last,playing != nil) }
            ZStack(alignment: .bottom) {
                Canvas { context, size in
                    ScoreInk(ctx: context, width: size.width, line: last > 0 ? 29 : 32,
                             page: page, step: step).draw()
                }
                .accessibilityLabel("节奏谱，第\(page.bar+1)小节，共\(book.bars)小节")
                .accessibilityValue(page.marks.isEmpty ? "全小节休止" : "\(page.marks.filter{!$0.rest}.count) 个落点")
                if last > 0 {
                    Text(number).font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.68)).accessibilityHidden(true)
                }
            }
            if last > 0 { arrow(1,index,last,playing != nil) }
        }
        .frame(idealWidth: 296, maxWidth: .infinity).frame(height: 54)
        .onChange(of: source) { _,_ in selection = 0 }
        .onChange(of: playing) { _, current in if let current { selection = current } }
        .help(m.unison == nil && m.cookSlot != nil
              ? "旧录音按十六分音符近似记谱。"
              : "连线上的 3 表示三连音，鼓点按谱面对拍，保留原始录音。播放时自动跟随，关闭齐奏后可翻页。")
    }

    private func arrow(_ direction: Int, _ index: Int, _ last: Int, _ following: Bool) -> some View {
        let target = index + direction
        let enabled = !following && (0...last).contains(target)
        return Button { selection = target } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 12,weight: .bold))
                .foregroundStyle(.white.opacity(enabled ? 0.82 : 0.24))
                .frame(width: 20,height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled).opacity(following ? 0 : 1)
            .accessibilityLabel(direction < 0 ? "上一页节奏谱" : "下一页节奏谱")
    }
}

// All notation is drawn with paths so the same heads, flags, beams and
// rests work on machines without a music font.
private struct ScoreInk {
    let ctx: GraphicsContext
    let width, line: CGFloat
    let page: RhythmScore.Page
    let step: Int?
    private let ink = Color.white.opacity(0.94)
    private let muted = Color.white.opacity(0.67)

    private func stroke(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ color: Color, _ size: CGFloat) {
        var path = Path()
        path.move(to: CGPoint(x:a,y:b))
        path.addLine(to: CGPoint(x:c,y:d))
        ctx.stroke(path,with: .color(color),lineWidth: size)
    }

    func draw() {
        guard width > 26 else { return }
        stroke(1,line,width-1,line,.white.opacity(0.32),1)
        if page.part == 0 { stroke(1,line-10,1,line+10,muted,1.4) }
        if page.part+1 == page.parts { stroke(width-1,line-10,width-1,line+10,muted,1.4) }
        let marks = page.marks
        if marks.isEmpty {
            ctx.fill(Path(CGRect(x:width/2-6,y:line,width:12,height:4)),with:.color(muted))
            return
        }
        // Modest elastic spacing gives dotted notes room without squeezing
        // the stems of a busy sixteenth group together.
        let widths = marks.map { sqrt(max(0.72,CGFloat($0.duration)/6)) }
        let scale = (width-13) / widths.reduce(0,+)
        var x = CGFloat(5), centers = [CGFloat]()
        for w in widths {
            centers.append(x + w*scale/2)
            x += w*scale
        }
        let top = line-(marks.contains(where:{$0.triplet}) ? 18:24)
        let current=step.flatMap{tick in marks.lastIndex{$0.onset<=tick}}
        for (i, note) in marks.enumerated() {
            let active = current==i
            let color = active ? lime : (note.rest ? muted : ink)
            let center = centers[i], stem = center+3.9
            if active {
                let rect = CGRect(x:center-7.5,y:top-3,width:16,height:35)
                ctx.fill(Path(roundedRect:rect,cornerRadius:5),with:.color(lime.opacity(0.15)))
            }
            if note.triplet && note.step==note.beat && i+2<marks.count {
                let middle=(center+centers[i+2])*0.5+3
                if note.length==4 || note.rest {
                    stroke(center,top-4,middle-6,top-4,muted,1)
                    stroke(middle+6,top-4,centers[i+2]+4,top-4,muted,1)
                }
                ctx.draw(Text("3").font(.system(size:10,weight:.bold)).foregroundColor(lime),
                         at:CGPoint(x:middle,y:top-5))
            }
            if note.dotted {
                ctx.fill(Path(ellipseIn:CGRect(x:center+6.9,y:line-4.7,width:2.9,height:2.9)),with:.color(color))
            }
            if note.rest { rest(center,note.length,color); continue }
            if note.duration==0{
                ctx.fill(Path(ellipseIn:CGRect(x:center-3,y:line-2,width:6,height:4)),with:.color(color))
                stroke(center+2,line,center+2,line-13,color,1.3)
                stroke(center-2,line-5,center+5,line-11,color,1)
                continue
            }
            let head = Path(ellipseIn:CGRect(x:-5,y:-3.55,width:10,height:7.1))
            let placement = CGAffineTransform(translationX:center,y:line).rotated(by:-0.39)
            ctx.fill(head.applying(placement),with:.color(color))
            stroke(stem,line-0.6,stem,top,color,1.55)
            if note.flags == 0 { continue }
            let before = i > 0 && marks[i-1].beat == note.beat && marks[i-1].triplet == note.triplet ? marks[i-1].flags : 0
            let after = i+1 < marks.count && marks[i+1].beat == note.beat && marks[i+1].triplet == note.triplet ? marks[i+1].flags : 0
            if before == 0 && after == 0 {
                flag(stem,top,note.flags,color)
                continue
            }
            if after > 0 {
                let end = centers[i+1]+3.9
                stroke(stem-0.7,top+1,end+0.7,top+1,ink,3.2)

            }
            for beam in 1..<note.flags{
                let y=top+1+5*CGFloat(beam)
                if after>beam{
                    stroke(stem,y,centers[i+1]+3.9,y,ink,3.1)
                }else if before<=beam{
                    let hook: CGFloat=before>0 ? -6:6
                    stroke(stem,y,stem+hook,y,ink,3.1)
                }
            }
        }
    }

    private func flag(_ x: CGFloat, _ y: CGFloat, _ count: Int, _ color: Color) {
        for i in 0..<count {
            let t = y+CGFloat(i)*4
            var p = Path()
            p.move(to: CGPoint(x:x-0.5,y:t))
            p.addCurve(to:CGPoint(x:x+4,y:t+13),control1:CGPoint(x:x+1,y:t+4),control2:CGPoint(x:x+9,y:t+5))
            p.addCurve(to:CGPoint(x:x-0.5,y:t+4),control1:CGPoint(x:x+5,y:t+7),control2:CGPoint(x:x+3,y:t+7))
            p.closeSubpath()
            ctx.fill(p,with:.color(color))
        }
    }

    private func rest(_ x: CGFloat, _ length: Int, _ color: Color) {
        var p = Path()
        if length >= 4 {
            p.move(to:CGPoint(x:x-2,y:line-11))
            p.addLine(to:CGPoint(x:x+3,y:line-5))
            p.addLine(to:CGPoint(x:x,y:line-1))
            p.addLine(to:CGPoint(x:x+3,y:line+3))
            p.addCurve(to:CGPoint(x:x-1,y:line+9),control1:CGPoint(x:x-4,y:line),control2:CGPoint(x:x-5,y:line+5))
            ctx.stroke(p,with:.color(color),style:StrokeStyle(lineWidth:2.2,lineCap:.round,lineJoin:.round))
        } else {
            let count = length == 0 ? 3 : length == 1 ? 2 : 1
            let t = line - CGFloat(2+3*count)
            stroke(x+4,t-1,x-1.4,line+7,color,1.65)
            for i in 0..<count {
                let u = x-CGFloat(i)*2, v = t+CGFloat(i)*5.5
                ctx.fill(Path(ellipseIn:CGRect(x:u-3.9,y:v-1.6,width:4.2,height:4.2)),with:.color(color))
                p.move(to:CGPoint(x:u-2,y:v+1))
                p.addQuadCurve(to:CGPoint(x:u+4,y:v-1),control:CGPoint(x:u+1,y:v+3))
            }
            ctx.stroke(p,with:.color(color),lineWidth:1.6)
        }
    }
}
