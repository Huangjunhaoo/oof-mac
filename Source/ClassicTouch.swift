// The original 22 styles retain their stored IDs. Each entry shapes an
// existing attack, in dB, fractions of a sixteenth late, and a signed
// preference for bright (+) or low (-) sounds. The renderer deals with
// real onset time, meter accents, tempo and energy matching.
extension GrooveStyle {
    func classicTouch(_ i:Int,_ measure:Int)->(Float,Float,Float) {
        let beat=i/4, part=i%4
        let pulse=part==0, back=beat%2==1, off=part==2, last=part==3
        let answer=(measure&1)==1, third=measure==2, close=measure==3
        let end=i==period-1

        switch self {
        case .highlife:
            // A high response alternates between the & and the last
            // sixteenth. Leave a small space before returning to one.
            let lift=(back != answer) ? last:off
            if pulse {return (i==0 ? 2.3:0.4,0,back ? -0.06:-0.15)}
            if close && end {return (-4.6,0,0)}
            if third && i==9 {return (0.8,0.048,0.16)}
            if lift {return (close && i==14 ? 4.4:3.8,off ? 0.036:0.016,0.19)}
            return (off ? 1.2:-3.3,off ? 0.031:0.014,0.04)

        case .gqom:
            // Keep the large low strokes on the grid. The tail is
            // deliberately sparse before the last displaced bass accent.
            if i==0 {return (4.6,0,-0.22)}
            if i==(answer ? 10:6) {return (third ? 4.9:4.4,0,-0.23)}
            if close && end {return (3.6,0,-0.21)}
            if close && beat==3 {return (-5.1,0,0)}
            if third && i==8 {return (1.4,0,-0.16)}
            return (pulse ? 0.4:-2.9,off ? 0.024:0.012,-0.04)

        case .kuduro:
            let edge=part==1 && (back != answer)
            if pulse {return (back ? -0.9:2.3,0,back ? -0.05:-0.15)}
            if last {
                if third && i==7 {return (-2.4,0.012,0.08)}
                return (close && end ? 4.2:3,0.012,0.19)
            }
            if edge {return (close && i==9 ? 2.6:1.4,0.021,0.14)}
            return (-3.2,off ? 0.032:0,-0.04)

        case .calypso:
            if pulse {return (back ? -0.6:1.8,0,back ? 0.03:-0.13)}
            if off && (back != answer) {return (third && i==14 ? 4.4:3.7,0.068,0.17)}
            if last && !back {return (answer ? 1:1.6,0.023,0.09)}
            if end && answer {return (close ? 3.1:2.2,close ? 0.012:0.03,0.15)}
            return (-2.9,off ? 0.048:0,-0.04)

        case .soca:
            // Four grounded pulses. Broaden the top stroke, not the kick.
            if pulse {return (back ? 1.3:2.1,0,-0.14)}
            if off {
                if third && i==2 {return (2.1,0.012,0.12)}
                return (back ? 4.6:3.8,0.012,answer && i==14 ? 0.23:0.18)
            }
            if close && end {return (1.4,0.018,0.17)}
            if last && back {return (answer ? -0.3:-1.5,0.016,0.09)}
            return (-3.8,0,0.04)

        case .dancehall:
            if i==0 {return (3.5,0,-0.19)}
            if last && !back {return (third && i==3 ? 1:3.1,0.042,0.14)}
            if off && back && (beat==1 || answer) {
                return (close && i==14 ? 3.8:3.1,0.042,i==6 ? -0.13:0.13)
            }
            if i==8 {return (third ? 2.3:0.4,0,-0.19)}
            return (-3.9,part==1 ? 0.08:0,0)

        case .biguine:
            if pulse {return (back ? -1:2,0,back ? 0:-0.16)}
            if i==3 {return (3.2,0.021,0.16)}
            if i==10 || i==14 {
                let lead=(i==10) != answer
                return (lead ? 3.7:2.6,lead ? 0.041:0.058,0.17)
            }
            if third && i==7 {return (0.9,0.027,0.11)}
            if end {return (close ? 2.1:answer ? 1.3:-1.3,0.021,0.08)}
            return (-2.7,last ? 0.021:off ? 0.053:0,-0.06)

        case .twoStep:
            // Fixed backbeat, alternating spaces on the low part, late hats.
            if pulse && back {return (3.7,0,0.08)}
            if i==0 {return (2.1,0,-0.18)}
            if third && i==6 {return (1.5,0,-0.18)}
            if close && i==11 {return (2.2,0.091,-0.14)}
            if last && (back != answer) {return (1.9,0.156,0.17)}
            return (off ? -0.9:-3.7,last ? 0.156:part==1 ? 0.125:0,part==1 ? 0.12:-0.02)

        case .boomBap:
            if pulse && back {return (3.7,answer && i==12 ? 0.098:0.085,0.07)}
            if pulse {return (i==0 ? 3:0.6,0,-0.19)}
            if answer && i==10 {return (1.2,0,-0.18)}
            if third && i==11 {return (-1.7,0.071,0.06)}
            if close && end {return (0.6,0.035,-0.12)}
            return (off ? -1.5:end && answer ? -0.5:-4.8,part%2==1 ? 0.059:0,0.04)

        case .funk:
            if i==0 {return (4.6,0,-0.19)}
            if pulse {return (back ? 1.4:0.1,0,back ? 0.06:-0.16)}
            if close && end {return (2.1,0.013,-0.13)}
            if last && (back != answer) {return (2.8,0.021,0.17)}
            if third && (i==5 || i==13) {return (-1,0.081,0.13)}
            return (off ? -1.4:-4.1,last ? 0.021:part==1 ? 0.075:0,0.04)

        case .disco:
            // The quarter notes stay identical throughout. Open the hat
            // at the end of the pair, then close the gap on bar four.
            if pulse {return (3,0,-0.15)}
            if off {
                if answer && i==14 {return (close ? 2.5:2,0.018,0.23)}
                if third && i==2 {return (0.4,0.018,0.15)}
                return (1.2,0.018,0.21)
            }
            if close && end {return (-1.4,0.012,0.16)}
            return (-4,0,0)

        case .jazzSwing:
            // A steady two and four underneath a light ride. The late
            // skip leans into a different beat in the second pair.
            if pulse {return (back ? 2.9:1,0,back ? 0.06:-0.04)}
            if off && back {
                let lean=(i==6) != answer
                if close && i==14 {return (3.1,0.151,0.2)}
                return (lean ? 2.6:1.8,0.172,0.19)
            }
            if third && i==10 {return (0.6,0.158,0.16)}
            return (off ? -1.4:-4.1,off ? 0.172:0,off ? 0.13:0)

        case .reggae:
            // Preserve the space on one and the single low landing on
            // three. Move the upper response between the two halves.
            if i==8 {return (4.8,0,-0.19)}
            if pulse {return (i==0 && third ? -3.2:-1.7,0,0)}
            if off {
                let lift=(i==6 && !answer) || (i==14 && answer)
                return (lift ? 3.9:back ? 3.1:0.6,lift ? 0.102:0.088,0.18)
            }
            if close && i==11 {return (0.5,0.048,0.14)}
            return (-4.3,last ? 0.048:0,0)

        case .bossa:
            // A stable low pair and a two-bar syncopated upper part.
            if pulse {return (back ? -0.8:2.1,0,back ? 0:-0.18)}
            if off && (back != answer) {return (3.1,0.026,0.19)}
            if last && beat==(answer ? 0:2) {return (3.1,0.013,0.13)}
            if third && i==5 {return (0.5,0.031,0.12)}
            if close && i==13 {return (1.7,0.02,0.16)}
            return (-3.1,off ? 0.026:last ? 0.013:0,off && back ? -0.11:0)

        case .shuffle:
            if pulse {return (back ? 2.8:2.1,0,back ? 0.06:-0.15)}
            if off {
                if close && i==14 {return (2.4,0.182,0.16)}
                if third && i==2 {return (-0.6,0.215,0.03)}
                return (answer && i==6 ? 1.6:0.8,0.223,0.09)
            }
            return (-4.9,0,0)

        case .hipHop:
            // Let the odd sixteenths drag while the eighths stay straight.
            if pulse {return (back ? 2.8:1.8,0,back ? 0.04:-0.13)}
            if off {return (answer && i==6 ? 1.6:0.5,0,0.04)}
            if end {return (close ? 0.6:answer ? -1.15:-2.05,close ? 0.137:0.188,0.13)}
            if third && i==9 {return (-0.9,0.202,0.17)}
            return (-3.5,part==1 ? 0.188:0.17,0.13)

        case .twist:
            if pulse {return (back ? 3.8:0.2,0,back ? 0.16:-0.12)}
            if off {
                if third && i==10 {return (2.2,0.011,0.14)}
                return (answer && i==14 ? 1.9:1.1,0.011,0.07)
            }
            if close && i==11 {return (0.3,0.014,0.11)}
            return (-3.6,0,0)

        case .country:
            if pulse {return (back ? 2.2:3.2,0,back ? 0.2:-0.21)}
            if close && (i==10 || i==14) {return (i==10 ? 0.6:1.4,0.015,-0.15)}
            if third && i==7 {return (-0.8,0.025,0.14)}
            if off {return (answer && i==6 ? -0.5:-1.7,0.031,0.09)}
            return (-3.4,0,0.04)

        case .motorik:
            // No timing displacement at all. Only the weight and colour
            // of the eighth-note stream change across four bars.
            if pulse {return (1.4,0,back ? 0.05:-0.06)}
            if off {
                if close && beat>=2 {return (1.8,0,0.14)}
                if third && beat==0 {return (0.6,0,0.03)}
                return (1.1,0,answer ? 0.1:0.06)
            }
            return (answer && end ? -3.9:-4.6,0,0)

        case .driving:
            if pulse {return (back ? 3.5:2.2,0,back ? 0.1:-0.16)}
            if off {
                if third && i==6 {return (1.9,0,-0.17)}
                return (back && answer ? 0.8:0,0.009,back ? -0.09:0.05)
            }
            if close && end {return (2.4,0,-0.15)}
            return (end ? 1.3:-4.4,0.009,0.03)

        case .waltz:
            if pulse {return (beat==0 ? 4.1:beat==1 ? -0.5:1.6,0,i==0 ? -0.16:0.05)}
            if off {
                if i==10 {return (close ? 3.5:answer ? 3:2.7,answer ? 0.093:0.117,0.17)}
                if third && i==6 {return (0.4,0.143,0.12)}
                return (-1.1,0.158,0.1)
            }
            return (-3.9,0,0)

        case .six:
            let sub=i%6
            if sub==0 {return (i==0 ? 3.3:4.2,0,i==0 ? -0.17:0.11)}
            if sub==4 {
                if close && i==10 {return (2.5,0,0.14)}
                return (answer && i==4 ? 1.3:0.5,0,0.07)
            }
            if sub==2 {return (third && i==8 ? 0.1:-1.6,0.025,0.04)}
            return (-4.7,0,0)

        default:
            assertionFailure("Unsupported classic groove ID")
            return (0,0,0)
        }
    }
}
