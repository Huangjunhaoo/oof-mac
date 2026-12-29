import Foundation
import AVFoundation

// The underlying tempo is always quarter notes per minute. A group marks
// emphasis in the supplied recording, never a command to add a sound.
enum BarChoice:Int,Codable,CaseIterable {
    // The original eight raw values are stored in sessions and locked takes.
    case recorded,three,four,five,shortFive,seven,longSeven,middleSeven
    case fourSplit,six,sixPairs,eight,eightTurn,nine,nineShort,nineLong,nineMiddle,eleven,elevenShort,elevenLong,thirteen,thirteenTurn,fifteen,fifteenLong,fifteenTurn,fifteenShort
    case five8,shortFive8,seven8,longSeven8,middleSeven8,six8,sixPairs8,eight8,eightTurn8,nine8,nineShort8,nineLong8,nineMiddle8,eleven8,elevenShort8,elevenLong8,thirteen8,thirteenTurn8,fifteen8,fifteenLong8,fifteenTurn8,fifteenShort8
    // Appended so saved meters keep their original raw values.
    case two2
    static let maxBars=8
    static let initialSequence:[BarChoice]=[.four,.five]
    static func validStandby(_ values:[BarChoice]?)->Bool{
        guard let values else{return true}
        return values.count>1 && validPattern(values)
    }
    static func validPattern(_ values:[BarChoice])->Bool {
        (1...maxBars).contains(values.count) && (values.count==1 || !values.contains(.recorded))
    }
    // Raw IDs 1...63 name explicit signatures. Zero terminates the list.
    static let book=allCases.map{Int32($0.code)}
    static func preview(_ values:[BarChoice])->String{
        values.map(\.fraction).joined(separator:" → ")
    }
    var groups:[Int]{
        switch self{
        case .recorded:return []
        case .two2:return [2]
        case .three:return [3]
        case .four:return [4]
        case .five,.five8:return [3,2]
        case .shortFive,.shortFive8:return [2,3]
        case .seven,.seven8:return [2,2,3]
        case .longSeven,.longSeven8:return [3,2,2]
        case .middleSeven,.middleSeven8:return [2,3,2]
        case .fourSplit:return [2,2]
        case .six,.six8:return [3,3]
        case .sixPairs,.sixPairs8:return [2,2,2]
        case .eight,.eight8:return [3,3,2]
        case .eightTurn,.eightTurn8:return [3,2,3]
        case .nine,.nine8:return [3,3,3]
        case .nineShort,.nineShort8:return [2,2,2,3]
        case .nineLong,.nineLong8:return [3,2,2,2]
        case .nineMiddle,.nineMiddle8:return [2,2,3,2]
        case .eleven,.eleven8:return [2,2,3,2,2]
        case .elevenShort,.elevenShort8:return [3,3,3,2]
        case .elevenLong,.elevenLong8:return [3,2,3,3]
        case .thirteen,.thirteen8:return [2,2,2,2,2,3]
        case .thirteenTurn,.thirteenTurn8:return [3,3,2,2,3]
        case .fifteen,.fifteen8:return [2,2,2,2,3,2,2]
        case .fifteenLong,.fifteenLong8:return [3,3,3,3,3]
        case .fifteenTurn,.fifteenTurn8:return [4,4,4,3]
        case .fifteenShort,.fifteenShort8:return [3,2,3,2,3,2]
        }
    }
    var unit:Int{self == .two2 ? 8:(rawValue>=Self.five8.rawValue ? 2:4)}
    var beats:Int{groups.reduce(0,+)}
    var steps:Int{beats*unit}
    var fraction:String{"\(beats)/\(16/unit)"}
    var grouping:String{groups.count>1 ? groups.map(String.init).joined(separator:"+"):""}
    var mask:Int{
        var off=0,mask=0
        for n in groups{mask |= 1<<off;off+=n}
        return mask
    }
    // The first two bytes remain compatible with old meter calls. Upper
    // mask bits and the eighth-note flag are in separate bytes.
    var code:Int{
        let flag=unit==8 ? 1<<25:(unit==2 ? 1<<24:0)
        return flag | (mask>>8)<<16 | beats<<8 | (mask&255)
    }
    var title:String{
        if self == .recorded{return "跟随素材"}
        return fraction+(grouping.isEmpty ? "":"    "+grouping)
    }
    func group(_ i:Int)->Bool{mask & (1<<i) != 0}
    static let byCode=Dictionary(uniqueKeysWithValues:allCases.map{($0.code,$0)})
    static let sizes=Set(allCases.filter{$0 != .recorded}.map(\.beats)).sorted()
}

