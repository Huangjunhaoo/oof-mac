import Foundation
import AVFoundation
import AppKit

enum CookStage {case idle,permission,listening,working}

// Never open a microphone at startup. Dry monitoring has its own output path.
final class MicCapture {
    static let maximum=12.0
    private let engine=AVAudioEngine()
    let cue=InputCue()
    private let lock=NSLock()
    private var data=[Float]()
    private var rate=0.0
    private var channel=0,selectedChannel=0
    private var inputGain:Float=1
    private var used=0
    private var stopFrame:Int?
    private var finalBlock:DispatchSemaphore?
    private var peak:Float=0
    private var rejected=false,hasInput=false
    var onlyReturn:Bool{lock.lock();defer{lock.unlock()};return rejected && !hasInput}
    private var accepting=false
    private var tapped=false
    private var started=0.0,lastInput=0.0
    private var gate:RecordGate?
    private var firstHost:UInt64?
    var firstSeconds:Double?{firstHost.map{AVAudioTime.seconds(forHostTime:$0)}}
    enum Failure:Error {case noInput,channel}
    func begin(channel:Int,gate:RecordGate?=nil,gainDB:Int=0)throws{
        let node=engine.inputNode
        let f=node.outputFormat(forBus:0)
        guard f.channelCount>0,f.sampleRate>=8000,f.sampleRate<=384000,
              f.commonFormat == .pcmFormatFloat32 else{throw Failure.noInput}
        guard channel>=0,channel<=Int(f.channelCount) else{throw Failure.channel}
        prepare(f.sampleRate,channel:channel,gate:gate,gainDB:gainDB)
        cue.connect(engine,format:f)
        let stamps=InputStamp()
        node.installTap(onBus:0,bufferSize:1024,format:nil){[weak self] buffer,time in
            let host=stamps.host(time,frames:buffer.frameLength,rate:buffer.format.sampleRate)
            self?.cue.feedTap(buffer)
            self?.append(buffer,at:host)
        }
        tapped=true
        do{try cue.start(engine)}catch{close();throw error}
    }
    func prepare(_ sr:Double,channel:Int,gate:RecordGate?=nil,gainDB:Int=0){
        inputGain=CookInputLevel.gain(gainDB)
        self.gate=gate;rejected=false;hasInput=false
        stopFrame=nil;finalBlock=nil
        data=Array(repeating:0,count:Int(Self.maximum*sr))
        self.channel=channel;rate=sr;used=0;peak=0;selectedChannel=0
        cue.prepare(rate:sr,channel:channel)
        firstHost=nil;accepting=true;started=ProcessInfo.processInfo.systemUptime;lastInput=started
    }
    // Fixed-size buffer. Meter reads never copy PCM or wait on audio analysis.
    func append(_ pcm:AVAudioPCMBuffer,at stamp:UInt64?=nil){
        guard let channels=pcm.floatChannelData,pcm.format.sampleRate==rate else{return}
        let count=Int(pcm.frameLength),n=Int(pcm.format.channelCount)
        guard count>0,n>0 else{return}
        let strideN=pcm.stride
        lock.lock()
        let end=stopFrame ?? data.count
        defer{
            if used>=end{finalBlock?.signal();finalBlock=nil}
            lock.unlock()
        }
        guard accepting,used<end,channel>=0,channel<=n else{return}
        // A valid silent buffer still means the device is connected.
        lastInput=ProcessInfo.processInfo.systemUptime
        var skip=0
        if let gate {
            guard let target=gate.window else{
                if channel==0{cue.learn(pcm,frames:count)}
                return
            }
            let origin=stamp.map{AVAudioTime.seconds(forHostTime:$0)} ?? (RecordGate.now-Double(count)/rate)
            let offset=Int(max(-Double(count),min(Double(data.count),((origin-target.host)*rate).rounded())))
            if channel==0,offset<0,used==0{cue.learn(pcm,frames:min(count,-offset))}
            skip=max(0,used-offset)
            guard skip<count else{return}
            // Leave missing device buffers silent, never slide later attacks
            // back to beat one. Ignore overlapping input as well.
            used=min(end,max(used,offset))
            guard used<end else{return}
            if firstHost==nil{firstHost=AVAudioTime.hostTime(forSeconds:target.host)}
        }else if used==0{
            let now=mach_absolute_time(),span=AVAudioTime.hostTime(forSeconds:Double(count)/rate)
            firstHost=stamp ?? (now>span ? now-span:now)
        }
        let length=min(count-skip,end-used)
        let use=channel==0 ? cue.pick(pcm,offset:skip,frames:length):channel
        selectedChannel=use
        guard use>0,use<=n else{
            if cue.rejected{rejected=true}
            used+=length;return
        }
        let x=pcm.format.isInterleaved ? channels[0]+use-1:channels[use-1]
        var level:Float=0
        for j in 0..<length{
            let v=x[(j+skip)*strideN]
            let a=v.isFinite ? min(1,max(-1,v*inputGain)):0
            level=max(level,abs(a));data[used+j]=a
        }
        if level>=0.004{hasInput=true}
        used+=length;peak=max(peak,level)
    }
    func status(at now:Double=ProcessInfo.processInfo.systemUptime)->(elapsed:Double,peak:Float,done:Bool,lost:Bool,waiting:Bool,channel:Int){
        lock.lock();defer{lock.unlock()}
        let since=gate.map{now-($0.downbeat ?? .infinity)} ?? (now-started)
        let waiting=gate != nil && used==0 && since<0
        let elapsed=max(0,since)
        let level=peak;peak*=0.8
        let done=used>=data.count || elapsed>=Self.maximum+(gate == nil ? 0:0.18+max(0,gate?.compensation ?? 0))
        return (elapsed,level,done,!done && now-lastInput>1.5,waiting,selectedChannel)
    }
    func close(){
        lock.lock();accepting=false;finalBlock?.signal();finalBlock=nil;lock.unlock()
        if tapped{cue.end();engine.stop();engine.inputNode.removeTap(onBus:0);tapped=false}
    }
    // Bound the tap at the physical stop gesture, even when the callback
    // spanning it has not arrived yet. Wait off both the UI and audio threads.
    func finish(at stop:Double,completion:@escaping ()->Void){
        lock.lock()
        let origin=gate?.downbeat ?? firstSeconds
        guard accepting,let origin,stop.isFinite else{lock.unlock();completion();return}
        let end=min(data.count,Int((min(Self.maximum,max(0,stop-origin))*rate).rounded()))
        stopFrame=end
        guard end>used else{lock.unlock();completion();return}
        let receipt=DispatchSemaphore(value:0)
        finalBlock=receipt
        let deadline=DispatchTime.now()+0.16+max(0,gate?.compensation ?? 0)
        lock.unlock()
        DispatchQueue.global(qos:.userInitiated).async{
            _=receipt.wait(timeout:deadline)
            DispatchQueue.main.async{completion()}
        }
    }
    func take()->Sample?{
        close()
        if let end=stopFrame,used>0 {
            // On an actual dropout pad only the missing end of a callback.
            // Never move an earlier hit, or include audio after the stop.
            used=min(end,used+Int(rate*0.14))
        }
        guard used>0,let fmt=AVAudioFormat(standardFormatWithSampleRate:rate,channels:1),
              let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(used)) else{return nil}
        buf.frameLength=AVAudioFrameCount(used)
        data.withUnsafeBufferPointer{buf.floatChannelData![0].update(from:$0.baseAddress!,count:used)}
        data=[];used=0
        return Sample(data:buf,name:"Quick Cook")
    }
    deinit{close()}
}

