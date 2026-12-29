import AVFoundation
import Foundation
import AppKit

// All analysis and PCM copies into the renderer happen on a single worker.
// The recording tap never reads back the independent headphone mix.
private final class FollowBlock {
    var pcm=[Float](repeating:0,count:32768)
    var count=0
    var host=0.0
    var clock=LiveClock()
}

final class FollowInput {
    private let pool:Pool
    private let engine=AVAudioEngine()
    let cue=InputCue()
    private let lock=NSLock()
    private let queue=DispatchQueue(label:"Sprout.voice.follow",qos:.userInitiated)
    private let wake:DispatchSourceUserDataAdd
    private let blocks=(0..<6).map{_ in FollowBlock()}
    private var reference=[Float](repeating:0,count:53248)
    private var head=0,tail=0
    private var rate=0.0,decimate=1
    private var channel=0
    private var inputGain:Float=1
    private var open=false,tapped=false
    private var peak:Float=0
    private var lastInput=0.0
    private var received=0,bleedCount=0,selectedChannel=0
    private var detector:VoiceFollower?
    // Preview uses pass 0 with no deadline. An overdub owns one pass ID
    // and one bar, even if the first recognisable attack arrives late.
    private var passID:UInt32=0
    private var started=0.0,barSeconds=0.0
    private var gate:RecordGate?
    private var startHost:Double?
    private var limit=0,elapsedFrames=0
    private var endCapture=false
    init(_ pool:Pool){
        self.pool=pool
        wake=DispatchSource.makeUserDataAddSource(queue:queue)
        wake.setEventHandler{[weak self] in self?.drain()}
        wake.resume()
    }
    func begin(channel:Int,level:Int,pass:UInt32,gate:RecordGate?=nil,gainDB:Int=0)throws{
        let node=engine.inputNode
        let f=node.outputFormat(forBus:0)
        guard f.channelCount>0,(8000...384000).contains(f.sampleRate),
              f.commonFormat == .pcmFormatFloat32 else{throw MicCapture.Failure.noInput}
        guard channel>=0,channel<=Int(f.channelCount) else{throw MicCapture.Failure.channel}
        prepare(rate:f.sampleRate,channel:channel,level:level,pass:pass,gate:gate,gainDB:gainDB)
        cue.connect(engine,format:f)
        let stamps=InputStamp()
        node.installTap(onBus:0,bufferSize:1024,format:nil){[weak self] pcm,when in
            let host=stamps.host(when,frames:pcm.frameLength,rate:pcm.format.sampleRate)
            self?.cue.feedTap(pcm)
            self?.append(pcm,host:AVAudioTime.seconds(forHostTime:host))
        }
        tapped=true
        do{try cue.start(engine)}catch{close(commit:false);throw error}
    }
    func prepare(rate:Double,channel:Int,level:Int,pass:UInt32,gate:RecordGate?=nil,gainDB:Int=0){
        self.rate=rate;self.channel=channel
        inputGain=CookInputLevel.gain(gainDB)
        cue.prepare(rate:rate,channel:channel)
        sprout_material_mix(pool.core,Int32(level),0)
        decimate=max(1,Int(ceil(rate/96000)))
        detector=VoiceFollower(rate:rate/Double(decimate),material:true)
        startPass(pass,gate:gate)
        open=true
    }
    // Called before the tap starts, or on the worker while holding the lock.
    private func startPass(_ pass:UInt32,gate:RecordGate?){
        self.gate=gate
        selectedChannel=0;peak=0
        cue.resetSelection(channel)
        passID=pass
        started=ProcessInfo.processInfo.systemUptime;lastInput=started
        startHost=nil;elapsedFrames=0;endCapture=false
        received=0;bleedCount=0
        guard pass != 0,gate==nil else{barSeconds=0;limit=0;return}
        let clock=sprout_live_clock(pool.core)
        // The output clock uses sixteenths, including in compound/odd meters.
        // It also knows the true loop duration of free-time performances.
        barSeconds=clock.tick>=0 && clock.bar>0 && clock.stepSeconds>0
            ? Double(clock.bar)*clock.stepSeconds
            : Double(pool.barSize)*150.0/max(400.0,Double(pool.get(0)))
        limit=max(1,Int((barSeconds*rate).rounded()))
    }
    func arm(_ pass:UInt32,gate:RecordGate?=nil,gainDB:Int?=nil){
        queue.sync{
            detector?.reset()
            lock.lock();defer{lock.unlock()}
            // A live preview queued just before the click is not part of the take.
            tail=head
            // A preview can outlive a gain change. Latch the new value once.
            if let gainDB{inputGain=CookInputLevel.gain(gainDB)}
            startPass(pass,gate:gate)
            if tapped && gate==nil{startHost=AVAudioTime.seconds(forHostTime:mach_absolute_time())}
        }
    }
    // Called with the input lock held. Use the length of the target bar,
    // which may differ from the bar playing when the button was pressed.
    private func resolveWindow()->Bool{
        guard let gate,startHost==nil else{return true}
        guard let target=gate.window else{return false}
        started=target.host-gate.compensation;startHost=target.host
        barSeconds=target.duration
        limit=max(1,Int((barSeconds*rate).rounded()))
        return true
    }
    func append(_ input:AVAudioPCMBuffer,host:Double){
        guard input.format.sampleRate==rate,let ptr=input.floatChannelData,
              input.frameLength>0,input.format.channelCount>0 else{return}
        // This is the input tap, not the output render thread. Serialize
        // with the short status/index updates, as MicCapture does. A failed
        // try-lock used to discard the entire attack during a meter read.
        // The worker releases this lock before detection and DSP submission.
        lock.lock();defer{lock.unlock()}
        guard open,!endCapture,(head+1)%blocks.count != tail else{return}
        lastInput=ProcessInfo.processInfo.systemUptime
        guard host.isFinite else{return}
        guard resolveWindow() else{
            if channel==0{cue.learn(input,frames:Int(input.frameLength))}
            return
        }
        let block=blocks[head]
        var length=Int(input.frameLength),skip=0
        let n=Int(input.format.channelCount)
        let step=input.stride,interleaved=input.format.isInterleaved
        if limit>0{
            if startHost==nil,host.isFinite{
                startHost=host
                // Device startup/permission latency is outside the take.
                if tapped{started=ProcessInfo.processInfo.systemUptime-Double(length)/rate}
            }
            if let origin=startHost,host.isFinite{
                // Clip both edges of a tap. Lost callbacks count towards the
                // bar, so a dropped buffer never extends the recording.
                let offset=max(-Double(length),min(Double(limit),(host-origin)*rate))
                let frame=Int(offset.rounded())
                if channel==0,gate != nil,frame<0,elapsedFrames==0{cue.learn(input,frames:min(length,-frame))}
                skip=min(length,max(0,(gate == nil ? 0:elapsedFrames)-frame))
                elapsedFrames=max(elapsedFrames,frame)
            }
            length=min(length-skip,limit-elapsedFrames)
            elapsedFrames+=length
            endCapture=elapsedFrames>=limit
            guard length>0 else{return}
        }
        let use=channel==0 ? cue.pick(input,offset:skip,frames:length):channel
        guard use>=0,use<=n else{return}
        selectedChannel=use
        if use==0 && cue.rejected{bleedCount+=1}
        // No signal yet: advance the detector in silence without assigning
        // an arbitrary input or letting an invalid pointer reach the copy.
        let index=max(0,use-1)
        let p=(interleaved ? ptr[0]+index:ptr[index])+skip*step
        let count=min(block.pcm.count,length/decimate)
        var high:Float=0
        for i in 0..<count{
            var s:Float=0
            if use>0{for k in 0..<decimate{s+=p[(i*decimate+k)*step]}}
            let v=s.isFinite ? max(-1,min(1,(s/Float(decimate))*inputGain)):0
            block.pcm[i]=v;high=max(high,abs(v))
        }
        block.host=host+Double(skip)/rate;block.count=count
        block.clock=sprout_live_clock(pool.core)
        head=(head+1)%blocks.count
        peak=max(high,peak)
        wake.add(data:1)
    }
    private func drain(){
        while true{
            lock.lock()
            guard tail != head else{lock.unlock();break}
            let b=blocks[tail]
            lock.unlock()
            detector?.accept(b.pcm,count:b.count,start:b.host,clock:b.clock,emit:submit)
            lock.lock();tail=(tail+1)%blocks.count;lock.unlock()
        }
    }
    // Every detected sound goes into the same undoable timbre palette.
    // Its notes are triggered by the drum, never the microphone timestamp.
    private func submit(_ event:FollowSlice){
        let core=pool.core
        var end=0.0
        let n=Int(sprout_live_reference(core,&reference,53248,&end))
        if n>0 && VoiceFollower.bleed(event,reference:reference,count:n,end:end){
            lock.lock();bleedCount+=1;lock.unlock();return
        }
        guard sprout_material(core,event.audio,Int32(event.audio.count),event.rate,passID)==1 else{return}
        lock.lock();received+=1;lock.unlock()
    }
    func status(at now:Double=ProcessInfo.processInfo.systemUptime)->(level:Double,finished:Bool,lost:Bool,clips:Int,bleed:Int,channel:Int,progress:Double,waiting:Bool){
        lock.lock();defer{lock.unlock()}
        let value=CookInputLevel.meter(peak)
        peak*=0.79
        let waiting = !resolveWindow() || (gate != nil && elapsedFrames==0 && now<started)
        let progress=limit>0 && !waiting ? min(1,max(Double(elapsedFrames)/Double(limit),(now-started)/barSeconds)):0
        // Prefer the tap's sample-accurate cut. Give the block that spans
        // the end a chance to arrive, even on a high-latency USB input.
        let allowance=max(0,gate?.compensation ?? 0)+(elapsedFrames>0 ? 0.18:0)
        if limit>0 && now-started>=barSeconds+allowance{endCapture=true}
        return (value,endCapture,now-lastInput>1.5,received,bleedCount,selectedChannel,progress,waiting)
    }
    func close(commit:Bool){
        lock.lock();let was=open;open=false;lock.unlock()
        guard was else{return}
        if tapped{cue.end();engine.stop();engine.inputNode.removeTap(onBus:0);tapped=false}
        wake.cancel()
        queue.sync{
            if commit && passID != 0{drain();detector?.flush(submit)}
            detector=nil
        }
    }
}