enum CookSound:Int,Codable,CaseIterable {
    case voice=1, drums=0, both=2
    var name:String{switch self{case .voice:return "人声";case .drums:return "鼓声";case .both:return "齐奏"}}
}
struct CookTiming:Codable, Equatable {
    let frames48:Int,tempo10:Int,offset:Int
    var valid:Bool{(128...576000).contains(frames48) && (200...4800).contains(tempo10) && (0...4608000).contains(offset)}
    func duration(at bpm:Double)->Double{
        min(24,Double(frames48)*Double(tempo10)/(48000*bpm*10))
    }
}
struct CookHit:Codable, Equatable {
    let position:Float,level:Float,color:Float
}
struct CookRecipe:Codable, Equatable {
    var hits:[CookHit]
    let bars:Int
    var timing:CookTiming?=nil  // Older drum-only takes have no recorded timebase.
    var valid:Bool{
        if let timing,!timing.valid{return false}
        guard (1...2).contains(bars),(1...Int(CookMax)).contains(hits.count) else{return false}
        var last:Float = -1
        for h in hits{
            guard h.position>last,h.position>=0,h.position<1,h.level>0,h.level<=1,
                  (0...1).contains(h.color) else{return false}
            last=h.position
        }
        return true
    }
    struct Attack {
        var start:Int, end:Int
        var level:Float, color:Float
    }
    // 5 ms windows, separate transient and syllabic envelopes. All analysis
    // happens on the loader queue. No recognizer, dictionary or remote service.
    static func attacks(_ s:Sample,voice:Bool,side:Bool=false)->[Attack]{
        let hop=max(1,Int((s.sr*0.005).rounded())),n=s.n
        guard n>hop*5 else{return []}
        let count=(n+hop-1)/hop
        var energy=[Float](repeating:0,count:count),edge=energy,env=energy
        let hp=Float(1-exp(-2*Double.pi*78/s.sr))
        let lp=Float(1-exp(-2*Double.pi*1550/s.sr))
        var bass:Float=0,body:Float=0
        let l=s.l,r=s.r
        for j in 0..<count{
            let a=j*hop,b=min(n,a+hop)
            var v:Float=0,high:Float=0
            for i in a..<b {
                let raw=side ? (l[i]-r[i])*0.5:(l[i]+r[i])*0.5
                let x=raw.isFinite ? raw:0
                bass+=hp*(x-bass);let clean=x-bass
                body+=lp*(clean-body)
                v+=clean*clean;high+=(clean-body)*(clean-body)
            }
            energy[j]=sqrt(v/Float(b-a));edge[j]=sqrt(high/Float(b-a))
        }
        for j in 0..<count{
            let recent=energy[max(0,j-1)]+2*energy[j]+energy[min(count-1,j+1)]
            env[j]=recent*0.25+edge[j]*(voice ? 0.32:0.71)
        }
        let sorted=env.sorted(),top=sorted.last ?? 0
        guard top>(voice ? 0.0012:0.00015) else{return []}
        let floor=sorted[sorted.count/8]
        let threshold=max(voice ? 0.00085:0.0001,top*(voice ? 0.062:0.047),min(top*0.34,floor*2.45))
        if voice && floor>top*0.44{return []}
        var last = -999,starts=[Int]()
        let gap=voice ? 19:11
        for i in 0..<count{
            if env[i]<threshold || i-last<gap{continue}
            let a=max(0,i-(voice ? 12:7)),b=max(0,i-2)
            let bed=env[a...b].min() ?? 0
            let recent=i>2 ? (env[b]+env[b-1])*0.5 : 0
            let crest=env[i..<min(count,i+(voice ? 7:4))].max() ?? 0
            guard (i==0 || env[i]>env[i-1]*1.02),
                  (starts.isEmpty || (crest>(bed+0.00001)*(voice ? 1.78:1.48)
                    && crest>recent*(voice ? 1.32:1.22))) else{continue}
            var start=i
            while start>max(0,i-5) && env[start-1]<env[start] && env[start-1]>threshold*0.32{start-=1}
            if start-last<gap-2{continue}
            starts.append(start);last=start
            if starts.count >= (voice ? 96:512){break}
        }
        var result=[Attack]()
        for (j,k) in starts.enumerated(){
            let stop=j+1<starts.count ? starts[j+1]:count
            let end=min(stop,k+(voice ? 23:12))
            let peak=energy[k..<end].max() ?? 0
            if peak<threshold*0.4{continue}
            let v=energy[k..<end].reduce(Float(0)){$0+$1*$1}
            let hf=edge[k..<end].reduce(Float(0)){$0+$1*$1}
            if v<1e-10{continue}
            let color=min(1,sqrt(hf/v))
            let from=max(0,k*hop-Int(s.sr*0.001))
            let to=min(n,stop*hop)-Int(s.sr*0.001)
            if to-from>hop*3{
                result.append(Attack(start:from,end:to,level:peak,color:color))
            }
        }
        return result
    }
    // U needs the actual attack sequence before choosing any notation or
    // grid. The syllable detector used by the older player deliberately
    // merges notes closer than ~95 ms. A sixteenth triplet at 240 BPM is
    // only 41.67 ms apart. Keep this path independent of drum extraction.
    static func detectUnison(_ input:Sample,bpm:Double,beats:Int,unit:Int=4)->CookRecipe?{
        guard (8000...384000).contains(input.sr),input.duration<=12.0001,
              (20...480).contains(bpm),beats>0,unit>0,
              !input.data.format.isInterleaved,input.data.floatChannelData != nil,
              (1...2).contains(input.data.format.channelCount) else{return nil}
        let items=unisonAttacks(input,step:15/bpm)
        return recipe(input,items:items,bpm:bpm,beats:beats,unit:unit)
    }