// Keep the entire take for project saves and WAV export. Only playback
// starts at the first detected onset. Never move the recorded beat grid.
final class CookVoice{
    let original:Sample
    let sample:Sample
    private(set) var savedURL:URL?
    func retainPath(of previous:CookVoice){
        if original.data === previous.original.data{savedURL=previous.savedURL}
    }
    lazy var peaks:[Float]={
        let s=sample
        var v=[Float](repeating:0,count:320)
        for i in stride(from:0,to:s.n,by:max(1,s.n/65000)){
            let k=min(319,i*320/s.n);v[k]=max(v[k],s.peak(i))
        }
        let top=max(0.001,v.max() ?? 1)
        return v.map{sqrt($0/top)}
    }()
    init?(_ input:Sample,recipe:CookRecipe){
        guard let timing=recipe.timing,recipe.valid,
              (1...2).contains(input.data.format.channelCount),
              !input.data.format.isInterleaved,input.data.format.commonFormat == .pcmFormatFloat32,
              timing.offset<input.n else{return nil}
        let span=input.n-timing.offset
        guard abs(Double(span)*48000/input.sr-Double(timing.frames48))<=1 else{return nil}
        original=input
        if timing.offset==0{
            sample=Sample(data:input.data,name:"Quick Cook · 人声")
            return
        }
        guard let b=AVAudioPCMBuffer(pcmFormat:input.data.format,frameCapacity:AVAudioFrameCount(span)) else{return nil}
        b.frameLength=AVAudioFrameCount(span)
        for c in 0..<Int(b.format.channelCount){
            b.floatChannelData![c].update(from:input.data.floatChannelData![c]+timing.offset,count:span)
        }
        sample=Sample(data:b,name:"Quick Cook · 人声")
    }
    init(saved sample:Sample,url:URL?){original=sample;self.sample=sample;savedURL=url}
    func write(_ url:URL)throws{
        try Player.writeWAV(original.data,to:url)
        savedURL=url
    }
    static func reopen(_ path:String?,for recipe:CookRecipe?)->CookVoice?{
        guard let path,path.hasPrefix("/"),let recipe,let t=recipe.timing,recipe.valid else{return nil}
        let url=URL(fileURLWithPath:path)
        guard url.pathExtension.lowercased()=="wav",url.isFileURL,
              let f=try? AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false),
              (8000...384000).contains(f.processingFormat.sampleRate),
              (1...2).contains(f.processingFormat.channelCount),f.length>15,
              Double(f.length)<=f.processingFormat.sampleRate*(MicCapture.maximum+0.0001) else{return nil}
        func matches(_ start:Int)->Bool{
            abs((Double(f.length)-Double(start))*48000/f.processingFormat.sampleRate-Double(t.frames48))<=1
        }
        let full=t.offset>0 && matches(t.offset)
        guard full || matches(0),
              let b=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length)),
              (try? f.read(into:b)) != nil,Int64(b.frameLength)==f.length,Bank.validPCM(b) else{return nil}
        let input=Sample(data:b,name:"Quick Cook · 人声")
        if full{
            let restored=CookVoice(input,recipe:recipe)
            restored?.savedURL=url
            return restored
        }
        return CookVoice(saved:input,url:url)
    }
}

