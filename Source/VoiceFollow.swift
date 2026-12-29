import Foundation
import AVFoundation

// Each candidate is a real onset in the input stream. Only the original
// audio up to the next onset (or a short, natural release) can be submitted.
struct FollowSlice {
    let start:Double,rate:Double,score:Float
    let target:Int64,epoch:UInt32,bar:Int
    let audio:[Float]
}

// One serial worker, with a small window of context across tap callbacks.
// The independent static entry points also support offline tests.
final class VoiceFollower {
    // Clock bars count sixteenths. Different groups and denominators can
    // share the same number of steps, while Free has no quantized grid.
    private static let gridSteps=Set(BarChoice.allCases.filter{$0 != .recorded}.map{Int32($0.steps)})
    private let rate:Double
    private let hop:Int
    private let material:Bool
    // Keep the source at its natural length, up to two beats at 40 BPM.
    // The renderer applies the shorter tempo-dependent limit on each hit.
    private let materialLimit:Int
    private let rejectSteadyNoise:Bool
    private var capped=false
    private var materialID:Int64=0
    private var materialSum:Float=0
    private var materialFrames=0
    private var decayHistory:UInt8=0
    private var lastBody:Float=0,lastBrightness:Float=0
    private var frame=[Float](),previous=[Float](),piece=[Float]()
    private var frameTime=0.0,lastEnd=0.0
    private var slow:Float=0,body:Float=0,base:Float=0.001
    private var energy:Float=0,history:Float=0,ceiling:Float=0.025
    private let highpass:Float,bright:Float
    private var epoch:UInt32=0
    private var began = -10.0,limit=0.0
    private var target:Int64=0,bar=0
    private var peak:Float=0,top:Float=0,floorAtStart:Float=0
    private var loud=0,quiet=0,active=false
    private var priorTick:Int64 = -1
    private var pending:FollowSlice?