    private static func unisonAttacks(_ s:Sample,step:Double)->[Attack]{
        let n=s.n,hop=max(1,Int((s.sr*0.001).rounded()))
        guard n>=hop*5 else{return []}
        let count=(n+hop-1)/hop
        let left=s.l,right=s.r
        defer{withExtendedLifetime(s){}}
        // One millisecond bins, retaining both channels even if opposite
        // in polarity. A picked note can add treble but little total level
        // when the previous note is still ringing.
        let coeff=Float(1-exp(-2*Double.pi*1550/s.sr))
        var lpL:Float=0,lpR:Float=0,softL:Float=0,softR:Float=0
        var body=[Float](repeating:0,count:count),edge=body,power=body,tip=body
        for k in 0..<count{
            let start=k*hop,end=min(n,start+hop)
            var a:Float=0,b:Float=0,p:Float=0,h:Float=0
            for i in start..<end{
                let l=left[i],r=right[i]
                guard l.isFinite && r.isFinite else{return []}
                lpL+=coeff*(l-lpL);lpR+=coeff*(r-lpR)
                let hiL=l-lpL,hiR=r-lpR
                a=max(a,abs(l),abs(r));b=max(b,abs(hiL),abs(hiR))
                // A second high-pass stage isolates a faint pick click
                // even when the fundamental has barely changed level.
                softL+=coeff*(hiL-softL);softR+=coeff*(hiR-softR)
                h=max(h,abs(hiL-softL),abs(hiR-softR))
                p+=max(l*l,r*r)
            }
            body[k]=a;edge[k]=b;power[k]=p/Float(hop);tip[k]=h
        }
        let top=body.max() ?? 0
        guard top>=0.0012 else{return []}
        // Use longer history than the period of low string vibrations.
        // Test each rise against the preceding body and treble separately.
        // A room bed can start on the very first frame. It must not
        // erase a written pickup. Cap the estimate so a held note that
        // fills the file is still eligible to start on frame zero.
        let bed=body.sorted()[count/8]
        let threshold=max(0.0009,min(0.018,top*0.026),min(top*0.42,bed*1.65))
        let spacing=Int(s.sr*0.032)
        var starts=[Int]()
        for k in 0..<count where body[k]>=threshold {
            if let last=starts.last,k*hop-last<spacing{continue}
            let prior=max(0,k-18)..<k,next=k..<min(count,k+6)
            let base=body[prior].max() ?? 0,bright=edge[prior].max() ?? 0
            let loud=body[next].max() ?? 0,sharp=edge[next].max() ?? 0
            let newPeak=loud>1.42*base && body[k]>base*1.08
            let newEdge=sharp>max(2.1*bright,0.08*base) && edge[k]>1.3*bright && loud>0.63*base
            let tipBase=tip[prior].max() ?? 0
            let pluck=tip[k]>max(0.009*base,threshold*0.055,1.9*tipBase) && loud>0.6*base &&
                (tip[next].max() ?? 0)>max(2.6*tipBase,0.014*base)
            let swell=starts.isEmpty && base<threshold && (body[k..<min(count,k+24)].max() ?? 0)>threshold*1.08
            // A dip between articulations need not reach silence. Check
            // for a sharp rebound or a tongued whistle's slower recovery.
            let recent=body[max(0,k-5)..<k].max() ?? 0
            let fast=loud>2.4*base && loud>4.4*recent && body[k]>1.25*recent
            let breath=k>18 && bright>0.18*base && edge[k]>0.12*body[k] && body[k]>body[k-1] &&
                body[k-1]<0.095*base && recent<0.45*base && body[k-2]<0.25*base &&
                (body[k..<min(k+16,count)].max() ?? 0)>0.76*base
            guard newPeak || newEdge || pluck || swell || fast || breath else{continue}
            // Bass strings can cancel for 18 ms then swell without a
            // new attack. Test rises over several string cycles while
            // allowing genuinely fast transients inside that window.
            let history=max(0,k-78)..<k
            let crest=body[history].max() ?? 0
            let abrupt=loud>3.55*base || (loud>1.55*base && sharp>2.4*bright)
            let strike=swell || fast || (breath && base>0.3*crest) ||
                (newPeak && (loud>1.36*crest || abrupt))
            let pick=newEdge && (sharp>1.4*(edge[history].max() ?? 0) || sharp>3.5*bright)
            guard strike || pick || pluck else{continue}
            // One bad sample in the pickup must not turn the opening
            // rest into a downbeat. On a held note a click can look like
            // a new pick even though the underlying tone never changes.
            // Require some continuation of the rise itself, in any band.
            // The short window leaves real 41.7 ms triplets independent.
            if k+2<count {
                let sustain=(k+1)..<min(count,k+7)
                let tail=body[sustain].max() ?? 0
                guard tail>0.10*loud else{continue}
                if !strike {
                    let after=(k+2)..<min(count,k+7)
                    let bodyRise=tail>1.15*base
                    let brightRise=(edge[after].max() ?? 0)>max(1.25*bright,0.10*sharp)
                    let tipRise=(tip[after].max() ?? 0)>max(1.28*tipBase,0.09*tip[k])
                    if !bodyRise && !brightRise && !tipRise{continue}
                }
            }
            // An abrupt release has a sharp edge too. Demand a continuing
            // signal after it, unless the stroke itself grew in amplitude.
            if !strike{
                let release=min(count,k+1)..<min(count,k+7)
                guard (body[release].max() ?? 0)>0.55*base else{continue}
            }
            let floor=max(0.00015,1.05*base,loud*0.07)
            let end=min(n,(k+1)*hop)
            var frame=k*hop
            // A held sound can lift the floor estimate. Trace its first
            // rise back to quiet, preserving any opening rest.
            if swell && !newPeak{
                var j=k
                while j>0 && body[j-1]>max(0.0009,top*0.035) && j>k-140{j-=1}
                if j>0 && j<k && (body[max(0,j-8)..<j].max() ?? 0)<top*0.045{frame=j*hop}
            }else if strike {
                while frame<end-1 && max(abs(left[frame]),abs(right[frame]))<floor{frame+=1}
            }
            frame=max(0,frame-Int(s.sr*0.0004))
            if let last=starts.last,frame-last<spacing{continue}
            starts.append(frame)
            if starts.count>=Int(CookMax){break}
        }
        // A loud strike can raise the global floor above a soft inner
        // note. Recheck only the middle of a plausible measured pair.
        // A score prediction alone can never create an attack. Require a
        // new, sustained rise out of a quiet bed in the actual recording.
        let soft=max(0.0013,bed*3.6,top*0.009)
        if soft<threshold && starts.count>=2 && starts.count<Int(CookMax){
            var recovered=[Int]()
            for (a,b) in zip(starts,starts.dropFirst()){
                if recovered.count+starts.count>=Int(CookMax){break}
                let gap=Double(b-a)/(2*s.sr*step)
                let spans:[Double]=[0.5,2.0/3,1,4.0/3,2,8.0/3,4]
                guard spans.contains(where:{abs(gap-$0)<min(0.20,0.19*$0)}) else{continue}
                let middle=(b+a)/2,radius=min(Int(0.019*s.sr),(b-a)/9)
                let lo=max(18,(max(middle-radius,a+spacing)+hop-1)/hop)
                let hi=min(count-10,min(middle+radius,b-spacing)/hop)
                guard lo<=hi else{continue}
                for k in lo...hi where body[k]>soft {
                    let base=body[k-16..<k].max() ?? 0
                    let peak=body[k..<k+6].max() ?? 0
                    guard peak<threshold,peak>base*4,body[k]>base*1.8,
                          body[k+1..<k+9].filter({$0>max(peak*0.22,base*2)}).count>=4
                    else{continue}
                    let start=max(a+spacing,k*hop-Int(s.sr*0.0004))
                    if b-start>=spacing{recovered.append(start)}
                    break
                }
            }
            if !recovered.isEmpty{starts=(starts+recovered).sorted()}
        }
        // With no transition at all, a stationary noise bed is not a hit.
        // A continuous pitched note still carries a repeating waveform.
        if starts.count==1,bed>top*0.58,n>hop*70 {
            let from=n/3,length=hop*40
            let strideN=max(1,Int(s.sr/12000))
            var crossed=false,periodic=false
            for lag in 1...min(length/2,Int(s.sr/45)){
                var dot:Float=0,total:Float=0
                for i in stride(from:from+lag,to:from+length,by:strideN){
                    let a=left[i],b=left[i-lag],c=right[i],d=right[i-lag]
                    dot+=a*b+c*d;total+=a*a+b*b+c*c+d*d
                }
                if dot<0{crossed=true}
                if crossed && 2*dot>0.6*total{periodic=true;break}
            }
            if !periodic{return []}
        }
        var result=[Attack]()
        for (j,start) in starts.enumerated(){
            let end=j+1<starts.count ? starts[j+1]:n
            guard end-start>=hop*3 else{continue}
            let first=start/hop,last=min(count,(end+hop-1)/hop,first+36)
            var full:Float=0,treble:Float=0,level:Float=0
            for k in first..<last{
                full+=body[k]*body[k];treble+=edge[k]*edge[k]
                level=max(level,power[k])
            }
            guard level>0,full>0 else{continue}
            result.append(Attack(start:start,end:end,level:sqrt(level),color:min(1,sqrt(treble/full))))
        }
        return result
    }

