import Foundation
import AVFoundation

enum RhythmChecks{
    // Inject known onset positions directly, without playing a recording
    // or requiring a microphone. Opposite polarity must not hide a note.
    static func checkUnisonDetection(){
        func buffer(_ rate:Double,_ n:Int)->Sample{
            let format=AVAudioFormat(standardFormatWithSampleRate:rate,channels:2)!
            let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n))!
            pcm.frameLength=pcm.frameCapacity
            for c in 0...1{pcm.floatChannelData![c].initialize(repeating:0,count:n)}
            return Sample(data:pcm,name:"U onset probe")
        }
        var worst:Double=0
        for (rate,bpm,division,notes) in [(44100.0,91.0,3,12),(48000,240,3,12),(96000,240,6,24),(48000,240,6,96),(48000,240,6,282)]{
            let gap=rate*60/bpm/Double(division),lead=Int(rate*0.173)
            let count=lead+Int((gap*Double(notes)).rounded())
            let s=buffer(rate,count),l=s.l,r=s.r
            defer{withExtendedLifetime(s){}}
            var starts=[Int]()
            for j in 0..<notes{
                let at=lead+Int((gap*Double(j)).rounded())
                starts.append(at)
                let level:Float=j%3==0 ? 0.28:0.075
                for i in at..<min(count,at+Int(gap)){
                    let t=Double(i-at)/rate
                    let x=level*Float(sin(2*Double.pi*440*t)*exp(-t/0.008))
                    l[i]=x;r[i] = -x
                }
            }
            let recipe=CookRecipe.detectUnison(s,bpm:bpm,beats:4)!
            let clock=recipe.timing!
            precondition(recipe.valid && recipe.hits.count==notes && recipe.hits[0].level>recipe.hits[1].level)
            precondition(clock.tempo10==Int(bpm*10) && abs(Double(clock.frames48)-Double(count-clock.offset)*48000/rate)<=0.501)
            for (hit,at) in zip(recipe.hits,starts){
                let actual=Double(clock.offset)+Double(count-clock.offset)*Double(hit.position)
                worst=max(worst,abs(actual-Double(at))/rate)
            }
            precondition(worst<0.002 && l[lead+1] == -r[lead+1])
        }
        // A quiet middle stroke is below the normal global threshold.
        // Space, a one-sample click, and the real note must be distinct.
        let faint=buffer(48000,32_000)
        for at in [0,16_000]{
            for j in 0..<1400{faint.l[at+j]=0.78*sinf(Float(j)*0.12)*expf(-Float(j)/550)}
        }
        func inner()->CookRecipe{CookRecipe.detectUnison(faint,bpm:120,beats:4)!}
        precondition(inner().hits.count==2)
        faint.l[8000]=0.012
        precondition(inner().hits.count==2)
        for j in 0..<1400{faint.l[8000+j]=0.014*sinf(Float(j)*0.18)*expf(-Float(j)/600)}
        let recovered=inner()
        precondition(recovered.hits.count==3 && abs(recovered.hits[1].position-0.25)<0.002)
        print("PASS: quiet inner triplet recovered from PCM, no invented hit on silence or a single click")
        let noisy=buffer(48000,48000)
        var seed:UInt32=1
        for i in 0..<noisy.n{
            seed=seed &* 1664525 &+ 1013904223
            noisy.l[i]=0.003*Float(Int32(bitPattern:seed))/Float(Int32.max)
        }
        precondition(CookRecipe.detectUnison(noisy,bpm:120,beats:4)==nil)
        for at in [12000,20000,28000]{
            for j in 0..<2000{noisy.l[at+j]+=0.035*sinf(Float(j)*0.16)*expf(-Float(j)/600)}
        }
        let pickup=CookRecipe.detectUnison(noisy,bpm:120,beats:4)!
        precondition(pickup.hits.count==3 && abs(pickup.timing!.offset-12000)<96)
        // One damaged sample before a pickup and one on a held note
        // must not add a downbeat or another drum on the sustain.
        let click=buffer(48000,48000)
        for i in 12000..<click.n{
            click.l[i]=0.12*sinf(Float(i-12000)*Float.pi/120)
        }
        click.l[2400]=0.15;click.l[24000]=0.085
        let clean=CookRecipe.detectUnison(click,bpm:120,beats:4)!
        precondition(clean.hits.count==1 && abs(clean.timing!.offset-12000)<96)
        precondition(click.l[2400]==0.15 && click.l[24000]==0.085)
        print("PASS: U rejects isolated glitches before an eighth rest and within a held note")
        // A single vibrating tone with no gap is not a string of hits.
        let held=buffer(48000,96000)
        precondition(CookRecipe.detectUnison(held,bpm:120,beats:4)==nil)
        for i in 0..<held.n{
            let t=Double(i)/held.sr
            let phase=2*Double.pi*220*t+0.38*sin(2*Double.pi*6*t)
            held.l[i]=Float((0.18+0.035*sin(2*Double.pi*5*t))*sin(phase))
        }
        precondition(CookRecipe.detectUnison(held,bpm:120,beats:4)?.hits.count==1)
        // A bright pick on top of the held tone marks a new note, even
        // when the previous one did not decay to silence.
        for pos in [24000,32000,40000]{
            for j in 0..<4800{
                let t=Double(j)/held.sr
                held.l[pos+j]+=Float(0.15*exp(-t/0.006)*sin(2*Double.pi*3900*t))
            }
        }
        precondition(CookRecipe.detectUnison(held,bpm:120,beats:4)?.hits.count==4)
        // A single chord must not turn into a roll as its partials beat.
        for hz in [[82.4,110.1,146.8],[60.0,79.7,90.4,110.2],[440.0,444.5]]{
            let sound=buffer(48000,96000)
            for i in 8640..<sound.n{
                let t=Double(i-8640)/sound.sr
                var x=0.0
                for f in hz{x+=sin(2*Double.pi*f*t)}
                sound.l[i]=Float(0.12*exp(-1.8*t)*x)
            }
            let onset=CookRecipe.detectUnison(sound,bpm:120,beats:4)!
            precondition(onset.hits.count==1 && abs(onset.timing!.offset-8640)<96)
        }
        // Fourteen quiet pick attacks overlap a louder continuous bass.
        // Seven breath articulations touch without an actual silent gap.
        for picks in [true,false]{
            let sound=buffer(48000,96000),start=picks ? 7200:12000,gap=picks ? 6720:12000
            for i in start..<sound.n{
                let t=Double(i-start)/sound.sr
                let dt=Double((i-start)%gap)/sound.sr
                if picks{
                    let bass=0.2*exp(-t*1.6)*sin(2*Double.pi*110*t)
                    let edge=0.7*sin(2*Double.pi*2010*dt)+0.5*sin(2*Double.pi*93*dt)
                    sound.l[i]=Float(bass+0.01*exp(-dt*75)*edge)
                }else{
                    let shape=min(1.0,dt/0.05,(0.25-dt)/0.04)
                    sound.l[i]=Float(0.18*sin(2*Double.pi*(1020+40*dt)*(t+0.25))*shape)
                }
            }
            let result=CookRecipe.detectUnison(sound,bpm:120,beats:4)!
            precondition(result.hits.count==(picks ? 14:7))
            let offset=result.timing!.offset
            for (j,hit) in result.hits.enumerated(){
                let measured=Double(offset)+Double(sound.n-offset)*Double(hit.position)
                precondition(abs(measured-Double(start+j*gap))<144)
            }
        }
        print("PASS: U ignores beating chord tails and preserves weak picks and articulated whistles")
        print("PASS: U repeated eighth and sixteenth triplets, through 282 strikes, pickup, polarity, sustain and overlapping picks, worst onset error (ms)",worst*1000)
    }

    static func run(_ b:Bank)throws{
        checkUnisonDetection()
        PairChecks.run(b)
        TrackChecks.run(b)
        let player=Player()
        precondition(player.bars.isEmpty)
        let base=Pool(b.files,.auto)
        player.install(b,base,.auto,true)
        player.values=[100,0,0,0];player.volume=100;player.lock(true)
        func render(_ n:Int,block:Int=256,onStep:((Int)->Void)?=nil)->[Float]{
            let p=player.pool
            var a=[Float](repeating:0,count:block),z=a,out=[Float]()
            out.reserveCapacity(2*n)
            var done=0
            while done<n{
                let len=min(n-done,block)
                sprout_run(p.core,Int32(len),&a,&z)
                // At the fixture's native 96 BPM one sixteenth is 7500 frames.
                if let onStep,(done+len-1)%7500<len{onStep(p.get(10))}
                for j in 0..<len{
                    precondition(a[j].isFinite && z[j].isFinite && max(abs(a[j]),abs(z[j]))<=0.991)
                    out.append(a[j]);out.append(z[j])
                }
                done+=len
            }
            return out
        }
        // A long cycle is exported in complete, bar-aligned pieces. Check
        // each committed piece against the monitor before the next replaces it.
        func captureCycle(_ block:Int,onStep:((Int)->Void)?=nil)->[Float]{
            let p=player.pool,steps=p.takeSteps
            precondition(steps<=64 && steps%p.barSize==0 && p.cycle%steps==0)
            precondition(steps == (p.cycle<=64 ? p.cycle:p.barSize)) // one or two bars here
            let pieces=p.cycle/steps
            var cycle=[Float]()
            if pieces>1{cycle.reserveCapacity(p.cycle*7500*2)}
            for _ in 0..<pieces{
                let part=render(steps*7500,block:block,onStep:onStep)
                precondition(part==player.take())
                if pieces==1{return part}
                cycle+=part
            }
            return cycle
        }
        guard let s=b.files.first else{preconditionFailure()}
        precondition(s.sr==48000 && s.n==32*7500)
        // Compare the played slice with its actual donor, never the raw
        // levels of two different drums. Ignore seams, silence and limiting.
        func relativeGain(_ audio:[Float],_ step:Int,_ clip:Int)->Double?{
            guard clip>=0 else{return nil}
            precondition(clip<s.n/7500)
            var donor=0.0,played=0.0
            for frame in stride(from:2048,to:7000,by:11){
                let x=Double(s.l[clip*7500+frame]),y=Double(audio[2*(step*7500+frame)])
                if abs(x)>0.70 || abs(y)>0.85{continue}
                donor+=x*x;played+=y*y
            }
            return donor>0.001 ? sqrt(played/donor):nil
        }
        // Keep alternate groupings together. 8/8 and 4/4 share a bar
        // duration but have different beat units and accent maps.
        func size(_ m:BarChoice)->(Int,Int){m == .recorded ? (4,4):(m.beats,m.unit)}
        let choices=BarChoice.allCases.sorted{size($0)<size($1)}
        let metered=choices.filter{$0 != .recorded}
        let legacyMeters:[BarChoice]=[.recorded,.three,.four,.five,.shortFive,.seven,.longSeven,.middleSeven]
        precondition(legacyMeters.map{$0.rawValue}==Array(0..<legacyMeters.count))
        precondition(Set(choices.map{$0.code}).count==choices.count)
        let longest=metered.max(by:{$0.steps<$1.steps})!
        let shortest=metered.min(by:{$0.steps<$1.steps})!
        func repeatChecks(_ m:BarChoice)->Bool{
            legacyMeters.contains(m) || m == .two2 || m==longest || m==shortest
        }
        var measured=0
        var previous:(choice:BarChoice,audio:[Float])?
        for m in choices{
            player.meter=m
            let (beats,unit)=size(m),steps=beats*unit
            precondition(m == .recorded || m.steps==steps)
            precondition(base.barSize==steps && base.cycle==2*steps && player.activeMeter==m)
            precondition(player.bars=="1 / 2 小节")
            var starts=Set<Int>(),offset=0
            for group in m.groups{
                precondition(group>0)
                starts.insert(offset);offset+=group
            }
            for beat in 0..<beats{precondition(m.group(beat)==starts.contains(beat))}
            sprout_reset(base.core)
            var clips=[Int]()
            let x=captureCycle(347){clips.append($0)}
            precondition(clips.count==base.cycle && x.contains{abs($0)>0.05})
            if let prev=previous,size(prev.choice)==size(m){
                if (m == .four && prev.choice == .recorded) || (m == .recorded && prev.choice == .four){precondition(x==prev.audio)}
                else{precondition(x != prev.audio,"Indistinct groups for \(m.title)")}
            }
            previous=(m,x)
            var accents=[Double](),other=[Double]()
            for step in stride(from:0,to:base.cycle,by:unit) where m.groups.count>1{
                if let gain=relativeGain(x,step,clips[step]){
                    if starts.contains((step%steps)/unit){accents.append(gain)}
                    else{other.append(gain)}
                }
            }
            if let low=accents.min(),let high=other.max(){
                precondition(low>high,"Group accent failed for \(m.title)")
                measured+=1
            }
            // Repeat the original suite plus the new size extremes under
            // a different callback size and while thinning / filling.
            guard repeatChecks(m) else{continue}
            sprout_reset(base.core)
            precondition(render(base.cycle*7500,block:171)==x)
            sprout_reset(base.core);player.spaceOut(true)
            _=render(steps*7500);precondition(base.get(27)==8)
            player.spaceOut(false)
            // Even the shortest eighth-note bars and the longest meters
            // must start cold, use their own length and stop on the one.
            sprout_reset(base.core);player.answer()
            _=render(1)
            let planned=base.get(32)
            precondition(base.get(29)==2 && base.get(30)==steps && (1...steps).contains(planned),m.title)
            precondition(base.get(33)==1 && base.get(27)==0)
            _=render(steps*7500-1)
            precondition(base.get(29)==2 && base.get(30)==1 && base.get(33)==planned,m.title)
            _=render(1)
            precondition(base.get(29)==0 && base.get(30)==0 && base.get(9)==steps,m.title)
            // Check the pulse duration separately from the bar length.
            // In particular, 2/2 and 4/4 share 16 cells but not a beat.
            if beats>1 {
                sprout_reset(base.core)
                _=render(7500);player.answer()
                _=render((unit-1)*7500)
                precondition(base.get(29)==1 && base.get(30)==1,m.title)
                _=render(1)
                precondition(base.get(29)==2 && base.get(30)==steps-unit && base.get(9)==unit,m.title)
            }
        }
        player.meter = .four;sprout_reset(base.core)
        _=render(16000)
        base.setMeter(.seven,live:true)
        _=render(104000)
        precondition(base.barSize==16)
        _=render(1)
        precondition(base.barSize==28 && base.get(9)==0 && player.take()==nil)
        _=render(420000-1)
        precondition(player.take()?.count==840000)
        if longest.steps>32{
            base.setMeter(longest,live:true)
            _=render(1)
            precondition(player.activeMeter==longest && base.get(9)==0 && player.take()==nil)
            let bar=longest.steps*7500
            base.setMeter(.four,live:true)
            _=render(bar-1)
            precondition(player.activeMeter==longest && player.take()?.count==bar*2)
            _=render(1)
            precondition(player.activeMeter == .four && base.get(9)==0 && player.take()==nil)
        }
        player.meter = .recorded
        precondition(measured>0)
        print("PASS: \(metered.count) meter choices, relative accents on \(measured) groupings, live switching, G, S and complete capture segments")
        let folder=URL(fileURLWithPath:"/Applications/Ableton Live 12 Suite.app/Contents/App-Resources/Core Library/Samples/One Shots/Vocal")
        let fixtures=["Vocal Check It Out.wav","Vocal Demo Look At Me.aif","Vocal Demo Possibility.aif","Vocal That Bass.wav"]
        var recipe:CookRecipe?,voiceInput:Sample?
        for file in fixtures {
            guard let source=Bank.read([folder.appendingPathComponent(file)]).files.first else{continue}
            // Exercise the input buffer path without requesting a microphone.
            let mic=MicCapture()
            mic.prepare(source.sr,channel:0)
            mic.append(source.data)
            let captured=Bank.highQuality(mic.take()!)
            let result=CookRecipe.detect(captured,bpm:96,beats:4)
            print("Speech analysis",file,"onsets",result?.hits.count ?? 0)
            if let result,recipe==nil{
                recipe=result;voiceInput=captured
                // Route this same recording to input 9 of a multichannel interface.
                let layout=AVAudioChannelLayout(layoutTag:kAudioChannelLayoutTag_DiscreteInOrder | 10)!
                let format=AVAudioFormat(standardFormatWithSampleRate:captured.sr,channelLayout:layout)
                let multichannel=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:captured.data.frameLength)!
                multichannel.frameLength=captured.data.frameLength
                for i in 0..<10{multichannel.floatChannelData![i].initialize(repeating:0,count:captured.n)}
                multichannel.floatChannelData![8].update(from:captured.l,count:captured.n)
                for ch in [0,9,1]{
                    let channelTest=MicCapture()
                    channelTest.prepare(captured.sr,channel:ch)
                    channelTest.append(multichannel)
                    let detected=CookRecipe.detect(channelTest.take()!,bpm:96,beats:4)
                    if ch==1{precondition(detected==nil)}
                    else{precondition(detected?.hits.map{$0.position}==result.hits.map{$0.position})}
                }
                print("PASS: speech on channel 9, automatic and manual selection, silent channel ignored")
            }
        }
        if recipe==nil {recipe=CookRecipe.detect(s,bpm:96,beats:4);voiceInput=s}
        let f=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
        let silence=AVAudioPCMBuffer(pcmFormat:f,frameCapacity:48000)!
        silence.frameLength=48000
        silence.floatChannelData![0].initialize(repeating:0,count:48000)
        precondition(CookRecipe.detect(Sample(data:silence,name:"silence"),bpm:110,beats:5)==nil)
        guard let recipe,recipe.valid,let voiceInput,let timing=recipe.timing,
              let voice=CookVoice(voiceInput,recipe:recipe),
              let cooked=recipe.makePool(b.files,baseBar:16,voice:voice) else{preconditionFailure("voice assignment")}
        precondition(recipe.makePool([],baseBar:16,voice:voice)?.voiceOnly==true)
        UnisonChecks.run(b,voice:voice.sample)
        LiveChecks.run(b,voice:voice.sample)
        FollowChecks.run(b,voice:voice.sample)
        let legacy=CookRecipe(hits:recipe.hits,bars:1)
        precondition(legacy.makePool(b.files,baseBar:16)?.barSize==16)
        precondition(voice.sample.n==voiceInput.n-timing.offset && voice.sample.sr==48000)
        precondition(timing.frames48==voice.sample.n)
        let detected=CookRecipe.attacks(voiceInput,voice:true)
        for (j,hit) in recipe.hits.enumerated(){
            let pos=Int((Double(hit.position)*Double(timing.frames48)).rounded())
            precondition(pos==detected[j].start-timing.offset)
        }
        player.installRecipe(recipe,cooked)
        precondition(player.cookActive && player.pool===cooked && player.values==[100,0,0,0] && player.normal==player.values)
        let n=timing.frames48
        precondition(player.cookSound == .voice && player.freeCook && cooked.cycle==Int(FreeSteps))
        sprout_reset(cooked.core)
        precondition(player.bars.isEmpty)
        let natural=render(n,block:231)
        precondition(natural==player.take() && cooked.get(Int(CookHits))==recipe.hits.count)
        precondition(render(n,block:431)==natural)
        var dot=0.0,sourceEnergy=0.0,outputEnergy=0.0
        for i in 0..<n{
            let x=Double(voice.sample.l[i]),y=Double(natural[2*i])
            dot+=x*y;sourceEnergy+=x*x;outputEnergy+=y*y
        }
        let correlation=dot/sqrt(sourceEnergy*outputEnergy)
        print("Free voice frames",n,"waveform correlation",correlation)
        precondition(correlation>0.96)
        player.cookSound = .drums
        let drums=render(n,block:411)
        precondition(drums != natural && player.take()==drums)
        player.cookSound = .both
        sprout_reset(cooked.core)
        let blend=render(n,block:82)
        precondition(blend != natural && blend != drums && cooked.get(Int(CookHits))==recipe.hits.count)
        var diff:Float=0
        for i in blend.indices{diff=max(diff,abs(blend[i]-0.63*(drums[i]+natural[i])))}
        precondition(diff<0.0001)
        player.cookSound = .voice
        player.setBPM(72)
        sprout_reset(cooked.core)
        let at72=Int((Double(n)*96/72).rounded())
        let slow=render(at72,block:512)
        precondition(player.take()==slow && cooked.get(Int(CookHits))==recipe.hits.count)
        player.setBPM(96)
        sprout_reset(cooked.core)
        _=render(n/3)
        cooked.setMeter(.five,live:true)
        _=render(n-n/3)
        precondition(cooked.cycle==Int(FreeSteps))
        _=render(1)
        precondition(cooked.barSize==20 && cooked.get(9)==0)
        player.meter = .recorded
        sprout_reset(cooked.core)
        precondition(render(n,block:511)==natural)
        print("PASS: exact free timing, captured voice, donor only, blended sources, BPM scaling, free to 5/4 and back")
        for m in metered{
            player.meter=m
            let bars=timing.frames48*2>3*m.steps*7500 ? 2:1
            let n=bars*m.steps*7500
            sprout_reset(cooked.core)
            precondition(cooked.cycle*7500==n && player.activeMeter==m)
            let first=captureCycle(211)
            precondition(first.contains{abs($0)>0.01})
            precondition(cooked.get(Int(CookHits))==recipe.hits.count)
            if repeatChecks(m){
                sprout_reset(cooked.core)
                precondition(render(n,block:512)==first)
            }
        }
        player.meter = .middleSeven;player.editPedal(0,24);player.room2016=44
        player.swapCook();precondition(player.pool===base && !player.cookActive && base.barSize==28 && player.held)
        player.swapCook();precondition(player.pool===cooked && player.cookActive && player.room2016==44)
        player.act(0);player.meter = .five;player.act(3);precondition(player.meter == .middleSeven)
        let pref="local.SproutCookTest."+UUID().uuidString
        let defaults=UserDefaults(suiteName:pref)!
        defer{defaults.removePersistentDomain(forName:pref)}
        player.persist(defaults)
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent("SproutVoice-"+UUID().uuidString+".wav")
        defer{try? FileManager.default.removeItem(at:temp)}
        precondition(voice.savedURL==nil && !FileManager.default.fileExists(atPath:temp.path))
        precondition(defaults.dictionaryRepresentation().filter{$0.key.hasPrefix("OOFSession")}.allSatisfy{($0.value as? Data)?.count ?? 0 < 50000})
        try voice.write(temp)
        guard let copy=CookVoice.reopen(temp.path,for:recipe) else{preconditionFailure("reopen voice")}
        precondition(copy.sample.n==voice.sample.n)
        var error:Float=0
        for i in 0..<copy.sample.n{error=max(error,abs(copy.sample.l[i]-voice.sample.l[i]))}
        precondition(error<0.000001)
        player.persist(defaults)
        let restored=Player()
        restored.reopen(defaults)
        let limit=Date().addingTimeInterval(10)
        while restored.busy && Date()<limit{RunLoop.current.run(until:Date().addingTimeInterval(0.025))}
        precondition(restored.cookActive && !restored.playing && restored.meter == .middleSeven)
        precondition(restored.cookSlot?.recipe.hits.count==recipe.hits.count)
        precondition(restored.voice?.sample.n==voice.sample.n && restored.cookSound == .voice)
        let donor=b.paths.map{URL(fileURLWithPath:$0)}
        let kept=restored.voice
        for active in [false,true]{
            restored.swapCook()
            restored.load(donor)
            let stop=Date().addingTimeInterval(10)
            while restored.busy && Date()<stop{RunLoop.current.run(until:Date().addingTimeInterval(0.025))}
            precondition(!restored.busy && restored.cookActive==active && restored.voice===kept)
        }
        print("PASS: voice survives changing material during comparison and while active")
        player.clearCook()
        precondition(player.cookSlot==nil && player.pool===base && player.voice==nil)
        print("PASS: optional dry WAV round trip, voice session restore and clear, peak error",error)
        print("PASS: Quick Cook speech input, silence rejection, exact number of performed onsets, rebar, return, recall and reopen")
    }
}
