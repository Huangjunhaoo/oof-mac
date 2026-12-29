import Foundation
import AVFoundation
import AppKit
import Synchronization

// AudioQueue presentation time and input tap host times share the Mach
// clock. No Timer or UI redraw is responsible for opening the input cut.
struct RecordWindow {
    var host:Double
    let step:Double,bar:Int,unit:Int
    var duration:Double { Double(bar)*step }
    // Rotate the actual pattern to the first recorded bar. Repeated
    // signatures cannot be located by searching for the first matching size.
    var pattern:[Int]=[]
    var signature:BarChoice?=nil

    private static func mixed(_ choices:[BarChoice],start:Int,host:Double,step:Double)->RecordWindow {
        let i=start%choices.count, target=choices[i]
        let pattern=choices.indices.map{choices[(i+$0)%choices.count].steps}
        return RecordWindow(host:host,step:step,bar:target.steps,unit:target.unit,pattern:pattern,signature:target)
    }

    static func forPhraseImport(_ p:Player)->RecordWindow {
        let step=15/p.deckBPM
        if p.meterPattern.count>1 {
            let start=p.playing ? max(0,p.barInPattern+1):0
            return mixed(p.meterPattern,start:start,host:0,step:step)
        }
        return RecordWindow(host:0,step:step,bar:p.displayBarSize,unit:p.activeUnit,signature:p.activeMeter)
    }

    // Convert once off the render thread. Keep the downbeat and every
    // gap, even when the first sound occurs near the end of the bar.
    func phraseAudio(_ source:Sample)->(Sample,Int)?{
        guard step.isFinite,step>0,bar>0,Bank.validPCM(source.data),
              source.duration<=MicCapture.maximum+1/source.sr else{return nil}
        let clip=Bank.highQuality(source)
        guard clip.sr==48000,clip.n>=576 else{return nil}
        let sizes=pattern.isEmpty ? [bar]:pattern
        let limit=Int(MicCapture.maximum*clip.sr)
        var ticks=0,bars=0,frames=0
        for i in 0..<16 {
            ticks+=sizes[i%sizes.count]
            let n=Int((Double(ticks)*step*clip.sr).rounded())
            if i>0 && n>clip.n {
                let over=clip.n-frames,span=n-frames
                // A stop just after a short or alternating bar can be
                // closer to the *following* line. Don't pad that silence
                // into another measure. Preserve deliberately held rests
                // near a complete bar and count from the original gate.
                let grace=min(Int(0.70*Double(span)),Int((4*step+0.14)*clip.sr))
                if over*2<span || over<=grace {
                    guard let last=(frames..<clip.n).last(where:{clip.peak($0)>0.001}) else{break}
                    if (last-frames)*2<span && !PhraseTiming.hasAttack(clip,from:frames){
                        // A continuous release belongs to the same phrase.
                        // Keep the audible decay with a short margin even
                        // when the stop gesture follows a longer silence.
                        frames=min(clip.n,last+1+960)
                        break
                    }
                }
            }
            bars=i+1;frames=n
            if n>=clip.n{break}
        }
        // At the 16-bar ceiling keep any remaining audio within the
        // original 12-second limit rather than truncating the recording.
        frames=min(frames,limit)
        if bars==16 && frames<clip.n && (frames..<clip.n).contains(where:{clip.peak($0)>0.001}) {
            frames=min(limit,clip.n)
        }
        let copied=min(clip.n,frames)
        guard copied>=576,(0..<copied).contains(where:{clip.peak($0)>0.001}),
              let b=AVAudioPCMBuffer(pcmFormat:clip.data.format,frameCapacity:AVAudioFrameCount(frames)) else{return nil}
        b.frameLength=b.frameCapacity
        for c in 0..<Int(b.format.channelCount){
            let dst=b.floatChannelData![c]
            dst.update(from:clip.data.floatChannelData![c],count:copied)
            if frames>copied{(dst+copied).initialize(repeating:0,count:frames-copied)}
        }
        guard Bank.validPCM(b) else{return nil}
        return (Sample(data:b,name:"Quick Cook · 乐句"),bars)
    }