    static func detect(_ input:Sample,bpm:Double,beats:Int,unit:Int=4)->CookRecipe?{
        guard (8000...384000).contains(input.sr),input.duration<=12.0001,
              (20...480).contains(bpm),beats>0 else{return nil}
        return recipe(input,items:attacks(input,voice:true),bpm:bpm,beats:beats,unit:unit)
    }
    private static func recipe(_ input:Sample,items:[Attack],bpm:Double,beats:Int,unit:Int)->CookRecipe?{
        guard let first=items.first,let high=items.map({$0.level}).max(),high>0 else{return nil}
        // The performer decides exactly where the loop closes. Leading wait
        // is ignored, while pauses between attacks and after the last one stay.
        let span=input.n-first.start
        let length=Double(span)/input.sr
        let timing=CookTiming(frames48:Int((length*48000).rounded()),
                              tempo10:Int((bpm*10).rounded()),offset:first.start)
        let colors=items.map{$0.color},lo=colors.min()!,hi=colors.max()!
        let hits=items.map{item in
            CookHit(position:Float(item.start-first.start)/Float(span),
                level:max(0.17,min(1,pow(item.level/high,0.63))),
                color:hi-lo>0.09 ? (item.color-lo)/(hi-lo):item.color)
        }
        let phrase=CookRecipe(hits:hits,bars:length*bpm>Double(beats)*Double(unit)*22.5 ? 2:1,timing:timing)
        return phrase.valid ? phrase:nil
    }

