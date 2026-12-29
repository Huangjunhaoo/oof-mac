import Foundation
import AVFoundation
import CoreAudio
import AppKit

enum InputTiming {
    static let range = -0.080...0.180
    static func valid(_ x:Double)->Bool { x.isFinite && range.contains(x) }
    static func presentationTime(_ d:OpaquePointer,now:Double)->Double? {
        let stamp=sprout_presented_host(d)
        guard stamp != 0 else{return nil}
        let time=AVAudioTime.seconds(forHostTime:stamp)
        return abs(time-now)<0.25 ? time:nil
    }
    struct Endpoint:Codable,Equatable {
        let uid:String, rate:Double, frames:UInt32, source:UInt32?
        static func current(input:Bool)->Endpoint? {
            func read<T>(_ id:AudioObjectID,_ selector:AudioObjectPropertySelector,_ initial:T,
                         _ scope:AudioObjectPropertyScope=kAudioObjectPropertyScopeGlobal)->T? {
                var a=AudioObjectPropertyAddress(mSelector:selector,mScope:scope,mElement:kAudioObjectPropertyElementMain)
                var x=initial, count=UInt32(MemoryLayout<T>.size)
                let status=withUnsafeMutablePointer(to:&x){AudioObjectGetPropertyData(id,&a,0,nil,&count,$0)}
                return status==noErr && count==MemoryLayout<T>.size ? x:nil
            }
            let sel=input ? kAudioHardwarePropertyDefaultInputDevice:kAudioHardwarePropertyDefaultOutputDevice
            guard let d=read(AudioObjectID(kAudioObjectSystemObject),sel,UInt32(0)),d != 0,
                  let hz=read(d,kAudioDevicePropertyNominalSampleRate,0.0),hz.isFinite,hz>0,
                  let n=read(d,kAudioDevicePropertyBufferFrameSize,UInt32(0)),n>0,
                  let name=read(d,kAudioDevicePropertyDeviceUID,Optional<Unmanaged<CFString>>.none) ?? nil else{return nil}
            let uid=name.takeRetainedValue() as String
            let source=read(d,kAudioDevicePropertyDataSource,UInt32(0),input ? kAudioObjectPropertyScopeInput:kAudioObjectPropertyScopeOutput)
            return uid.isEmpty ? nil:Endpoint(uid:uid,rate:hz,frames:n,source:source)
        }
    }
    struct Route:Codable,Equatable {
        let input:Endpoint, output:Endpoint, channel:Int
        static func current(_ channel:Int)->Route? {
            guard channel>0,let input=Endpoint.current(input:true),let output=Endpoint.current(input:false) else{return nil}
            return Route(input:input,output:output,channel:channel)
        }
    }
    private struct Entry:Codable {let route:Route, offset:Double}
    private static let key="measuredOffsets.v1"
    private static func entries(_ defaults:UserDefaults)->[Entry] {
        guard let data=defaults.data(forKey:key),
              let values=try? JSONDecoder().decode([Entry].self,from:data) else{return []}
        return values.filter{valid($0.offset)}
    }
    static func read(_ route:Route,in defaults:UserDefaults)->Double? {
        entries(defaults).first{$0.route==route}?.offset
    }
    @discardableResult
    static func store(_ offset:Double?,for route:Route,in defaults:UserDefaults)->Bool {
        var updated=entries(defaults).filter{$0.route != route}
        if let offset {
            guard valid(offset) else{return false}
            updated.insert(Entry(route:route,offset:offset),at:0)
        }
        guard let data=try? JSONEncoder().encode(Array(updated.prefix(32))) else{return false}
        defaults.set(data,forKey:key)
        return defaults.data(forKey:key)==data
    }
    static func savedOffset(channel:Int)->Double {
        #if CHECK
        return 0
        #else
        guard let route=Route.current(channel),let settings=preferences else{return 0}
        return read(route,in:settings) ?? 0
        #endif
    }
    #if !CHECK
    static let preferences=UserDefaults(suiteName:"local.jiwan.OOF.InputTiming")
    #endif

