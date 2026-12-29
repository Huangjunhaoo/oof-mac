import Foundation
import AVFoundation
import Combine

enum CookPage:String,CaseIterable {
    case small="小声音", phrase="乐句", unison="齐奏"
}

enum PhrasePlayback:Int,Codable,CaseIterable {
    case normal=0,seven,three,glitch8,glitch6
    var title:String { ["普通循环","错位 7/8","错位 3/4","Glitch 8","Glitch 6"][rawValue] }
    var hint:String {
        switch self {
        case .normal:return "按原来的小节循环。只改变乐句的播放方式。"
        case .seven:return "左边播完整句，右边循环前 7/8。左边播 7 轮后重新对齐。"
        case .three:return "左边播完整句，右边循环前 3/4。左边播 3 轮后重新对齐。"
        case .glitch8,.glitch6:return "整句分成 "+(self == .glitch8 ? "8":"6")+" 份，左右独立跳段、重复、倒放或加速。演变超过 50% 时偶尔半速。Q 锁定这一轮。"
        }
    }
}

struct PhraseSettings:Codable,Equatable {
    var enabled=true
    var volume=100
    var density=100
    var shuffle=0
    var evolution=0
    var playback:PhrasePlayback = .normal
    var valid:Bool { (0...200).contains(volume) && [density,shuffle,evolution].allSatisfy{(0...100).contains($0)} }
}

extension PhraseSettings {
    // Older projects and sessions used only the shared Quick Cook fader.
    init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        enabled=try c.decode(Bool.self,forKey:.enabled)
        volume=try c.decodeIfPresent(Int.self,forKey:.volume) ?? 100
        density=try c.decode(Int.self,forKey:.density)
        shuffle=try c.decode(Int.self,forKey:.shuffle)
        evolution=try c.decode(Int.self,forKey:.evolution)
        playback=try c.decodeIfPresent(PhrasePlayback.self,forKey:.playback) ?? .normal
    }
}

// A project stores sparse playback edits alongside untouched PCM.
struct PhraseMark:Codable,Equatable {
    let source:Int32,target:Int32
}

// Keep the complete take, including rests. A U take's syllable offsets and
// matching drum samples do not belong to this recording.
final class PhraseTake {
    let sample:Sample
    let bars:Int
    let marks:[PhraseMark]
    let recordingTrim:Float
    // Measure once, after the mic has stopped. A single linear gain for
    // both channels preserves the actual dynamics, rests and stereo image.
    // Never alter the input tap, the monitor, an import, or stored PCM.
    static func replayTrim(_ sample:Sample)->Float {
        let left=sample.l,right=sample.r,window=max(1,Int(sample.sr*0.05))
        // Analyze only the original span. RecordWindow pads partial
        // bars with exact zeros. Its last partial window must not look
        // like a change in dynamics when the entire take is room noise.
        var first=0,last=sample.n
        while last>first && left[last-1]==0 && right[last-1]==0{last-=1}
        while first<last && left[first]==0 && right[first]==0{first+=1}
        guard first<last else{return 1}
        var peak:Float=0,loudest:Float=0,quietest=Float.infinity
        var best=first,windows=0
        for start in stride(from:first,to:last,by:window){
            let end=min(last,start+window)
            var energy:Float=0
            for i in start..<end{
                let x=max(abs(left[i]),abs(right[i]))
                peak=max(peak,x)
                energy+=x*x
            }
            if peak>=0.78{return 1}
            if energy>loudest{loudest=energy;best=start}
            if end-start==window && energy>Float(window)*1e-9{
                quietest=min(quietest,energy);windows+=1
            }
        }
        let rms=sqrt(loudest/Float(window))
        guard peak>=0.0012,rms>0.0005 else{return 1}
        // A sustained whistle can be as steady as the room noise. Check
        // for a repeating waveform before lifting a very quiet flat bed.
        if peak<0.025 && windows>=3 && quietest>loudest*0.55{
            let n=min(window,last-best)
            let step=max(1,Int(sample.sr/12000))
            var a:Float=0,b:Float=0
            for i in best..<(best+n){a+=abs(left[i]);b+=abs(right[i])}
            let data=(a>=b ? left:right)+best
            var negative=false,periodic=false
            for lag in 1...max(1,min(n/4,Int(sample.sr/80))){
                var dot:Float=0,power:Float=0
                for i in stride(from:lag,to:n,by:step){
                    let x=data[i],y=data[i-lag]
                    dot+=x*y;power+=x*x+y*y
                }
                if dot<0{negative=true}
                if negative && 2*dot>0.65*power{periodic=true;break}
            }
            if !periodic{return 1}
        }
        // Match the range available to a soft material slice. One trim
        // for the whole take, independent of the length of rests and the
        // Quick Cook/phrase faders. Never attenuate an already loud take.
        return max(1,min(Float(PhraseMaxTrim),0.78/peak,0.22/rms))
    }
    init(_ sample:Sample,bars:Int,marks:[PhraseMark]=[],recordingTrim:Float=1){
        self.recordingTrim=recordingTrim
        self.marks=marks
        self.sample=sample
        self.bars=bars
    }
    lazy var peaks:[Float]={
        var data=[Float](repeating:0,count:144)
        for i in stride(from:0,to:sample.n,by:max(1,sample.n/72000)){
            let j=min(data.count-1,i*data.count/sample.n)
            data[j]=max(data[j],sample.peak(i))
        }
        let top=max(Float(0.0001),data.max() ?? 1)
        return data.map{sqrt($0/top)}
    }()
    func publish(to pool:Pool,joinFrames:Int32=0)->Bool{
        guard (1...16).contains(bars),(1...Float(PhraseMaxTrim)).contains(recordingTrim),
              sample.n>=16,sample.duration<=MicCapture.maximum,
              Bank.validPCM(sample.data) else{return false}
        guard marks.count<=128 else{return false}
        let sources=marks.map(\.source),targets=marks.map(\.target)
        guard withExtendedLifetime(sample,{
            sprout_loop_load_timed(pool.core,sample.l,sample.r,Int32(sample.n),sample.sr,Int32(bars),
                recordingTrim,sources,targets,Int32(marks.count),joinFrames)
        })==1 else{return false}
        pool.installedPhrase=self
        return true
    }
}

