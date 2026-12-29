import Foundation

enum PairChecks {
    // Dense field-recording regression. Isolate the lanes on opposite
    // channels so the partner's edits cannot make a dry lane pass.
    static func checkDenseMorph(){
        let a=sprout_new()!,b=sprout_new()!
        defer{sprout_pair(a,nil);sprout_free(a);sprout_free(b)}
        let step=3000,lap=16*step
        let silence=[Float](repeating:0,count:step)
        for d in [a,b] {
            for i in 0..<16 {
                // Different timbres at nearly equal RMS. The ordinary
                // high-energy ranking saturates on every sounding slice.
                let amp:Float=i==7 ? 0 : (0.12+Float(i%5)*0.004)
                let clip=(0..<step).map{j in amp*Float(sin(Double(j)*Double(i+2)*2*Double.pi/Double(step)))}
                let ok=d==a ? sprout_add(d,clip,silence,Int32(step),48000,0)
                            : sprout_add(d,silence,clip,Int32(step),48000,0)
                precondition(ok==1)
            }
            for (key,value) in [(0,2400),(1,100),(5,100),(6,1),(8,731),(12,16),(31,16)]{
                sprout_set(d,Int32(key),Int32(value))
            }
            sprout_prepare(d)
        }
        sprout_pair(a,b)
        sprout_meter(b,Int32(BarChoice.seven8.code),0)
        sprout_set(a,42,2)
        func render(_ block:Int,reset:Bool=true)->([Float],[Float]) {
            if reset{sprout_reset(a)}
            var left=[Float](),right=[Float]()
            var l=[Float](repeating:0,count:block),r=l
            for j in stride(from:0,to:lap,by:block) {
                let count=min(block,lap-j)
                sprout_run(a,Int32(count),&l,&r)
                left+=l.prefix(count);right+=r.prefix(count)
            }
            return (left,right)
        }
        let dry=render(239)
        // B has advanced two sixteenths into its next 7/8 bar when
        // A wraps. Compare the release against that same dry position.
        let following=render(307,reset:false)
        sprout_set(a,7,2)
        let wet=render(256)
        precondition(wet==render(513))
        precondition(sprout_get(a,9)==15 && sprout_get(b,9)==1)
        for (base,changed,unit) in [(dry.0,wet.0,4),(dry.1,wet.1,2)] {
            var edits=0
            for i in 0..<16 {
                let body=(i*step+512)..<((i+1)*step-512)
                let difference=body.reduce(Float(0)){$0+abs(changed[$1]-base[$1])}
                if i%unit==0 || body.allSatisfy({base[$0]==0}) {precondition(difference==0)}
                if difference>10{edits+=1}
            }
            precondition(edits>=2)
        }
        sprout_set(a,7,0)
        let released=render(113,reset:false)
        // prepare_splice allows the outgoing drum to ring for half
        // a cell on a jump. Check that decay as well as the dry return.
        let tail=step/2,window=tail/6
        for (prior,actual,expected) in [(wet.0,released.0,following.0),(wet.1,released.1,following.1)] {
            var previous=prior[lap-1],lastError=Float.infinity
            for start in stride(from:0,to:tail,by:window) {
                var error:Float=0
                for i in start..<(start+window) {
                    precondition(abs(actual[i]-previous)<0.01)
                    previous=actual[i]
                    error+=abs(actual[i]-expected[i])
                }
                precondition(error<lastError)
                lastError=error
            }
            precondition(lastError<0.3)
            precondition(actual.dropFirst(tail).elementsEqual(expected.dropFirst(tail)))
        }
        precondition(render(311)==dry)
        sprout_set(a,1,0);sprout_set(a,7,2)
        let muted=render(375)
        precondition(muted.0.allSatisfy{$0==0} && muted.1==wet.1)
        print("PASS: C changes both dense lanes at 4/4 and 7/8, protects beats and rests, respects mute and release")
    }
    static func run(_ b:Bank) {
        // The same recorded demo, once as a two-bar loop and once as a
        // one-bar kit of transients. No microphone, output device or files.
        let a=Pool(b.files,.auto),kit=Pool(b.files,.field)
        defer {
            sprout_pair(a.core,nil)
            sprout_pair(kit.core,nil)
            withExtendedLifetime(b){}
        }
        let lap=32*7500
        func controls(_ p:Pool,_ density:Int,_ shuffle:Int,_ evolve:Int,_ feel:Int) {
            p.set(1,density);p.set(2,shuffle);p.set(3,evolve);p.set(4,feel)
        }
        for p in [a,kit] {
            p.set(0,960);p.set(5,100);p.set(6,0)
        }
        controls(a,100,0,0,0)
        controls(kit,79,63,0,35)
        kit.set(8,5291)
        func render(_ p:Pool,_ frames:Int,block:Int=257,reset:Bool=true)->[Float] {
            if reset {sprout_reset(p.core)}
            var l=[Float](repeating:0,count:block),r=l,pcm=[Float]()
            pcm.reserveCapacity(frames*2)
            for pos in stride(from:0,to:frames,by:block) {
                let n=min(block,frames-pos)
                sprout_run(p.core,Int32(n),&l,&r)
                for i in 0..<n {
                    precondition(abs(l[i])<=0.991 && abs(r[i])<=0.991)
                    pcm.append(l[i]);pcm.append(r[i])
                }
            }
            return pcm
        }
        func gains(_ first:Int32,_ second:Int32) {
            sprout_track_gain(a.core,first);sprout_track_gain(kit.core,second)
        }
        func checkTake(_ expected:[Float]) {
            let count=Int32(expected.count/2)
            precondition(sprout_saved_frames(a.core)==count)
            var take=[Float](repeating:0,count:expected.count)
            precondition(sprout_copy(a.core,&take,count)==count && take==expected)
        }
        let loop=render(a,lap),hits=render(kit,lap)
        precondition(a.cycle==32 && kit.cycle==16 && loop != hits)
        for solo in [loop,hits] {precondition(solo.contains{abs($0)>0.01})}
        kit.set(14,1)
        let echoedHits=render(kit,lap)
        precondition(echoedHits != hits)
        kit.set(14,0)

        sprout_pair(a.core,kit.core)
        gains(100,0)
        precondition(render(a,lap,block:512)==loop)
        gains(0,100)
        precondition(render(a,lap)==hits)
        // A's Echo must receive B even with A fully down.
        a.set(14,1)
        precondition(render(a,lap)==echoedHits)
        a.set(14,0)
        gains(0,0)
        precondition(render(a,lap).allSatisfy{$0==0})
        gains(25,50)
        let mix=render(a,lap,block:421)
        // Both gains together stay below the limiter knee.
        for i in mix.indices {
            let expected=loop[i]*0.25+hits[i]*0.5
            precondition(abs(mix[i]-expected)<0.000002)
        }
        checkTake(mix)
        a.set(14,1)
        let wet=render(a,lap)
        precondition(wet != mix)
        checkTake(wet)
        a.set(5,0)
        precondition(render(a,lap).allSatisfy{$0==0})
        checkTake(wet) // Monitor gain is downstream of the shared recorder.
        a.set(5,100);a.set(14,0)

        // Silence via density, without muting the lane. The silent part
        // must still advance and evolve while its partner stays unchanged.
        gains(100,100)
        let seedA=a.get(8),seedB=kit.get(8)
        controls(kit,0,100,100,100)
        precondition(render(a,lap)==loop && kit.get(8) != seedB && a.get(8)==seedA)
        controls(kit,79,63,0,35);kit.set(8,seedB)
        controls(a,0,100,100,100)
        precondition(render(a,lap)==hits)
        _=render(a,1,reset:false)
        precondition(a.get(8) != seedA && kit.get(8)==seedB)
        controls(a,100,0,0,0);a.set(8,seedA)
        sprout_pair(a.core,nil)
        precondition(render(a,lap)==loop)

        // Reverse roles so the follower is a loop that responds to tape.
        func transport(_ p:Pool,_ bpm10:Int,_ pitch:Int,_ tape:Int) {
            p.set(0,bpm10);p.set(39,pitch);p.set(40,tape)
        }
        transport(a,1200,20,1)
        let fast=render(a,32*6000)
        transport(a,960,0,0);transport(kit,1200,20,1)
        gains(100,0)
        sprout_pair(kit.core,a.core)
        precondition(render(kit,32*6000,block:379)==fast)
        for p in [kit,a] {
            let clock=sprout_live_clock(p.core)
            precondition(clock.tick==31 && abs(clock.stepSeconds-0.125)<1e-8)
            precondition(p.get(9)==p.cycle-1)
        }
        sprout_pair(kit.core,nil)

        // A plays 3/4 at +3 semitones. B starts in 7/8 at -4. Render
        // each possible B state by itself before testing the two links.
        // 31 sixteenths cross both bar lines twice and A's two-bar loop.
        let frames=31*6000
        gains(100,100)
        transport(a,1200,30,0)
        a.setMeter(.three,live:false)
        let lead=render(a,frames)
        func kitReference(_ meter:BarChoice,_ pitch:Int)->[Float] {
            transport(kit,1200,pitch,0)
            kit.setMeter(meter,live:false)
            return render(kit,frames)
        }
        let independent=kitReference(.seven8,-40)
        let pitchOnly=kitReference(.seven8,30)
        let meterOnly=kitReference(.three,-40)
        let both=kitReference(.three,30)
        precondition(independent != pitchOnly && independent != meterOnly)
        precondition(both != pitchOnly && both != meterOnly)
        sprout_pair(a.core,kit.core)
        gains(25,50)
        func checkLinks(pitch:Bool,meter:Bool,expected:[Float]) {
            sprout_pitch_link(a.core,pitch ? 1:0)
            kit.set(39,-40)
            if !meter{sprout_meter_link(a.core,0)}
            kit.setMeter(meter ? .three:.seven8,live:false)
            if meter{sprout_meter_link(a.core,1)}
            let result=render(a,frames,block:383)
            for i in result.indices {
                let target=lead[i]*0.25+expected[i]*0.5
                precondition(abs(result[i]-target)<0.000002)
            }
            let main=sprout_live_clock(a.core),second=sprout_live_clock(kit.core)
            precondition(main.tick==30 && second.tick==30)
            precondition(main.bar==12 && second.bar==(meter ? 12:14))
            precondition(a.get(9)==6 && kit.get(9)==(meter ? 6:2))
        }
        checkLinks(pitch:false,meter:false,expected:independent)
        checkLinks(pitch:true,meter:false,expected:pitchOnly)
        checkLinks(pitch:true,meter:true,expected:both)
        checkLinks(pitch:false,meter:true,expected:meterOnly)
        // Re-link out of phase. B's next bar must land on the *same*
        // downbeat as A, without interrupting playback or re-tuning B.
        sprout_meter_link(a.core,0)
        kit.setMeter(.seven8,live:false)
        _=render(a,17*6000)
        precondition(kit.get(9)==2 && a.get(9)==16)
        kit.setMeter(.three,live:true)
        sprout_meter_link(a.core,1)
        _=render(a,7*6000,reset:false)
        precondition(kit.barSize==14 && a.get(9)==23)
        _=render(a,1,reset:false)
        precondition(kit.barSize==12 && a.get(9)==0 && kit.get(9)==0 && kit.get(39) == -40)
        print("PASS: live meter re-link on the exact next A downbeat, retaining independent pitch")
        print("PASS: dual playback, independent pitch and meter links, controls and gain, shared clock, Echo and stereo take")
    }
}
