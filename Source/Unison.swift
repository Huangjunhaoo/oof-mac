import Foundation
import AVFoundation

struct TakeClock {
    let bar:Int
    let step:Double
    var phase:Double
    // This pattern is rotated to the bar where recording actually began.
    var pattern:[Int]=[]
    func widths(_ count:Int)->[Int]{
        (0..<count).map{pattern.isEmpty ? bar:pattern[$0%pattern.count]}
    }
    // Map each recorded bar to its own unit interval. U's renderer scales
    // the local fraction by the current conductor's bar at playback.
    func position(_ raw:Double,widths:[Int])->Double{
        if phase != 0 {
            let t=(raw+phase)/Double(bar*widths.count)
            return t-floor(t)
        }
        var local=raw
        for (i,width) in widths.enumerated(){
            if local<Double(width){return (Double(i)+local/Double(width))/Double(widths.count)}
            local-=Double(width)
        }
        return 1.0.nextDown
    }

    func placement(_ recipe:CookRecipe,rate:Double,frames:Int)->(Int,[Int])?{
        guard let timing=recipe.timing,recipe.valid,(1...64).contains(bar),
              pattern.allSatisfy({(1...64).contains($0)}),pattern.first.map({$0==bar}) ?? true,
              step.isFinite,step>0,phase.isFinite,rate.isFinite,rate>0,frames>timing.offset else{return nil}
        let scale=rate*step,n=Double(frames)/scale
        guard n.isFinite,n<=4160 else{return nil}
        let raw=recipe.hits.map{h in
            (Double(timing.offset)+(Double(frames-timing.offset)*Double(h.position)).rounded())/scale
        }
        guard let last=raw.last else{return nil}
        // Use unrounded attacks, never their notation, to decide whether
        // the player entered a new bar. The detector includes 0.4 ms of
        // pre-roll. A real note after a full opening rest remains in bar 2.
        let sizes=widths(65)
        var bars=1,end=Double(sizes[0])
        let lead=0.00065/step
        while bars<65 {
            let next=Double(sizes[bars])
            let stopGrace=min(0.70*next,4+0.14/step)
            if last+lead<end && (n-end<next*0.5 || n-end<=stopGrace){break}
            // A final isolated attack at the stop edge can be a slightly
            // late closing stroke. Do not wrap it into the starting rest.
            let close=min(0.45,0.055/step)
            let oneLate=raw.count>1 && raw[raw.count-2]<end-lead && last>=end-lead && last<=end+close
            if oneLate && n-end<=min(1.45,0.16/step){break}
            end+=next;bars+=1
        }
        guard bars<=64 else{return nil}
        let measures=Array(sizes.prefix(bars)),cycle=bars*bar
        let positions=raw.map{t -> Int in
            let x=position(t,widths:measures)*Double(cycle)
            return min(cycle-1,max(0,Int(x.rounded())))
        }
        return (bars,positions)
    }
}