// Publish a whole range and cursor together. Only the waveform observes
// the 60 Hz source position, independent of the transport and score.
final class PhraseSourceHead:ObservableObject {
    @Published private(set) var point:SproutLoopCursor?
    func reset(){if point != nil{point=nil}}
    func follow(_ core:OpaquePointer,at frame:Int64){
        var c=SproutLoopCursor()
        guard frame>=0,sprout_loop_cursor(core,frame,&c) != 0 else{reset();return}
        if let p=point,p.position==c.position,p.phase==c.phase,
           p.start==c.start,p.end==c.end,p.active==c.active,p.dual==c.dual,p.second==c.second{return}
        point=c
    }
}

final class PhraseHead:ObservableObject {
    @Published private(set) var phase:Float=0
    func set(_ value:Float) {
        let p=value.isFinite ? max(0,min(1,value)):0
        if p != phase { phase=p }
    }
    func reset(){set(0)}
}

extension Player {
    var phraseOn:Bool{phraseLoop != nil && phraseSettings.enabled && !phraseCapturing}
    func sendPhraseControls(){
        let s=phraseSettings
        guard s.valid else{return}
        // Legacy U swaps the entire player. Current U is faded on the
        // render thread at the instant the accompaniment becomes active.
        let audibleVolume=cookActive && unison==nil ? 0:s.volume
        sprout_loop_playback(pool.core,phraseOn ? 1:0,Int32(voiceMix),Int32(audibleVolume),
                                 Int32(s.density),Int32(s.shuffle),Int32(s.evolution),Int32(s.playback.rawValue))
    }
    // A pool can return after a reversible A/B comparison. Reconcile its
    // take by identity, never resubmit PCM on a knob turn or a fader move.
    func syncPhraseLoop(){
        if pool.installedPhrase !== phraseLoop {
            if let take=phraseLoop {
                guard take.publish(to:pool) else{
                    sprout_loop_controls(pool.core,0,0,100,0,0)
                    notice="乐句载入失败，录音仍保留"
                    return
                }
            }else{
                sprout_loop_clear(pool.core)
                pool.installedPhrase=nil
            }
            phraseHead.reset()
        }
        sendPhraseControls()
        refreshPhrase()
    }
    func refreshPhrase(presented:Int64?=nil){
        let pending=phraseOn && playing && sprout_loop_pending(pool.core) != 0
        if phrasePending != pending{phrasePending=pending}
        guard phraseOn,playing,!pending else{phraseHead.reset();return}
        if let frame=presented{
            phraseHead.follow(pool.core,at:frame)
        }
    }
    @discardableResult func acceptPhrase(_ sample:Sample,bars:Int,
                                         marks:[PhraseMark]=[],joinFrames:Int32=0,recordingTrim:Float=1)->Bool{
        let next=PhraseTake(sample,bars:bars,marks:marks,recordingTrim:recordingTrim)
        guard next.publish(to:pool,joinFrames:joinFrames) else{return false}
        phraseLoop=next
        quickAudioEdited=true
        phraseSettings.enabled=true
        phraseHead.reset()
        if dubSolo {dubSolo=false;syncVoiceMix()}
        refreshPhrase()
        notice=""
        return true
    }
    func clearPhraseLoop(){
        guard !busy,cooking == .idle,!dubArmed,phraseLoop != nil else{return}
        phraseLoop=nil
        quickAudioEdited=true
        syncPhraseLoop()
        notice=""
    }
    func togglePhrase(){
        guard ready,!busy,!dubArmed,cooking == .idle,phraseLoop != nil else{return}
        endDubAudition()
        if !playing {
            phraseSettings.enabled=true
            if dubSolo{dubSolo=false;syncVoiceMix()}
            start()
        }else{
            phraseSettings.enabled.toggle()
            if phraseSettings.enabled && dubSolo{dubSolo=false;syncVoiceMix()}
        }
        refreshPhrase()
    }

    // Use the presented A cursor that also drives the waveform and record
    // gate. The B track can be in a completely different time signature.
    var cookBarCount:Int{
        if mixedActive{return max(1,displayCount)}
        let length=max(1,displayBarSize)
        return max(1,(displayCycle+length-1)/length)
    }
    var cookBar:Int{
        if !playing || pulse<0{return 1}
        return min(cookBarCount,max(1,mixedActive ? barInPattern+1:pulse/max(1,displayBarSize)+1))
    }
    var cookBeatCount:Int{max(1,displayBarSize/max(1,activeUnit))}
    var cookBeat:Int{
        if !playing || pulse<0{return 1}
        return min(cookBeatCount,1+pulse%max(1,displayBarSize)/max(1,activeUnit))
    }
    var cookClockText:String{
        if !ready{return "A 轨未载入"}
        if freeCook{return "A  自由循环"}
        return "A  \(cookBar)/\(cookBarCount) 小节   \(cookBeat)/\(cookBeatCount) 拍"
    }
}