extension Player {
    var followMeter:BarChoice{
        if meter != .recorded{return meter}
        // Match both length and pulse so a 6/8 take doesn't become 3/4.
        return BarChoice.allCases.first{$0 != .recorded && $0.steps==pool.sourceBar && $0.unit==pool.sourceUnit} ?? .four
    }
    func refreshRoles(){
        let next=(0..<4).map{Int(sprout_material_count(pool.core,Int32($0)))}
        if next != voiceRoles{voiceRoles=next}
    }
    var dubFull:Bool { dubLayers>=Self.dubCapacity }
    var canDub:Bool { !dubFull || dubSlot != nil }
    func dubOccupied(_ group:Int,_ slot:Int)->Bool { dubMasks[group] & (1 << slot) != 0 }
    func dubIsDry(_ group:Int,_ slot:Int)->Bool {
        (dryDubSlots & (1 << (Self.groupSize*group+slot))) != 0
    }
    func toggleDubVariation(_ group:Int,_ slot:Int){
        guard !busy,!dubArmed,cooking == .idle,dubMasks.indices.contains(group),
              (0..<Self.groupSize).contains(slot),dubOccupied(group,slot) else{return}
        dryDubSlots ^= 1 << (Self.groupSize*group+slot)
        sprout_material_exclude(pool.core,Int32(dryDubSlots))
    }
    var replacingDub:Bool { dubSlot.map{dubOccupied(dubTarget,$0)} ?? false }
    var dubTargetName:String { Self.dubNames[dubTarget]+(dubSlot.map{" "+String($0+1)} ?? "") }
    var canUndoDub:Bool{ready && !busy && !dubArmed && cooking == .idle && replacingDub}
    var selectedDubRestorable:Bool{
        guard let slot=dubSlot else{return false}
        return dubRestoreMasks[dubTarget] & (1<<slot) != 0
    }
    var dubUndoName:String { dubSlot==nil ? "撤销所选":"撤销"+dubTargetName }
    var dubUndoHint:String {
        if dubSlot==nil{return "先点一个已录音的方块。"}
        if !replacingDub{return dubTargetName+" 还没有录音。"}
        return selectedDubRestorable ? "恢复"+dubTargetName+" 覆盖前的录音。":"仅移除"+dubTargetName+" 的录音。"
    }
    var dubNotice:String{
        guard Self.dubNames.indices.contains(lastDubGroup),lastDubSlot>=0 else{return ""}
        let group=Self.dubNames[lastDubGroup]
        let label="已录入\(group)第 \(lastDubSlot+1) 层"
        if dubRestorable{return "已覆盖\(group) \(lastDubSlot+1) · 选中该格可撤销"}
        if dubFull{return "八层已满，点方块可重录该层"}
        if dubCounts[lastDubGroup]==Self.groupSize{return label+" · 下层录到"+dubTargetName}
        return label
    }
    func selectDubGroup(_ i:Int){
        guard !busy,!dubArmed,cooking == .idle,dubCounts.indices.contains(i) else{return}
        dubSlot=nil
        dubTarget=dubCounts[i]<Self.groupSize || dubFull ? i:1-i
        sprout_dub_target(pool.core,Int32(dubTarget))
        notice=""
    }
    func selectDubSlot(_ group:Int,_ slot:Int){
        guard !busy,!dubArmed,cooking == .idle,dubCounts.indices.contains(group),
              (0..<Self.groupSize).contains(slot) else{return}
        if dubTarget==group && dubSlot==slot{selectDubGroup(group);return}
        dubTarget=group;dubSlot=slot
        sprout_dub_target(pool.core,Int32(group))
        notice=""
    }
    private func sendDubLevels(){
        sprout_dub_levels(pool.core,dubMuted[0] ? 0:Int32(dubLevels[0]),
                          dubMuted[1] ? 0:Int32(dubLevels[1]))
    }
    func setDubLevel(_ i:Int,_ n:Int){
        guard dubLevels.indices.contains(i) else{return}
        dubLevels[i]=min(100,max(0,n))
        sendDubLevels()
    }
    func muteDubGroup(_ i:Int){
        guard dubMuted.indices.contains(i) else{return}
        dubMuted[i].toggle()
        sendDubLevels()
    }
    private func refreshDubGroups(){
        let core=pool.core
        let counts=(0..<2).map{Int(sprout_dub_group_layers(core,Int32($0)))}
        if counts != dubCounts{dubCounts=counts}
        let masks=(0..<2).map{Int(sprout_dub_mask(core,Int32($0)))}
        if masks != dubMasks{
            dubMasks=masks
            // Keep a slot's choice on replacement, release it on removal.
            dryDubSlots &= masks[0] | (masks[1] << Self.groupSize)
        }
        sprout_material_exclude(core,Int32(dryDubSlots))
        let history=(0..<2).map{Int(sprout_dub_restore_mask(core,Int32($0)))}
        if history != dubRestoreMasks{dubRestoreMasks=history}
        let slot=Int(sprout_dub_last_slot(core)),restore=sprout_dub_can_restore(core) != 0
        if slot != lastDubSlot{lastDubSlot=slot}
        if restore != dubRestorable{dubRestorable=restore}
        let last=Int(sprout_dub_last_group(core))
        if last != lastDubGroup{lastDubGroup=last}
        // Never switch while the input worker is filling this pass.
        if !dubArmed && dubSlot==nil && counts[dubTarget]>=Self.groupSize && !dubFull{
            dubTarget=1-dubTarget
        }
        if !dubArmed{sprout_dub_target(core,Int32(dubTarget))}
    }
    func syncVoiceMix(){
        refreshDubGroups()
        sendDubLevels()
        sendSpread()
        if dubLayers==0 && dubSolo{dubSolo=false}
        if dubLayers==0 && materialPaused{materialPaused=false}
        sprout_material_playback(pool.core,materialPaused ? 0:1)
        sprout_material_density(pool.core,Int32(materialDensity))
        sprout_material_variation(pool.core,Int32(materialVariation))
        sprout_material_style(pool.core,Int32(grooveStyle))
        sprout_material_mix(pool.core,Int32(voiceMix),dubSolo ? 1:0)
        syncUnisonMix()
        syncPhraseLoop()
        refreshRoles()
    }
    // A fader is allowed to change gain, never input ownership or transport.
    func setVoiceMix(_ amount:Int){
        let n=min(100,max(0,amount))
        if n>=15{lastVoiceMix=n}
        voiceMix=n
        sendPhraseControls()
        sprout_material_mix(pool.core,Int32(n),dubSolo ? 1:0)
    }
    var materialPlaying:Bool{playing && !materialPaused && dubLayers>0}
    func toggleMaterialPlayback(){
        guard ready,!busy,cooking == .idle,!dubArmed,dubLayers>0 else{return}
        endDubAudition()
        if materialPlaying{
            materialPaused=true
            if dubSolo{
                dubSolo=false
                sprout_material_mix(pool.core,Int32(voiceMix),0)
            }
            dubPulse=false;dubPulseUntil=0;longSounding=false
        }else{
            materialPaused=false
            // The palette needs drum triggers. Start the clock only if
            // stopped, otherwise join A/B on the next live drum hit.
            if !playing{start()}
        }
    }
    func toggleDubSolo(){
        guard dubLayers>0 else{return}
        if unisonEnabled{setUnisonEnabled(false)}
        if materialPaused{materialPaused=false}
        dubSolo.toggle();syncVoiceMix();notice=""
        if dubSolo && !playing{start()}
    }
    // Stage automatic takes too. Publishing the first detected onset
    // directly would leave a half-recorded layer after Esc or input loss.
    // Resolve the same first free square as the renderer, without changing
    // the user's selection or borrowing an occupied slot.
    private func startDubPass(useSelection:Bool)->Bool{
        endDubAudition()
        dubID &+= 8
        if dubID==0{dubID=8}
        if useSelection,let slot=dubSlot{
            return sprout_dub_begin(pool.core,dubID,Int32(dubTarget),Int32(slot))==1
        }
        for group in [dubTarget,1-dubTarget] {
            let mask=Int(sprout_dub_mask(pool.core,Int32(group)))
            if let slot=(0..<Self.groupSize).first(where:{mask & (1 << $0) == 0}){
                return sprout_dub_begin(pool.core,dubID,Int32(group),Int32(slot))==1
            }
        }
        return false
    }
    private func finishDubPass(commit:Bool)->Bool{
        guard sprout_dub_finish(pool.core,dubID,commit ? 1:0)==1 else{return false}
        dubSlot=nil;quickAudioEdited=true
        return true
    }
    func toggleDub(){
        if dubArmed{setFollow(0,discard:recordWaiting || followPending);return}
        guard ready,!busy,cooking == .idle else{return}
        if meterPending{notice="拍号切换完成后再叠录";return}
        guard startDubPass(useSelection:true) else{notice=canDub ? "录音层正在使用，请重试":"八层已满，点方块可重录该层";return}
        if unisonEnabled{setUnisonEnabled(false)}
        dubSolo=false;syncVoiceMix()
        dubProgress=0;dubArmed=true;notice=""
        if let input=followInput{
            input.arm(dubID,gate:playing ? armRecording():nil,gainDB:inputGainDB)
            updateInputMonitor()
        }
        else{setFollow(max(1,voiceMix))}
    }
    func undoDub(){
        guard canUndoDub,let slot=dubSlot else{return}
        endDubAudition()
        let name=dubTargetName
        let action=sprout_dub_undo_slot(pool.core,Int32(dubTarget),Int32(slot))
        guard action != 0 else{return}
        quickAudioEdited=true
        dubSlot=nil
        dubLayers=Int(sprout_dub_layers(pool.core))
        syncVoiceMix()
        notice=action==2 ? "已恢复"+name+" 覆盖前的录音":"已移除"+name
    }
    func clearDub(){
        guard !dubArmed else{return}
        endDubAudition()
        if dubLayers>0{quickAudioEdited=true}
        sprout_dub_clear(pool.core)
        dubSlot=nil;dubTarget=0;dubMuted=[false,false]
        dubLayers=0;notice="";syncVoiceMix()
    }
    func setFollow(_ amount:Int,discard:Bool=false){
        let value=min(100,max(0,amount))
        if value==0{
            guard followAmount>0 || followPending || followInput != nil || dubArmed else{return}
            followGeneration+=1
            let armed=dubArmed
            let before=followInput?.status()
            let cancelled=discard || (before?.waiting ?? true) || before?.lost==true
            followInput?.close(commit:armed && !cancelled)
            if armed{clearRecordingGate()}
            let stats=followInput?.status()
            let committed=armed && finishDubPass(commit:!cancelled && (stats?.clips ?? 0)>0)
            sprout_live_level(pool.core,0)
            followInput=nil;followListening=false;followPending=false;dubArmed=false
            followLevel=0;followHits=0;followAmount=0;dubProgress=0
            dubLayers=Int(sprout_dub_layers(pool.core))
            syncVoiceMix()
            if armed,!cancelled,let stats{
                if !committed{
                    notice=stats.bleed>0 ? "只听到伴奏回录，请戴耳机或切换通道":"没录到清晰的声音，请检查输入通道"
                }else{
                    notice=dubNotice
                }
            }else{notice=""}
            return
        }
        guard dubArmed,ready,!busy,cooking == .idle else{return}
        followAmount=value
        if followInput != nil{
            sprout_live_level(pool.core,Int32(value));return
        }
        guard !followPending else{return}
        notice="";followGeneration+=1;followPending=true
        let generation=followGeneration
        #if CHECK
        preconditionFailure("Offline tests must not open a microphone")
        #else
        switch AVCaptureDevice.authorizationStatus(for:.audio){
        case .authorized:beginFollow(generation)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for:.audio){[weak self] allowed in
                DispatchQueue.main.asyncAfter(deadline:.now()+0.2){
                    guard let self,self.followPending,self.followGeneration==generation else{return}
                    if allowed && NSApp.isActive{self.beginFollow(generation)}
                    else{
                        self.setFollow(0)
                        self.notice=allowed ? "回到 OOF! 后再点一次":"请在系统设置的「隐私与安全性 → 麦克风」允许 OOF!"
                    }
                }
            }
        default:
            setFollow(0);notice="请在系统设置的「隐私与安全性 → 麦克风」允许 OOF!"
        }
        #endif
    }
    private func beginFollow(_ generation:Int){
        guard dubArmed,followGeneration==generation,followAmount>0,followPending else{return}
        let resume=playing
        let input=FollowInput(pool),gate=armRecording()
        do{
            try input.begin(channel:cookChannel,level:voiceMix,pass:dubID,gate:gate,gainDB:inputGainDB)
            followInput=input
            if !playing{start()}
            guard playing else{setFollow(0,discard:true);notice="无法打开音频输出，请检查 Mac 声音设置";return}
            sprout_live_level(pool.core,Int32(followAmount))
            followPending=false;followListening=true;syncVoiceMix();updateInputMonitor()
        }catch{
            setFollow(0)
            if !resume{stop()}
            notice="输入不可用，右键 Quick Cook 选择麦克风通道"
        }
    }
    func pollFollow(){
        guard let active=followInput else{return}
        let status=active.status()
        if cookChannel==0 && !(status.waiting && inputMonitor>0) && detectedChannel != status.channel{detectedChannel=status.channel}
        if dubArmed{
            if recordWaiting != status.waiting{recordWaiting=status.waiting}
            if dubProgress != status.progress{dubProgress=status.progress}
        }
        let layers=Int(sprout_dub_layers(pool.core))
        if status.clips != followHits{followHits=status.clips;refreshRoles()}
        if layers != dubLayers{dubLayers=layers;refreshDubGroups()}
        if abs(followLevel-status.level)>0.005 || (followLevel>=CookInputLevel.nearClip) != (status.level>=CookInputLevel.nearClip){followLevel=status.level}
        if status.clips==0 && status.bleed>0 && notice.isEmpty{
            notice=status.channel==0 ? "检测到伴奏回送，请戴耳机或换通道":"输入 \(status.channel) 像伴奏回送，请戴耳机或换通道"
        }else if status.clips>0 && (notice.hasPrefix("输入 ") || notice.hasPrefix("检测到伴奏回送")){notice=""}
        if status.finished || status.lost{
            setFollow(0,discard:status.lost)
            if status.lost{notice="输入已中断，请检查声卡或麦克风"}
        }
    }
}