struct UnisonPlan:Codable, Equatable {
    let recipe:CookRecipe
    let bar:Int,bars:Int
    let slots:[Int]
    // Original projects have only a bar length. Keep 6/8 distinct from 3/4
    // on new takes without changing the old grid or any of the PCM offsets.
    var unit:Int?=nil
    var grouping:BarChoice?=nil
    // Original attack times in units of one complete take, including
    // pre-roll and any wrapped pickup. The integer slots stay reversible.
    var played:[Double]?=nil
    // Measured in sixteenths. Optional for old projects and fixed meters.
    var recordedBars:[Int]?=nil
    var valid:Bool{
        recipe.valid && (1...64).contains(bar) && (1...64).contains(bars) &&
        (unit.map{[2,4,8].contains($0) && bar%$0==0} ?? true) &&
        (grouping.map{$0.steps==bar && $0.unit==unit} ?? true) &&
        (played.map{$0.count==slots.count && $0.allSatisfy{$0.isFinite && $0>=0 && $0<1}} ?? true) &&
        (recordedBars.map{$0.count==bars && $0.first==bar && $0.allSatisfy{(1...64).contains($0)}} ?? true) &&
        slots.count==recipe.hits.count && slots.allSatisfy{(0..<bar*bars).contains($0)}
    }
    // Older imports subtracted the first onset before quantizing. Only
    // repair a complete PCM take whose entire grid matches that old rule.
    // Already aligned sessions, trimmed voices and custom grids stay intact.
    func restoringLeadIn(_ voice:CookVoice?)->UnisonPlan{
        guard played==nil,valid,slots.first==0,let voice,let timing=recipe.timing,
              voice.original.n-voice.sample.n==timing.offset else{return self}
        let step=150.0/Double(timing.tempo10)
        let rate=voice.original.sr,frames=voice.original.n
        let lead=Double(timing.offset)/(rate*step)
        guard lead>=0.5 else{return self}
        let old=recipe.hits.map{hit in
            let sample=Double(timing.offset)+Double(voice.sample.n)*Double(hit.position)
            return Int((sample/(rate*step)-lead).rounded())%(bar*bars)
        }
        guard slots==old,
              let (count,grid)=TakeClock(bar:bar,step:step,phase:0).placement(recipe,rate:rate,frames:frames)
        else{return self}
        return UnisonPlan(recipe:recipe,bar:bar,bars:count,slots:grid,unit:unit,grouping:grouping)
    }
    func timed(_ clock:TakeClock,voice:CookVoice)->UnisonPlan{
        guard played==nil,valid,let timing=recipe.timing,
              clock.step>0,clock.step.isFinite,clock.phase.isFinite else{return self}
        let sizes=clock.widths(bars),frames=Double(voice.sample.n)
        let scale=voice.sample.sr*clock.step
        var result=self
        result.recordedBars=sizes.allSatisfy{$0==bar} ? nil:sizes
        result.played=recipe.hits.map{hit in
            let attack=Double(timing.offset)+(frames*Double(hit.position)).rounded()
            return clock.position(attack/scale,widths:sizes)
        }
        return result
    }
    func recoveringTiming(_ voice:CookVoice?)->UnisonPlan{
        guard valid,let voice,let timing=recipe.timing,
              voice.original.n-voice.sample.n==timing.offset else{return self}
        let clock=TakeClock(bar:bar,step:150.0/Double(timing.tempo10),phase:0,pattern:recordedBars ?? [])
        guard let (n,grid)=clock.placement(recipe,rate:voice.sample.sr,frames:voice.original.n) else{return self}
        if n==bars{return grid==slots ? timed(clock,voice:voice):self}
        // Only fix auto-generated extra bars with matching raw time stamps
        // and legacy slots. Never rewrite a custom grid or a wrapped pickup.
        guard n==bars-1,recordedBars==nil,let played else{return self}
        let cycle=Double(bars*bar)
        for (j,h) in recipe.hits.enumerated(){
            let at=(Double(timing.offset)+(Double(h.position)*Double(voice.sample.n)).rounded())/(voice.sample.sr*clock.step)
            guard abs(played[j]*cycle-at)<0.0001,slots[j]==min(Int(cycle)-1,Int(at.rounded())) else{return self}
        }
        return UnisonPlan(recipe:recipe,bar:bar,bars:n,slots:grid,unit:unit,grouping:grouping).timed(clock,voice:voice)
    }
    // Collisions and wrapped pickups must agree with the events sent to U.
    // An unused syllable must not influence the next stroke or its velocity.
    var events:[Int] {
        var picked=[Int:Int]()
        for (j,slot) in slots.enumerated(){
            if let old=picked[slot],recipe.hits[old].level>=recipe.hits[j].level{continue}
            picked[slot]=j
        }
        return picked.keys.sorted().map{picked[$0]!}
    }
    // Keep every measured note, even if two or more share a printed slot.
    // Only projects without recorded timing retain the old grid.
    var triggers:[Int] {
        guard let played else{return events}
        return slots.indices.sorted{played[$0]<played[$1]}
    }
    var grid:[Double]?{
        guard valid,let played else{return nil}
        return UnisonGrid.fit(played,widths:recordedBars ?? Array(repeating:bar,count:bars))
    }
    // The score and the drum sequencer use identical, derived targets.
    func positions(barSize:Int)->[Double]{
        if let grid{return triggers.map{grid[$0]}}
        let cycle=Double(barSize*bars),original=Double(bar*bars)
        return triggers.map{j in
            let nominal=Double(slots[j])/original
            return nominal==0 ? 0:min(cycle-1,max(1,(nominal*cycle).rounded()))/cycle
        }
    }
}
struct SavedUnison:Codable {
    let plan:UnisonPlan
    let path:String?
    let sound:CookSound
    let enabled:Bool
}
// Short cuts in a busy kit can end in the middle of a ringing drum.
// Borrow only its clean decay, never the stick attack or the next note.
// Prepare the short release once per distinct donor, off the audio thread.
private struct DrumRelease {
    struct Match {
        let lag:Int, gain:Float, fit:Float
    }
    let anchor:Int, width:Int, end:Int
    let choices:[Match]

