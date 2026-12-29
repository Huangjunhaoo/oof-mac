import Foundation

// Compare the same locked, two-bar drum recording across all three styles.
// The isolated monitor and the captured mix must share exactly one clock.
enum GrooveChecks {
    static func run(_ b:Bank,voice:Sample){
        let p=Player(),pool=Pool(b.files,.auto),core=pool.core
        defer{withExtendedLifetime((p,voice)){}}
        p.install(b,pool,.auto,true)
        p.values=[100,0,0,0];p.volume=100;p.lock(true);p.setBPM(96)
        precondition(pool.kind == .loop && sprout_material_last(core) == -1)
        guard let palette=DubMaterial(voice),palette.sounds.count>=2 else{
            preconditionFailure("Need several real voice attacks")
        }
        func counts()->[Int]{
            (0..<4).map{Int(sprout_material_count(core,Int32($0)))}
        }
        func record(_ pass:UInt32,_ samples:[[Float]])->Int{
            sprout_dub_target(core,0)
            var added=0
            for clip in samples{
                if sprout_material(core,clip,Int32(clip.count),48000,pass)==1{added+=1}
            }
            precondition(added>0)
            return added
        }
        // A normal Loop evaluates actual attacks at the end of each 96-frame bin.
        // Record each trigger's bin, not just the aggregate number of events.
        typealias Take=(audio:[Float],onsets:Set<Int>)
        func render(_ style:Int32,_ mix:Int32,_ solo:Int32=0,switching:Bool=false)->Take{
            sprout_material_style(core,style)
            sprout_material_mix(core,mix,solo)
            sprout_reset(core)
            let frames=pool.cycle*7500
            precondition(pool.cycle==pool.barSize*2 && sprout_material_hits(core)==0)
            precondition(sprout_material_last(core) == -1)
            var l=[Float](repeating:0,count:96),r=l,audio=[Float]()
            audio.reserveCapacity(frames*2)
            var hits=Set<Int>()
            for i in stride(from:0,to:frames,by:96){
                if switching && (i==frames/3/96*96 || i==2*frames/3/96*96){
                    sprout_material_style(core,i<frames/2 ? 1:2)
                }
                let n=min(96,frames-i)
                sprout_run(core,Int32(n),&l,&r)
                let total=Int(sprout_material_hits(core))
                if total != hits.count{
                    precondition(total==hits.count+1 && mix>0)
                    let role=Int(sprout_material_last(core))
                    precondition((0..<4).contains(role) && counts()[role]>0)
                    hits.insert(i+n-1)
                }
                for j in 0..<n{
                    precondition(l[j].isFinite && r[j].isFinite && max(abs(l[j]),abs(r[j]))<1)
                    audio.append(l[j]);audio.append(r[j])
                }
            }
            let clock=sprout_live_clock(core)
            precondition(clock.bar==Int32(pool.barSize) && clock.tick==Int64(pool.cycle-1))
            precondition(abs(clock.stepSeconds-15.0/96)<1e-8 && Int(sprout_saved_frames(core))==frames)
            return (audio,hits)
        }
        let meters:[BarChoice]=[.three,.five,.seven]
        let bare=meters.map{m->[Float] in
            p.meter=m
            let result=render(0,55)
            precondition(result.onsets.isEmpty && result.audio.contains{abs($0)>0.01})
            return result.audio
        }
        let split=palette.sounds.count/2
        let first=record(11,Array(palette.sounds.prefix(split)))
        let before=counts()
        let second=record(22,Array(palette.sounds.dropFirst(split)))
        precondition(sprout_dub_layers(core)==2 && before.reduce(0,+)==first)
        precondition(counts().reduce(0,+)==first+second)
        var smart=0,accent=0
        for (index,meter) in meters.enumerated(){
            p.meter=meter
            let dry=bare[index],original=render(0,55)
            precondition(!original.onsets.isEmpty && original.audio != dry)
            var totals=[original.onsets.count],patterns=[original.onsets]
            for style in [Int32(1),Int32(2)]{
                let isolated=render(style,55,1)
                guard let mixed=p.take() else{preconditionFailure("Missing full mix")}
                precondition(isolated.onsets.isSubset(of:original.onsets))
                precondition(mixed.count==dry.count && mixed != dry && !isolated.onsets.isEmpty)
                // Exclude the monitor fade and safety knee. Removing the isolated
                // mono layer must leave the exact original stereo drum signal.
                var checked=0
                for i in 4096..<mixed.count where abs(dry[i])+abs(isolated.audio[i])<0.80{
                    precondition(abs(mixed[i]-isolated.audio[i]-dry[i])<0.000005)
                    if abs(isolated.audio[i])>0.001{checked+=1}
                }
                precondition(checked>32)
                totals.append(isolated.onsets.count);patterns.append(isolated.onsets)
            }
            smart+=totals[1];accent+=totals[2]
            let muted=render(2,0)
            precondition(muted.audio==dry && muted.onsets.isEmpty && p.take()==dry)
            print("Groove",meter.title,"original / smart / accent",totals,"role counts",counts())
            // Increasing the common density adds to the same pattern.
            // It must neither move an accent nor invent an extra trigger.
            for (style,pattern) in patterns.enumerated(){
                var previous=Set<Int>(),sizes=[Int]()
                for amount in [0,25,50,75,100]{
                    sprout_material_density(core,Int32(amount))
                    let pass=render(Int32(style),55)
                    precondition(previous.isSubset(of:pass.onsets) && pass.onsets.isSubset(of:pattern))
                    if amount==0{precondition(pass.audio==dry && pass.onsets.isEmpty && p.take()==dry)}
                    if amount==50{precondition(!pass.onsets.isEmpty && pass.onsets != pattern)}
                    if amount==100{precondition(pass.onsets==pattern)}
                    previous=pass.onsets;sizes.append(previous.count)
                }
                print("Shared density 0/25/50/75/100",meter.title,style,sizes)
            }
            if meter == .five{
                sprout_material_density(core,50)
                let half=render(1,55)
                let louder=render(1,85)
                precondition(louder.onsets==half.onsets && louder.audio != half.audio)
                precondition(render(1,55).audio==half.audio)
                // Turn the knob to zero during an attack. Finish its 4 ms
                // release and leave the unmodified drum signal running.
                sprout_material_density(core,100)
                sprout_reset(core)
                var l=[Float](repeating:0,count:256),r=l,cursor=0
                while sprout_material_hits(core)==0 && cursor+256<dry.count/2{
                    sprout_run(core,256,&l,&r);cursor+=256
                }
                precondition(sprout_material_hits(core)==1)
                sprout_material_density(core,0)
                for _ in 0..<16{
                    sprout_run(core,256,&l,&r)
                    for i in 192..<256{
                        precondition(l[i]==dry[(cursor+i)*2] && r[i]==dry[(cursor+i)*2+1])
                    }
                    cursor+=256
                }
                precondition(sprout_material_hits(core)==1 && sprout_dub_layers(core)==2)
                sprout_material_density(core,100)
                let changed=render(0,55,switching:true)
                precondition(!changed.onsets.isEmpty && changed.onsets.isSubset(of:original.onsets))
                let restarted=render(0,55)
                precondition(restarted.onsets==original.onsets && restarted.audio==original.audio)
            }
        }
        precondition(accent<smart)
        print("PASS: shared density 0...100 is nested, deterministic and independent of Blend, with click-safe mute")
        sprout_dub_undo(core)
        precondition(sprout_dub_layers(core)==1 && counts()==before && !render(1,55).onsets.isEmpty)
        sprout_dub_clear(core)
        let cleared=render(2,55)
        precondition(counts()==[0,0,0,0] && cleared.onsets.isEmpty && cleared.audio==bare.last!)
        print("PASS: original onset subsets in 3/4, 5/4 and 7/4, sparse accents, dry null, Blend off, switching, roles, undo and clear")

        // Compare actual monitor PCM at a low enough level to avoid the
        // safety knee. Solo has an intentional fade over the first 2k frames.
        p.meter = .four
        let dry=render(0,42).audio
        p.setDubLevel(0,100);p.setDubLevel(1,100)
        p.selectDubGroup(1)
        precondition(p.addDub(palette) && p.dubCounts==[0,1])
        let onlyDetail=render(0,42,1)
        p.setDubLevel(1,50)
        let half=render(0,42,1)
        precondition(!onlyDetail.onsets.isEmpty && half.onsets==onlyDetail.onsets)
        for i in 4096..<half.audio.count{
            precondition(abs(half.audio[i]-0.5*onlyDetail.audio[i])<0.00001)
        }
        p.muteDubGroup(1)
        precondition(render(0,42).audio==dry && p.take()==dry)
        p.muteDubGroup(1)
        precondition(render(0,42,1).audio==half.audio)
        p.clearDub()
        p.setDubLevel(1,100);p.selectDubGroup(0)
        precondition(p.addDub(palette) && p.dubCounts==[1,0])
        let onlyMain=render(0,42,1)
        precondition(onlyMain.onsets==onlyDetail.onsets && onlyMain.audio==onlyDetail.audio)
        // Neither group has exclusive use of an attack until both exist.
        // With both present, muting a group must leave real gaps in the
        // other stem. A reallocation would double that note in the sum.
        for group in [1,1,0,1,0,0,1] {
            p.selectDubGroup(group);precondition(p.addDub(palette))
        }
        precondition(p.dubCounts==[4,4])
        let both=render(0,42,1)
        let fullTake=p.take()
        precondition(both.onsets==onlyMain.onsets && fullTake != nil && fullTake != dry && fullTake != both.audio)
        _=render(0,42)
        precondition(p.take()==fullTake)
        p.muteDubGroup(1)
        let main=render(0,42,1)
        let mainTake=p.take()
        _=render(0,42)
        precondition(p.take()==mainTake && mainTake != fullTake && mainTake != dry)
        p.muteDubGroup(0)
        precondition(render(0,42).audio==dry && p.take()==dry)
        p.muteDubGroup(1)
        let detail=render(0,42,1)
        precondition(main.onsets==both.onsets && detail.onsets==both.onsets)
        p.muteDubGroup(0)
        p.setDubLevel(0,50);p.setDubLevel(1,25)
        let balanced=render(0,42,1)
        var mainSamples=0,detailSamples=0
        for i in 4096..<both.audio.count {
            let a=main.audio[i],d=detail.audio[i]
            precondition(abs((a+d)-both.audio[i])<0.00001)
            precondition(abs((a*0.5+d*0.25)-balanced.audio[i])<0.00001)
            if abs(a)>0.001 && d==0{mainSamples+=1}
            if abs(d)>0.001 && a==0{detailSamples+=1}
        }
        precondition(mainSamples>96 && detailSamples>96)
        precondition(!p.playing && !p.followPending && !p.followListening && !p.dubArmed)
        print("PASS: single-group fallback, eight-layer split, independent mute, linear faders, monitor solo and full export")
    }
}