    init(rate:Double,material:Bool=false,rejectSteadyNoise:Bool=true){
        self.rate=rate;self.material=material
        self.rejectSteadyNoise=rejectSteadyNoise
        materialLimit=Int(rate*3)
        hop=max(1,Int((rate*0.005).rounded()))
        highpass=Float(1-exp(-2*Double.pi*82/rate))
        bright=Float(1-exp(-2*Double.pi*1650/rate))
        frame.reserveCapacity(hop);previous.reserveCapacity(hop)
        piece.reserveCapacity(material ? materialLimit+hop:Int(rate*0.36))
        if material{base=0.0002}
    }
    func reset(){
        frame.removeAll(keepingCapacity:true);previous.removeAll(keepingCapacity:true)
        piece.removeAll(keepingCapacity:true);pending=nil;active=false
        capped=false;materialFrames=0;quiet=0;decayHistory=0
        energy=0;history=0;base=material ? 0.0002:0.001;slow=0;body=0;ceiling=0.025
        priorTick = -1;began = -10;lastEnd=0
    }
    static func quantized(_ time:Double,_ c:LiveClock)->Int64?{
        guard time.isFinite,c.tick>=0,c.host.isFinite,(0.031...0.751).contains(c.stepSeconds),
              gridSteps.contains(c.bar),abs(time-c.host)<1.0 else{return nil}
        // Timestamp against the performance clock (not the tap arrival).
        // A slight preference for nearby eighth notes reduces boundary jitter.
        let phase=Double(c.tick)+(time-c.host)/c.stepSeconds
        let eighth=(phase*0.5).rounded()*2
        let exact=abs(phase-eighth)<0.54 ? eighth:phase.rounded()
        let next=Int64(exact)+Int64(c.bar)
        return next>c.tick ? next:nil
    }
    func accept(_ input:[Float],count:Int,start:Double,clock:LiveClock,emit:(FollowSlice)->Void){
        guard count>0,count<=input.count else{return}
        if !material{
            guard start.isFinite,clock.tick>=0,clock.bar != FreeSteps else{return}
            if clock.epoch != epoch || (lastEnd>0 && abs(start-lastEnd)>0.018){reset()}
        }
        // Material timing is measured in samples. The host stamp is only a
        // hint for the optional comparison against loudspeaker bleed.
        epoch=clock.epoch
        let stamp=start.isFinite ? start:lastEnd
        lastEnd=stamp+Double(count)/rate
        for i in 0..<count{
            if frame.isEmpty{frameTime=stamp+Double(i)/rate}
            let sample=input[i].isFinite ? min(1,max(-1,input[i])):0
            slow+=highpass*(sample-slow)
            frame.append(sample-slow)
            if frame.count==hop {
                process(clock,emit)
                swap(&frame,&previous);frame.removeAll(keepingCapacity:true)
            }
        }
    }
    private func process(_ c:LiveClock,_ emit:(FollowSlice)->Void){
        var v:Float=0,edge:Float=0,high:Float=0
        for s in frame{
            body+=bright*(s-body)
            let f=s-body
            v+=s*s;edge+=f*f;high=max(high,abs(s))
        }
        let rms=sqrt(v/Float(hop)),hf=sqrt(edge/Float(hop))
        let value=rms+hf*0.34
        if material{collect(value,high,hf/max(rms,0.000001),emit);return}
        // A valley-sensitive onset detector and a separate, slower noise
        // estimate. A held vowel, fan or a rising gain alone is not a pulse.
        let age=frameTime-began
        let minGap=max(0.093,min(0.16,c.stepSeconds*0.7))
        let threshold=max(0.0027,base*3.3,ceiling*0.071)
        let rising=value>max(history*1.62,energy*1.15) && value>threshold
        if rising && age>=minGap,let destination=Self.quantized(frameTime,c){
            if active{finish(emit)}
            active=true;began=frameTime;target=destination;bar=Int(c.bar)
            loud=0;quiet=0;top=0;peak=0;floorAtStart=base
            piece.removeAll(keepingCapacity:true)
            piece.append(contentsOf:previous)
            // Plosives/fricatives can be short, vowels get more body.
            let color=min(1,hf/max(0.0001,rms))
            limit=min(0.315,max(0.135,c.stepSeconds*(1.95-0.68*Double(color))))
        }
        if active{
            piece.append(contentsOf:frame);peak=max(peak,high);top=max(top,value)
            if value>max(floorAtStart*2.1,0.0015){loud+=1}
            if value<max(floorAtStart*1.8,top*0.09){quiet+=1}else{quiet=0}
            if quiet>=5 || frameTime-began>=limit{finish(emit)}
        }
        ceiling=max(value,ceiling*0.991)
        if value<base{base+=0.09*(value-base)}
        else if !active{base+=0.016*(min(value,base*2.6)-base)}
        base=max(0.00028,min(0.15,base))
        history+=((value<history) ? 0.37:0.16)*(value-history)
        energy=value
        // Keep the clearest event in each cell. Do not duplicate syllables.
        if let hold=pending,frameTime-hold.start>min(0.39,c.stepSeconds+0.17),
           !active || target != hold.target{send(emit)}
    }
    // A material slice has no rhythmic destination. Preserve the consonant
    // and vowel together until a rest, a distinct new attack, or the cap.
    private func collect(_ value:Float,_ high:Float,_ brightness:Float,_ emit:(FollowSlice)->Void){
        let rising=value>max(history*1.45,energy*1.1)
        let attack=value>max(0.00048,base*2.45) && (rising || materialFrames==0)
        // A consonant or stick can begin in the previous note's release.
        // Require a sharper jump on low notes, where the 5 ms envelope
        // itself can pulse with the waveform or a slow vibrato.
        let jump=brightness>0.2 ? value>energy*1.32:value>max(energy*1.56,history*2.1)
        // Bridge 5–30 ms dropouts only inside an established sound that
        // comes back at a similar level and colour. Keep fresh hits intact.
        let resumed=active && materialFrames>=48 && (quiet>0 || energy<lastBody*0.32) && quiet<7 &&
            lastBody>top*0.26 && value<lastBody*1.45 &&
            abs(brightness-lastBrightness)<0.105
        // Interference between held pitches can make a 5 ms window jump
        // repeatedly. Require a new peak, a change of colour or a real
        // re-attack after decay. Look back five frames, allowing the first
        // samples of an attack to have crossed the last frame boundary.
        let falling=(decayHistory & 0b11111)==0b11111 || (decayHistory & 0b111110)==0b111110
        let fresh=value>top*1.15 || value>lastBody*2.9 || abs(brightness-lastBrightness)>0.18 ||
            (falling && value>0.32*top)
        let separated = !resumed && (quiet>=4 || (materialFrames>=11 && energy<top*0.65 && jump && fresh))
        decayHistory=(decayHistory << 1) | (value<energy*1.04 && value<0.95*top ? 1:0)
        if attack && ((!active && !capped) || separated){
            if active{emitMaterial(emit)}
            active=true;capped=false;began=frameTime-Double(previous.count)/rate;floorAtStart=base
            peak=0;top=0;loud=0;quiet=0;materialSum=0;materialFrames=0;lastBody=0;decayHistory=0
            piece.removeAll(keepingCapacity:true)
            piece.append(contentsOf:previous)
        }
        if active || capped{
            if active{piece.append(contentsOf:frame)}
            peak=max(peak,high);top=max(top,value)
            materialFrames+=1;materialSum+=value
            if value>max(0.00032,floorAtStart*1.75){loud+=1}
            if value<max(0.00022,floorAtStart*1.45,top*0.075){quiet+=1}
            else{
                // Remember the body over several frames. The high-pass
                // filter itself can ring into the first frame of a rest.
                quiet=0
                let blend:Float=lastBody==0 ? 1:0.16
                lastBody+=blend*(value-lastBody)
                lastBrightness+=blend*(brightness-lastBrightness)
            }
            if quiet>=7 && materialFrames>=23{
                if active{emitMaterial(emit)}
                capped=false
            }else if active && rejectSteadyNoise && materialFrames==60 && quiet==0 &&
                     top<materialSum/60*1.4 && !hasPitch(){
                // Learn already-running broadband noise before the next
                // attack. A steady pitched note can start at sample zero.
                base=max(base,min(0.15,materialSum/60))
                active=false
            }else if active && piece.count>=materialLimit{
                emitMaterial(emit)
                // A held sound produces one candidate, even on a long take.
                capped=true
            }
        }
        if value<base{base+=0.1*(value-base)}
        else if !active && !capped{base+=0.025*(min(value,base*2.2)-base)}
        base=max(0.0001,min(0.15,base))
        history+=(value<history ? 0.35:0.16)*(value-history)
        energy=value
    }
    // Probe 50 ms at ~8 kHz only when the level looks like a steady fan.
    // A pitched wave repeats after a zero crossing, unlike smooth rumble.
    private func hasPitch()->Bool{
        let step=max(1,Int((rate/8000).rounded()))
        let size=Int(rate*0.05)/step,start=piece.count/2
        var x=[Float](repeating:0,count:size)
        for i in x.indices{
            let first=start+i*step
            for j in first..<(first+step){x[i]+=piece[j]}
        }
        var crossed=false
        for lag in 1...size/4{
            var dot:Float=0,power:Float=0
            for i in lag..<size{
                let a=x[i],b=x[i-lag]
                dot+=a*b;power+=a*a+b*b
            }
            if dot<0{crossed=true}
            if crossed && 2*dot>0.6*power{return true}
        }
        return false
    }
    private func emitMaterial(_ emit:(FollowSlice)->Void){
        active=false
        guard loud>=3,peak>=0.0008,top>=max(0.0005,floorAtStart*2.45) else{return}
        let end=min(piece.count-max(0,quiet-2)*hop,materialLimit)
        materialID+=1
        emit(FollowSlice(start:began,rate:rate,score:top*0.8+peak*0.2,
                         target:materialID,epoch:epoch,bar:0,audio:Array(piece.prefix(end))))
    }
    private func send(_ emit:(FollowSlice)->Void){
        if let event=pending,event.target>priorTick{emit(event);priorTick=event.target}
        pending=nil
    }
    private func finish(_ emit:(FollowSlice)->Void){
        active=false
        guard loud>=3,peak>=0.006,top>=max(0.003,floorAtStart*3.1),target>priorTick else{return}
        // Trim quiet tails without clipping the transient. Peak compensation
        // is limited, so a soft syllable remains softer than a shouted one.
        let end=min(piece.count-max(0,quiet-2)*hop,Int(rate*0.34))
        guard end>=hop*3 else{return}
        let gain=min(8,0.68/peak,0.65/sqrt(max(0.005,peak)))
        let score=top*0.8+peak*0.2
        if let old=pending{
            if target<old.target || (target==old.target && score<=old.score){return}
            if target>old.target{send(emit)}
        }
        let clip=piece.prefix(end).map{min(0.69,max(-0.69,$0*gain))}
        pending=FollowSlice(start:began,rate:rate,score:score,target:target,epoch:epoch,bar:bar,audio:clip)
    }
    func flush(_ emit:(FollowSlice)->Void){
        if material{
            if active{
                piece.append(contentsOf:frame)
                emitMaterial(emit)
            }
            return
        }
        if active{finish(emit)}
        send(emit)
    }