    private struct Donor {
        let sample:Sample,stroke:Attack
        var color:Float=0,force:Float=0,quality:Float=1
    }

    // Keep the mid detector's exact attacks and margins. Add only real
    // articulations which cancel in the sum, not a second view of a hit
    // or a single bad sample. The stereo isolator guards both boundaries.
    private static func kitAttacks(_ s:Sample)->[Attack]{
        let mid=attacks(s,voice:false)
        guard s.data.format.channelCount==2 else{return mid}
        let l=s.l,r=s.r,window=Int(s.sr*0.032)
        var extra=[Attack](),next=0
        for var a in attacks(s,voice:false,side:true){
            while next<mid.count && mid[next].start<a.start-window{next+=1}
            if next<mid.count && mid[next].start<=a.start+window{continue}
            if next<mid.count{a.end=min(a.end,mid[next].start)}
            var sum:Float=0,diff:Float=0,peak:Float=0
            for i in a.start..<min(a.end,a.start+window){
                let x=l[i]+r[i],y=l[i]-r[i]
                sum+=x*x;diff+=y*y;peak=max(peak,y*y)
            }
            if diff>1.1*sum && diff>4*peak{extra.append(a)}
        }
        return extra.isEmpty ? mid:(mid+extra).sorted{$0.start<$1.start}
    }

