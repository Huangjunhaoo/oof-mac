import Foundation

// IDs and names are stable. The menu can group related choices independently.
enum GrooveStyle:Int,CaseIterable {
    case highlife=1,gqom,kuduro,calypso,soca,dancehall,biguine,twoStep,boomBap,funk,disco
    case jazzSwing,reggae,bossa,shuffle,hipHop,twist,country,motorik,driving,waltz,six
    // 23 is original dynamics, 24...30 are the interactive jazz players.
    case secondLine=31,soul,neoSoul,trap,house,techno,dubTechno,breaks,jungle,dnb
    case ska,rocksteady,steppers,rockers,afrobeat,amapiano,son32,son23,samba,baiao
    case halfShuffle,paidushko,rachenitsa,kopanitsa

    var newTitle:String? {
        switch self {
        case .secondLine:return "Second Line"
        case .soul:return "Soul"
        case .neoSoul:return "Neo Soul"
        case .trap:return "Trap"
        case .house:return "House"
        case .techno:return "Techno"
        case .dubTechno:return "Dub Techno"
        case .breaks:return "Breakbeat"
        case .jungle:return "Jungle"
        case .dnb:return "Drum & Bass"
        case .ska:return "Ska"
        case .rocksteady:return "Rocksteady"
        case .steppers:return "Steppers"
        case .rockers:return "Rockers"
        case .afrobeat:return "Afrobeat"
        case .amapiano:return "Amapiano"
        case .son32:return "Son 3–2"
        case .son23:return "Son 2–3"
        case .samba:return "Samba"
        case .baiao:return "Baião"
        case .halfShuffle:return "Half-Time Shuffle"
        case .paidushko:return "Paidushko"
        case .rachenitsa:return "Rachenitsa"
        case .kopanitsa:return "Kopanitsa"
        default:return nil
        }
    }
    var hint:String {
        switch self {
        case .highlife:return "西非　低鼓守住拍头，亮的短音在反拍和下一个拍头之间接话。"
        case .gqom:return "南非　低鼓落得重，中间几下收轻。第二小节换重心，第四小节末再带回。"
        case .kuduro:return "安哥拉　短促的十六分交替出头，每拍最后一下往前带。"
        case .calypso:return "反拍一松一紧，隔小节听句尾的小回话。"
        case .soca:return "四拍稳走，高音在每个反拍往上提。"
        case .dancehall:return "低鼓和错开的短重音一前一后，中间让出空隙。"
        case .biguine:return "前半句轻推，后半句把重心移到反拍。"
        case .twoStep:return "英国车库舞曲　二、四拍站稳，两拍之间的十六分一长一短。"
        case .boomBap:return "第一拍扎实，二、四拍稍靠后，夹在中间的小声敲击收轻。"
        case .funk:return "第一拍最重，听每拍末尾的轻重切换怎样带回下一拍。"
        case .disco:return "低鼓四拍踩稳，双数小节反拍的亮音抬起来。"
        case .jazzSwing:return "Jazz Swing　突出二、四拍，反拍稍靠后。想让两轨接句，选「互动摇摆」。"
        case .reggae:return "第一拍放轻，第三拍落稳。反拍稍靠后，两小节换一次重心。"
        case .bossa:return "低音平稳，两小节里上方的切分一问一答。"
        case .shuffle:return "反拍往后坐，长短交替。速度快时摆幅收小。"
        case .hipHop:return "正拍不动，十六分的第二、第四格往后摆。"
        case .twist:return "二、四拍跳出来，中间的八分音符轻快平直。"
        case .country:return "一、三拍听低音，二、四拍听明亮的敲击。"
        case .motorik:return "八分音符始终等距，只变轻重和明暗。"
        case .driving:return "低鼓往前推，二、四拍加重，句尾再向下一拍靠拢。"
        case .waltz:return "Swing Waltz　适合 3/4。第一拍重，第二拍轻，第三拍带回开头。不会自动换拍号。"
        case .six:return "两大拍，每拍分三下，听第四个八分的重音。建议配 6/8。"
        case .secondLine:return "Second Line　踩稳第一拍，鼓边一前一后地回答，第四小节用短切分带回。"
        case .soul:return "二、四拍厚实稍后，前半拍的低音和拍末的轻音交替。"
        case .neoSoul:return "低音踩准，军鼓偏后。夹在拍子里的轻音一松一紧。"
        case .trap:return "第三拍重落，听低音错开和十六分亮音的强弱变化。"
        case .house:return "四拍低音踩稳，反拍抬高，每两小节给拍末一个轻推。"
        case .techno:return "四拍等距，低音直走，上方短音的重心每小节后移一拍。"
        case .dubTechno:return "低音稳定，错开的反拍由轻到重再退回。只动鼓点轻重和松紧。"
        case .breaks:return "二、四拍守住，低鼓在第三拍前后换位，末尾有短促的弱击。"
        case .jungle:return "第二拍落稳，隔小节把第四拍的重音提前一个十六分，句尾轻击接回。"
        case .dnb:return "二、四拍清脆，低鼓落在第三拍的后半拍，八分音符直走。"
        case .ska:return "每个反拍短而亮，正拍收轻，第四小节末留一点空。"
        case .rocksteady:return "放松的反拍配稀疏低音。偶数小节的拍末轻轻接回去。"
        case .steppers:return "低鼓踩齐四拍，第三拍加重，反拍稍靠后。"
        case .rockers:return "一、三拍低音一问一答，第二小节在第三拍前多给一下重音。"
        case .afrobeat:return "低音与上方的切分两小节交错，听稀疏的重击怎样穿过连续的轻音。"
        case .amapiano:return "四拍平稳，轻音往后靠。低音的切分逐小节靠近句尾。"
        case .son32:return "两小节一组。第一小节三个重音，第二小节两个。适合有连续敲击的 4/4。"
        case .son23:return "先听二、三拍，再听下一小节的三个切分重音。适合 4/4。"
        case .samba:return "低音一轻一重，十六分音符前后交替，末一下带回下一拍。"
        case .baiao:return "低音与切分形成长短对答，偶数小节抬起句尾的亮音。"
        case .halfShuffle:return "第三拍重落，八分反拍往后摆。听两次重拍之间的小音。"
        case .paidushko:return "适合 5/8 的 2+3。短组起步，长组落稳，最后一格轻提。"
        case .rachenitsa:return "适合 7/8 的 2+2+3。两个短组接一个长组，句尾轻轻带起。"
        case .kopanitsa:return "适合 11/8 的 2+2+3+2+2。中间长组加重，后面两组短促回应。"
        }
    }
    var period:Int {
        switch self {
        case .paidushko:return 10
        case .waltz,.six:return 12
        case .rachenitsa:return 14
        case .kopanitsa:return 22
        default:return 16
        }
    }