extension CookRecipe {
    func makePool(_ files:[Sample],baseBar:Int,voice:CookVoice?=nil)->Pool?{
        guard valid else{return nil}
        let matched=material(from:files)
        guard matched.count==hits.count || voice != nil else{return nil}
        let bank=matched.count==hits.count ? matched:[]
        let sound=Pool(bank,.hits,recipe:self,baseBar:baseBar,voice:voice)
        return sound.ranges.count==hits.count ? sound:nil
    }
}

// Keep the original pool for reversible comparison.
final class CookSlot {
    let recipe:CookRecipe
    var other:Pool
    var values:[Double]
    var feel:Int
    var locked:Bool
    var saved:Memory?
    init(_ recipe:CookRecipe,other:Pool,player:Player){
        self.recipe=recipe;self.other=other;values=player.values;feel=player.profile
        locked=player.held;saved=player.memory
    }
}
extension Player {
    func saveVoice(){
        guard cooking == .idle,!busy,let clip=voice else{return}
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.wav]
        let df=DateFormatter();df.dateFormat="yyyyMMdd-HHmmss"
        panel.nameFieldStringValue="Quick-Cook-Unison-\(df.string(from:Date())).wav"
        panel.title="保存齐奏"
        panel.message=String(format:"%.2f 秒 · 原始音高与节奏 · 24 位 WAV · 无效果",clip.original.duration)
        guard panel.runModal() == .OK,let u=panel.url else{return}
        guard !overwritesSource(u,includeVoice:false) else{
            notice="另选文件名，避免覆盖当前素材";return
        }
        do{try clip.write(u);notice="已保存齐奏";persist()}
        catch{notice="齐奏写入失败，请换一个保存位置"}
    }
    func prepareCook(){
        setFollow(0,discard:true)
        beganForCook=false
        // Re-record against the original groove without disturbing its clock.
        // The prior phrase stays intact until the new one is ready.
        resumeUnisonAfterCancel=isToggle(10) && unisonEnabled
        if unisonEnabled{setUnisonEnabled(false)}
        releaseEffects()
        let source=unisonMeterSource
        recordingBPM=source.deckBPM;recordingBeats=source.gridBeats
        unisonClock=TakeClock(bar:source.displayBarSize,step:15/source.deckBPM,phase:0)
        cookGeneration+=1;notice="";cookElapsed=0;cookLevel=0
    }
    // Unison import and recording need a valid source clock. In B-only
    // mode a missing deck must not silently stamp the take with A's meter.
    func validateUnisonCapture()->Bool{
        if missingUnisonSource{warnRoute("齐奏 · 请先载入 B 轨或选 A+B");return false}
        if unisonMeterSource.meterPending{notice="请等拍号切换完成后再录制或导入齐奏";return false}
        return true
    }
    func pressCook(){
        guard !phraseCapturing else{return}
        if cooking == .listening{finishCook();return}
        guard cooking == .idle,!busy,ready,!dubArmed else{return}
        guard validateUnisonCapture() else{return}
        prepareCook()
        requestCookMic()
    }
    private func requestCookMic(){
        cooking = .permission
        let generation=cookGeneration
        switch AVCaptureDevice.authorizationStatus(for:.audio){
        case .authorized:openMic(generation)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for:.audio){[weak self] allowed in
                // The system prompt briefly takes focus. Don't arm an
                // unattended input if the user switched apps meanwhile.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.2){
                    self?.resolveMicPermission(generation,allowed:allowed,active:NSApp.isActive)
                }
            }
        default:micDenied()
        }
    }
    func resolveMicPermission(_ generation:Int,allowed:Bool,active:Bool){
        guard cookGeneration==generation,cooking == .permission else{return}
        guard allowed else{micDenied();return}
        guard active else{
            cancelCook()
            notice="回到 OOF! 后再点一次录音"
            return
        }
        openMic(generation)
    }
    func micDenied(){
        cancelCook()
        notice="请在系统设置的「隐私与安全性 → 麦克风」允许 OOF!，或直接导入音频。"
    }
    private func openMic(_ generation:Int){
        guard generation==cookGeneration,cooking == .permission else{return}
        let mic=MicCapture(),gate=armRecording()
        do{
            try mic.begin(channel:cookChannel,gate:gate,gainDB:inputGainDB)
            capture=mic
            if !playing{start();beganForCook=playing}
            guard playing else{cancelCook();return}
            cooking = .listening
            updateInputMonitor()
        }catch{
            cancelCook()
            notice="请检查 Mac 的输入设备，并在 Quick Cook 选择可用的通道。"
        }
    }
    private func micInterrupted(){
        cancelCook()
        notice="输入已中断，原录音已保留。请检查输入通道后重录。"
    }
    func pollMic(at now:Double=ProcessInfo.processInfo.systemUptime){
        guard let mic=capture else{return}
        let status=mic.status(at:now)
        if status.lost{micInterrupted();return}
        if recordWaiting != status.waiting{recordWaiting=status.waiting}
        if cookChannel==0 && !(status.waiting && inputMonitor>0) && detectedChannel != status.channel{detectedChannel=status.channel}
        cookElapsed=min(MicCapture.maximum,status.elapsed)
        cookLevel=Float(CookInputLevel.meter(status.peak))
        if status.done{finishCook()}
    }
    func cancelCook(resume:Bool=true){
        guard cooking != .idle else{return}
        cookGeneration+=1
        capture?.close();capture=nil;clearRecordingGate();cooking = .idle;cookLevel=0
        let keepDuet=phraseCapturing && unisonEnabled && beganForCook
        if beganForCook && playing{stop()}
        beganForCook=false
        if phraseCapturing{phraseCapturing=false}
        if resume && (resumeUnisonAfterCancel || keepDuet) && isToggle(10){setUnisonEnabled(true)}
        resumeUnisonAfterCancel=false
    }
    func finishCook(){
        guard cooking == .listening else{return}
        let stop=RecordGate.now
        guard let mic=capture else{micInterrupted();return}
        let status=mic.status(at:stop)
        if status.waiting{cancelCook();return}
        if status.lost{micInterrupted();return}
        let generation=cookGeneration
        cooking = .working
        mic.finish(at:stop){[weak self,weak mic] in
            guard let self,let mic,self.cookGeneration==generation,
                  self.capture === mic,self.cooking == .working else{return}
            self.commitCapture(mic,waited:max(0,RecordGate.now-stop))
        }
    }
    private func commitCapture(_ mic:MicCapture,waited:Double){
        let sample=mic.take()
        if mic.onlyReturn{
            cancelCook();notice="只听到伴奏回送，已保留原录音。请检查麦克风通道。";return
        }
        if !phraseCapturing,recordGate==nil,let host=capture?.firstSeconds {
            unisonClock.phase=sprout_unison_phase(unisonMeterSource.pool.core,host)
        }
        capture=nil
        guard let sample else{cancelCook();notice="没有收到麦克风信号，请检查输入。";return}
        if phraseCapturing {
            guard let target=recordGate?.window else{
                cancelCook();notice="未取得起录小节，原乐句已保留。";return
            }
            processPhrase(target,recorded:true,waited:waited){sample}
        }else{processCook(sample)}
    }
    func importSpeech(){
        guard cooking == .idle,ready,!busy,!dubArmed,validateUnisonCapture() else{return}
        setFollow(0,discard:true)
        let p=NSOpenPanel()
        p.allowedContentTypes=[.audio];p.allowsMultipleSelection=false
        p.prompt="导入齐奏";p.title="Quick Cook · 选择齐奏录音（前 12 秒）"
        guard p.runModal() == .OK,let url=p.url else{return}
        guard let sample=Self.readCookAudio(url) else{
            notice="请选用可以读取的单声道或立体声音频";return
        }
        prepareCook()
        processCook(sample,imported:true)
    }
    private static func readCookAudio(_ url:URL)->Sample?{
        let grant=url.startAccessingSecurityScopedResource()
        defer{if grant{url.stopAccessingSecurityScopedResource()}}
        guard let f=try? AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false),
              (1...2).contains(f.processingFormat.channelCount),f.length>20,(8000...384000).contains(f.processingFormat.sampleRate),
              let pcm=AVAudioPCMBuffer(pcmFormat:f.processingFormat,
                  frameCapacity:AVAudioFrameCount(min(f.length,Int64(f.processingFormat.sampleRate*MicCapture.maximum)))),
              (try? f.read(into:pcm,frameCount:pcm.frameCapacity)) != nil,
              pcm.frameLength>20,Bank.validPCM(pcm) else{return nil}
        return Sample(data:pcm,name:"Quick Cook")
    }
    // The looper shares input hardware and the downbeat gate with U.
    // It never runs U's onset extraction or swaps the original drum pool.
    private func preparePhrase(){
        endDubAudition()
        cookPage = .phrase
        beganForCook=false;resumeUnisonAfterCancel=false
        recordingBPM=deckBPM;recordingBeats=gridBeats
        cookGeneration+=1;notice="";cookElapsed=0;cookLevel=0
        phraseCapturing=true
    }
    func pressPhrase(){
        if phraseCapturing && cooking == .listening{finishCook();return}
        guard cooking == .idle,!busy,ready,!dubArmed else{return}
        if meterPending{notice="拍号切换完成后再录乐句";return}
        preparePhrase()
        requestCookMic()
    }
    func importPhrase(){
        guard cooking == .idle,ready,!busy,!dubArmed else{return}
        if meterPending{notice="拍号切换完成后再导入乐句";return}
        let p=NSOpenPanel()
        p.allowedContentTypes=[.audio];p.allowsMultipleSelection=false
        p.prompt="导入乐句";p.title="Quick Cook · 选择一段乐句（前 12 秒）"
        guard p.runModal() == .OK,let url=p.url else{return}
        guard cooking == .idle,ready,!busy,!dubArmed else{return}
        preparePhrase()
        processPhrase(.forPhraseImport(self)){Self.readCookAudio(url)}
    }
    private func processPhrase(_ target:RecordWindow,recorded:Bool=false,waited:Double=0,source:@escaping ()->Sample?){
        cooking = .working
        let generation=cookGeneration
        clearRecordingGate()
        DispatchQueue.global(qos:.userInitiated).async{[weak self] in
            let original=source()
            let take=original.flatMap{target.phraseAudio($0)}
            let trim:Float=recorded ? (take.map{PhraseTake.replayTrim($0.0)} ?? 1):1
            let edits=take.map{item in
                PhraseTiming.markers(item.0,window:target,bars:item.1).map{PhraseMark(source:$0.source,target:$0.target)}
            } ?? []
            // Cover output buffering plus a slightly late stop. Never
            // re-trigger a very short take inside its first recorded bar.
            let late=min(0.25,min(0.24,max(0.10,target.step*Double(target.unit)*0.42))+waited)
            let canJoin=recorded && (original?.duration ?? 0)>target.duration*0.5
            let joinFrames:Int32=canJoin ? Int32((late*48000).rounded()):0
            DispatchQueue.main.async{
                guard let self,self.cookGeneration==generation,self.phraseCapturing,self.cooking == .working else{return}
                guard let (sample,bars)=take,self.acceptPhrase(sample,bars:bars,marks:edits,joinFrames:joinFrames,recordingTrim:trim) else{
                    self.cancelCook()
                    self.notice="没有取得清晰音频，原乐句已保留。"
                    return
                }
                self.beganForCook=false;self.cookLevel=0;self.cooking = .idle
                self.phraseCapturing=false
                self.notice=""
                if !self.playing{self.start()}
            }
        }
    }
    // Revisit a saved recording on its original timebase, not the current
    // BPM. Only replace the analysis if we still own this exact take.
    var canReviewUnison:Bool{
        guard let u=unison,let voice=u.voice,let timing=u.plan.recipe.timing else{return false}
        return voice.original.n-voice.sample.n==timing.offset
    }
    func reviewUnison(){
        guard cooking == .idle,ready,!busy,!dubArmed,canReviewUnison,
              let u=unison,let voice=u.voice else{return}
        cookGeneration+=1;notice=""
        beganForCook=false;resumeUnisonAfterCancel=false
        processCook(voice.original,review:u)
    }
    func processCook(_ sample:Sample,imported:Bool=false,review:UnisonTrack?=nil){
        cooking = .working
        let generation=cookGeneration,files=bank.files
        let tempo=review?.plan.recipe.timing.map{Double($0.tempo10)/10} ?? recordingBPM
        let secondary=secondPlayer?.bank.files ?? []
        // Preserve the grouping that actually opened the gate, even when
        // the phrase ends on another bar of an alternating pattern.
        let source=unisonMeterSource
        let window=imported ? RecordWindow.forPhraseImport(source):recordGate?.window
        var time=unisonClock
        if imported,let window{time=TakeClock(bar:window.bar,step:window.step,phase:0,pattern:window.pattern)}
        if let plan=review?.plan{
            time=TakeClock(bar:plan.bar,step:15/tempo,phase:0,pattern:plan.recordedBars ?? [])
        }
        let clock=time,unit=review?.plan.unit ?? window?.unit ?? (recordGate==nil ? source.activeUnit:recordingUnit)
        let signature=review==nil ? (window?.signature ?? source.activeMeter):review?.plan.grouping
        clearRecordingGate()
        DispatchQueue.global(qos:.userInitiated).async{[weak self] in
            let u=UnisonTrack.analyze(sample,clock:clock,bpm:tempo,unit:unit,files:files,imported:imported,signature:signature,secondary:secondary)
            let built=u?.build()
            DispatchQueue.main.async{
                guard let self,self.cookGeneration==generation,self.cooking == .working else{
                    sprout_unison_free(built);return
                }
                guard let u,let built else{
                    self.cancelCook()
                    self.notice="没听清起音，原来的录音已保留。请靠近麦克风再试。"
                    return
                }
                self.cooking = .idle;self.beganForCook=false;self.cookLevel=0
                if let review{
                    guard self.unison === review,let old=review.voice else{sprout_unison_free(built);return}
                    u.voice?.retainPath(of:old)
                    self.acceptUnison(u,prepared:built,choice:self.unisonSound,enabled:self.unisonEnabled)
                    self.notice=""
                    return
                }
                self.dubSolo=false
                self.resumeUnisonAfterCancel=false
                self.acceptUnison(u,prepared:built,choice:.both,enabled:false)
                self.syncVoiceMix()
                self.notice=""
            }
        }
    }
    // A newly performed take starts in the actual meter of the deck.
    // The unquantized capture remains accessible through Free in the menu.
    func installSynced(_ recipe:CookRecipe,_ p:Pool){
        let target=meterPattern.count>1 ? meterPattern:[followMeter]
        installRecipe(recipe,p)
        setMeterPattern(target)
    }
    private func setPerformance(_ p:Pool,_ knobs:[Double],_ feel:Int,_ locked:Bool,_ memo:Memory?){
        if secondPlayer?.ready==true{sprout_pair(pool.core,nil)}
        sprout_dub_move(pool.core,p.core)
        pool=p;pool.setPattern(meterPattern,live:false);restoreOrigin();restoreFocus()
        reattachUnison()
        dubLayers=Int(sprout_dub_layers(p.core));syncVoiceMix()
        syncPedal();pool.set(Int(RoomKey),room2016);syncGlue();syncFX()
        pool.set(42,performanceScatter)
        pool.set(39,Int((pitch*10).rounded()));pool.set(40,tape ? 1:0)
        values=knobs;profile=feel;memory=memo;lock(locked);update();syncTracks()
        clip = -1;pulse = -1;stamp=pool.get(8);notice=""
        hasCapture=sprout_saved_frames(pool.core)>0
    }
    func installRecipe(_ recipe:CookRecipe,_ p:Pool){
        if !cookActive || cookSlot==nil{
            cookSlot=CookSlot(recipe,other:pool,player:self)
        }else if let old=cookSlot{
            let slot=CookSlot(recipe,other:old.other,player:self)
            slot.values=old.values;slot.feel=old.feel;slot.locked=old.locked;slot.saved=old.saved
            cookSlot=slot
        }
        cookActive=true
        setPerformance(p,[100,0,0,0],0,false,nil)
        cookSound=p.speech==nil ? .drums:.voice
    }
    func swapCook(){
        guard let c=cookSlot,!busy,cooking == .idle else{return}
        let resume=playing
        legacyPadActive=false
        stop()
        let p=c.other,k=c.values,f=c.feel,l=c.locked,q=c.saved
        c.other=pool;c.values=values;c.feel=profile;c.locked=held;c.saved=memory
        cookActive.toggle();setPerformance(p,k,f,l,q)
        if cookActive{pool.set(Int(CookSource),cookSound.rawValue)}
        if resume{start()}
    }
    func clearCook(){
        guard !busy,cooking == .idle else{return}
        if cookSlot != nil{quickAudioEdited=true}
        if cookActive{swapCook()}
        cookSlot=nil
    }
}