    init?(_ s:Sample,_ start:Int,_ n:Int,_ peak:Float){
        let ms=max(1,Int((s.sr*0.001).rounded()))
        let join=n-9*ms, overlap=7*ms
        let lo=11*ms,hi=min(46*ms,join-22*ms)
        guard peak>0.0001,hi>lo,n<420*ms,n+start+3*ms<s.n else{return nil}
        let l=s.l+start,r=s.r+start
        func power(_ from:Int)->Float{
            var sum:Float=0
            for i in from..<(from+overlap){sum+=l[i]*l[i]+r[i]*r[i]}
            return sum
        }
        let bed=power(join),previous=power(join-overlap)
        let rms=sqrt(bed/Float(2*overlap))/peak
        // A natural decay to silence needs no help. Neither should a
        // new rising edge or a sudden final spike be carried forward.
        guard rms>0.048,bed<2.15*previous else{return nil}
        var safe=hi
        for gap in stride(from:overlap,through:hi,by:overlap/2){
            if power(join-gap)>3.6*bed{safe=gap-overlap/2;break}
        }
        guard safe>=lo else{return nil}
        let hop=max(1,ms/12)
        func measure(_ gap:Int,_ step:Int)->Match{
            var xy:Float=0,xx:Float=0,yy:Float=0
            for i in stride(from:join,to:join+overlap,by:step){
                let j=i-gap
                xx+=l[i]*l[i]+r[i]*r[i]
                yy+=l[j]*l[j]+r[j]*r[j]
                xy+=l[i]*l[j]+r[i]*r[j]
            }
            let fit=xy/sqrt(max(1e-20,xx*yy))
            return Match(lag:gap,gain:min(1,sqrt(xx/max(1e-12,yy))),fit:fit)
        }
        func match(_ a:Int,_ b:Int)->Match{
            var best=measure(a,hop)
            for gap in stride(from:a,to:b+1,by:hop){
                let v=measure(gap,hop)
                if v.fit>best.fit{best=v}
            }
            let center=best.lag
            best=measure(center,1)
            for gap in max(a,center-hop)...min(b,center+hop){
                let v=measure(gap,1)
                if v.fit>best.fit{best=v}
            }
            return best
        }
        // Both channels share the lag. Alternate compatible lengths on
        // noisy tails, and keep a single phase match on strongly tonal kits.
        let mid=(lo+safe)/2
        var a=match(lo,mid),b=match(mid,safe)
        if b.fit>a.fit{swap(&a,&b)}
        guard a.fit>0.035 else{return nil}
        choices=b.fit>0 && (a.fit<0.65 || b.fit>a.fit-0.09) ? [a,b]:[a]
        let life=36+Int(58*min(1,max(0,a.fit)))+Int(16*min(1,rms*5))
        anchor=join;width=overlap;end=n+life*ms
    }

    func write(_ src:UnsafeMutablePointer<Float>,_ dst:UnsafeMutablePointer<Float>,_ scale:Float){
        var cursor=anchor,prior=scale,part=0
        while cursor<end{
            let m=choices[part%choices.count],gain=prior*m.gain
            for j in 0..<min(m.lag,end-cursor){
                let i=cursor+j
                var v=src[anchor-m.lag+j]*gain
                if j<width{
                    let t=Float(j)/Float(width),x=t*t*(3-2*t)
                    v=x*v+(1-x)*src[anchor+j]*prior
                }
                let t=Float(i-anchor)/Float(end-1-anchor)
                let amp=(1-t)*(1-t)*(1+2*t)
                dst[i]=v*amp*amp
            }
            cursor+=m.lag;prior=gain;part+=1
        }
    }
}
extension CookRecipe {
    // The detector's next attack is a hard boundary for reading source PCM.
    static func strokeSample(_ s:Sample,_ cut:Attack,naturalRelease:Bool=false)->Sample?{
        guard cut.start>=0,cut.end<=s.n,cut.end-cut.start>32 else{return nil}
        let cap=min(Int(s.sr*1.5),192_000)
        let limit=min(cap,cut.end-cut.start),hop=max(1,Int(s.sr*0.005))
        let left=s.l+cut.start,right=s.r+cut.start
        var n=limit,quiet=0,peak:Float=0
        var history=[Float](repeating:0,count:6)
        for i in stride(from:0,to:limit,by:hop){
            let end=min(i+hop,limit)
            var top:Float=0
            for j in i..<end{top=max(top,abs(left[j]),abs(right[j]))}
            // The attack finder listens to a mono sum. A second hit that
            // cancels in mono can still be loud in either stereo channel.
            if i>=hop*14,peak>0,top>peak*0.025,top>3.5*(history.max() ?? 0){
                n=i-hop
                break
            }
            history[(i/hop)%history.count]=top
            peak=max(peak,top)
            quiet=top<peak*0.0015 ? quiet+1:0
            if quiet>=9 && i>=hop*14{n=end;break}
        }
        let release=naturalRelease ? DrumRelease(s,cut.start,n,peak):nil
        let frames=release?.end ?? n
        guard n>32,let pcm=AVAudioPCMBuffer(pcmFormat:s.data.format,frameCapacity:AVAudioFrameCount(frames)) else{return nil}
        pcm.frameLength=pcm.frameCapacity
        let scale=min(5,0.66/max(0.01,peak))
        // A short fade before the next strike keeps tightly spaced drums
        // open. Only a very long ringing sound reaching the cap fades early.
        let fadeTime=n==cap ? 0.050:min(0.011,max(0.004,Double(n)/s.sr*0.04))
        let fade=Float(max(1,min(n/3,Int(s.sr*fadeTime))))
        for c in 0..<Int(pcm.format.channelCount){
            let dst=pcm.floatChannelData![c],src=s.data.floatChannelData![c]+cut.start
            if let release{
                for i in 0..<release.anchor{dst[i]=src[i]*scale}
                release.write(src,dst,scale)
                continue
            }
            for i in 0..<n{
                let x=min(1,Float(n-1-i)/fade)
                dst[i]=src[i]*scale*x*x*(3-2*x)
            }
        }
        return Sample(data:pcm,name:s.name)
    }
}

