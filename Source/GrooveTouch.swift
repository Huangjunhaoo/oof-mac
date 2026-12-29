// Articulation maps for existing slices. Rendered once when building the
// bank. A cell describes lift in dB, delay in sixteenths, and spectral
// preference. Silence, source attacks and transport remain DSP-owned.
extension GrooveStyle {
    func grooveTouch(_ i:Int,_ bar:Int)->(Float,Float,Float) {
        let beat=i/4, sub=i%4, pulse=sub==0, back=beat%2==1, off=sub==2, last=sub==3
        let answer=bar%2==1, close=bar==3, end=i==period-1
        switch self {
        case .secondLine:
            let turn = answer ? [2,7,10,13]:[3,6,9,14]
            if pulse {return (i==0 ? 3.8:back ? 1.4:-0.8,back ? 0.032:0,i==0 ? -0.20:0.11)}
            if close && end {return (2.8,0.016,0.18)}
            if turn.contains(i) {return (bar==2 && i==9 ? -1.4:3.0,off ? 0.105:0.046,0.17)}
            return (-3.9,last ? 0.092:0.042,0.04)
        case .soul:
            if pulse {return (back ? 4.0:i==0 ? 2.7:0.7,back ? 0.071:0,back ? 0.10:-0.15)}
            if i==(answer ? 7:11) || (close && i==14) {return (2.2,0.027,-0.12)}
            return (off ? (bar==2 && i==6 ? 1.4:-0.8): -4.2,off ? 0.048:0.082,off ? 0.12:0.03)
        case .neoSoul:
            if pulse {return (back ? (beat==1 ? 3.3:4):i==0 ? 3.1:-0.7,back ? 0.129:0,back ? 0.08:-0.21)}
            if i==(answer ? 10:7) || (bar==2 && i==3) {return (2.9,0.018,-0.22)}
            if close && i>=14 {return (i==14 ? 1.7:-4.8,0.054,0.14)}
            return (off ? -0.4:last && back ? -2.3:-4.5,off ? 0.038:last ? 0.174:0.12,0.13)
        case .trap:
            if i==8 {return (4.8,0.023,0.10)}
            if i==0 || i==(answer ? 5:6) || i==(close ? 14:bar==2 ? 11:13) {return (i==0 ? 3.6:2.5,0,-0.23)}
            if close && i>11 {return (end ? 1.7:-2.3,0,0.18)}
            return (off && beat%2==bar%2 ? 1.1:pulse ? -0.6:-4.0,last ? 0.033:0.011,0.20)
        case .house:
            if pulse {return (i==0 ? 3.4:back ? 3.0:2.7,0,-0.16)}
            if last && beat==(answer ? 3:1) {return (close ? 2.1:0.5,0.074,0.09)}
            return (off ? (bar==2 && i==10 ? 3.1:1.6):-4.6,off ? 0.025:0.08,off ? 0.22:0.04)
        case .techno:
            if pulse {return (3.4,0,-0.20)}
            if i==[3,7,11,15][bar] {return (close ? 1.5:2.8,0,0.18)}
            return (off ? -0.3:last ? -2.8:-4.8,0,off ? 0.14:0)
        case .dubTechno:
            // Shadow the backbeat on a bright source while keeping the
            // four low pulses. The delayed upper accents breathe by bar.
            if pulse {return (back ? 1.2:3.8,0,-0.23)}
            let stab = i==(answer ? 6:2) || i==(bar==2 ? 14:11)
            if stab {return ([1.0,2.9,3.8,-0.9][bar],off ? 0.099:0.131,0.18)}
            return (off ? -2.4:-4.7,last ? 0.062:0.012,0.03)
        case .breaks:
            if back && pulse {return (3.9,0.035,0.12)}
            if i==0 || i==(answer ? 9:7) || (bar==2 && i==3) {return (3.4,0,-0.21)}
            if i==(close ? 15:10) {return (1.6,0.034,0.09)}
            return (off ? -0.5:last ? -2.5:-4.2,sub%2==1 ? 0.088:0.024,0.08)
        case .jungle:
            if i==0 || i==(answer ? 6:10) {return (3.3,0,-0.18)}
            if i==4 {return (4.1,0.018,0.10)}
            // Keep a dependable snare on two. Lean into the anacrusis
            // before four on alternate bars; never invent the lead-in.
            if i==12 {return (answer ? -0.7:bar==2 ? 2.4:3.6,0.018,0.10)}
            if answer && i==11 || bar==2 && i==13 {return (4.2,0,0.21)}
            let ghost = answer ? [3,9,14]:[5,7,13]
            if close && end {return (3.1,0,0.19)}
            return (ghost.contains(i) ? 1.8:off ? -1.1:-4.6,last ? 0.079:0.017,0.12)
        case .dnb:
            if back && pulse {return (4.2,0,0.12)}
            if i==0 || i==10 || (answer && i==7) {return (i==7 ? 1.8:3.7,0,-0.23)}
            if close && i==14 || bar==2 && i==2 {return (1.6,0.015,0.22)}
            return (off ? -0.5:-4.6,0,off ? 0.16:0.03)
        case .ska:
            if off {return (close && i==14 ? -1:back ? 4.2:3.4,0.014,0.19)}
            if pulse {return (back ? 1.4:0.5,0,back ? 0.09:-0.18)}
            return (i==(answer ? 3:11) ? (bar==2 ? 1.2:-0.5):-4.3,0.016,0.07)
        case .rocksteady:
            if i==8 {return (3.8,0.047,-0.18)}
            if off {return ((beat+bar)%3==1 ? 3.6:1.8,0.084,0.16)}
            if i==0 || (answer && i==15) {return (i==0 ? 1.4:close ? 2.3:0.9,0,-0.2)}
            return (pulse ? -1.8:-4.1,last ? 0.07:0.035,0.02)
        case .steppers:
            if pulse {return (i==8 ? 4.2:3,0,i==8 ? -0.06:-0.22)}
            if off {return (beat==(bar+2)%4 ? 2.6:0.8,0.074,0.18)}
            return (close && end ? 0.8:-4.4,last ? 0.027:0.041,0.03)
        case .rockers:
            if i==0 || i==8 {return (i==8 ? 4.3:3.3,0,-0.19)}
            if i==7 && answer || i==11 && bar==2 {return (2.2,0.014,-0.22)}
            if off {return (back ? 2.6:0.5,0.084,0.18)}
            return (pulse ? -1.4:close && end ? 0.8:-4.3,0.036,0)
        case .afrobeat:
            if i==0 || i==(answer ? 10:6) {return (3.4,0,-0.22)}
            let lift = answer ? [2,5,8,13]:[3,7,10,14]
            if lift.contains(i) {return (bar==2 && i==14 ? -1.0:2.9,last ? 0.032:0.02,0.18)}
            if close && end {return (1.9,0.019,0.13)}
            return (pulse ? 0.1:off ? -1.6:-3.5,sub==1 ? 0.046:0.012,0.03)
        case .amapiano:
            if pulse {return (i==0 ? 3.1:1.5,0,-0.14)}
            if i==[3,7,10,13][bar] || i==14 && answer {return (3.9,0.022,-0.23)}
            return (off ? 1.8:-4.1,off ? 0.064:last ? 0.127:0.084,0.16)
        case .son32,.son23:
            // Reverse the two sides, preserving the pulse and existing rests.
            let three = (self == .son32) != answer
            let clave = three ? (i==0 || i==6 || i==12) : (i==4 || i==8)
            if clave {return (three && i==6 ? 4.4:3.9,0,0.17)}
            if i==14 || i==10 || (bar==2 && i==2) {return (close && i==14 ? 1.5:-0.1,0.022,-0.17)}
            return (pulse ? -0.6:off ? -2.2:close && end ? -0.3:-4.1,last ? 0.027:0.009,0.02)
        case .samba:
            if pulse {return (back ? 3.9:1.3,0,back ? -0.21:-0.10)}
            if last {return (beat==(bar+1)%4 ? 3.1:1.8,0,0.16)}
            if off {return (back != answer ? -2.7:0.2,0.062,0.10)}
            return (close && i==13 ? 1.2:-3.4,0.089,0.06)
        case .baiao:
            if i%8==0 || i%8==3 {return (i%8==0 ? 3.9:2.1,0,-0.2)}
            if i%8==4 {return (i==12 && bar==2 ? 0.6:2.0,0.022,0.11)}
            if i%8==6 {return (i==14 && answer ? (close ? 3.6:2.7):0.7,0.013,0.18)}
            return (last ? -2.8:-4.0,0.048,0.09)
        case .halfShuffle:
            if i==8 {return (4.7,0.053,0.11)}
            if i==0 || i==(answer ? 7:11) {return (i==0 ? 3.2:1.6,0,-0.21)}
            if off {return (beat==(bar+1)%4 ? 2.0:0.4,0.216,0.16)}
            return (pulse ? -1.6:close && end ? -0.2:-4.6,sub==1 ? 0.071:0.018,0.02)
        case .paidushko,.rachenitsa,.kopanitsa:
            // Boundaries in sixteenths. Only the long group has an interior
            // response. The transport's chosen meter stays authoritative.
            let heads:[Int] = self == .paidushko ? [0,4] : self == .rachenitsa ? [0,4,8]:[0,4,8,14,18]
            let k=heads.lastIndex(where:{$0<=i})!
            let width=(k+1==heads.count ? period:heads[k+1])-heads[k]
            let pos=i-heads[k]
            if pos==0 {return (i==0 ? 3.9:width==6 ? 3.5:k==bar ? 2.9:1.5,0,k==0 || width==6 ? -0.2:0.12)}
            if end {return (close ? 2.7:answer ? 0.6:-1.2,0.016,0.15)}
            if width==6 && pos==4 {return (bar==2 ? 2.2:0.8,0.018,0.19)}
            if pos==2 {return (k%2==bar%2 ? -1.8:0.2,width==6 ? 0.068:0.021,0.08)}
            return (pos==width-1 && k==bar ? 0.3:-3.9,0.024,0.06)
        default:
            assertionFailure("Unexpected legacy profile")
            return (0,0,0)
        }
    }
}