    // Measure only the isolated PCM, before any tail extension. Silence
    // after a tiny fragment cannot make it score like a long ringing hit.
    private static func quality(_ s:Sample,_ cut:Attack)->Float{
        let bin=max(1,Int(s.sr*0.005)),n=min(cut.end-cut.start,36*bin)
        let l=s.l+cut.start,r=s.r+cut.start
        var head:Float=0,peak:Float=0,body:Float=0,late:Float=0
        for i in stride(from:0,to:n,by:bin){
            var power:Float=0
            for j in i..<min(i+bin,n){power+=l[j]*l[j]+r[j]*r[j]}
            peak=max(peak,power)
            if i<5*bin{head=max(head,power)}
            if i>=3*bin{body+=power}
            if i>=16*bin{late+=power}
        }
        guard peak>1e-10 else{return 0}
        let front=min(1,head/peak)
        let weight=min(1,sqrt(body/(4*peak)))
        let sustain=min(1,sqrt(late/peak))
        let space=min(1,Float(n)/Float(30*bin))
        return front*(0.18+0.28*weight+0.30*sustain+0.24*space)
    }

    private static func donors(_ files:[Sample],unison:Bool)->[Donor]{
        var entries=[Donor]()
        for s in files{
            let list=unison ? kitAttacks(s):attacks(s,voice:false)
            for a in list.prefix(files.count>1 ? 1:list.count) where a.level>0.0002 && a.end-a.start>Int(s.sr*0.025){
                entries.append(Donor(sample:s,stroke:a))
            }
        }
        guard let high=entries.map({$0.stroke.level}).max(),high>0 else{return []}
        entries.removeAll{$0.stroke.level<high*0.105}
        let lo=entries.map{$0.stroke.color}.min()!,hi=entries.map{$0.stroke.color}.max()!
        return entries.compactMap{d in
            let a=d.stroke,s=d.sample
            let cut=unison ? UnisonStroke.isolated(s,a):a
            guard cut.end-cut.start>32 else{return nil}
            let color=hi-lo>0.06 ? (a.color-lo)/(hi-lo):a.color
            let q=unison ? quality(s,cut):1
            return Donor(sample:s,stroke:cut,color:color,force:sqrt(a.level/high),quality:q)
        }
    }