// Analyze the original kit once, off the audio thread. Every event remains
// at its written slot. Each routed deck supplies its own stereo stroke.
enum UnisonStroke {
    // A kit hit can carry a second stroke inside the coarse detector's
    // 55 ms holdoff, or one which disappears in a mono sum. Listen to
    // the actual stereo donor at 2 ms resolution. A new body or a new
    // treble attack has to persist into another window. A lone stick
    // spike or a slowly ringing drum is not a reason to lose its tail.
    static func isolated(_ s:Sample,_ cut:CookRecipe.Attack)->CookRecipe.Attack{
        var hit=aligned(s,cut)
        let hop=max(1,Int((s.sr*0.002).rounded()))
        let n=min(hit.end-hit.start,Int(s.sr*1.5),192_000)
        guard n>=16*hop else{return hit}
        let l=s.l+hit.start,r=s.r+hit.start
        let coeff=Float(1-exp(-2*Double.pi*1800/s.sr))
        var lpL:Float=0,lpR:Float=0,crest:Float=0
        var body=[Float](),edge=[Float]()
        body.reserveCapacity(n/hop);edge.reserveCapacity(n/hop)
        for k in 0..<(n/hop){
            var power:Float=0,bright:Float=0
            for i in (k*hop)..<((k+1)*hop){
                let x=l[i],y=r[i]
                lpL+=coeff*(x-lpL);lpR+=coeff*(y-lpR)
                let a=x-lpL,b=y-lpR
                power+=x*x+y*y;bright+=a*a+b*b
            }
            body.append(sqrt(power));edge.append(sqrt(bright))
            crest=max(crest,body[k])
            guard k>=15,crest>0 else{continue}
            let j=k-1,prior=(j-9)..<j
            let bed=body[prior].max() ?? 0,treble=edge[prior].max() ?? 0
            let strike=body[j]>max(0.055*crest,1.70*bed) && body[k]>max(0.04*crest,1.25*bed)
            let stick=edge[j]>max(0.022*crest,3.0*treble) && edge[k]>max(0.013*crest,1.8*treble)
            if strike || stick {
                // Leave one window of margin for the leading edge. The
                // normal donor fade still runs up to this boundary.
                hit.end=hit.start+(j-1)*hop
                break
            }
        }
        return hit
    }

    // Leave one millisecond in front of the first real transient. The
    // coarse detector can lead it by several 5 ms hops in a busy loop.
    // Trim the kit donor only, never the take or its written rests.
    static func aligned(_ s:Sample,_ cut:CookRecipe.Attack)->CookRecipe.Attack{
        var hit=cut
        let left=s.l,right=s.r
        let end=min(cut.end,cut.start+Int(s.sr*0.032))
        var peak:Float=0
        for i in cut.start..<end{peak=max(peak,abs(left[i]),abs(right[i]))}
        guard peak>0.0001 else{return cut}
        var i=cut.start
        while i<end && max(abs(left[i]),abs(right[i]))<0.16*peak{i+=1}
        let lead=Int(s.sr*0.001)
        // A ringing drum can already be above the threshold when the
        // coarse cut starts. Look for a second, steep rise over that bed.
        // Keep a clean leading attack and a slow kick's first cycle intact.
        if lead>0,end-cut.start>3*lead{
            let target=0.44*peak
            var j=cut.start
            while j<end && max(abs(left[j]),abs(right[j]))<target{j+=1}
            if j-cut.start>3*lead,j<end{
                var power:Float=0
                for k in (j-3*lead)..<(j-lead){
                    let v=max(abs(left[k]),abs(right[k]))
                    power+=v*v
                }
                let quiet=0.21*peak
                if power<Float(2*lead)*quiet*quiet{i=j}
            }
        }
        if i-cut.start>lead*2 && i<end {
            hit.start=i-lead
        }
        return hit
    }