    static func next(_ p:Player,frame:Int64,host:Double)->RecordWindow? {
        var point=SproutCursor()
        guard frame>=0,host.isFinite,sprout_cursor(p.pool.core,frame,&point) != 0,
              sprout_cursor_pending(p.pool.core,point.plan)==0,
              point.borrowed==0,point.bar>0,point.nextBarFrame>frame,point.stepFrames>0 else{return nil}
        // A linked B may be waiting for A's next downbeat after a
        // return to equal speed. Its own previous phase is temporary.
        if let a=p.leader,a.activeMeterLinked,a.speed==p.speed {
            var lead=SproutCursor()
            if sprout_cursor(a.pool.core,frame,&lead) != 0,lead.borrowed==0,lead.ticks==point.ticks,
               lead.ticks==Int32(a.speed.ticks),lead.nextBarFrame != point.nextBarFrame {
                return next(a,frame:frame,host:host)
            }
        }
        let start=host+Double(point.nextBarFrame-frame)/48_000
        // The UI can be one refresh behind the recording gate. Read the
        // ratio from this cursor, including a free-running A as grid source.
        let ticks=p.freeCook ? DeckSpeed.normal.ticks:p.speed.ticks
        let step=point.stepFrames/48_000 * (Double(ticks)/Double(max(1,point.ticks)))
        if point.count>1 {
            guard p.meterPattern.count==Int(point.count),point.position>=0 else{return nil}
            return mixed(p.meterPattern,start:Int(point.position)+1,host:start,step:step)
        }
        let meter=BarChoice.byCode[Int(point.signature)] ?? .recorded
        return RecordWindow(host:start,step:step,bar:Int(point.bar),
                            unit:meter == .recorded ? p.pool.sourceUnit:meter.unit,signature:meter)
    }
}

// The engine can warm up before the first audible timestamp is available.
// Publish one immutable target per take. No request ever reuses a prior gate.
final class RecordGate {
    private let lock=NSLock()
    private var target:RecordWindow?
    // Latch before starting a take. A late input marks the same physical
    // downbeat with a later host timestamp. Do not also shift the PCM.
    let compensation:Double
    init(compensation:Double=0){
        self.compensation=InputTiming.valid(compensation) ? compensation:0
    }
    static var now:Double { AVAudioTime.seconds(forHostTime:mach_absolute_time()) }
    var window:RecordWindow? {
        lock.lock();defer{lock.unlock()}
        return target
    }
    // The performer and the UI see the output clock. Only the input
    // timestamps are displaced by the measured round-trip residual.
    var downbeat:Double? { window.map{$0.host-compensation} }
    func schedule(_ window:RecordWindow) {
        lock.lock();defer{lock.unlock()}
        if target == nil {
            var adjusted=window
            adjusted.host += compensation
            target=adjusted
        }
    }
}

enum CookInputLevel {
    static let gainSteps=[0,6,12,18,24]
    static func gain(_ db:Int)->Float{
        pow(10,Float(min(24,max(0,db)))/20)
    }
    // Show the same post-input-gain -54..0 dBFS peak range on all three pages.
    // Monitor and playback faders do not change this meter.
    static let nearClip = 53.0/54.0
    static func meter(_ peak:Float)->Double{
        guard peak.isFinite,peak>0 else{return 0}
        return min(1,max(0,1+20*log10(Double(peak))/54))
    }
}

// The input node's normal recording tap is batched. A separate sink hears
// the same device in hardware blocks, including the count-in. Its receiver
// and output callback retain the pipe, never the player or an input engine.
private final class CuePipe {
    let raw:OpaquePointer
    let rate:Double
    init?(rate:Double,channel:Int){
        guard let p=sprout_cue_new(rate,Int32(channel)) else{return nil}
        raw=p;self.rate=rate
    }
    // The mic tap can run on a different thread from the hardware sink.
    // Elect one writer for the life of the ring, even if the sink is late.
    private let producer=Atomic<Int>(0)
    let renders=Atomic<UInt32>(0)
    func feed(_ buffers:UnsafePointer<AudioBufferList>,_ frames:UInt32,from writer:Int){
        guard frames>0 else{return}
        if producer.load(ordering:.relaxed)==0{
            _=producer.compareExchange(expected:0,desired:writer,ordering:.acquiringAndReleasing)
        }
        if producer.load(ordering:.acquiring)==writer{sprout_cue_input(raw,buffers,frames)}
    }
    deinit{sprout_cue_free(raw)}
}