// The recording is a palette. Timing, rests and accents come from the
// destination performance. Keep the strongest 24 sounds in source order.
struct DubMaterial {
    let sounds:[[Float]]
    init?(_ input:Sample){
        let s=Bank.highQuality(input)
        guard s.sr==48000 else{return nil}
        // Share release and re-attack detection with the microphone. Use
        // the detector only for boundaries; copy the full-band file audio.
        let l=s.l,r=s.r
        defer{withExtendedLifetime(s){}}
        var mono=(0..<s.n).map{(l[$0]+r[$0])*0.5}
        // Cancellation can affect just one sound in a stereo file. Check
        // locally for detection, but use a single fold for an entire note.
        func cancels(_ range:Range<Int>)->Bool{
            var mid:Float=0,side:Float=0
            for i in range{
                mid=max(mid,abs((l[i]+r[i])*0.5));side=max(side,abs(l[i]))
            }
            return side>mid*4
        }
        if l != r{
            for start in stride(from:0,to:s.n,by:480){
                let range=start..<min(s.n,start+480)
                if cancels(range){for i in range{mono[i]=l[i]}}
            }
        }
        // A selected file may deliberately be a noise texture or bass tone.
        let detector=VoiceFollower(rate:s.sr,material:true,rejectSteadyNoise:false)
        var candidates=[(range:Range<Int>,score:Float)]()
        func note(_ event:FollowSlice){
            let first=max(0,Int((event.start*s.sr).rounded()))
            let last=min(s.n,first+event.audio.count)
            if last-first>=576{candidates.append((first..<last,event.score))}
        }
        detector.accept(mono,count:mono.count,start:0,clock:LiveClock(),emit:note)
        detector.flush(note)
        guard let top=candidates.map({$0.score}).max() else{return nil}
        let selected=candidates.filter{$0.score>top*0.105}.sorted{$0.score>$1.score}.prefix(24)
            .sorted{$0.range.lowerBound<$1.range.lowerBound}
        sounds=selected.map{note in
            if l==r || cancels(note.range){return note.range.map{l[$0]}}
            return note.range.map{(l[$0]+r[$0])*0.5}
        }
    }
    static func load(_ url:URL)->DubMaterial?{
        let grant=url.startAccessingSecurityScopedResource()
        defer{if grant{url.stopAccessingSecurityScopedResource()}}
        guard let f=try? AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false),
              (1...2).contains(f.processingFormat.channelCount),f.length>16,
              (8000...384000).contains(f.processingFormat.sampleRate),
              let b=AVAudioPCMBuffer(pcmFormat:f.processingFormat,
                frameCapacity:AVAudioFrameCount(min(f.length,Int64(12*f.processingFormat.sampleRate)))),
              (try? f.read(into:b,frameCount:b.frameCapacity)) != nil else{return nil}
        return DubMaterial(Sample(data:b,name:"叠录"))
    }
}
extension Player {
    func materialSource(_ source:CookPage)->Sample?{
        switch source{
        case .phrase:return phraseLoop?.sample
        case .unison:return voice?.original
        case .small:return nil
        }
    }
    // Only a destination explicitly confirmed in the transfer picker may
    // replace existing audio. A stale selection is never an overwrite order.
    func useCookInGroove(_ source:CookPage,replacing address:Int?=nil){
        guard ready,!busy,!dubArmed,cooking == .idle else{return}
        let name=source.rawValue
        guard let clip=materialSource(source) else{notice="请先录制或导入"+name;return}
        if let address{
            guard (0..<Self.dubCapacity).contains(address),
                  dubOccupied(address/Self.groupSize,address%Self.groupSize) else{
                notice="素材层已变动，请重新选择";return
            }
        }else if dubFull{notice="八层已满，请选择要覆盖的位置";return}
        let originalPool=pool
        setFollow(0)
        busy=true;notice="正在从"+name+"录音中选取音色…"
        DispatchQueue.global(qos:.userInitiated).async{
            let palette=DubMaterial(clip)
            DispatchQueue.main.async{
                self.busy=false
                guard let palette else{self.notice="没找到清晰的声音，原"+name+"已保留";return}
                guard self.pool === originalPool,self.materialSource(source)?.data === clip.data,
                      self.cooking == .idle,!self.dubArmed else{
                    self.notice="录音已变化，请重新转为素材";return
                }
                let oldGroup=self.dubTarget,oldSlot=self.dubSlot
                if let address{
                    let group=address/Self.groupSize,slot=address%Self.groupSize
                    guard self.dubOccupied(group,slot) else{self.notice="素材层已变动，请重新选择";return}
                    self.dubTarget=group;self.dubSlot=slot
                }
                // A selected empty square is also a valid one-click target.
                guard self.addDub(palette,useSelection:address != nil || !self.replacingDub) else{
                    self.dubTarget=oldGroup;self.dubSlot=oldSlot
                    self.syncVoiceMix()
                    self.notice="未转入，原录音和素材已保留";return
                }
                if source == .phrase{self.phraseSettings.enabled=false}
                if self.cookActive{self.swapCook()}
                self.cookPage = .small
                if !self.playing{self.start()}
                if self.playing,Self.dubNames.indices.contains(self.lastDubGroup),self.lastDubSlot>=0{
                    let target=Self.dubNames[self.lastDubGroup]+" "+String(self.lastDubSlot+1)
                    self.notice="已转入"+target+" · 选中该格可撤销"
                }
            }
        }
    }
    func importDub(){
        guard cooking == .idle,ready,!busy,!dubArmed,canDub else{return}
        setFollow(0)
        let panel=NSOpenPanel()
        panel.title="叠录 · 为当前鼓点换音色"
        panel.message="读取前 12 秒，自动识别短音和长音。长音最多保留两拍。"
        panel.prompt=dubSlot==nil ? "叠一层":(replacingDub ? "覆盖":"导入")+dubTargetName
        panel.allowedContentTypes=[.audio];panel.allowsMultipleSelection=false
        guard panel.runModal() == .OK,let url=panel.url else{return}
        busy=true;notice="分析素材…"
        DispatchQueue.global(qos:.userInitiated).async{
            let material=DubMaterial.load(url)
            DispatchQueue.main.async{
                self.busy=false
                guard let material else{self.notice="没有识别到清晰的声音，请换一段素材";return}
                if self.addDub(material){
                    if !self.playing{self.start()}
                    if self.playing{self.notice=self.dubNotice}
                }else{self.notice="未叠入，请检查层数或重试"}
            }
        }
    }
    func addDub(_ material:DubMaterial,useSelection:Bool=true)->Bool{
        guard !dubArmed else{return false}
        refreshDubGroups()
        guard startDubPass(useSelection:useSelection) else{return false}
        var count=0
        for audio in material.sounds{
            if sprout_material(pool.core,audio,Int32(audio.count),48000,dubID)==1{count+=1}
        }
        guard finishDubPass(commit:count>0) else{return false}
        dubLayers=Int(sprout_dub_layers(pool.core))
        dubSolo=false;syncVoiceMix()
        if unisonEnabled{setUnisonEnabled(false)}
        return true
    }
}