    // The donor has already been peak-normalised to 0.66. A narrow stick
    // spike can use that whole budget, leaving the drum itself buried.
    // Measure the attack and body separately, then apply a single, smooth
    // envelope to both channels. No new samples, filters or delayed copies.
    // Only touch private U cuts, once per unique buffer on the loader queue.
    private static func shape(_ s:Sample){
        let a=Int(s.sr*0.007),b=Int(s.sr*0.018),c=Int(s.sr*0.044),d=Int(s.sr*0.092)
        let end=min(s.n,d)
        guard end>b,a>0 else{return}
        let l=s.l,r=s.r
        var attack:Float=0,body:Float=0,power:Float=0
        for i in 0..<end{
            let peak=max(abs(l[i]),abs(r[i]))
            if i<b{attack=max(attack,peak)}
            if i>=a{
                body=max(body,peak)
                if i<c{power+=peak*peak}
            }
        }
        guard attack>0.002 else{return}
        // Bound each side of the crossfade by the peak across its whole
        // support. Dense hits need less filling than high-crest percussion.
        let rms=sqrt(power/Float(min(c,end)-a))
        let front=min(1.58,0.84/attack)
        let fill=max(0,min(1,(0.19-rms)/0.16))*min(1,rms*140)
        let middle=min(1.18+0.48*fill,0.80/max(0.001,body))
        func smooth(_ t:Float)->Float{t*t*(3-2*t)}
        for i in 0..<end{
            let g:Float
            if i<a{g=front}
            else if i<b{g=front+(middle-front)*smooth(Float(i-a)/Float(b-a))}
            else if i<c{g=middle}
            else{g=middle+(1-middle)*smooth(Float(i-c)/Float(d-c))}
            l[i]*=g
            if l != r{r[i]*=g}
        }
    }

    // Preserve a single attack when two kicks would cancel or when the
    // two tracks contain the same recording. Otherwise give the clearer
    // front edge priority, with some extra weight for body on strong beats.
    static func balance(_ a:Sample,_ b:Sample,strong:Bool)->(Float,Float){
        let n=min(1680,Int(min(a.duration,b.duration)*48000))
        guard n>0 else{return (1,0)}
        let al=a.l,ar=a.r,bl=b.l,br=b.r
        let sa=a.sr/48000,sb=b.sr/48000,ma=a.n-1,mb=b.n-1
        var aa:Float=0,bb:Float=0,ab:Float=0,la:Float=0,lb:Float=0
        var lowA:Float=0,lowB:Float=0,earlyA:Float=0,earlyB:Float=0
        for i in 0..<n{
            let j=min(ma,Int(Double(i)*sa)),k=min(mb,Int(Double(i)*sb))
            let x=(al[j]+ar[j])*0.5,y=(bl[k]+br[k])*0.5
            la+=0.024*(x-la);lb+=0.024*(y-lb)
            aa+=x*x;bb+=y*y;ab+=x*y
            lowA+=la*la;lowB+=lb*lb
            if i<480{earlyA+=x*x;earlyB+=y*y}
        }
        let correlation=ab/sqrt(max(1e-12,aa*bb))
        let body:Float=strong ? 0.72:0.08
        let preferB=bb+earlyB+body*lowB > 1.18*(aa+earlyA+body*lowA)
        if correlation < -0.24 || correlation > 0.68 || (lowA>0.42*aa && lowB>0.42*bb){
            return preferB ? (0,1):(1,0)
        }
        return preferB ? (0.41,0.91):(0.91,0.41)
    }