final class InputCue {
    private var pipe:CuePipe?
    private var renderer:AVAudioEngine?
    private var sinkNode:AVAudioSinkNode?
    func prepare(rate:Double,channel:Int){
        pipe=CuePipe(rate:rate,channel:channel)
    }
    func resetSelection(_ channel:Int){
        if let pipe{sprout_cue_reset_pick(pipe.raw,Int32(channel))}
    }
    // Pass only the pre-downbeat part for background measurements. It
    // cannot become an onset, set the selected channel or move the gate.
    func learn(_ pcm:AVAudioPCMBuffer,frames:Int){
        guard let pipe,frames>0,frames<=pcm.frameLength else{return}
        _=sprout_cue_pick(pipe.raw,pcm.audioBufferList,0,UInt32(frames),1)
    }
    func pick(_ pcm:AVAudioPCMBuffer,offset:Int,frames:Int)->Int{
        guard let pipe,frames>0,offset>=0,offset+frames<=pcm.frameLength else{return 0}
        return Int(sprout_cue_pick(pipe.raw,pcm.audioBufferList,UInt32(offset),UInt32(frames),0))
    }
    var rejected:Bool{pipe.map{sprout_cue_rejected($0.raw) != 0} ?? false}
    var channel:Int{pipe.map{Int(sprout_cue_channel($0.raw))} ?? 0}
    var peak:Float{pipe.map{sprout_cue_peak($0.raw)} ?? 0}
    func feedTap(_ pcm:AVAudioPCMBuffer){
        pipe?.feed(pcm.audioBufferList,pcm.frameLength,from:2)
    }
    private var lastTicks:UInt32=0,lastRenders:UInt32=0
    private var inputAt=0.0,outputAt=0.0
    func flowing(audible:Bool)->Bool{
        guard let pipe else{return false}
        let now=ProcessInfo.processInfo.systemUptime
        let ticks=sprout_cue_ticks(pipe.raw),renders=pipe.renders.load(ordering:.relaxed)
        if ticks != lastTicks || inputAt==0{lastTicks=ticks;inputAt=now}
        if renders != lastRenders || outputAt==0 || !audible{lastRenders=renders;outputAt=now}
        return now-inputAt<1.5 && now-outputAt<1.5
    }
    #if CHECK
    func checkFeed(_ pcm:AVAudioPCMBuffer,sink:Bool,level:Int,master:Int,gainDB:Int=0){
        guard let pipe else{preconditionFailure("missing cue pipe")}
        sprout_cue_gain(pipe.raw,Int32(gainDB))
        sprout_cue_level(pipe.raw,Int32(level),Int32(master))
        if sink{pipe.feed(pcm.audioBufferList,pcm.frameLength,from:1)}
        else{feedTap(pcm)}
    }
    func checkRead(_ frames:Int)->[Float]{
        var result=[Float](repeating:0,count:frames)
        if let pipe{sprout_cue_output(pipe.raw,&result,UInt32(frames))}
        return result
    }
    #endif
    // The same graph can serve standby, count-in and recording.
    func connect(_ input:AVAudioEngine,format:AVAudioFormat){
        guard let stream=pipe else{return}
        let sink=AVAudioSinkNode{[stream] _,count,list in
            stream.feed(list,count,from:1)
            return noErr
        }
        input.attach(sink)
        input.connect(input.inputNode,to:sink,format:format)
        pipe=stream;sinkNode=sink
    }
    // Some interfaces refuse an extra sink on a recording graph. Retry
    // the original tap-only graph before declaring the input unavailable.
    func start(_ input:AVAudioEngine)throws{
        do{try input.start()}catch{
            guard let sink=sinkNode else{throw error}
            input.stop();input.detach(sink)
            sinkNode=nil
            try input.start()
        }
    }
    // UI thread only. Starting, muting or losing the headphone output
    // cannot stop a take or change the channel recorded by the tap.
    func set(level:Int,master:Double,gainDB:Int=0)->Bool{
        guard let pipe else{return level==0}
        let volume=Int32(max(0,min(100,master)))
        sprout_cue_gain(pipe.raw,Int32(gainDB))
        sprout_cue_level(pipe.raw,Int32(level),volume)
        if level==0{outputAt=0;inputAt=0}
        guard level>0,volume>0 else{return true}
        if renderer?.isRunning==true{return true}
        #if CHECK
        return false
        #else
        let output=AVAudioEngine()
        let f=output.outputNode.outputFormat(forBus:0)
        guard f.channelCount>0,f.sampleRate>0,
              let mono=AVAudioFormat(standardFormatWithSampleRate:pipe.rate,channels:1) else{return false}
        let source=AVAudioSourceNode(format:mono){[pipe] silence,_,count,list in
            silence.pointee=false
            pipe.renders.wrappingAdd(1,ordering:.relaxed)
            let dst=list.pointee.mBuffers.mData?.assumingMemoryBound(to:Float.self)
            sprout_cue_output(pipe.raw,dst,count)
            return noErr
        }
        output.attach(source)
        output.connect(source,to:output.mainMixerNode,format:mono)
        do{try output.start();renderer=output;return true}
        catch{sprout_cue_level(pipe.raw,0,0);return false}
        #endif
    }
    func end(){
        if let pipe{sprout_cue_level(pipe.raw,0,0)}
        renderer?.stop();renderer=nil
    }
    deinit{end()}
}

