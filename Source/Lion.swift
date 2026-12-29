import Foundation
import AVFoundation

/// Search an existing field recording for repeated passages. Grid lengths are
/// transport metadata only. No meter, musical origin or new attacks are inferred.
enum Lion {
    private enum Problem:String, LocalizedError {
        case format="需要 44.1 或 48 kHz 的可读录音"
        case short="原录音太短，无法核对完整循环的前后重音"
        case uncertain="没有找到节奏稳定、首尾重音相近且无削波的片段"
        case decode="选段解码不完整，或重采样后出现削波"
        case write="无法保存或验证舞狮录音选段"
        var errorDescription:String? { rawValue }
    }
    private struct Band {
        var low:Float=0,mid:Float=0,high:Float=0,peak:Float=0
        var power:Float { low+mid+high }
    }
    private struct Filter {
        var dc:Float=0,lo:Float=0,hi:Float=0
    }
    private struct Cut {
        let start:Int,end:Int,steps:Int  // absolute 10 ms bins
        let score:Float
        func overlaps(_ other:Cut)->Bool {
            start<other.end+12 && other.start<end+12
        }
    }

    /// Aggregate channels by energy so opposite polarities cannot cancel.
    /// One second of PCM and at most 26 seconds of envelopes are held here.
    private static func scan(_ file:AVAudioFile) throws -> [Cut] {
        let format=file.processingFormat
        let rate=Int(format.sampleRate),channels=Int(format.channelCount)
        guard [44100,48000].contains(rate),channels>0,channels<=32,
              let block=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(rate)),
              let data=block.floatChannelData else {throw Problem.format}
        guard file.length>AVAudioFramePosition(rate*13/10) else{throw Problem.short}
        let hop=rate/100,unit=1/Float(hop*channels)
        let pole:(Float)->Float={1-exp(-2*Float.pi*$0/Float(rate))}
        let a=pole(38),b=pole(185),c=pole(2200)
        var state=[Filter](repeating:Filter(),count:channels)
        var bands=[Band](),base=0,best=[Cut]()
        // Some MP3 readers throw an Objective-C exception even when merely
        // querying framePosition. Count decoded frames and stop at EOF.
        var decoded=0
        let total=Int(file.length)
        while decoded<total {
            try Task.checkCancellation()
            try file.read(into:block,frameCount:AVAudioFrameCount(min(rate,total-decoded)))
            let count=Int(block.frameLength)
            guard count>0 else{break}
            decoded+=count
            for j in 0..<(count/hop) {
                var bin=Band()
                for ch in 0..<channels {
                    let p=data[ch]+j*hop
                    var s=state[ch]
                    for i in 0..<hop {
                        let x=p[i]
                        guard x.isFinite else{throw Problem.decode}
                        s.dc+=a*(x-s.dc);s.lo+=b*(x-s.lo);s.hi+=c*(x-s.hi)
                        let l=s.lo-s.dc,m=s.hi-s.lo,h=x-s.hi
                        bin.low+=l*l;bin.mid+=m*m;bin.high+=h*h
                        bin.peak=max(bin.peak,abs(x))
                    }
                    state[ch]=s
                }
                bin.low=sqrt(bin.low*unit);bin.mid=sqrt(bin.mid*unit);bin.high=sqrt(bin.high*unit)
                bands.append(bin)
            }
            if bands.count>=2600 {
                search(bands,base,&best)
                bands.removeFirst(1300);base+=1300
            }
            if count<rate{break}
        }
        search(bands,base,&best)
        return best
    }

    private static func search(_ x:[Band],_ base:Int,_ best:inout [Cut]){
        let n=x.count
        guard n>130 else{return}
        var flux=[Float](repeating:0,count:n),clip=[Int](repeating:0,count:n+1)
        for i in 0..<n {
            clip[i+1]=clip[i]+(x[i].peak>=0.99996 ? 1:0)
            guard i>=4 && i+2<n else{continue}
            let p=x[i],q=x[i+1],u=x[i-2],v=x[i-4]
            let lo=max(0,max(p.low,q.low)-0.5*(u.low+v.low))
            let mid=max(0,max(p.mid,q.mid)-0.5*(u.mid+v.mid))
            let hi=max(0,max(p.high,q.high)-0.5*(u.high+v.high))
            let rise=1.25*lo+mid+1.35*hi
            let bed=0.5*(u.power+v.power)
            // Suppress steady traffic, wind and sustained ringing.
            if rise>0.36*bed && max(p.peak,q.peak)>0.004 {
                flux[i]=rise*rise/(rise+bed+0.0002)
            }
        }
        var hits=[Int]()
        for i in 4..<(n-4) where flux[i]>0.0007 {
            if flux[i]<flux[i-1] || flux[i]<=flux[i+1]{continue}
            if let prev=hits.last,i-prev<9 {
                if flux[i]>flux[prev]{hits[hits.count-1]=i}
            }else{hits.append(i)}
        }
        guard hits.count>=5 else{return}
        let sorted=hits.map{flux[$0]}.sorted()
        let ref=sorted[sorted.count*3/4]
        var near=[Float](repeating:0,count:n)
        for h in hits {
            let v=min(1,sqrt(flux[h]/ref))
            for i in max(0,h-5)...min(n-1,h+5) {
                near[i]=max(near[i],v*(1-Float(abs(i-h))/6))
            }
        }
        for (k,start) in hits.enumerated() where flux[start]>=0.55*ref {
            for j in (k+1)..<hits.count {
                let end=hits[j],length=end-start
                if length>1201{break}
                guard length>=129,flux[end]>=0.50*ref,clip[end+1]==clip[start-2] else{continue}
                let ratio=min(flux[start],flux[end])/max(flux[start],flux[end])
                if ratio<0.19{continue}
                let f=x[start+1],g=x[end+1]
                let color=abs(f.low/f.power-g.low/g.power)+abs(f.high/f.power-g.high/g.power)
                if !color.isFinite || color>0.78{continue}
                for steps in [16,32,64] {
                    let beats=steps/4,tempo=Float(beats*6000)/Float(length)
                    guard tempo>=79.6,tempo<=185.6,j-k>=beats else{continue}
                    let period=Double(length)/Double(beats)
                    var locked:Float=0,weak=0,run=0
                    for t in 1..<beats {
                        let w=near[start+Int((Double(t)*period).rounded())]
                        locked+=w
                        run=w<0.24 ? run+1:0
                        weak=max(weak,run)
                    }
                    locked/=Float(beats-1)
                    guard locked>0.39,weak<=2 else{continue}
                    // Compare measured attacks with their counterparts in
                    // the other half, including syncopations off the grid.
                    var repeatSum:Float=0,weight:Float=0,drum:Float=0,metal:Float=0
                    var level1:Float=0,level2:Float=0
                    for r in k..<j {
                        let h=hits[r],p=x[h+1]
                        let v=near[h],offset=h-start
                        let target=start+(offset+length/2)%length
                        repeatSum+=v*near[target];weight+=v
                        if offset<length/2 {level1+=flux[h]}else{level2+=flux[h]}
                        if p.power>0 {
                            drum+=v*min(1,3*p.low/p.power)
                            metal+=v*min(1,4*p.high/p.power)
                        }
                    }
                    let similarity=repeatSum/weight,balance=min(level1,level2)/max(level1,level2)
                    guard similarity>0.35,balance>0.28 else{continue}
                    let timbre=min(drum,metal)/weight
                    let seam=min(near[start],near[end])*(1-color*0.6)*sqrt(ratio)
                    let score=0.34*locked+0.24*similarity+0.15*seam+0.12*balance+0.12*timbre
                            + (steps==32 ? 0.035:0)
                    guard score>0.55 else{continue}
                    let cut=Cut(start:base+start,end:base+end,steps:steps,score:score)
                    if best.contains(where:{$0.overlaps(cut) && $0.score>=score}){continue}
                    best.removeAll{$0.overlaps(cut)}
                    best.append(cut);best.sort{$0.score>$1.score}
                    if best.count>8{best.removeLast()}
                }
            }
        }
    }

    // Read only the chosen passage plus a margin for the resampler. Retain
    // the strongest two original channels, in their original order.
    private static func passage(_ input:URL,_ cut:Cut) throws -> (AVAudioPCMBuffer,Int) {
        let file=try AVAudioFile(forReading:input,commonFormat:.pcmFormatFloat32,interleaved:false)
        let rate=Int(file.processingFormat.sampleRate),hop=rate/100
        let lo=max(0,cut.start-4)*hop,hi=min(Int(file.length),(cut.end+5)*hop)
        let fmt=file.processingFormat,ch=Int(fmt.channelCount)
        guard let src=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(hi-lo)),
              let data=src.floatChannelData else{throw Problem.decode}
        if file.fileFormat.streamDescription.pointee.mFormatID==kAudioFormatLinearPCM {
            file.framePosition=AVAudioFramePosition(lo)
        }else{
            // Keep sample offsets consistent with the scan, including the
            // decoder's priming and packet padding. Never seek in MP3 data.
            var skip=lo
            while skip>0 {
                try Task.checkCancellation()
                try file.read(into:src,frameCount:AVAudioFrameCount(min(skip,rate)))
                guard src.frameLength>0 else{throw Problem.decode}
                skip-=Int(src.frameLength)
            }
        }
        try file.read(into:src,frameCount:AVAudioFrameCount(hi-lo))
        guard src.frameLength==hi-lo else{throw Problem.decode}
        let channels=AVAudioChannelCount(min(ch,2))
        guard let fmt2=AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:channels),
              let selected=AVAudioPCMBuffer(pcmFormat:fmt2,frameCapacity:src.frameLength) else{throw Problem.decode}
        selected.frameLength=src.frameLength
        var energy=[Float](repeating:0,count:ch)
        for c in 0..<ch {
            for i in stride(from:0,to:hi-lo,by:8){energy[c]+=data[c][i]*data[c][i]}
        }
        let order=energy.indices.sorted{energy[$0]>energy[$1]}.prefix(2).sorted()
        for (i,c) in order.enumerated(){selected.floatChannelData![i].update(from:data[c],count:hi-lo)}
        var pcm=selected
        if rate != 48000 {
            guard let out=AVAudioFormat(standardFormatWithSampleRate:48000,channels:channels),
                  let conv=AVAudioConverter(from:fmt2,to:out),
                  let result=AVAudioPCMBuffer(pcmFormat:out,frameCapacity:AVAudioFrameCount((hi-lo)*48000/rate+2048)) else{throw Problem.decode}
            conv.sampleRateConverterQuality=AVAudioQuality.max.rawValue
            conv.sampleRateConverterAlgorithm=AVSampleRateConverterAlgorithm_Mastering
            var sent=false,error:NSError?
            let status=conv.convert(to:result,error:&error){_,state in
                if sent{state.pointee = .endOfStream;return nil}
                sent=true;state.pointee = .haveData;return selected
            }
            guard status != .error,error==nil else{throw Problem.decode}
            pcm=result
        }
        // Pin each endpoint to its own strongest 2 ms rise. Leave the
        // leading transient intact and end before the returning attack.
        let p=pcm.floatChannelData!,len=Int(pcm.frameLength)
        func onset(_ at:Int)->Int{
            let center=(at-lo/hop)*480
            var best=center,delta:Float=0
            for j in stride(from:max(96,center-336),through:min(len-96,center+960),by:24){
                var rise:Float=0
                for c in 0..<Int(channels){
                    for k in j..<(j+96){rise+=abs(p[c][k])-abs(p[c][k-96])}
                }
                if rise>delta{best=j;delta=rise}
            }
            return best
        }
        let first=onset(cut.start),last=onset(cut.end)
        let bpm10=Int((Double(cut.steps)*7200000/Double(last-first)).rounded())
        guard (800...1850).contains(bpm10) else{throw Problem.decode}
        let frames=Int((Double(cut.steps)*7200000/Double(bpm10)).rounded())
        var start=0,minEnergy=Float.infinity
        guard first>=960,first-960+frames<=len else{throw Problem.decode}
        for j in stride(from:first-960,through:first-480,by:24) where j+frames<=min(last-96,len){
            var cost:Float=0
            for c in 0..<Int(channels){
                for i in 0..<96{cost+=abs(p[c][j+i])+abs(p[c][j+frames-1-i])}
            }
            if cost<minEnergy{minEnergy=cost;start=j}
        }
        guard minEnergy.isFinite,
              let result=AVAudioPCMBuffer(pcmFormat:pcm.format,frameCapacity:AVAudioFrameCount(frames)) else{throw Problem.decode}
        result.frameLength=AVAudioFrameCount(frames)
        for c in 0..<Int(channels){
            let dst=result.floatChannelData![c]
            dst.update(from:p[c]+start,count:frames)
            for i in 0..<frames where !dst[i].isFinite || abs(dst[i])>=0.99996 {throw Problem.decode}
            for i in 0..<96 {
                let w=0.5-0.5*cos(Float.pi*Float(i)/95)
                dst[i]*=w;dst[frames-1-i]*=w
            }
        }
        return (result,bpm10)
    }

    static func extract(_ input:URL,to folder:URL,id:Int) throws -> [URL] {
        let file=try AVAudioFile(forReading:input,commonFormat:.pcmFormatFloat32,interleaved:false)
        let options=try scan(file)
        guard !options.isEmpty else{throw Problem.uncertain}
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var urls=[URL]()
        for cut in options {
            try Task.checkCancellation()
            guard let (pcm,bpm10)=try? passage(input,cut) else{continue}
            let name="\(id)_\(urls.count+1)_\(cut.steps)_\(bpm10).wav"
            let dest=folder.appendingPathComponent(name)
            let temp=folder.appendingPathComponent(".\(UUID().uuidString).wav")
            defer{try? FileManager.default.removeItem(at:temp)}
            let settings:[String:Any]=[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:48000,
                                      AVNumberOfChannelsKey:Int(pcm.format.channelCount),AVLinearPCMBitDepthKey:24,
                                      AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false]
            do{
                let sink=try AVAudioFile(forWriting:temp,settings:settings,commonFormat:.pcmFormatFloat32,interleaved:false)
                try sink.write(from:pcm)
            }
            let verify=try AVAudioFile(forReading:temp)
            guard verify.length==pcm.frameLength,verify.processingFormat.sampleRate==48000,
                  input.standardizedFileURL != dest.standardizedFileURL else{throw Problem.write}
            if FileManager.default.fileExists(atPath:dest.path) {
                _=try FileManager.default.replaceItemAt(dest,withItemAt:temp)
            }else{try FileManager.default.moveItem(at:temp,to:dest)}
            urls.append(dest)
            if urls.count==2{break}
        }
        guard !urls.isEmpty else{throw Problem.decode}
        return urls
    }
}
