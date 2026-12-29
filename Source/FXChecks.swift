import Foundation

// Exercise the real stereo bus. The three orthogonal probe frequencies
// share an exact period at 48 kHz. No audio device or microphone is opened.
func runFXChecks(){
    let d=sprout_new()!
    defer{sprout_free(d)}
    let step=6000,lap=step*16
    let frequencies=[64.0,824,11600]
    let tones=frequencies.map{ hz in
        (0..<step).map{Float(sin(Double($0)*hz*(2*Double.pi/48000)))}
    }
    let l=(0..<step).map{i in (tones[0][i]+tones[1][i]+tones[2][i])*0.055}
    let r=l.map{$0*0.5}
    for _ in 0..<16{precondition(sprout_add(d,l,r,Int32(step),48000,0)==1)}
    func set(_ key:Int,_ value:Int){sprout_set(d,Int32(key),Int32(value))}
    for key:Int32 in 113...136{precondition(sprout_get(d,key)==sprout_fx_default(key))}
    for (k,v) in [(0,1200),(1,100),(5,100),(6,1),(12,16),(31,16)]{set(k,v)}
    sprout_prepare(d)
    func pass(_ block:Int=256,reset:Bool=true)->[Float]{
        if reset{sprout_reset(d)}
        var a=[Float](repeating:0,count:block),b=a,pcm=[Float]()
        pcm.reserveCapacity(lap*2)
        for j in stride(from:0,to:lap,by:block){
            let n=min(block,lap-j)
            sprout_run(d,Int32(n),&a,&b)
            for k in 0..<n{
                precondition(a[k].isFinite && b[k].isFinite && max(abs(a[k]),abs(b[k]))<0.991)
                pcm.append(a[k]);pcm.append(b[k])
            }
        }
        return pcm
    }
    func tone(_ pcm:[Float],_ band:Int)->Double{
        var sum=0.0
        for i in 0..<step{sum+=Double(pcm[2*(lap-step+i)])*Double(tones[band][i])}
        return sum
    }
    let dry=pass()
    for band in 0..<3{
        set(113+band,99)
        precondition(sprout_get(d,Int32(113+band))==60)
        let raised=pass()
        precondition(raised==pass(503))
        for i in 0..<3 {
            let delta=tone(raised,i)/tone(dry,i)
            precondition(i==band ? delta>1.42 : delta<1.24)
        }
        for j in stride(from:0,to:2*lap,by:2){precondition(abs(raised[j]*0.5-raised[j+1])<0.000001)}
        set(116,0)
        precondition(tone(pass(),band)>tone(raised,band))
        set(116,70);set(113+band,-99)
        precondition(tone(pass(),band)<tone(dry,band)*0.71)
        set(113+band,0)
    }
    precondition(pass()==dry)
    set(113,60);set(114,60);set(115,60)
    let boosted=pass()
    var captured=[Float](repeating:0,count:2*lap)
    precondition(sprout_copy(d,&captured,Int32(lap))==Int32(lap) && captured==boosted)
    set(13,1);precondition(pass()==dry);set(13,0)
    set(113,0);set(114,0);set(115,0)
    precondition(pass(reset:false).suffix(step)==dry.suffix(step))
    print("PASS: three-band EQ, adaptive compensation, stereo image, exact center bypass, pre-monitor capture")
    set(7,2);set(42,5);set(130,0);precondition(pass()==dry)
    set(130,100);precondition(pass() != dry);set(7,0)
    set(125,3);set(126,1);set(26,1);_=pass();precondition(sprout_get(d,27)==3)
    set(26,0)
    set(14,1);set(117,0);precondition(pass()==dry)
    set(117,100);let echo=pass();precondition(echo != dry)
    let rate=Int(FXModRate),depth=Int(FXModDepth)
    precondition(sprout_get(d,Int32(rate))==45 && sprout_get(d,Int32(depth))==0)
    set(rate,0);precondition(sprout_get(d,Int32(rate))==5 && pass()==echo)
    set(rate,9999);precondition(sprout_get(d,Int32(rate))==1200 && pass()==echo)
    set(depth,120);precondition(sprout_get(d,Int32(depth))==100)
    set(117,0);precondition(pass()==dry)
    set(117,100);set(118,0);set(rate,100)
    let sweep=pass()
    precondition(sweep==pass(317))
    // At 1 Hz, the second cycle is open near 1.0 s and dark at 1.5 s.
    // Measure the 11.6 kHz component of the return alone, ignoring phase.
    func treble(_ signal:[Float],at center:Int)->Double{
        var x=0.0,y=0.0
        for i in (center-960)..<(center+960) {
            let angle=2*Double.pi*frequencies[2]*Double(i)/48000
            let sample=Double(signal[2*i]-dry[2*i])
            x+=cos(angle)*sample;y+=sin(angle)*sample
        }
        return hypot(x,y)
    }
    let bright=treble(sweep,at:48000),dark=treble(sweep,at:72000)
    set(rate,200)
    let faster=pass()
    precondition(bright>0.1 && bright>dark*10 && treble(faster,at:72000)>dark*10)
    set(rate,1200);set(118,110);set(117,150);_=pass(97)
    set(depth,0);set(rate,45);set(118,100);set(117,100);precondition(pass()==echo)
    print("PASS: Echo filter sweep, rate, depth-zero bypass, aligned dry path, peak bounds and block independence")
    set(118,25);precondition(pass() != echo);set(118,100)
    set(119,0);precondition(pass() != echo);set(119,3)
    set(120,90);precondition(pass() != echo);set(14,0)
    set(19,1);set(121,0);precondition(pass()==dry)
    set(121,100);let room=pass();precondition(room != dry)
    for (k,v) in [(122,6),(123,95),(124,3)]{
        set(k,v);precondition(pass() != room);set(k,Int(sprout_fx_default(Int32(k))))
    }
    set(19,0);set(112,75);let master=pass()
    for k in 133...134{
        set(k,0);precondition(pass() != master);set(k,Int(sprout_fx_default(Int32(k))))
    }
    set(112,0);sprout_glue(d,1);let comp=pass()
    for (k,v) in [(135,70),(136,40)]{
        set(k,v);precondition(pass() != comp);set(k,Int(sprout_fx_default(Int32(k))))
    }
    print("PASS: C depth, S depth and individual E/D, room and compressor controls affect rendered audio")
}