// Only created after a positive monitoring gesture. No take, gate,
// transport, recorder or file writer exists on this path.
final class StandbyInput {
    let cue=InputCue()
    private let engine=AVAudioEngine()
    private var tapped=false
    func start(channel:Int)throws{
        let node=engine.inputNode,f=node.outputFormat(forBus:0)
        guard f.channelCount>0,(8000...384000).contains(f.sampleRate),
              f.commonFormat == .pcmFormatFloat32 else{throw MicCapture.Failure.noInput}
        guard channel>=0,channel<=Int(f.channelCount) else{throw MicCapture.Failure.channel}
        cue.prepare(rate:f.sampleRate,channel:channel)
        cue.connect(engine,format:f)
        node.installTap(onBus:0,bufferSize:1024,format:nil){[weak self] buffer,_ in
            self?.cue.feedTap(buffer)
        }
        tapped=true
        try cue.start(engine)
    }
    func close(){
        guard tapped else{return}
        cue.end();engine.stop();engine.inputNode.removeTap(onBus:0);tapped=false
    }
    deinit{close()}
}

extension Player {
    private var currentCue:InputCue?{capture?.cue ?? followInput?.cue ?? inputPreview?.cue}
    func stopInputPreview(){
        monitorGeneration+=1
        if monitorPending{monitorPending=false}
        if let input=inputPreview{
            input.close();inputPreview=nil;detectedChannel=0
        }
        if monitorPeak>0{monitorPeak=0}
        if monitorReturn{monitorReturn=false}
    }
    func setInputMonitor(_ amount:Int){
        let level=min(100,max(0,amount))
        if level>0{previousInputMonitor=level}
        inputMonitor=level
        if level==0{stopInputPreview()}
        if currentCue != nil{updateInputMonitor()}
        else if level>0{requestInputPreview()}
    }
    func toggleInputMonitor(){
        setInputMonitor(inputMonitor>0 ? 0:previousInputMonitor)
    }
    private func monitorFailed(_ reason:String){
        setInputMonitor(0)
        notice=reason
    }
    private var canPreview:Bool{
        inputMonitor>0 && inspector==2 && currentCue==nil && cooking == .idle && !dubArmed && !followPending
    }
    private func requestInputPreview(){
        #if !CHECK
        guard canPreview,!monitorPending else{return}
        let denied="请在系统设置的「隐私与安全性 → 麦克风」允许 OOF! 使用输入。"
        switch AVCaptureDevice.authorizationStatus(for:.audio){
        case .authorized:openInputPreview()
        case .notDetermined:
            monitorGeneration+=1
            let token=monitorGeneration
            monitorPending=true
            AVCaptureDevice.requestAccess(for:.audio){[weak self] allowed in
                DispatchQueue.main.asyncAfter(deadline:.now()+0.2){
                    guard let self,self.monitorGeneration==token,self.monitorPending else{return}
                    self.monitorPending=false
                    guard allowed else{self.monitorFailed(denied);return}
                    guard NSApp.isActive else{self.setInputMonitor(0);return}
                    self.openInputPreview()
                }
            }
        default:monitorFailed(denied)
        }
        #endif
    }
    private func openInputPreview(){
        guard canPreview else{return}
        let input=StandbyInput()
        do{
            try input.start(channel:cookChannel)
            inputPreview=input;detectedChannel=0
            updateInputMonitor()
        }catch{
            input.close()
            monitorFailed("无法打开监听，请检查 Mac 输入设备和所选声卡通道。")
        }
    }
    func updateInputMonitor(){
        guard let cue=currentCue else{return}
        if !cue.set(level:inputMonitor,master:volume,gainDB:inputGainDB){
            monitorFailed("监听输出不可用，请检查耳机或声卡。")
        }
    }
    func pollInputMonitor(){
        guard let cue=currentCue else{requestInputPreview();return}
        guard cue.flowing(audible:volume>=1) else{
            monitorFailed("监听已中断，请检查输入和输出设备后重新打开。");return
        }
        if cookChannel==0 && (inputPreview != nil || recordWaiting){
            let channel=cue.channel
            if channel != detectedChannel{detectedChannel=channel}
        }
        let peak=max(CookInputLevel.meter(cue.peak),monitorPeak*0.90)
        if peak<0.006{
            if monitorPeak != 0{monitorPeak=0}
        }else if abs(monitorPeak-peak)>=0.004{monitorPeak=peak}
        let rejected=cue.rejected
        if monitorReturn != rejected{monitorReturn=rejected}
    }
}