    func profile(_ title:String,local:([Float],[Float])?)->Feel {
        let count=4*period
        var late=[Float](),gain=[Float](),color=[Float]()
        for j in 0..<count {
            let (db,lag,tint) = rawValue<23 ? classicTouch(j%period,j/period) : grooveTouch(j%period,j/period)
            var level=exp(db*0.115129255),delay=lag
            // Some installed envelopes only describe eighths. Keep the
            // independent ghost dynamics between these measured points.
            if let (times,levels)=local,!times.isEmpty,levels.count==times.count {
                let k=j%times.count
                if levels[k]>0 {
                    let mix:Float=self == .motorik ? 0.05:self == .disco ? 0.14:0.27
                    level=exp(log(level)*(1-mix)+log(levels[k])*mix)
                    if lag>0 && j%period != 0 {
                        delay=max(0,lag+max(-0.026,min(0.039,times[k]*mix)))
                    }
                }
            }
            late.append(delay);gain.append(level);color.append(tint)
        }
        // RMS unity for onset/file playback. Sliced loops get a second
        // trim using only their audible cells.
        let norm=sqrt(Float(count)/gain.reduce(Float(0)){$0+$1*$1})
        return Feel(title:title,late:late,gain:gain.map{$0*norm},tint:color,style:self)
    }
}

// Each family opens one flat menu. Sections add only a divider, never
// a heading or another level. Engine and project IDs are independent.
struct StyleFamily {
    let title:String
    let sections:[[Int]]
    let profiles:[Int]
    private init(_ title:String,sections:[[Int]]){
        self.title=title
        self.sections=sections
        self.profiles=sections.flatMap{$0}
    }
    private init(_ title:String,_ sections:[GrooveStyle]...){
        self.init(title,sections:sections.map{$0.map(\.rawValue)})
    }
    static let all:[Self]=[
        Self("爵士",sections:[
            [GrooveStyle.jazzSwing.rawValue, JazzFeel.swing.rawValue, GrooveStyle.waltz.rawValue,
             JazzFeel.bop.rawValue, JazzFeel.brush.rawValue, JazzFeel.trade.rawValue, GrooveStyle.secondLine.rawValue],
            JazzFeel.spiritual.map(\.rawValue)
        ]),
        Self("放克与嘻哈",[.funk,.soul,.neoSoul,.boomBap,.hipHop,.trap]),
        Self("摇滚与蓝调",[.driving,.six,.motorik,.twist,.shuffle,.halfShuffle,.country]),
        Self("四拍舞曲",[.disco,.house,.techno,.dubTechno]),
        Self("碎拍舞曲",[.twoStep,.breaks,.jungle,.dnb]),
        Self("雷鬼",[.ska,.rocksteady,.reggae,.rockers,.steppers,.dancehall]),
        Self("非洲与拉丁",
             [.highlife,.afrobeat,.kuduro,.gqom,.amapiano],
             [.calypso,.soca,.biguine,.son32,.son23],
             [.samba,.bossa,.baiao]),
        Self("奇数拍",[.paidushko,.rachenitsa,.kopanitsa])
    ]
}

extension Feel {
    // Never write these short menu labels into a session or Q/R snapshot.
    static func displayTitle(_ id:Int)->String{
        switch id {
        case GrooveStyle.jazzSwing.rawValue:return "基础摇摆"
        case JazzFeel.swing.rawValue:return "互动摇摆"
        case GrooveStyle.waltz.rawValue:return "三拍摇摆"
        case JazzFeel.bop.rawValue:return "比波普"
        case JazzFeel.brush.rawValue:return "鼓刷"
        case GrooveStyle.secondLine.rawValue:return "新奥尔良二线"
        case GrooveStyle.twoStep.rawValue:return "2-Step"
        case GrooveStyle.highlife.rawValue:return "Highlife"
        case GrooveStyle.gqom.rawValue:return "Gqom"
        case GrooveStyle.kuduro.rawValue:return "Kuduro"
        case GrooveStyle.six.rawValue:return "6/8 Rock"
        default:return name(id) ?? "原样"
        }
    }
}
