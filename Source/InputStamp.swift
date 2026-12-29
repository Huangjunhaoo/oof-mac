import AVFoundation

// One private clock per installed input tap. A real capture timestamp always
// wins. Only bridge missing timestamps inside an uninterrupted sample timeline.
final class InputStamp {
    private struct Anchor {
        let sample:Int64,host:UInt64,rate:Double
        var next:Int64
    }
    private var anchor:Anchor?

    func host(_ when:AVAudioTime,frames:AVAudioFrameCount,rate:Double,
              received:UInt64=mach_absolute_time())->UInt64{
        let valid=when.isHostTimeValid
        guard frames>0,(8000...384000).contains(rate) else{
            anchor=nil
            return valid ? when.hostTime:received
        }
        if when.isSampleTimeValid,when.sampleRate==rate{
            let sample=when.sampleTime
            let (next,overflow)=sample.addingReportingOverflow(Int64(frames))
            if !overflow {
                if valid {
                    anchor=Anchor(sample:sample,host:when.hostTime,rate:rate,next:next)
                    return when.hostTime
                }
                if let a=anchor,a.rate==rate,sample==a.next {
                    // Count from the original anchor, never from rounded
                    // buffer durations. Reject a stalled/restarted timebase.
                    let delta=(Double(sample)-Double(a.sample))/rate
                    let (estimate,wrapped)=a.host.addingReportingOverflow(AVAudioTime.hostTime(forSeconds:delta))
                    if !wrapped,estimate<=received,
                       AVAudioTime.seconds(forHostTime:received-estimate)<=Double(frames)/rate+0.25 {
                        anchor?.next=next
                        return estimate
                    }
                }
            }
        }
        anchor=nil
        if valid{return when.hostTime}
        // Arrival is an estimate, not an anchor for the next recording.
        let span=AVAudioTime.hostTime(forSeconds:Double(frames)/rate)
        return received>span ? received-span:received
    }
}

#if CHECK
func checkInputStamp(){
    func ticks(_ seconds:Double)->UInt64{AVAudioTime.hostTime(forSeconds:seconds)}
    for rate:Double in [44100,48000,96000]{
        let clock=InputStamp(),base=ticks(100)
        func at(_ i:Int64)->AVAudioTime{AVAudioTime(sampleTime:i,atRate:rate)}
        let first=AVAudioTime(hostTime:base,sampleTime:-50,atRate:rate)
        precondition(clock.host(first,frames:256,rate:rate,received:base+ticks(0.03))==base)
        var n:Int64=256
        for frames:UInt32 in [512,113,256,1024,64] {
            let expected=base+ticks(Double(n)/rate)
            let actual=clock.host(at(n-50),frames:frames,rate:rate,received:expected+ticks(0.05))
            precondition(actual==expected)
            n+=Int64(frames)
        }
        let arrival=base+ticks(0.12),fallback=arrival-ticks(256/rate)
        for frame in [n-49,n-50,0]{
            precondition(clock.host(at(frame),frames:256,rate:rate,received:arrival)==fallback)
        }
        let second=AVAudioTime(hostTime:arrival,sampleTime:0,atRate:rate)
        precondition(clock.host(second,frames:256,rate:rate,received:arrival)==arrival)
        let stalled=arrival+ticks(2)
        precondition(clock.host(at(256),frames:256,rate:rate,received:stalled)==stalled-ticks(256/rate))
        precondition(clock.host(AVAudioTime(hostTime:base),frames:256,rate:rate,received:arrival)==base)
    }
    print("PASS: input host time, sample-only bridge, varying buffer sizes, discontinuity and stall recovery")
}
#endif