    // Three quiet, tapered test sweeps. Each is regenerated at the input
    // sample rate. No recording, song or player's timing is used as a cue.
    static let starts=[0.32,0.69,1.09]
    private static func sweep(rate:Double,index:Int)->[Float] {
        let length=0.032
        let low=Double([630,3950,840][index]),high=Double([4050,580,3510][index])
        return (0..<Int((length*rate).rounded())).map{j in
            let t=Double(j)/rate
            let w=sin(.pi*t/length)
            return Float(0.044*w*w*sin(2*Double.pi*(low*t+0.5*(high-low)/length*t*t)))
        }
    }
    static func signal(rate:Double)->[Float] {
        var out=[Float](repeating:0,count:Int(rate*1.45))
        for (i,t) in starts.enumerated(){
            let s=sweep(rate:rate,index:i),first=Int((t*rate).rounded())
            out.replaceSubrange(first..<(first+s.count),with:s)
        }
        return out
    }
    // Normalized correlation tolerates polarity and gain. Require agreement
    // between all three distinct pulses, then save only the median offset.
    static func measure(_ pcm:UnsafeBufferPointer<Float>,rate:Double,origin:Double)->Double? {
        guard (8000...384000).contains(rate),origin.isFinite,abs(origin)<10 else{return nil}
        var offsets=[Double]()
        let jump=max(1,Int(rate/16000))
        for (i,t) in starts.enumerated(){
            let reference=sweep(rate:rate,index:i)
            let zero=(origin+t)*rate
            let lo=max(0,Int(floor(zero+range.lowerBound*rate)))
            let hi=min(pcm.count-reference.count,Int(ceil(zero+range.upperBound*rate)))
            guard hi>=lo else{return nil}
            var refPower:Double=0
            for j in stride(from:0,to:reference.count,by:jump){refPower+=Double(reference[j])*Double(reference[j])}
            func score(_ start:Int)->(match:Double,strength:Double) {
                var dot=0.0, energy=0.0
                for j in stride(from:0,to:reference.count,by:jump){
                    let x=Double(pcm[start+j])
                    dot+=x*Double(reference[j]);energy+=x*x
                }
                guard energy.isFinite,energy>Double(reference.count/jump)*1e-10 else{return (0,0)}
                return (abs(dot)/sqrt(energy*refPower),abs(dot))
            }
            // A later reflection may be louder than the direct signal.
            // Keep both the normalized match and its absolute projection:
            // a near-silent fragment can otherwise win by normalization.
            var candidates=[(start:Int,match:Double,strength:Double)]()
            var strongest=0.0
            for k in stride(from:lo,through:hi,by:jump){
                let value=score(k)
                if value.match>0.20 {
                    candidates.append((k,value.match,value.strength))
                    strongest=max(strongest,value.strength)
                }
            }
            // Group the lobes of one sweep's correlation peak. Refine
            // only the first plausible arrival. If it is uncertain, fail
            // this measurement rather than falling through to the echo.
            guard let first=candidates.first(where:{$0.strength>=0.20*strongest}) else{return nil}
            var best=first.match,at=first.start
            for peak in candidates where peak.start>=first.start {
                if peak.start-first.start>Int(rate*0.0015){break}
                if peak.match>best{best=peak.match;at=peak.start}
            }
            for k in max(lo,at-jump)...min(hi,at+jump){
                let value=score(k).match
                if value>best{best=value;at=k}
            }
            guard best>0.42 else{return nil}
            offsets.append((Double(at)-zero)/rate)
        }
        offsets.sort()
        guard offsets[2]-offsets[0] <= 0.0015, valid(offsets[1]) else{return nil}
        return offsets[1]
    }
}
#if CHECK
func checkInputTiming(){
    typealias Timing=InputTiming
    let suite="OOF.Test.Alignment."+UUID().uuidString
    let defaults=UserDefaults(suiteName:suite)!
    defer{defaults.removePersistentDomain(forName:suite)}
    func endpoint(_ uid:String="in",_ hz:Double=48000,_ n:UInt32=128)->Timing.Endpoint {
        Timing.Endpoint(uid:uid,rate:hz,frames:n,source:nil)
    }
    func route(_ input:Timing.Endpoint=endpoint(),_ output:Timing.Endpoint=endpoint("out"),_ ch:Int=1)->Timing.Route {
        Timing.Route(input:input,output:output,channel:ch)
    }
    let r=route()
    precondition(Timing.store(0.016,for:r,in:defaults))
    for new in [route(endpoint("new")),route(endpoint("in",44100)),route(endpoint("in",48000,512)),
                route(endpoint(),endpoint("changed")),route(endpoint(),endpoint("out"),2)]{
        precondition(Timing.read(new,in:defaults)==nil)
    }
    precondition(!Timing.store(.nan,for:r,in:defaults) && !Timing.store(1.0,for:r,in:defaults))
    precondition(Timing.read(r,in:defaults)==0.016)
    precondition(Timing.store(nil,for:r,in:defaults) && Timing.read(r,in:defaults)==nil)
    var worst=0.0
    for rate:Double in [44100,48000,96000,192000] {
        let wave=Timing.signal(rate:rate)
        for lag:Double in [-0.018,0,0.013337,0.101] {
            let origin=0.143, delay=Int(((origin+lag)*rate).rounded())
            let noisy=wave.enumerated().map{i,x in -x*0.31+Float(sin(Double(i)*0.07))*0.0004}
            let pcm=Array(repeating:Float(0),count:delay)+noisy
            let measured=pcm.withUnsafeBufferPointer{Timing.measure($0,rate:rate,origin:origin)}
            guard let measured else{preconditionFailure("Missing test pulse at \(rate) / \(lag)")}
            worst=max(worst,abs(measured-lag)*rate)
            precondition(abs(measured-lag)*rate<1.1)
            let gate=RecordGate(compensation:measured)
            let clock=RecordWindow(host:10,step:0.25,bar:14,unit:2,pattern:[14,10])
            gate.schedule(clock);gate.schedule(clock)
            let result=gate.window!
            precondition(abs(result.host-10-measured)<1e-9 && result.pattern==[14,10] && result.duration==3.5)
        }
        // The reflection has opposite polarity and twice the amplitude.
        // Both overlapping and separated echoes must preserve the direct path.
        let delay=Int(0.01412*rate)
        let noise=wave.indices.map{Float(sin(Double($0)*0.07))*0.0004}
        precondition(noise.withUnsafeBufferPointer{Timing.measure($0,rate:rate,origin:0)}==nil)
        for separation in [0.006,0.053]{
            let echo=delay+Int((separation*rate).rounded())
            var room=noise
            for j in 0..<(wave.count-echo) {
                room[j+delay]-=wave[j]*0.5
                room[j+echo]+=wave[j]
            }
            let found=room.withUnsafeBufferPointer{Timing.measure($0,rate:rate,origin:0)}
            precondition(abs((found ?? 1)*rate-Double(delay))<1.1)
            if separation<0.01 {
                // A much weaker, ambiguous arrival must not silently
                // replace the saved offset with the louder, later path.
                for j in 0..<(wave.count-echo){room[j+delay]+=wave[j]*0.2}
                precondition(room.withUnsafeBufferPointer{Timing.measure($0,rate:rate,origin:0)}==nil)
            }
        }
    }
    var empty=Array(repeating:Float(0),count:96000)
    precondition(empty.withUnsafeBufferPointer{Timing.measure($0,rate:48000,origin:0)}==nil)
    empty=Timing.signal(rate:48000)
    empty.insert(contentsOf:Array(repeating:Float(0),count:240),at:45000)
    precondition(empty.withUnsafeBufferPointer{Timing.measure($0,rate:48000,origin:0)}==nil)
    print("PASS: 16 delay measurements, max error",worst,"frames, route isolation, gate and rejection")
    print("PASS: direct path before louder reflections, ambiguous arrivals and noise rejected at 44.1–192 kHz")
}
#endif