    // Compare actual output audio and input over plausible acoustic delays.
    // Use a low-rate normalized correlation so gain differences cancel.
    static func bleed(_ event:FollowSlice,reference:[Float],count:Int,end:Double)->Bool{
        // The monitor keeps only about a second. Compare a recent part of
        // a sustained note while retaining the onset for shorter sounds.
        let duration=Double(event.audio.count)/event.rate
        let skip=max(0,Int((duration-0.55)*2000))
        let start=event.start-(event.bar==0 ? 0:0.005)+Double(skip)/2000
        let available=min(250,Int(duration*2000)-skip)
        guard available>=54,count>=available*24,count<=reference.count,
              end.isFinite,abs(start-end)<1.5 else{return false}
        let nominal=Int(((start-end)*2000).rounded())+count/24
        let lo=max(0,nominal-330),hi=min(count/24-available,nominal+92)
        guard hi>=lo else{return false}
        func reduce(_ input:[Float],_ i:Int,_ span:Double)->Float{
            let a=Int(Double(i)*span),b=min(input.count,Int(Double(i+1)*span))
            var sum:Float=0
            if b>a{for j in a..<b{sum+=input[j]}}
            return sum/Float(max(1,b-a))
        }
        let source=(0..<available).map{reduce(event.audio,$0+skip,event.rate/2000)}
        let output=(lo..<(hi+available)).map{reduce(reference,$0,24)}
        let sourceE=source.reduce(Float(0)){$0+$1*$1}
        guard sourceE>0.000001 else{return false}
        for off in 0...(hi-lo){
            var dot:Float=0,power:Float=0
            for j in 0..<available{
                let y=output[off+j];dot+=y*source[j];power+=y*y
            }
            if power>0.00001 && dot*dot>0.31*sourceE*power{return true}
        }
        return false
    }
}

