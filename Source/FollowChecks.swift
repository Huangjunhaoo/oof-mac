import Foundation
import AVFoundation

enum FollowChecks {
    // Feed both import and the one-bar recording worker without a device.
    // Keep ordinary timed VoiceFollower tests below on the short path.
    private static func sustainedMaterial(_ b:Bank){
        let p=Player(),pool=Pool(b.files,.auto)
        p.install(b,pool,.auto,true)
        p.meter = .four;p.setBPM(96)
        let fmt=AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
        func probe(_ hz:Double,_ gain:Double,pad:Int=0,frames:Int=24000)->AVAudioPCMBuffer{
            let pcm=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(frames+2*pad))!
            pcm.frameLength=pcm.frameCapacity
            let dst=pcm.floatChannelData![0]
            dst.initialize(repeating:0,count:Int(pcm.frameLength))
            for i in 0..<frames{
                let t=2*Double.pi*Double(i)/fmt.sampleRate
                let vibrato=pad>0 ? 0.45*sin(5*t):0
                dst[pad+i]=Float(gain*sin(hz*t+vibrato))
            }
            return pcm
        }
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".wav")
        defer{try? FileManager.default.removeItem(at:url)}
        do{
            let wav=try AVAudioFile(forWriting:url,settings:fmt.settings)
            try wav.write(from:probe(400,0.12,pad:4000))
        }catch{preconditionFailure("Cannot write import fixture: \(error)")}
        guard let file=DubMaterial.load(url) else{preconditionFailure("No sustained sound imported")}
        precondition(file.sounds.count==1 && file.sounds[0].count>=69600)
        precondition(p.addDub(file) && p.voiceRoles==[0,0,0,1])
        let short=Sample(data:probe(400,0.12,pad:12000,frames:1920),name:"short with silence")
        guard let hit=DubMaterial(short) else{preconditionFailure("Missing short attack")}
        precondition(p.addDub(hit) && p.voiceRoles.reduce(0,+)==2 && p.voiceRoles[3]==1)
        p.clearDub()
        func record(_ input:AVAudioPCMBuffer)->Int{
            let worker=FollowInput(pool)
            worker.prepare(rate:fmt.sampleRate,channel:1,level:55,pass:0)
            p.followInput=worker;p.followListening=true;p.followAmount=55
            p.toggleDub()
            precondition(p.dubArmed)
            worker.append(input,host:10)
            p.setFollow(0)
            return worker.status().clips
        }
        // Both start on the first frame and are still sounding on close.
        precondition(record(probe(60,0.01))==0 && p.dubLayers==0)
        precondition(record(probe(400,0.12))==1 && p.voiceRoles==[0,0,0,1])
        p.selectDubSlot(0,0);p.undoDub()
        precondition(p.dubLayers==0 && p.voiceRoles==[0,0,0,0])
        // A brief drop-out inside a held vowel stays connected, but a
        // second distinct attack after a real rest still starts a new note.
        let breath=probe(400,0.12)
        let voice=breath.floatChannelData![0]
        for i in 9600..<10080{voice[i]=0}
        guard let sustained=DubMaterial(Sample(data:breath,name:"breath")) else{
            preconditionFailure("Missing sustained vowel")
        }
        precondition(sustained.sounds.count==1 && p.addDub(sustained) && p.voiceRoles[3]==1)
        p.clearDub()
        precondition(record(breath)==1 && p.voiceRoles[3]==1)
        p.clearDub()
        for i in 10080..<11600{voice[i]=0}
        precondition(record(breath)==2 && p.voiceRoles[3]==2)
        p.clearDub()
        // Beating inside a held chord is not a sequence of drum strikes.
        // Check both paths, including resampling on file import.
        for root in [82.4,196.0,440.0]{
            let chord=probe(root,0.12,frames:19200)
            let x=chord.floatChannelData![0]
            for i in 0..<19200{
                let phase=2*Double.pi*root*Double(i)/fmt.sampleRate
                x[i]+=Float(0.084*sin(phase*1.25)+0.072*sin(phase*1.5))
            }
            guard let pad=DubMaterial(Sample(data:chord,name:"chord")) else{preconditionFailure()}
            precondition(pad.sounds.count==1 && p.addDub(pad) && p.voiceRoles==[0,0,0,1])
            p.clearDub()
            precondition(record(chord)==1 && p.voiceRoles==[0,0,0,1])
            p.clearDub()
        }
        // Eight quick strokes of the same colour with no silent gap.
        let roll=probe(400,0.12,frames:10240)
        let taps=roll.floatChannelData![0]
        for i in 0..<10240{taps[i]*=Float(exp(-25*Double(i%1280)/fmt.sampleRate))}
        guard let run=DubMaterial(Sample(data:roll,name:"roll")) else{preconditionFailure()}
        precondition(run.sounds.count==8 && p.addDub(run) && p.voiceRoles[3]==0)
        p.clearDub()
        precondition(record(roll)==8 && p.voiceRoles[3]==0)
        p.clearDub()
        print("PASS: sustained chords and eight fast strikes without silence, file and microphone paths")
        // Two short attacks and a held note in one take. Test the same
        // boundaries through resampled import and the live input worker.
        let mixed=probe(400,0.12)
        let samples=mixed.floatChannelData![0]
        for i in 0..<8000 where (i%4000)>=1440{samples[i]=0}
        guard let phrase=DubMaterial(Sample(data:mixed,name:"mixed")) else{
            preconditionFailure("Missing mixed attacks")
        }
        precondition(phrase.sounds.count==3 && p.addDub(phrase))
        precondition(p.voiceRoles.reduce(0,+)==3 && p.voiceRoles[3]==1)
        p.clearDub()
        precondition(record(mixed)==3 && p.voiceRoles[3]==1 && p.voiceRoles.reduce(0,+)==3)
        p.clearDub()
        print("PASS: held WAV, padded short hit, steady hum rejection, held mic take, mixed short/long attacks and undo")
    }

    static func run(_ b:Bank,voice:Sample){
        sustainedMaterial(b)
        MaterialChecks.run(b,voice:voice)
        GrooveChecks.run(b,voice:voice)
        let p=Player(),pool=Pool(b.files,.auto)
        p.install(b,pool,.auto,true);p.values=[0,0,0,0];p.volume=100
        let core=pool.core
        defer{withExtendedLifetime((p,voice)){}}
        precondition(p.followAmount==0 && !p.followListening && !p.dubArmed)
        let recorded=Array(UnsafeBufferPointer(start:voice.l,count:voice.n))
        let silence=Array(repeating:Float(0),count:voice.n)
        let rate=voice.sr
        func analyze(_ input:[Float],bar:Int,chunk:Int)->[FollowSlice]{
            let a=VoiceFollower(rate:rate)
            let hop=15.0/112,zero=2.3
            var result=[FollowSlice]()
            for start in stride(from:0,to:input.count,by:chunk){
                let end=min(start+chunk,input.count)
                let tick=Int64((Double(end)/rate/hop).rounded(.down))
                let t=LiveClock(host:zero+Double(tick)*hop,stepSeconds:hop,tick:tick,bar:Int32(bar),epoch:2)
                a.accept(Array(input[start..<end]),count:end-start,start:zero+Double(start)/rate,clock:t){result.append($0)}
            }
            a.flush{result.append($0)}
            return result
        }
        precondition(analyze(silence,bar:20,chunk:512).isEmpty)
        for bar in Set(BarChoice.allCases.map{$0.steps}).sorted() where bar>0{
            let x=analyze(recorded,bar:bar,chunk:1024)
            let y=analyze(recorded,bar:bar,chunk:3749)
            print("Live analysis",bar,"positions",x.map{$0.target-Int64(bar)})
            precondition(!x.isEmpty && x.map{$0.target}==y.map{$0.target})
            precondition(Set(x.map{$0.target}).count==x.count)
            for a in x{
                precondition(a.audio.count<=Int(a.rate*0.34) && a.audio.allSatisfy{$0.isFinite && abs($0)<=0.7})
                let target=(a.start-2.3)*112/15
                precondition(abs(Double(a.target-Int64(bar))-target)<=0.541)
            }
            let e=x.max{$0.score<$1.score}!
            let ref=e.audio.map{$0*0.32}
            let end=e.start-0.005+Double(ref.count)/48000-0.04
            if ref.count>=1800{
                precondition(VoiceFollower.bleed(e,reference:ref,count:ref.count,end:end))
                precondition(!VoiceFollower.bleed(e,reference:silence,count:silence.count,end:end))
            }
        }
        print("PASS: adaptive detector, silence, grid, duplicate suppression, buffer independence and monitored bleed")
        var l=[Float](repeating:0,count:256),r=l
        func advance(_ n:Int){
            for j in stride(from:0,to:n,by:256){sprout_run(core,Int32(min(256,n-j)),&l,&r)}
        }
        p.meter = .five
        sprout_reset(core);sprout_live_level(core,55);advance(1)
        let c=sprout_live_clock(core)
        let packet=FollowInput(pool)
        sprout_dub_target(core,0)
        packet.prepare(rate:rate,channel:0,level:55,pass:72)
        // Simulate arrival from a microphone on a real, non-empty input buffer.
        let len=min(Int(voice.data.frameLength),28000)
        let buf=AVAudioPCMBuffer(pcmFormat:voice.data.format,frameCapacity:AVAudioFrameCount(len))!
        buf.frameLength=buf.frameCapacity
        for ch in 0..<Int(buf.format.channelCount){
            buf.floatChannelData![ch].update(from:voice.data.floatChannelData![ch],count:len)
        }
        packet.append(buf,host:c.host);packet.close(commit:true)
        precondition(sprout_dub_layers(core)==1 && sprout_dub_group_layers(core,0)==1)
        advance(7500*25)
        precondition(sprout_material_hits(core)==0 && sprout_live_hits(core)==0)
        sprout_live_level(core,0)
        p.values=[100,0,0,0]
        advance(7500*25)
        precondition(sprout_material_hits(core)>0)
        // This pass was injected below the Player. Sync its masks before
        // selecting a physical square, just as the input close path does.
        p.dubLayers=Int(sprout_dub_layers(core));p.syncVoiceMix()
        p.selectDubSlot(0,0)
        precondition(p.canUndoDub && p.dubUndoName=="撤销主打 1")
        p.undoDub()
        precondition(sprout_dub_layers(core)==0 && p.dubSlot==nil)
        // No device access: arm an existing live preview and feed the same
        // installed recording across the end of a fast 5/8 bar.
        p.values=[0,0,0,0]
        p.meter = .five8;p.setBPM(240)
        sprout_reset(core);sprout_live_level(core,55);advance(1)
        let short=FollowInput(pool)
        short.prepare(rate:rate,channel:1,level:55,pass:0)
        precondition(!short.status(at:ProcessInfo.processInfo.systemUptime+2).finished)
        p.selectDubGroup(1)
        p.followInput=short;p.followListening=true;p.followAmount=55
        p.toggleDub()
        precondition(p.dubArmed && p.dubProgress==0)
        for mix in [0,77,0,55]{
            p.setVoiceMix(mix)
            precondition(p.followListening && p.dubArmed && p.followInput===short && !p.playing)
            precondition(p.voiceMix==mix && p.dubProgress==0)
        }
        let barFrames=Int((rate*0.625).rounded())
        let full=AVAudioPCMBuffer(pcmFormat:voice.data.format,frameCapacity:AVAudioFrameCount(barFrames+1000))!
        full.frameLength=full.frameCapacity
        for ch in 0..<Int(full.format.channelCount){
            let samples=full.floatChannelData![ch]
            samples.initialize(repeating:0,count:Int(full.frameLength))
            samples.update(from:voice.data.floatChannelData![ch],count:min(voice.n,barFrames))
        }
        short.append(full,host:10)
        let complete=short.status()
        precondition(complete.finished && complete.progress==1)
        short.append(full,host:11)
        p.pollFollow()
        precondition(!p.followListening && !p.dubArmed && p.followInput==nil && p.dubProgress==0)
        precondition(p.dubLayers==1 && sprout_dub_layers(core)==1 && short.status().clips>0)
        precondition(p.dubCounts==[0,1] && sprout_dub_last_group(core)==1)
        p.selectDubSlot(1,0)
        precondition(p.canUndoDub && p.dubUndoName=="撤销点缀 1")
        p.undoDub()
        precondition(p.dubCounts==[0,0] && sprout_dub_last_group(core) == -1)
        // A silent bar still closes. An onset after the cutoff cannot
        // create a layer, even if the UI has not polled the microphone yet.
        let quiet=FollowInput(pool)
        quiet.prepare(rate:rate,channel:1,level:55,pass:93)
        full.floatChannelData![0].initialize(repeating:0,count:barFrames)
        full.frameLength=AVAudioFrameCount(barFrames)
        quiet.append(full,host:20)
        precondition(quiet.status().finished)
        quiet.append(buf,host:21)
        quiet.close(commit:true)
        precondition(quiet.status().clips==0 && sprout_dub_layers(core)==0)
        // No incoming tap must not leave capture armed. One bar at 7/8,
        // 120 quarter notes/minute is 1.75s. A dropped device is reported
        // independently of the one-bar watchdog.
        p.meter = .seven8;p.setBPM(120)
        sprout_reset(core);advance(1)
        let empty=FollowInput(pool)
        empty.prepare(rate:rate,channel:0,level:55,pass:94)
        let now=ProcessInfo.processInfo.systemUptime
        let half=empty.status(at:now+0.875)
        precondition(!half.finished && abs(half.progress-0.5)<0.05)
        let lost=empty.status(at:now+1.6)
        precondition(!lost.finished && lost.lost)
        precondition(empty.status(at:now+1.8).finished)
        empty.close(commit:true)
        precondition(sprout_dub_layers(core)==0)
        print("PASS: one overdub per click, preview arming, 5/8 cutoff, silent bar, 7/8 timing and input loss")
        guard let file=DubMaterial(voice) else{preconditionFailure("voice file")}
        p.selectDubSlot(1,3)
        precondition(p.dubSlot==3 && !p.replacingDub && p.dubTargetName=="点缀 4")
        precondition(p.addDub(file) && p.dubSlot==nil && p.dubMasks==[0,8])
        precondition(!p.canUndoDub && p.dubUndoName=="撤销所选")
        precondition(p.addDub(file) && p.dubMasks==[0,9])
        p.beginDubAudition(1,3)
        precondition(p.auditionAddress==7 && !p.playing && p.dubSlot==nil)
        p.endDubAudition()
        precondition(p.auditionAddress==nil && p.dubSlot==nil)
        p.beginDubAudition(0,0)
        precondition(p.auditionAddress==nil)
        p.toggleDubVariation(1,3);p.toggleDubVariation(0,0)
        precondition(p.dryDubSlots==128 && p.dubIsDry(1,3) && !p.dubIsDry(1,0))
        p.selectDubSlot(1,3)
        precondition(p.replacingDub && p.canUndoDub && p.dubUndoName=="撤销点缀 4")
        p.beginDubAudition(1,0)
        precondition(p.auditionAddress==4 && p.dubSlot==3 && !p.playing)
        p.endDubAudition()
        precondition(p.auditionAddress==nil && p.replacingDub && p.dubSlot==3)
        p.selectDubSlot(1,3)
        precondition(p.dubSlot==nil && !p.replacingDub)
        p.undoDub()
        precondition(!p.canUndoDub && p.dubMasks==[0,9] && p.dryDubSlots==128)
        p.selectDubSlot(1,1)
        precondition(!p.canUndoDub && !p.selectedDubRestorable)
        p.undoDub()
        precondition(p.dubMasks==[0,9] && p.dubLayers==2 && p.dryDubSlots==128)
        p.selectDubSlot(1,0);p.undoDub()
        precondition(p.dubMasks==[0,8] && p.dubSlot==nil && p.dryDubSlots==128)
        p.undoDub()
        precondition(p.dubMasks==[0,8] && p.dubLayers==1)
        p.selectDubSlot(1,3);p.undoDub()
        precondition(p.dubMasks==[0,0] && p.dubLayers==0 && p.dryDubSlots==0)
        print("PASS: idle audition ignores empty slots, does not change selection, dry choice follows slot removal")
        p.setBPM(123)
        // Track actual addresses in recording order. Deleting an earlier
        // pass may leave a hole, but must never shift the other squares.
        var stack=[Int]()
        func checkStack(){
            let dsp=p.pool.core
            var masks=[0,0]
            for address in stack{masks[address/4] |= 1 << (address%4)}
            let counts=masks.map{$0.nonzeroBitCount}
            precondition(p.dubLayers==stack.count && p.dubCounts==counts && p.dubMasks==masks)
            precondition(Int(sprout_dub_layers(dsp))==stack.count)
            precondition(Int(sprout_dub_last_group(dsp))==(stack.last.map{$0/4} ?? -1))
            precondition(Int(sprout_dub_last_slot(dsp))==(stack.last.map{$0%4} ?? -1))
            for i in 0...1 {
                precondition(Int(sprout_dub_group_layers(dsp,Int32(i)))==counts[i])
                precondition(Int(sprout_dub_mask(dsp,Int32(i)))==masks[i])
            }
        }
        func add(_ group:Int){
            let slot=(0..<4).first{!stack.contains(group*4+$0)}!
            p.selectDubGroup(group)
            precondition(p.dubTarget==group && p.addDub(file))
            stack.append(group*4+slot);checkStack()
        }
        func remove(_ group:Int,_ slot:Int){
            p.selectDubSlot(group,slot)
            precondition(p.canUndoDub && !p.selectedDubRestorable)
            p.undoDub()
            precondition(p.dubSlot==nil && !p.canUndoDub)
            stack.remove(at:stack.firstIndex(of:group*4+slot)!)
            checkStack()
        }
        for group in [1,0,1,0,0,1,0,1]{add(group)}
        let roles=p.voiceRoles
        precondition(!p.addDub(file) && p.voiceRoles==roles)
        checkStack()
        p.toggleDub()
        precondition(!p.dubArmed && !p.followPending && p.followInput==nil)
        // All eight are occupied. Record through the same input worker the
        // button uses. Silence, abort and permission cancellation preserve it.
        func selectedWorker()->FollowInput{
            let active=FollowInput(pool)
            active.prepare(rate:rate,channel:1,level:55,pass:0)
            p.followInput=active;p.followListening=true;p.followAmount=55
            p.toggleDub()
            precondition(p.dubArmed && p.dubSlot==1 && p.dubTarget==0)
            precondition(!p.canUndoDub)
            p.undoDub()
            precondition(p.dubMasks==[15,15] && p.dubArmed)
            p.selectDubSlot(1,3)
            precondition(p.dubSlot==1 && p.dubTarget==0)
            return active
        }
        p.selectDubSlot(0,1)
        precondition(p.dubFull && p.canDub && p.replacingDub && p.dubMasks==[15,15])
        let blank=selectedWorker()
        blank.append(full,host:30)
        p.setFollow(0)
        precondition(p.replacingDub && !p.dubRestorable && p.voiceRoles==roles)
        let abort=selectedWorker()
        abort.append(buf,host:32)
        p.setFollow(0,discard:true)
        precondition(p.replacingDub && !p.dubRestorable && p.voiceRoles==roles)
        p.dubArmed=true;p.followPending=true
        p.setFollow(0,discard:true)
        precondition(!p.dubArmed && !p.followPending && p.replacingDub)
        let replace=selectedWorker()
        replace.append(buf,host:34)
        precondition(!p.dubRestorable && p.voiceRoles==roles)
        p.toggleDub()
        precondition(replace.status().clips>0 && p.dubRestorable && !p.canUndoDub)
        precondition(p.dubUndoName=="撤销所选" && !p.selectedDubRestorable)
        precondition(!p.canDub && p.dubSlot==nil && p.lastDubGroup==0 && p.lastDubSlot==1)
        precondition(p.dubLayers==8 && p.dubMasks==[15,15] && p.dubCounts==[4,4])
        p.undoDub()
        precondition(p.dubRestorable && p.dubLayers==8)
        p.selectDubSlot(0,1)
        precondition(p.canUndoDub && p.selectedDubRestorable && p.dubUndoName=="撤销主打 2")
        p.undoDub();checkStack()
        precondition(p.voiceRoles==roles && !p.dubRestorable && p.dubSlot==nil)
        print("PASS: sparse slots and full-bank mic overwrite, abort, silent input, undo, one-shot selection")
        // Last recorded was detail 4. Pick a different, non-final square.
        // Set solo directly, so the test cannot open a device.
        p.setDubLevel(0,63);p.setDubLevel(1,84);p.muteDubGroup(1)
        p.setVoiceMix(49);p.materialVariation=78
        p.toggleDubVariation(0,1);p.toggleDubVariation(1,3)
        p.dubSolo=true;p.syncVoiceMix()
        remove(0,1)
        precondition(p.dubMasks==[13,15] && p.lastDubGroup==1 && p.lastDubSlot==3)
        precondition(p.dubSolo && !p.playing && p.dubLevels==[63,84] && p.dubMuted==[false,true])
        precondition(p.voiceMix==49 && p.materialVariation==78 && p.dryDubSlots==128)
        p.undoDub();checkStack()
        p.muteDubGroup(1);p.toggleDubVariation(1,3)
        p.materialVariation=0
        remove(1,0);remove(1,2)
        add(1);add(1);add(0)
        precondition(!p.addDub(file) && p.voiceRoles==roles)
        // Flip the polarity of the source so the actual saved samples can
        // prove that restoring an older replacement leaves the newer one.
        let inverted=AVAudioPCMBuffer(pcmFormat:voice.data.format,frameCapacity:voice.data.frameLength)!
        inverted.frameLength=voice.data.frameLength
        for ch in 0..<Int(inverted.format.channelCount){
            let input=voice.data.floatChannelData![ch],output=inverted.floatChannelData![ch]
            for i in 0..<voice.n{output[i] = -input[i]}
        }
        guard let alternate=DubMaterial(Sample(data:inverted,name:"inverted")) else{
            preconditionFailure("replacement material")
        }
        func preview(_ group:Int32,_ slot:Int32)->[Float]{
            let reader=sprout_dub_preview(p.pool.core,group,slot)!
            defer{sprout_preview_free(reader)}
            var result=[Float](repeating:0,count:8192)
            sprout_preview_mono(reader,&result,Int32(result.count))
            return result
        }
        let original=preview(0,2)
        precondition(preview(1,2)==original)
        p.toggleDubVariation(0,2)
        p.selectDubSlot(1,2)
        precondition(p.addDub(alternate) && p.dubRestoreMasks==[0,4])
        let replacement=preview(1,2)
        precondition(replacement != original)
        p.selectDubSlot(0,2)
        precondition(p.addDub(alternate) && p.dubRestorable && p.lastDubSlot==2)
        precondition(p.dubRestoreMasks==[4,4] && preview(0,2)==replacement)
        p.lockTempo=true
        let lockedPool=Pool(b.files,.auto)
        p.install(b,lockedPool,.auto,true)
        precondition(p.dubRestorable && p.lastDubSlot==2 && p.dubMasks==[15,15])
        precondition(p.dubIsDry(0,2) && p.dubRestoreMasks==[4,4])
        p.selectDubSlot(1,2)
        precondition(p.canUndoDub && p.selectedDubRestorable && p.dubUndoName=="撤销点缀 3")
        p.undoDub()
        precondition(p.dubSlot==nil && p.dubLayers==8 && p.dubRestoreMasks==[4,0])
        precondition(preview(1,2)==original && preview(0,2)==replacement)
        p.selectDubSlot(1,2)
        precondition(!p.selectedDubRestorable && p.canUndoDub)
        p.selectDubSlot(0,2)
        precondition(p.canUndoDub && p.selectedDubRestorable && p.dubUndoName=="撤销主打 3")
        p.undoDub()
        precondition(p.dubIsDry(0,2) && p.dubSlot==nil && p.dubRestoreMasks==[0,0])
        precondition(preview(0,2)==original && preview(1,2)==original)
        checkStack()
        print("PASS: selected-only undo, sparse masks, mix isolation and independent PCM restore across a pool swap")
        precondition(p.bpm==123 && lockedPool.get(0)==1230 && sprout_dub_layers(core)==0 && sprout_dub_last_group(core) == -1)
        // A stale selection cannot authorize a transfer over an existing take.
        // Set the transport flag directly to keep the check offline.
        func awaitTransfer(){
            let limit=Date().addingTimeInterval(6)
            while p.busy && Date()<limit{RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
            precondition(!p.busy && p.cookPage == .small)
        }
        precondition(p.acceptPhrase(Sample(data:inverted,name:"phrase transfer"),bars:1))
        p.cookPage = .phrase;p.playing=true
        p.selectDubSlot(0,2)
        p.useCookInGroove(.phrase)
        precondition(!p.busy && p.replacingDub && p.phraseOn && preview(0,2)==original)
        p.useCookInGroove(.phrase,replacing:2)
        awaitTransfer()
        precondition(!p.phraseOn && p.phraseLoop?.sample.data === inverted)
        precondition(p.dubLayers==8 && p.dubRestoreMasks==[4,0])
        precondition(preview(0,2)==replacement && preview(1,2)==original)
        p.selectDubSlot(0,2);p.undoDub();checkStack()
        precondition(preview(0,2)==original)
        p.playing=false;p.clearPhraseLoop()
        print("PASS: phrase transfer requires confirmation at capacity, retains the take, stops doubling and supports slot undo")
        p.lockTempo=false
        let next=Pool(b.files,.auto)
        p.install(b,next,.auto,true)
        checkStack()
        precondition(p.bpm==96 && next.get(0)==960 && sprout_dub_layers(lockedPool.core)==0 && p.voiceRoles==roles)
        remove(1,1)
        // Listen just to the recorded palette as the new donor triggers it.
        p.values=[100,0,0,0]
        sprout_material_mix(next.core,72,1)
        sprout_reset(next.core)
        var present=false
        for i in 0..<512 {
            sprout_run(next.core,256,&l,&r)
            if i>8 && l.contains(where:{abs($0)>0.0002}){present=true}
        }
        precondition(present && sprout_material_hits(next.core)>0)
        p.values=[0,0,0,0]
        p.clearDub();stack.removeAll();checkStack()
        precondition(!p.dubSolo && p.voiceRoles==[0,0,0,0])
        for _ in 0..<60{sprout_run(next.core,256,&l,&r)}
        sprout_run(next.core,256,&l,&r)
        precondition(l.allSatisfy{$0==0} && r.allSatisfy{$0==0})
        p.meter = .recorded
        if let example=CookRecipe.detect(voice,bpm:96,beats:4),
           let clip=CookVoice(voice,recipe:example),
           let take=example.makePool(b.files,baseBar:16,voice:clip){
            p.installSynced(example,take)
            precondition(p.meter == .four && !p.freeCook)
            p.meter = .recorded
            precondition(p.freeCook)
            p.swapCook()
            p.cookPage = .unison;p.playing=true
            p.selectDubSlot(1,1)
            p.useCookInGroove(.unison)
            awaitTransfer()
            precondition(p.hasUnisonRecording && p.materialSource(.unison)?.data === clip.original.data)
            precondition(p.dubMasks==[0,2] && preview(1,1)==original)
            p.playing=false;p.clearDub()
            print("PASS: unison transfer fills the selected empty layer and retains the original")
        }else{preconditionFailure("auto sync")}
        print("PASS: 4+4 file overdubs, ninth rejected, selected undo and sparse refill, pool transfer, clear and auto BPM")
        print("PASS: microphone buffer through worker, no onset in rests, 5/4 source hits after mic off, undo")
    }
}
