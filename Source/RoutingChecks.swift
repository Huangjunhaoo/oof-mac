import Foundation

func runRoutingChecks() {
    let a=sprout_new()!, b=sprout_new()!
    defer {sprout_pair(a,nil);sprout_free(a);sprout_free(b)}
    let step=3000, lap=16*step
    let bleed:Float=0.31
    // Two repeatable banks of different stereo probe transients. Both use
    // both channels so a left/right selector cannot pass as track routing.
    for core in [a,b] {
        for i in 0..<16 {
            let cycles=(core == a ? 17:43)+i
            let amp=0.13+Double(i%4)*0.025
            let probe=(0..<step).map { j -> Float in
                let t=Double(j)/Double(step)
                return Float(amp*exp(-2.1*t)*sin(2*Double.pi*t*Double(cycles)))
            }
            let side=probe.map{$0*bleed}
            let l=core==a ? probe:side, r=core==a ? side:probe
            precondition(sprout_add(core,l,r,Int32(step),48000,0)==1)
        }
        for (k,v) in [(0,2400),(1,100),(5,100),(6,1),(8,731),(12,16),(31,16)] {
            sprout_set(core,Int32(k),Int32(v))
        }
        sprout_prepare(core)
    }
    let phrase=sprout_unison_new(1)!
    let pulse=[Float](repeating:0.065,count:500)
    precondition(sprout_unison_event(phrase,0)==1)
    precondition(sprout_unison_part(phrase,1,pulse,pulse,Int32(pulse.count),48000,1)==1)
    sprout_unison_publish(a,phrase)
    sprout_material_mix(a,100,0)
    sprout_pair(a,b)
    let routes=Array(Int32(137)...146)+[162]
    for k in routes {precondition(sprout_get(a,k)==3)}
    // Give F/V a dry mute to make an accidentally global mute measurable.
    sprout_set(a,Int32(PedalKey),100)
    sprout_set(a,Int32(PedalKey)+24,1)
    sprout_set(a,42,5)
    func cycle()->[Float]{
        let block=317
        var l=[Float](repeating:0,count:block), r=l, out=[Float]()
        out.reserveCapacity(2*lap)
        for i in stride(from:0,to:lap,by:block) {
            let n=min(block,lap-i)
            sprout_run(a,Int32(n),&l,&r)
            for j in 0..<n {
                precondition(l[j].isFinite && r[j].isFinite && max(abs(l[j]),abs(r[j]))<0.991)
                out.append(l[j]);out.append(r[j])
            }
        }
        return out
    }
    func configure(_ key:Int32, _ target:Int32, _ source:Int32=3) {
        sprout_track_gain(a,source&1==0 ? 0:100)
        sprout_track_gain(b,source&2==0 ? 0:100)
        for k in routes {sprout_set(a,k,k==key ? target:3)}
        for (k,route,level) in [(26,137,1),(7,140,2),(21,141,1),(34,141,1),
                                (14,142,1),(19,143,1),(112,144,85),(114,145,-60)] {
            sprout_set(a,Int32(k),key==Int32(route) ? Int32(level):0)
        }
        sprout_set(a,24,0);sprout_set(a,25,0)
        sprout_set(a,163,key==162 ? 1:0)
        sprout_glue(a,key==146 ? 1:0)
        sprout_unison_mode(a,key==139 ? 1:-1)
        sprout_reset(a)
        if key==138 {sprout_set(a,28,1)}
    }
    func diff(_ x:[Float],_ y:[Float])->Float{
        var peak:Float=0
        for i in x.indices {peak=max(peak,abs(x[i]-y[i]))}
        return peak
    }
    configure(0,3,1);let dryA=cycle()
    configure(0,3,2);let dryB=cycle()
    configure(0,3);let dry=cycle()
    precondition(dryA != dryB && dry==zip(dryA,dryB).map(+))
    // For each route compare the complete stereo result with an independent
    // reference: process only the intended track in AB mode, then add its
    // dry partner. This also covers stereo tails leaking across channels.
    for key in routes {
        for route:Int32 in 1...2 {
            configure(key,3,route)
            let wet=cycle(), expected=zip(wet,route==1 ? dryB:dryA).map(+)
            precondition(diff(expected,dry)>0.00001,"Inactive probe for \(key), lane \(route)")
            configure(key,route)
            let actual=cycle()
            let error=diff(actual,expected)
            precondition(error<0.00001,"Route \(key), lane \(route), peak error \(error)")
        }
    }
    // A master dry mute must not suppress a parallel E/D return on
    // an individual lane. Both routes have the same source here.
    func parallelReturn(_ lane:Int32,_ dest:Int32,_ pad:Int32)->[Float]{
        configure(141,3,lane)
        if pad != 0 {
            sprout_set(a,pad==14 ? 142:143,dest)
            sprout_set(a,pad,1)
        }
        return cycle()
    }
    for lane:Int32 in 1...2 {
        let captureOnly=parallelReturn(lane,3,0)
        for pad:Int32 in [14,19] {
            let shared=parallelReturn(lane,3,pad)
            let single=parallelReturn(lane,lane,pad)
            precondition(diff(shared,captureOnly)>0.001)
            let error=diff(shared,single)
            precondition(error<0.00001,"F/V suppressed independent send \(pad) on \(lane), error \(error)")
        }
    }
    print("PASS: A+B F/V dry mute preserves independent A and B echo and reverb returns")
    // Explicit B leaves A intact. On A+B the very same B fill should
    // instead be accompanied by only beats one and three of this 4/4 bar.
    configure(138,2,2)
    let soloBFill=cycle()
    configure(138,2)
    let fixedBFill=cycle()
    precondition(diff(fixedBFill,zip(dryA,soloBFill).map(+))<0.00001)
    configure(138,3)
    let sharedFill=cycle()
    precondition(sprout_get(a,29)==0 && sprout_get(b,29)==2 && sprout_get(b,30)==1)
    precondition(diff(sharedFill,fixedBFill)>0.001)
    // Invert the stereo probe matrix L=A+kB, R=kA+B. Check B on every
    // frame and leave room for A's natural decay into the following rest.
    let determinant=1-bleed*bleed
    var bError:Float=0
    var accents=[Int]()
    for cell in 0..<16 {
        var peakA:Float=0
        for j in 0..<step {
            let i=2*(cell*step+j)
            let left=sharedFill[i],right=sharedFill[i+1]
            let heardB=(right-bleed*left)/determinant
            bError=max(bError,abs(heardB-soloBFill[i+1]))
            if j>=3*step/4 {
                let heardA=(left-bleed*right)/determinant
                peakA=max(peakA,abs(heardA))
            }
        }
        if peakA>0.0001 {accents.append(cell)}
    }
    precondition(bError<0.00001,"A+B changed B's fill, peak error \(bError)")
    precondition(accents==[0,8],"A should keep only beats 1 and 3 under B, heard cells \(accents)")
    for lane:Int32 in 1...2 {
        let owner=lane==1 ? a:b,other=lane==1 ? b:a
        configure(138,3,lane)
        _=cycle()
        precondition(sprout_get(owner,29)==2 && sprout_get(other,29)==0)
        precondition(sprout_get(owner,32)>0 && sprout_get(owner,32)==sprout_get(owner,33))
        // Explicit routing must never borrow the partner for a muted target.
        configure(138,3-lane,lane)
        precondition(cycle()==(lane==1 ? dryA:dryB))
        precondition(sprout_get(a,29)==0 && sprout_get(b,29)==0)
    }
    configure(138,3);sprout_set(b,1,0)
    let lowDensity=cycle()
    precondition(sprout_get(a,29)==2 && sprout_get(b,29)==0)
    sprout_set(b,1,100)
    configure(138,1,1)
    precondition(diff(cycle(),lowDensity)<0.00001)
    var fillL=[Float](repeating:0,count:step),fillR=fillL
    configure(138,3,1)
    sprout_run(a,Int32(step),&fillL,&fillR)
    sprout_track_gain(b,100)
    sprout_run(a,Int32(step),&fillL,&fillR)
    precondition(sprout_get(a,29)==2 && sprout_get(b,29)==0)
    sprout_set(a,28,1)
    sprout_run(a,Int32(step),&fillL,&fillR)
    precondition(sprout_get(a,29)==3 && sprout_get(b,29)==0)
    print("PASS: A+B keeps A on beats 1 and 3 under an unchanged B fill, respects solo and fixed routes and keeps its owner")
    // Each probe has a distinct frequency. Away from the splice and the
    // release, every hit must be its indicated source at a constant gain.
    func fillMask(_ pattern:Int32,_ density:Int32,_ thin:Bool=false)->Int {
        configure(138,1,1)
        sprout_set(a,129,pattern);sprout_set(a,128,density);sprout_set(a,26,thin ? 1:0)
        var mask=0,reordered=false
        for i in 0..<16 {
            sprout_run(a,Int32(step),&fillL,&fillR)
            let donor=Int(sprout_get(a,10))
            if donor<0 {continue}
            precondition(donor<16)
            if donor != i {reordered=true}
            mask |= 1<<i
            if thin {continue}
            var energy:Float=0,dot:Float=0
            for j in 1600..<2000 {
                let sample=dryA[2*(step*donor+j)]
                energy+=sample*sample;dot+=fillL[j]*sample
            }
            let gain=dot/energy
            precondition(gain>0 && gain<=1.5)
            for j in 1600..<2000 {
                let k=2*(step*donor+j)
                precondition(abs(fillL[j]-gain*dryA[k])<0.00001 && abs(fillR[j]-gain*dryA[k+1])<0.00001)
            }
        }
        let planned=Int(sprout_get(a,32)),heard=Int(sprout_get(a,33))
        precondition(mask.nonzeroBitCount==heard && planned>0)
        precondition(thin ? heard<planned:heard==planned)
        if !thin && density==150 {precondition(reordered)}
        return mask
    }
    let patterns=(1...4).map{fillMask(Int32($0),115)}
    precondition(Set(patterns).count==4)
    precondition(fillMask(1,25).nonzeroBitCount<fillMask(1,150).nonzeroBitCount)
    _=fillMask(1,150,true)
    sprout_set(a,129,0);sprout_set(a,128,100)
    configure(138,1,1)
    let fullFill=cycle()
    configure(138,1,1);sprout_set(a,127,50)
    precondition(diff(cycle(),fullFill.map{$0*0.5})<0.00001)
    sprout_set(a,127,100)
    print("PASS: G reorders the current stereo slices, four distinct patterns, dynamics, density and S thinning")
    do {
        let empty=sprout_new()!
        defer {sprout_free(empty)}
        let quiet=[Float](repeating:0,count:step)
        for (key,value) in [(0,2400),(1,100),(5,100),(12,16),(31,16)] {sprout_set(empty,Int32(key),Int32(value))}
        for _ in 0..<16 {precondition(sprout_add(empty,quiet,quiet,Int32(step),48000,0)==1)}
        sprout_prepare(empty);sprout_reset(empty);sprout_set(empty,28,1)
        sprout_run(empty,Int32(step),&fillL,&fillR)
        precondition(sprout_get(empty,29) == -1 && sprout_get(empty,30)==0 && sprout_get(empty,32)==0)
        precondition(fillL==quiet && fillR==quiet)
        for _ in 1..<16 {sprout_run(empty,Int32(step),&fillL,&fillR)}
        precondition(sprout_get(empty,29)==0 && sprout_get(empty,33)==0)
    }
    // Patching an idle send to a silent lane and hitting the pad in the
    // same callback must never throw the previous lane's attack history.
    for lane:Int32 in 1...2 {
        let silent=3-lane
        configure(0,3,lane);_ = cycle();let reference=cycle()
        for (key,pad):(Int32,Int32) in [(142,14),(143,19),(141,21),(141,34),(162,163)] {
            configure(0,3,lane)
            sprout_set(a,key,lane)
            _=cycle()
            sprout_set(a,key,silent)
            sprout_set(a,pad,1)
            precondition(cycle()==reference,"Stale audio from lane \(lane) on pad \(pad)")
        }
        for (key,pad):(Int32,Int32) in [(142,14),(143,19),(162,163)] {
            // A previously excited return must keep ringing even after the
            // dry source is switched to silence and the pad released.
            configure(0,3,lane)
            sprout_set(a,key,lane);sprout_set(a,pad,1)
            _=cycle()
            sprout_set(a,pad,0);sprout_set(a,key,silent)
            let tail=cycle()
            precondition(tail.indices.dropFirst(480).contains{abs(tail[$0]-reference[$0])>0.00001})
            // Conversely, a short throw on silence must not open a new
            // input gate when repatched to the loud lane during its hold.
            configure(0,3,lane)
            sprout_set(a,key,silent);sprout_set(a,pad,1)
            var left=[Float](repeating:0,count:100),right=left
            sprout_run(a,100,&left,&right)
            sprout_set(a,pad,0);sprout_set(a,key,lane)
            precondition(cycle().prefix(2*(lap-100))==reference.dropFirst(200))
        }
    }
    print("PASS: live A ↔ B send changes isolate E/D/F/V/Z pre-roll, preserve E/D/Z tails and close old gates")
    // E/D can target a captured F/V signal only when their route includes
    // the complete capture. Otherwise both must equal direct dry throws.
    func throwsTo(_ capture:Int32,_ target:Int32,_ send:Int32)->[Float]{
        configure(0,3)
        sprout_set(a,141,capture);sprout_set(a,142,target);sprout_set(a,143,target)
        sprout_set(a,21,1);sprout_set(a,34,1)
        sprout_set(a,send,1)
        return cycle()
    }
    for capture:Int32 in 1...3 {
        for dest:Int32 in 1...3 {
            for (direct,wet):(Int32,Int32) in [(14,24),(19,25)] {
                let difference=diff(throwsTo(capture,dest,direct),throwsTo(capture,dest,wet))
                precondition((dest & capture)==capture ? difference>0.00001 : difference==0,
                             "F/V \(capture), send \(wet), target \(dest), difference \(difference)")
            }
        }
    }
    print("PASS: 18 F/V into E or D route combinations, including disjoint and narrower targets")
    // A short F/V throw to A is moved to silent B while the capture
    // continues. A and A+B are identical here, so repatching the capture
    // too (which closes its old input gate) must not change the return.
    // Both passes keep any already committed tails. Skip the 5 ms bridge.
    // Keep dry gain at unity: an A+B dry mute also attenuates the
    // already committed return from B, unlike a mute on A alone.
    sprout_set(a,Int32(PedalKey),50)
    sprout_set(a,Int32(PedalKey)+24,0)
    func repatched(_ key:Int32,_ send:Int32,_ moveCapture:Bool)->[Float] {
        configure(0,3,1)
        sprout_set(a,141,1);sprout_set(a,key,1)
        sprout_set(a,21,1);sprout_set(a,34,1)
        _=cycle()
        precondition(sprout_get(a,23)>0)
        var l=[Float](repeating:0,count:96),r=l
        sprout_set(a,send,1)
        sprout_run(a,96,&l,&r)
        sprout_set(a,send,0)
        sprout_set(a,key,2)
        if moveCapture {sprout_set(a,141,3)}
        return Array(cycle().dropFirst(480))
    }
    for (key,send):(Int32,Int32) in [(142,24),(143,25)] {
        let dedicated=repatched(key,send,false)
        let shared=repatched(key,send,true)
        let error=diff(dedicated,shared)
        precondition(error<0.00001,"F/V still feeding route \(key) after repatch, peak error \(error)")
    }
    sprout_set(a,Int32(PedalKey),100)
    sprout_set(a,Int32(PedalKey)+24,1)
    print("PASS: repatching captured E/D closes the old F/V gate without dropping its tails")
    // Simultaneously split inserts. The take should contain the same PCM.
    configure(145,3,1);let equalized=cycle()
    configure(146,3,2);let compressed=cycle()
    configure(145,1)
    sprout_set(a,146,2);sprout_glue(a,1);sprout_reset(a)
    let split=cycle()
    precondition(diff(split,zip(equalized,compressed).map(+))<0.00001)
    var take=[Float](repeating:0,count:split.count)
    precondition(sprout_copy(a,&take,Int32(lap))==Int32(lap) && take==split)
    sprout_pair(a,nil)
    // With no B deck there is nothing to capture on a B-only F/V.
    // E/D assigned to A+B must throw A directly, even if F/V is held.
    func noCapture(_ send:Int32)->[Float] {
        configure(0,3,1)
        sprout_set(a,141,2)
        sprout_set(a,21,1);sprout_set(a,34,1)
        sprout_set(a,send,1)
        return cycle()
    }
    for (pad,send):(Int32,Int32) in [(14,24),(19,25)] {
        let direct=noCapture(pad)
        precondition(diff(direct,dryA)>0.00001)
        precondition(diff(direct,noCapture(send))<0.00001,"Send \(send) waiting for an absent B")
    }
    print("PASS: E/D use the direct source if B-only F/V has no B deck")
    configure(0,3)
    for key in routes {sprout_set(a,key,2)}
    for (k,v) in [(26,1),(7,2),(21,1),(34,1),(14,1),(19,1),(112,85),(114,-60)]{
        sprout_set(a,Int32(k),Int32(v))
    }
    sprout_set(a,163,1)
    sprout_glue(a,1);sprout_unison_mode(a,1);sprout_reset(a)
    precondition(diff(cycle(),dryA)<0.00001)
    sprout_set(a,28,1)
    precondition(diff(cycle(),dryA)<0.00001)
    print("PASS: 11 FX routes on independent stereo A and B probes, split EQ/compression, take and absent B")
}
