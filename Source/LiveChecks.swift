import Foundation

// Real input fixtures, offline renderer. Neither a microphone nor an audio device is opened.
enum LiveChecks {
    static func run(_ b:Bank,voice:Sample) {
        let player=Player(),pool=Pool(b.files,.auto)
        player.install(b,pool,.auto,true)
        player.values=[100,0,0,0];player.volume=100;player.lock(true)
        let core=pool.core
        defer{withExtendedLifetime((player,voice)){}}
        precondition(voice.sr==48000 && voice.n>=960)
        let length=min(6000,voice.n),pcm=voice.l
        var peak=0
        for i in 0..<voice.n where abs(pcm[i])>abs(pcm[peak]){peak=i}
        let start=max(0,min(voice.n-length,peak-length/3))
        func push(_ c:LiveClock,_ tick:Int64)->Bool {
            sprout_live_push(core,c.epoch,tick,pcm+start,Int32(length),voice.sr)==1
        }
        func render(_ n:Int,_ block:Int=257)->[Float] {
            var l=[Float](repeating:0,count:block),r=l,out=[Float]()
            out.reserveCapacity(2*n)
            for offset in stride(from:0,to:n,by:block){
                let count=min(block,n-offset)
                sprout_run(core,Int32(count),&l,&r)
                for k in 0..<count{
                    precondition(l[k].isFinite && r[k].isFinite && max(abs(l[k]),abs(r[k]))<1)
                    out.append(l[k]);out.append(r[k])
                }
            }
            return out
        }
        func begin(_ meter:BarChoice,_ level:Int32) {
            sprout_live_level(core,0)
            player.meter=meter;player.setBPM(96)
            sprout_reset(core);sprout_live_level(core,level)
        }
        // Enqueue at 96 BPM, accelerate after beat one. A fixed delay in
        // samples would miss the next downbeat by several thousand frames.
        for m in [BarChoice.three,.four,.five,.seven,.five8,.nine8,.eleven8,.fifteen8,.fifteen] {
            let bar=m.steps,first=30000+(bar-4)*6000,second=bar*6000
            begin(m,0)
            var dry=render(30000,191)
            player.setBPM(120)
            dry+=render(first+second-30000,191)
            begin(m,55)
            var mixed=render(1)
            let initial=sprout_live_clock(core)
            precondition(initial.tick==0 && initial.bar==Int32(bar) && initial.host>0)
            precondition(abs(initial.stepSeconds-15.0/96)<1e-8)
            precondition(!push(initial,0) && push(initial,Int64(bar)))
            precondition(!push(initial,Int64(bar)))
            mixed+=render(29999)
            player.setBPM(120)
            mixed+=render(first-30000)
            precondition(mixed.elementsEqual(dry.prefix(first*2)) && sprout_live_hits(core)==0)
            mixed+=render(1)
            let downbeat=sprout_live_clock(core)
            precondition(downbeat.tick==Int64(bar) && abs(downbeat.stepSeconds-0.125)<1e-8)
            precondition(sprout_live_hits(core)==1)
            mixed+=render(second-1)
            precondition(mixed != dry && (bar>32 ? Array(mixed.suffix(2*second)):mixed)==player.take())
            var reference=[Float](repeating:0,count:256),end=0.0
            precondition(sprout_live_reference(core,&reference,256,&end)==256 && end>0)
            for i in reference.indices{
                let j=mixed.count-512+2*i
                precondition(reference[i]==(mixed[j]+mixed[j+1])*0.5)
            }
            let tail=2*(first+length+512)
            precondition(mixed[tail...].elementsEqual(dry[tail...]))
            _=render(second+length)
            precondition(sprout_live_hits(core)==1)
        }
        begin(.fifteen,55)
        _=render(1)
        let queue=sprout_live_clock(core)
        for t in 1...60{precondition(push(queue,Int64(t)))}
        begin(.five8,55)
        player.setBPM(240)
        _=render(1)
        let fast=sprout_live_clock(core)
        precondition(fast.bar==10 && abs(fast.stepSeconds-0.0625)<1e-8)
        precondition(VoiceFollower.quantized(fast.host,fast)==10)
        print("PASS: live voice, 60-slot queue, 5/8 at 240 BPM to 15/4, unity dry and segmented export")

        // Mute the donor to detect any stray sound after a transport change.
        player.values=[0,0,0,0]
        for action in 0..<3 {
            begin(.three,65)
            _=render(1)
            let old=sprout_live_clock(core)
            precondition(push(old,13))
            switch action {
            case 0:sprout_live_level(core,0);sprout_live_level(core,65)
            case 1:sprout_live_level(core,0);sprout_reset(core);sprout_live_level(core,65)
            default:pool.setMeter(.seven,live:true)
            }
            precondition(render(12*7500+2).allSatisfy{$0==0})
            let next=sprout_live_clock(core)
            precondition(old.epoch != next.epoch && !push(old,next.tick+1))
            precondition(render(3*7500).allSatisfy{$0==0} && sprout_live_hits(core)==0)
        }
        sprout_live_level(core,0)
        print("PASS: no stale speech after off/on, transport reset, or live meter switch")

        // Use one real, downsampled voice fragment to probe the quarter and
        // three-quarter positions. Only the second pass should be undone.
        var half=[Float](repeating:0,count:length/2)
        for i in half.indices{
            let j=start+2*i
            half[i]=(pcm[j]+pcm[j+1])*0.5
        }
        func verify(_ x:[Float],_ step:Int,_ bar:Int,_ layers:Int) {
            precondition(x.count==2*bar*step && sprout_dub_layers(core)==Int32(layers))
            for i in 0..<bar {
                let expected=(layers>=1 && i==bar/4) || (layers==2 && i==3*bar/4)
                let sound=x[(2*i*step)..<(2*(i+1)*step)].contains{abs($0)>0.0001}
                precondition(sound==expected,"Overdub timing at step \(i) in a \(bar)-step bar")
            }
        }
        begin(.four,55)
        let first=render(1),c=sprout_live_clock(core)
        sprout_dub_target(core,1)
        precondition(sprout_dub_push(core,c.epoch,4,half,Int32(half.count),24000,1,55)==1)
        sprout_dub_target(core,0)
        precondition(sprout_dub_push(core,c.epoch,12,half,Int32(half.count),24000,2,55)==1)
        precondition(sprout_dub_group_layers(core,1)==1 && sprout_dub_group_layers(core,0)==1)
        verify(first+render(16*7500-1),7500,16,2)
        sprout_live_level(core,0)
        verify(render(16*7500),7500,16,2)
        player.setBPM(120);sprout_reset(core)
        verify(render(16*6000),6000,16,2)
        pool.setMeter(.five,live:true)
        verify(render(20*6000),6000,20,2)
        sprout_dub_undo(core)
        precondition(sprout_dub_last_group(core)==1 && sprout_dub_group_layers(core,0)==0)
        verify(render(20*6000),6000,20,1)
        sprout_dub_clear(core)
        precondition(sprout_dub_last_group(core) == -1)
        verify(render(20*6000),6000,20,0)
        print("PASS: two live layers, first pass, mic off, restart, tempo, 5/4 remap, undo and clear")
    }
}