    // At most six actual, isolated strokes. Start with a full accent
    // and a quieter answer, then fill gaps in brightness and strength.
    private static func unisonPalette(_ entries:[Donor])->[(Sample,Float,Float)]{
        var chosen=[Int](),out=[(Sample,Float,Float)]()
        for _ in 0..<min(6,entries.count){
            var best:Int?,score = -Float.infinity
            for i in entries.indices where !chosen.contains(i){
                let x=entries[i]
                guard x.quality>0.10 else{continue}
                var value=x.force-0.42*x.color
                if chosen.count==1{value=1-x.force}
                if chosen.count>=2{
                    value=chosen.map{j in
                        let y=entries[j]
                        return abs(x.color-y.color)+0.60*abs(x.force-y.force)
                    }.min() ?? 0
                }
                value+=0.38*x.quality
                if value>score{score=value;best=i}
            }
            guard let i=best else{break}
            chosen.append(i)
            let d=entries[i]
            if let clip=strokeSample(d.sample,d.stroke,naturalRelease:true){out.append((clip,d.color,d.force))}
        }
        return out
    }

    func material(from files:[Sample])->[Sample]{
        picked(Self.donors(files,unison:false),order:nil)
    }

    func kit(from files:[Sample],order:[Int])->([Sample],[(Sample,Float,Float)]){
        let entries=Self.donors(files,unison:true)
        return (picked(entries,order:order),Self.unisonPalette(entries))
    }
    private func picked(_ entries:[Donor],order unisonOrder:[Int]?)->[Sample]{
        guard valid,!entries.isEmpty else{return []}
        let unison=unisonOrder != nil
        var out=[Sample](),prior = -1,cache=[Int:Sample]()
        for index in unisonOrder ?? Array(hits.indices){
            guard hits.indices.contains(index) else{return []}
            let h=hits[index]
            // Establish the requested timbre first. Prefer an intact take
            // to a truncated one only among close colours and dynamics.
            func distance(_ d:Donor)->Float{
                abs(d.color-h.color)+0.38*abs(d.force-h.level)
            }
            var best=0,score=Float.infinity
            for i in entries.indices{
                let value=distance(entries[i])+(!unison && i==prior ? 0.085:0)
                if value<score{score=value;best=i}
            }
            if unison{
                let anchor=entries[best]
                score=Float.infinity
                for i in entries.indices{
                    let d=entries[i]
                    guard abs(d.color-anchor.color)<0.16,abs(d.force-anchor.force)<0.28 else{continue}
                    // The same hit can have a slightly different first
                    // analysis bin when it also sits at sample zero.
                    let benefit=d.quality-anchor.quality
                    let preference:Float=abs(benefit)>0.05 ? 0.28*benefit:0
                    let value=distance(d)-preference+(i==prior ? 0.045:0)
                    if value+0.0005<score{score=value;best=i}
                }
            }
            prior=best
            if let sample=cache[best]{out.append(sample);continue}
            let d=entries[best]
            guard let sample=Self.strokeSample(d.sample,d.stroke,naturalRelease:unison) else{return []}
            cache[best]=sample
            out.append(sample)
        }
        return out
    }
}