    // The detector's 1 ms peak has a compressed range and a floor so that
    // even whispers survive transcription. Read the original performance
    // once, before choosing a kit, to recover the actual touch of each hit.
    // This private copy never changes saved hit positions or vocal playback.
    static func expression(_ plan:UnisonPlan,voice:CookVoice?)->CookRecipe {
        var result=plan.recipe
        guard plan.valid,let s=voice?.sample,let timing=result.timing,
              abs(Double(s.n)*48000/s.sr-Double(timing.frames48))<=1 else{return result}
        let notes=plan.triggers
        guard notes.count>1 else{return result}
        let starts=result.hits.map{Int((Double($0.position)*Double(s.n)).rounded())}
        let hop=max(1,Int((0.003*s.sr).rounded()))
        let l=s.l,r=s.r
        defer{withExtendedLifetime(s){}}
        func energy(_ start:Int,_ end:Int)->Float {
            guard end>start else{return 0}
            var sum:Float=0
            for i in start..<end {
                let a=l[i],b=r[i]
                sum+=max(a*a,b*b)
            }
            return sum/Float(end-start)
        }
        var strengths=[Float](repeating:0,count:starts.count)
        for j in notes {
            let start=starts[j]
            let stop=min(j+1<starts.count ? starts[j+1]:s.n,start+14*hop)
            guard start<stop else{continue}
            // Weigh the transient and body separately. A brief pick click
            // is evidence of an attack, but it cannot dominate a whole take.
            let prior=energy(max(0,start-4*hop),max(0,start-hop))
            var peak:Float=0,body:Float=0
            var bins=0
            for offset in stride(from:start,to:stop,by:hop) {
                let e=energy(offset,min(stop,offset+hop))
                peak=max(peak,e)
                body+=e;bins+=1
            }
            // A new pick above a ringing note must not inherit the full
            // energy of that note. Retain a floor for legato passages.
            let power=0.52*peak+0.48*body/Float(bins)
            strengths[j]=sqrt(max(0.34*power,power-0.65*prior))
        }
        let ranked=notes.map{strengths[$0]}.sorted()
        guard let high=ranked.last,high>0,high.isFinite else{return result}
        // One isolated accent can be much louder than the entire remaining
        // phrase. Share the reference between it and the strongest other
        // stroke in log level, only once there is a phrase to compare.
        // A pair of strong notes (or a short pickup) retains its full range.
        let upper=max(high*0.64,ranked[(ranked.count-1)*9/10])
        let runnerUp=ranked[ranked.count-2]
        let support:Float=ranked.count>=4 ? max(0.32,sqrtf(min(1,2*runnerUp/high))):1
        let center=(upper*0.78+high*0.22)*support
        // Leave room above the body of the phrase for a final crescendo.
        // Both pieces meet at 65% force, with the loudest note at unity.
        let shoulder:Float=0.65*center
        let knee:Float=0.25
        let kneeLevel=1.15*powf(knee,0.89)-0.15
        for j in notes {
            let h=result.hits[j]
            let original=powf(h.level,1/0.63)
            let x=strengths[j]
            let dynamic:Float = x<=shoulder ? x/center : 0.65+0.35*(x-shoulder)/(high-shoulder)
            let force=min(1,0.82*dynamic+0.18*original)
            // A hard minimum used to flatten quiet rolls. The lower curve
            // stays audible but preserves the ordering of adjacent taps.
            let u=force/knee
            let level:Float = force<knee ? 0.02+(kneeLevel-0.02)*u*(0.25+0.75*u)
                                         : min(1,1.15*powf(force,0.89)-0.15)
            result.hits[j]=CookHit(position:h.position,level:level,color:h.color)
        }
        return result
    }

    static func arrange(_ plan:UnisonPlan,expression:CookRecipe,files:[Sample])->([Sample],[Float],[(Sample,Float,Float)]){
        guard plan.valid,!files.isEmpty else{return ([],[],[])}
        // As in the original U, choose by what the player actually played.
        // An identical hit doesn't become a kick just because it landed on 1.
        let notes=plan.triggers
        let (strokes,kit)=expression.kit(from:files,order:notes)
        guard strokes.count==notes.count else{return ([],[],[])}
        for (sample,_,_) in kit{shape(sample)}
        var prepared=Set<ObjectIdentifier>()
        for s in strokes where prepared.insert(ObjectIdentifier(s.data)).inserted{shape(s)}
        let unit=plan.unit ?? (plan.bar%4==0 ? 4:2)
        let meter=plan.grouping ?? BarChoice.allCases.first{$0.steps==plan.bar && $0.unit==unit}
        var arranged=[Int:(Sample,Float)]()
        for (i,j) in notes.enumerated(){
            let level=expression.hits[j].level,slot=plan.slots[j],at=slot%plan.bar
            // Meter is a subtle dynamic inflection only. Keep the player's
            // ghost notes, rather than suppressing quick notes a second time.
            let head=at%unit==0 && (at==0 || meter?.group(at/unit)==true)
            let touch:Float=head ? 1.025:at%unit==0 ? 1.008:1
            arranged[plan.played==nil ? slot:j]=(strokes[i],(0.18+0.82*level)*touch)
        }
        let keys=plan.played==nil ? plan.slots:Array(plan.slots.indices)
        return (keys.map{arranged[$0]!.0},keys.map{arranged[$0]!.1},kit)
    }
}

