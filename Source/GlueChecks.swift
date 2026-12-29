import Foundation

// Use two independent lanes of test pulses. Exercise exactly the Sprout
// render and take paths, with no output device, file or microphone.
func glueChecks() {
    let a=sprout_new()!,b=sprout_new()!
    defer {sprout_pair(a,nil);sprout_free(a);sprout_free(b)}
    let step=6000,lap=16*step
    var signal=(0..<step).map { i -> Float in
        let t=Double(i)
        return Float(0.6*exp(-t/780)*sin(t*0.045))
    }
    var zero=[Float](repeating:0,count:step)
    for p in [a,b] {
        for _ in 0..<16 {
            let ok=p==a ? sprout_add(p,&signal,&zero,Int32(step),48000,0)
                        : sprout_add(p,&zero,&signal,Int32(step),48000,0)
            precondition(ok==1)
        }
        sprout_set(p,0,1200);sprout_set(p,1,100)
        sprout_set(p,5,100);sprout_set(p,12,16)
        sprout_prepare(p)
    }
    sprout_track_gain(b,60)
    sprout_pair(a,b)
    func render(_ count:Int,_ block:Int=257,reset:Bool=true)->[Float] {
        if reset {sprout_reset(a)}
        var l=[Float](repeating:0,count:block),r=l,pcm=[Float]()
        pcm.reserveCapacity(2*count)
        for pos in stride(from:0,to:count,by:block) {
            let n=min(block,count-pos)
            sprout_run(a,Int32(n),&l,&r)
            for i in 0..<n {
                precondition(l[i].isFinite && r[i].isFinite && max(abs(l[i]),abs(r[i]))<=0.991)
                pcm.append(l[i]);pcm.append(r[i])
            }
        }
        return pcm
    }
    let dry=render(lap)
    precondition(dry.contains{abs($0)>0.25})
    sprout_glue(a,0)
    precondition(render(lap,509)==dry)
    sprout_glue(a,0.2)
    let compressed=render(lap)
    sprout_glue(a,1)
    let colored=render(lap)
    precondition(colored==render(lap,511))
    for channel in 0...1 {
        var x=0.0,y=0.0,delta=0.0,tone=0.0
        for i in stride(from:channel,to:2*lap,by:2){
            x+=Double(dry[i]*dry[i]);y+=Double(colored[i]*colored[i])
            delta+=Double(abs(dry[i]-compressed[i]))
            tone+=Double(abs(colored[i]-compressed[i]))
        }
        precondition(x>0 && y>0.60*x && y<1.35*x && delta>1 && tone>1)
    }
    // A common gain on both channels must preserve their amplitude ratio,
    // even when the detector is excited primarily by one track.
    for i in stride(from:0,to:2*lap,by:2) {
        precondition(abs(colored[i]*dry[i+1]-colored[i+1]*dry[i]) < 0.0000005)
    }
    precondition(abs(colored[16]-dry[16]) < 0.00001)
    print("PASS: stereo image, bounded loudness and initial attack at maximum compression")
    var take=[Float](repeating:0,count:2*lap)
    precondition(sprout_copy(a,&take,Int32(lap))==Int32(lap) && take==colored)
    sprout_glue(a,0)
    let release=render(lap,373,reset:false)
    precondition(release.suffix(lap)==dry.suffix(lap))
    sprout_glue(a,1)
    _=render(step)
    sprout_track_gain(a,0);sprout_track_gain(b,0)
    let muted=render(step,111,reset:false)
    precondition(muted.suffix(2*(step-800)).allSatisfy{$0==0})
    sprout_track_gain(a,100);sprout_track_gain(b,60)
    precondition(render(lap)==colored)
    sprout_set(a,13,1)
    precondition(render(lap)==dry)
    sprout_set(a,13,0);sprout_glue(a,.nan)
    precondition(render(lap)==dry)
    print("PASS: Natural compression, linked stereo bus, bypass, stereo take, restart and silent tail")
}