final class UnisonTrack {
    let plan:UnisonPlan
    let voice:CookVoice?
    let grid:[Double]?
    let drums:[Sample]
    let drumGains:[Float]
    let backing:[Sample]
    let backingGains:[Float]
    var hasDrums:Bool{drums.count==plan.slots.count || backing.count==plan.slots.count}
    var paired:Bool{voice != nil && hasDrums}
    var eventCount:Int{plan.triggers.count}
    let kits:[[(Sample,Float,Float)]]
    init(_ plan:UnisonPlan,voice:CookVoice?,files:[Sample],secondary:[Sample]=[]){
        self.plan=plan.restoringLeadIn(voice).recoveringTiming(voice);self.voice=voice
        grid=self.plan.grid
        let expression=UnisonStroke.expression(self.plan,voice:voice)
        let first=UnisonStroke.arrange(self.plan,expression:expression,files:files)
        let second=UnisonStroke.arrange(self.plan,expression:expression,files:secondary)
        drums=first.0;drumGains=first.1
        backing=second.0;backingGains=second.1
        kits=[first.2,second.2]
    }
    static func analyze(_ sample:Sample,clock:TakeClock,bpm:Double,unit:Int,files:[Sample],imported:Bool,signature:BarChoice?=nil,secondary:[Sample]=[])->UnisonTrack?{
        guard let recipe=CookRecipe.detectUnison(sample,bpm:bpm,beats:max(1,clock.bar/max(1,unit)),unit:unit),
              let voice=CookVoice(sample,recipe:recipe) else{return nil}
        // An import starts at file frame zero. CookVoice trims its donor
        // buffer for clean playback; placement puts that offset back once.
        var anchor=clock
        if imported{anchor.phase=0}
        guard let (bars,slots)=anchor.placement(recipe,rate:sample.sr,frames:sample.n) else{return nil}
        let grouping=signature.flatMap{$0.steps==clock.bar && $0.unit==unit ? $0:nil}
        let plan=UnisonPlan(recipe:recipe,bar:clock.bar,bars:bars,slots:slots,unit:unit,grouping:grouping)
        return UnisonTrack(plan.timed(anchor,voice:voice),voice:voice,files:files,secondary:secondary)
    }
    // Quantize the first attack of each connected phrase, not each syllable.
    // An onset inside a held note is still a drum cue. A second hit rounded
    // into the same slot must not throw away any of the source recording.
    private func voicePhrases(_ s:Sample,peak:Float)->[Int:Range<Int>] {
        let left=s.l,right=s.r
        let starts=plan.recipe.hits.map{Int((Double($0.position)*Double(s.n)).rounded())}
        let quiet=max(0.0001,min(0.006,peak*0.018))
        let gap=max(1,Int(s.sr*0.024)),window=Int(s.sr*0.065)
        func hasRest(_ i:Int)->Bool {
            let end=starts[i]
            var run=0
            for j in max(starts[i-1],end-window)..<end {
                run=max(abs(left[j]),abs(right[j]))<quiet ? run+1:0
                if run>=gap{return true}
            }
            return false
        }
        var phrases=[Int:Range<Int>]()
        let slots=plan.slots
        var first=0
        for i in 1..<slots.count where slots[i] != slots[i-1] {
            // A wrapped pickup is heard before the remainder of its take.
            // The playback boundary is independent of its source position.
            if slots[i]<slots[i-1] || hasRest(i){
                phrases[slots[first]]=starts[first]..<starts[i]
                first=i
            }
        }
        phrases[slots[first]]=starts[first]..<s.n
        return phrases
    }
    func build()->OpaquePointer?{
        guard plan.valid,hasDrums || voice != nil,let result=sprout_unison_new(Int32(plan.bars)) else{return nil}
        var ok=false
        defer{if !ok{sprout_unison_free(result)}}
        let slots=plan.slots
        var phrases=[Int:Range<Int>]()
        var voiceGain:Float=1
        if let s=voice?.sample {
            var peak:Float=0
            for i in 0..<s.n{peak=max(peak,s.peak(i))}
            voiceGain=min(16,0.78/max(0.001,peak))
            phrases=voicePhrases(s,peak:peak)
        }
        for (lane,kit) in kits.enumerated(){
            for (s,color,force) in kit{
                let loaded=withExtendedLifetime(s){
                    sprout_unison_color(result,Int32(lane),s.l,s.r,Int32(s.n),s.sr,color,force)
                }
                guard loaded==1 else{return nil}
            }
        }
        var usedA=[ObjectIdentifier:Int32](),usedB=[ObjectIdentifier:Int32]()
        for (index,j) in plan.triggers.enumerated(){
            let slot=slots[j]
            guard sprout_unison_event(result,Double(slot)/Double(plan.bar*plan.bars))==1 else{return nil}
            if let grid{
                guard sprout_unison_timing(result,grid[j])==1 else{return nil}
            }
            // Keep the natural attack and tail. Do not boost the drum
            // twice on top of touch and the dedicated drum fader.
            if drums.indices.contains(j) {
                let s=drums[j],key=ObjectIdentifier(s.data),gain=drumGains[j]
                if let source=usedA[key]{
                    guard sprout_unison_reuse(result,0,source,gain,1,0)==1 else{return nil}
                }else{
                    let added=withExtendedLifetime(s){sprout_unison_part(result,0,s.l,s.r,Int32(s.n),s.sr,gain)}
                    guard added==1 else{return nil}
                    usedA[key]=Int32(index)
                }
            }
            if backing.indices.contains(j) {
                let s=backing[j],unit=plan.unit ?? (plan.bar%4==0 ? 4:2)
                let strong=slot%unit==0 && plan.recipe.hits[j].level>=0.55
                let weights=drums.indices.contains(j) ? UnisonStroke.balance(drums[j],s,strong:strong):(Float(0),Float(1))
                let key=ObjectIdentifier(s.data),gain=backingGains[j]
                if let source=usedB[key]{
                    guard sprout_unison_reuse(result,2,source,gain,weights.0,weights.1)==1 else{return nil}
                }else{
                    let added=withExtendedLifetime(s){sprout_unison_backing(result,s.l,s.r,Int32(s.n),s.sr,gain,weights.0,weights.1)}
                    guard added==1 else{return nil}
                    usedB[key]=Int32(index)
                }
            }
            if let s=voice?.sample,let phrase=phrases.removeValue(forKey:slot){
                let start=phrase.lowerBound
                guard start>=0,phrase.upperBound<=s.n,phrase.count>=16 else{return nil}
                let added=withExtendedLifetime(s){sprout_unison_part(result,1,s.l+start,s.r+start,Int32(phrase.count),s.sr,voiceGain)}
                guard added==1 else{return nil}
            }
        }
        ok=true
        return result
    }
}
extension Player {
    var savedUnison:SavedUnison?{
        guard let u=unison else{return nil}
        return SavedUnison(plan:u.plan,path:u.voice?.savedURL?.path,sound:unisonSound,enabled:false)
    }
    func syncUnisonMix(){
        let mode=unisonEnabled && unison != nil ? unisonSound.rawValue : -1
        sprout_unison_follow(pool.core,Int32(unisonFollow))
        sprout_unison_mode(pool.core,Int32(mode))
    }
    var canUnison:Bool{
        if let u=unison{return u.paired}
        guard let older=cookSlot else{return false}
        let p=cookActive ? pool:older.other
        return p.speech != nil && !p.voiceOnly
    }
    var missingUnisonSource:Bool{route(.unison) == .b && secondPlayer?.ready != true}
    func setUnisonEnabled(_ enabled:Bool){
        if enabled {warnRoute(missingUnisonSource ? "齐奏 · 请先载入 B 轨或选 A+B":"")}
        unisonEnabled=enabled && unison?.paired==true && !missingUnisonSource
        if unisonEnabled{
            unisonSound = .both
            if dubSolo{dubSolo=false;sprout_material_mix(pool.core,Int32(voiceMix),0)}
        }
        syncUnisonMix()
    }
    func acceptUnison(_ u:UnisonTrack,prepared:OpaquePointer,choice:CookSound,enabled:Bool){
        if unison !== u{quickAudioEdited=true}
        unison=u
        unisonSound=u.voice==nil ? .drums:(!u.hasDrums ? .voice:choice)
        unisonPending=true
        sprout_unison_publish(pool.core,prepared)
        setUnisonEnabled(enabled)
    }
    func reattachUnison(){
        guard let u=unison else{return}
        guard let prepared=u.build() else{setUnisonEnabled(false);return}
        acceptUnison(u,prepared:prepared,choice:unisonSound,enabled:unisonEnabled)
    }
    func clearUnison(){
        guard cooking == .idle,!busy else{return}
        if unison != nil{
            setUnisonEnabled(false);sprout_unison_publish(pool.core,nil)
            quickAudioEdited=true
            unison=nil;unisonPending=false;notice=""
        }else{clearCook()}
    }
    func toggleUnison(){
        guard cooking == .idle,!busy,!dubArmed else{return}
        if unison != nil{
            guard canUnison else{return}
            setUnisonEnabled(!unisonEnabled)
            if !missingUnisonSource{notice=""}
        }else if cookSlot != nil{
            if cookActive{swapCook()}
            else if canUnison{cookSound = .both;swapCook()}
        }
    }
}
