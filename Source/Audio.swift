import Foundation
import AVFoundation
import SwiftUI
import Combine

enum Kind: Int, CaseIterable {
    case auto, hits, loop, field
    var title: String { ["自动识别","按文件","按节拍","按起音"][rawValue] }
}
struct Sample {
    let data: AVAudioPCMBuffer
    let name: String
    var native:NativeGrid?=nil
    var catalogue=false
    var n:Int {Int(data.frameLength)}
    var sr:Double {data.format.sampleRate}
    var duration:Double {Double(n)/sr}
    var l: UnsafeMutablePointer<Float>{data.floatChannelData![0]}
    var r: UnsafeMutablePointer<Float>{data.floatChannelData![data.format.channelCount>1 ? 1 : 0]}
    func peak(_ i:Int)->Float {max(abs(l[i]),abs(r[i]))}
    // Cut on energy rises, leaving a short lead-in. Use uniform windows for
    // sustained recordings where no usable attack is found.
    func split(_ kind:Kind, grid:Int)->[Int] {
        if kind == .hits {
            var i=0
            while i<n && peak(i)<0.001 {i+=1}
            return [i>=n ? 0 : max(0,i-Int(0.0015*sr)), n]
        }
        if kind == .loop {return (0...grid).map{$0*n/grid}}
        let strideN=Int(sr*0.01)
        var power=[Float]()
        for start in stride(from:0,to:n,by:strideN) {
            var v:Float=0
            for i in stride(from:start,to:min(n,start+strideN),by:4){v+=peak(i)}
            power.append(v)
        }
        let threshold=(power.max() ?? 1)*0.05
        var floor:Float=0
        var list=[Int]()
        for (i,v) in power.enumerated(){
            let p=max(0,(i-1)*strideN)
            if v>threshold && v>floor*1.75 && p-(list.last ?? -n)>Int(sr*0.078) && n-p>Int(sr*0.03) {list.append(p)}
            floor=floor*0.72+v*0.28
        }
        if list.count<3 {
            let count=min(64,max(1,Int(duration/0.16)))
            return (0...count).map{$0*n/count}
        }
        return list+[n]
    }
}
// Load the same two original impulse responses on every Mac. Share the
// immutable convolution kernel, never read files in the audio callback.
final class LocalRoom {
    let kernel:OpaquePointer
    private init(_ ir:OpaquePointer){kernel=ir}
    deinit{sprout_ir_free(kernel)}
    static let shared:LocalRoom? = {
        #if CHECK
        let roots=[URL(fileURLWithPath:FileManager.default.currentDirectoryPath)]
        #else
        let roots=[Bundle.main.resourceURL].compactMap{$0}
        #endif
        func response(_ rel:String)->Sample?{
            for url in roots.map({$0.appendingPathComponent(rel)}) {
                guard let f=try? AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false),
                    f.length>=9600, f.length<=312000, f.processingFormat.channelCount==2,
                    let pcm=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length)),
                    (try? f.read(into:pcm)) != nil, Int64(pcm.frameLength)==f.length, Bank.validPCM(pcm) else{continue}
                let clip=Bank.highQuality(Sample(data:pcm,name:rel))
                if clip.sr==48000{return clip}
            }
            return nil
        }
        guard let near=response("Near.wav"),
            let far=response("Far.wav") else{return nil}
        return withExtendedLifetime((near,far)){
            guard let ptr=sprout_ir_new(near.l,near.r,Int32(near.n),far.l,far.r,Int32(far.n)) else{return nil}
            return LocalRoom(ptr)
        }
    }()
}
final class Pool {
    let core=sprout_new()!
    var installedPhrase:PhraseTake?
    private(set) var hasRoom=false
    var peaks=[CGFloat](), ranges=[ClosedRange<Double>]()
    var kind:Kind = .auto
    var bpm=98.0
    var cycle:Int {self.get(12)}
    private(set) var speech:CookVoice?
    private(set) var voiceOnly=false
    private(set) var focusBand=0
    var sourceBar=16
    var sourceUnit=4
    var sourceFraction:String{"\(sourceBar/sourceUnit)/\(16/sourceUnit)"}
    var barSize:Int{max(4,get(31))}
    var takeSteps:Int{max(1,get(Int(TakeSteps)))}
    func setMeter(_ meter:BarChoice,live:Bool){
        sprout_meter(core,Int32(meter.code),live ? 1:0)
    }
    func setPattern(_ choices:[BarChoice],live:Bool){
        if choices.count==1 {setMeter(choices[0],live:live);return}
        var packed:UInt64=0
        for (index,choice) in choices.enumerated(){packed |= UInt64(choice.rawValue) << (6*index)}
        sprout_meter_sequence(core,packed,live ? 1:0)
    }
    // Use the filename only when its tempo also fits the recorded duration.
    static func namedTempo(_ file:String)->Double? {
        let pattern = #"(?<![0-9])([0-9]{2,3}(?:[.][0-9]+)?)[ _-]*bpm"#
        guard let regex=try? NSRegularExpression(pattern:pattern,options:.caseInsensitive),
              let match=regex.firstMatch(in:file,range:NSRange(file.startIndex...,in:file)),
              let range=Range(match.range(at:1),in:file),
              let tempo=Double(file[range]), (40...240).contains(tempo) else{return nil}
        return tempo
    }
    deinit{sprout_free(core)}
    init(_ files:[Sample], _ requested:Kind,recipe:CookRecipe?=nil,baseBar:Int=16,voice:CookVoice?=nil,secondary:Bool=false) {
        sprout_meter_book(core,BarChoice.book,Int32(BarChoice.book.count))
        sourceBar=baseBar
        // Voice-only input is playable even with a quiet or sustained donor.
        // Use the actual syllable boundaries as the fallback clip table.
        voiceOnly=files.isEmpty && voice != nil && recipe != nil
        let clips=voiceOnly ? [voice!.sample]:files
        guard let first=clips.first else{return}
        if first.catalogue,clips.count==1,recipe==nil,first.data.format.channelCount==2 {
            focusBand=Int(sprout_focus_analyze(core,first.l,first.r,Int32(first.n),first.sr))
        }
        let file=first.name.lowercased()
        let loops=files.count==1 && (first.native != nil || file.contains("loop") || file.contains("bpm") || file.contains("break"))
        let commonHits=files.allSatisfy{$0.duration<(files.count>1 ? 3.0:1.35)}
        kind=requested == .auto ? (loops ? .loop : (commonHits ? .hits : .field)) : requested
        var steps=16
        if kind == .loop,files.count==1,let grid=first.native {
            sourceBar=grid.stepsPerBar
            sourceUnit=16/grid.denominator
            steps=sourceBar*grid.bars
            bpm=grid.bpm
        }else if kind == .loop {
            while first.duration>Double(steps)*15/78 && steps<1024 {steps*=2}
            if let hint=Self.namedTempo(file) {
                let expected=first.duration*hint/15
                let noted=[3,5,6,7,8,9,11,13,15].first{file.range(of:"(?<![0-9])\($0)[_-]4(?![0-9])",options:.regularExpression) != nil}
                let eighths=[5,6,7,9,11,13,15].first{file.range(of:"(?<![0-9])\($0)[_-]8(?![0-9])",options:.regularExpression) != nil}
                let meter=eighths.map{$0*2} ?? ((noted ?? 4)*4)
                let rounded=Int((expected/Double(meter)).rounded())*meter
                if rounded>=meter && rounded<=1024 && abs(expected-Double(rounded))<0.25 {
                    sourceBar=meter;sourceUnit=eighths == nil ? 4:2
                    steps=rounded
                }
            }
            bpm=min(240,max(40,Double(steps)*15/first.duration))
        }
        let length=Double(clips.reduce(0){$0+$1.n})
        var base=0
        var points=[CGFloat](repeating:0,count:360)
        for s in clips {
            var cuts=s.split(kind,grid:steps)
            if voiceOnly,let recipe{
                cuts=recipe.hits.map{Int((Double($0.position)*Double(s.n)).rounded())}+[s.n]
            }
            // Align cut boundaries to the renderer for an uninterrupted
            // native-speed read. Keep the true final frame at the seam.
            if kind == .loop && s.sr==48000 {
                let speed=(bpm*10).rounded()/10
                let span=720000.0/speed
                if abs(span*Double(steps)-Double(s.n))<=2 {
                    for k in 1..<steps{cuts[k]=Int(ceil(Double(k)*span-1e-8))}
                }
            }
            for (a,b) in zip(cuts,cuts.dropFirst()) where b-a>=16 {
                if sprout_add(core,s.l+a,s.r+a,Int32(b-a),s.sr,0)==1{
                    ranges.append(Double(base+a)/length...Double(base+b)/length)
                }
            }
            for i in stride(from:0,to:s.n,by:max(1,s.n/50000)){
                let j=min(359,Int(Double(base+i)/length*360))
                points[j]=max(points[j],CGFloat(s.peak(i)))
            }
            base+=s.n
        }
        let high=max(0.001,points.max() ?? 1)
        peaks=points.map{sqrt($0/high)}
        set(11,kind == .loop ? 0:1)
        set(12,kind == .loop ? ranges.count : 16)
        if !secondary,let ir=LocalRoom.shared {hasRoom=sprout_room(core,ir.kernel)==1}
        Feel.install(core)
        if recipe != nil,let grid=first.native,grid.stepsPerBar==sourceBar {sourceUnit=16/grid.denominator}
        if sourceBar%4 != 0{sourceUnit=2}
        set(31,sourceBar)
        sprout_source_unit(core,Int32(sourceUnit))
        if let recipe {
            let times=recipe.hits.map{$0.position},velocities=recipe.hits.map{$0.level}
            guard recipe.valid && sprout_phrase(core,Int32(recipe.bars),Int32(times.count),times,velocities)==1 else{
                ranges=[];return
            }
            if let t=recipe.timing {
                guard sprout_timing(core,Int32(t.frames48),Int32(t.tempo10))==1 else{ranges=[];return}
                if let voice{
                    let clip=voice.sample
                    let ok=withExtendedLifetime(clip){sprout_speech(core,clip.l,clip.r,Int32(clip.n),clip.sr)}
                    guard ok==1 else{ranges=[];return}
                    speech=voice
                }
            }
        }
        sprout_prepare(core)
    }
    func set(_ k:Int,_ value:Int){
        if k==8{sprout_set_performance(core,UInt64(truncatingIfNeeded:value))}
        else{sprout_set(core,Int32(k),Int32(value))}
    }
    func get(_ k:Int)->Int{k==8 ? Int(sprout_performance(core)):Int(sprout_get(core,Int32(k)))}
}
struct Bank {
    var importGrid:NativeGrid?=nil
    var files=[Sample]()
    var skipped=0
    var paths=[String]()
    // Run only at import/export, never on the render thread. A single NaN
    // in a float WAV can otherwise propagate through a mixer or feedback loop.
    static func validPCM(_ pcm:AVAudioPCMBuffer)->Bool {
        guard pcm.frameLength>0, (8000...384000).contains(pcm.format.sampleRate),
              (1...2).contains(pcm.format.channelCount),!pcm.format.isInterleaved,
              let data=pcm.floatChannelData else{return false}
        for ch in 0..<Int(pcm.format.channelCount) {
            let samples=UnsafeBufferPointer(start:data[ch],count:Int(pcm.frameLength))
            if !samples.allSatisfy({$0.isFinite}) {return false}
        }
        return true
    }
    // Convert whole recordings once on the loader queue. The hardware and
    // capture engine both run at 48 kHz. No per-slice rate conversion at rest.
    static func highQuality(_ input:Sample)->Sample {
        if input.sr==48000{return input}
        let n=Int((input.duration*48000).rounded())
        guard n>15,n<=9_000_000,
              let outFormat=AVAudioFormat(standardFormatWithSampleRate:48000,channels:input.data.format.channelCount),
              let converter=AVAudioConverter(from:input.data.format,to:outFormat),
              let pcm=AVAudioPCMBuffer(pcmFormat:outFormat,frameCapacity:AVAudioFrameCount(n+1024)) else{return input}
        converter.sampleRateConverterQuality=AVAudioQuality.max.rawValue
        converter.sampleRateConverterAlgorithm=AVSampleRateConverterAlgorithm_Mastering
        var error:NSError?,sent=false
        let status=converter.convert(to:pcm,error:&error){_,state in
            if sent {state.pointee = .endOfStream;return nil}
            sent=true;state.pointee = .haveData;return input.data
        }
        guard error==nil,status != .error,abs(Int(pcm.frameLength)-n)<=3 else{return input}
        if Int(pcm.frameLength)>n{pcm.frameLength=AVAudioFrameCount(n)}
        return Sample(data:pcm,name:input.name,native:input.native)
    }
    // Smooth only a discontinuous loop seam and only in the final 0.7 ms.
    // The incoming transient and the rest of the decay remain untouched.
    static func cleanSeam(_ sample:Sample){
        let n=sample.n,k=min(34,n/8)
        guard k>1 else{return}
        for ch in 0..<Int(sample.data.format.channelCount){
            let data=sample.data.floatChannelData![ch]
            let jump=data[0]-data[n-1]
            if abs(jump)<0.025{continue}
            for frame in 0..<k{
                let u=Float(frame)/Float(k-1)
                data[n-k+frame]+=jump*u*u*(3-2*u)
            }
        }
    }
    // Do a static trim on the catalogue only, never on the musician's imports.
    static func trim(_ sample:Sample,limit:Float=3.2){
        var power=0.0,peak:Float=0
        for i in 0..<sample.n{
            let a=sample.l[i],b=sample.r[i]
            power+=Double(a*a+b*b)
            peak=max(peak,max(abs(a),abs(b)))
        }
        let rms=Float(sqrt(power/Double(2*sample.n)))
        if rms<0.0001 || !rms.isFinite{return}
        let gain=min(limit,min(0.81/max(peak,0.01),0.076/rms))
        let stereo=sample.data.format.channelCount>1
        for i in 0..<sample.n{
            sample.l[i]*=gain
            if stereo {sample.r[i]*=gain}
        }
    }
    static func read(_ urls:[URL],importGrid:NativeGrid?=nil)->Bank {
        var result=Bank(),budget=Int64(9_000_000)
        if let g=importGrid, urls.count != 1 || !g.importable {result.skipped=urls.count;return result}
        for u in urls.prefix(96) where u.isFileURL {
            let grant=u.startAccessingSecurityScopedResource()
            defer{if grant{u.stopAccessingSecurityScopedResource()}}
            if importGrid==nil,["ogg","caf"].contains(u.pathExtension),urls.count==1,let decoded=World.decodeLocal(u) {
                var clip=highQuality(decoded)
                clip.catalogue=World.lookup(u.path) != nil
                guard clip.n>=16, validPCM(clip.data) else{continue}
                if u.pathExtension=="caf"{cleanSeam(clip)}
                trim(clip)
                result.files.append(clip);result.paths.append(u.path)
                continue
            }
            func readPCM(_ url:URL)->AVAudioPCMBuffer?{
                guard let f=try? AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false),
                      f.length>15,f.length<=budget,(1...2).contains(f.processingFormat.channelCount),
                      (8000...384000).contains(f.processingFormat.sampleRate),
                      let pcm=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length)),
                      (try? f.read(into:pcm)) != nil,pcm.frameLength>=16,validPCM(pcm) else {return nil}
                if f.fileFormat.streamDescription.pointee.mFormatID==kAudioFormatLinearPCM,
                   Int64(pcm.frameLength) != f.length{return nil}
                return pcm
            }
            let local=importGrid==nil && u.path.contains("/NativeOdd/")
            guard let pcm=local ? (try? FieldBank.withPCM(u,seconds:44,readPCM)):readPCM(u) else{continue}
            var sample=Sample(data:pcm,name:u.lastPathComponent)
            if let g=importGrid {
                let expected=Double(g.bars*g.stepsPerBar)*15/g.bpm
                guard abs(sample.duration-expected)<=max(0.02,expected*0.036) else{continue}
                sample.native=g
                result.importGrid=g
            }else if let item=World.lookup(u.path),!item.preview,item.source != "Sprout · 剪辑" {
                sample.native=item.native
                sample=highQuality(sample)
                sample.catalogue=true
                if let grid=item.native {
                    let expected=Double(grid.stepsPerBar*grid.bars)*15/grid.bpm
                    guard abs(sample.duration-expected)<(u.pathExtension=="mp3" ? 0.12:0.012) else{continue}
                    let frames=Int((sample.sr*expected).rounded())
                    if sample.n>frames{sample.data.frameLength=AVAudioFrameCount(frames)}
                }
                cleanSeam(sample)
                trim(sample,limit:local ? 18:3.2)
            }
            result.files.append(sample)
            result.paths.append(u.path)
            budget-=Int64(pcm.frameLength)
        }
        result.skipped=urls.count-result.files.count
        return result
    }
}
// The pedal shares one state between the two engines, just like the AU.
// The two Hold switches use the physical engine slots. Keying is independent.
struct PedalBank:Codable,Equatable {
    static let names=["短切","半速","倒放","降采样","高八度","合唱","低八度","颤音"]
    // Keep the exact previous rows for non-destructive upgrades. One
    // changed parameter means a user edit, even in a factory position.
    static func legacyDefaults(_ slot:Int)->[Int]{
        var a=(0..<Int(PedalSlots)).map{Int(sprout_pedal_default(Int32($0)))}
        switch slot {
        case 0:
            // Shared Glitch / Freeze settings from the factory performance.
            a[0]=100;a[4]=457;a[5]=6;a[8] = -12;a[9]=30
            a[12]=107;a[13]=57;a[22]=1;a[24]=1;a[31]=52
        case 1:a[6]=1;a[12]=28;a[15]=57;a[4]=110
        case 2:a[26]=1;a[10]=1;a[11]=52;a[9]=73;a[4]=184
        case 3:a[16]=63;a[17]=1;a[13]=39;a[9]=41;a[4]=89
        case 4:a[12]=103;a[15]=71;a[4]=137
        case 5:a[14]=2;a[10]=0;a[9]=101;a[4]=217;a[30]=1
        case 6:a[12]=9;a[15]=43;a[10]=0;a[9]=87;a[22]=1;a[5]=2;a[30]=1
        case 7:a[26]=1;a[14]=0;a[16]=37;a[17]=2;a[22]=1;a[5]=5;a[27]=1
        default:break
        }
        return a
    }
    static func defaults(_ slot:Int)->[Int]{
        guard (1...7).contains(slot) else{return legacyDefaults(slot)}
        var a=legacyDefaults(-1)
        // Dynamics are tuned per voice with the original shared return gain.
        // Leave a direct transient while capture fills. Both channels hear
        // the colour section, including the two moving octave programs.
        a[8] = -56;a[22]=1;a[41]=0
        func set(_ mix:Int,_ balance:Int,_ sustain:Int,_ octave:Int,_ tone:Int,_ eq:Int,_ gain:Int){
            a[0]=mix;a[1]=balance;a[9]=sustain;a[12]=octave;a[13]=tone;a[15]=eq;a[25]=gain
        }
        switch slot {
        case 1: // Short half-speed repeat, warm lower octave.
            set(67,48,125,29,88,57,-2)
            a[4]=96;a[6]=1;a[22]=0
        case 2: // Reverse sixteenths, pitch rises and falls on both returns.
            set(70,54,115,102,70,64,-5)
            a[10]=1;a[11]=121;a[14]=2;a[16]=30;a[17]=0;a[26]=1
            a[37]=1;a[38]=1;a[40]=68;a[41]=1
        case 3: // Move the sample reduction instead of muting random hits.
            set(65,55,106,60,41,59,-6)
            a[16]=28;a[17]=0;a[18]=14;a[36]=1;a[38]=1;a[40]=66;a[41]=1
        case 4: // Shimmer above triplet cuts.
            set(67,52,126,122,82,64,-3)
            a[5]=7;a[14]=2;a[16]=28
        case 5: // Wide chorus, with the sustain breathing in time.
            set(67,53,127,68,64,62,-5)
            a[5]=7;a[11]=120;a[14]=2;a[17]=0;a[29]=1;a[31]=94
        case 6: // Centre the low octave and tame sustained bass separately.
            set(68,47,127,4,91,51,-4)
            a[27]=0;a[44] = -1
        default: // Moving pitch and drive, short playback errors.
            set(67,54,118,13,107,62,-3)
            a[14]=0;a[16]=92;a[36]=1;a[37]=1;a[38]=1;a[39]=1;a[40]=96;a[41]=1
        }
        return a
    }
    static func refreshFactory(_ row:inout [[Int]]){
        for i in 1...7 where row.indices.contains(i) && row[i]==legacyDefaults(i){
            row[i]=defaults(i)
        }
    }
    var revisedVoices:Bool?=true
    static let ranges:[ClosedRange<Int>]=[
        0...100,0...100,0...1,0...1,64...1037,0...8,0...1,20...500,(-60)...(-12),0...127,
        0...2,0...127,0...127,0...127,0...2,0...127,0...127,0...2,0...127,0...2,0...2,0...2,
        0...1,20...300,0...1,(-36)...6,0...1,0...1,
        0...1,0...1,0...1,0...127,0...1,0...1,0...1,0...1,0...1,0...1,0...1,0...1,0...127,0...1,
        0...1,(-36)...12,(-36)...0]
    var slot=0
    // Working copies only. Empty user positions in FXBank cannot be recalled.
    var voices=FXBank.slots.map{PedalBank.defaults($0)}
    var expanded:PedalBank {
        var copy=self
        if copy.revisedVoices != true{
            Self.refreshFactory(&copy.voices)
            copy.revisedVoices=true
        }
        while copy.voices.count < FXBank.slots.count {copy.voices.append(Self.defaults(copy.voices.count))}
        return copy
    }
    var active:[Int]{voices[slot]}
    var valid:Bool{
        voices.indices.contains(slot) && [6,8,FXBank.slots.count].contains(voices.count) && voices.allSatisfy{ vals in
            vals.count==45 && vals.indices.allSatisfy{Self.ranges[$0].contains(vals[$0])}
        }
    }
}
func validPerformance(_ seed:Int)->Bool {
    seed >= 0 && (UInt64(seed) & ~UInt64(PerformanceMask)) == 0
}
// Lane controls stay with A or B, even when their files trade places.
// Absent in older sessions and neutral factory slots.
struct TonePoint: Codable, Equatable {
    var hz: Int
    var gain: Int = 0    // dB × 10
    var width: Int = 100 // Q × 100
    var q: Double { Double(width)/100 }
    var db: Double { Double(gain)/10 }
    static let neutral = [TonePoint(hz:80), TonePoint(hz:750), TonePoint(hz:6800)]
    static let ranges = [25...320,180...3800,1800...18500]
    static let names = ["低","中","高"]
    var label: String {
        let f = hz >= 1000 ? String(format:"%.2f kHz", Double(hz)/1000) : "\(hz) Hz"
        return f + String(format:"   %+.1f dB   Q %.2f", db, q)
    }
}
struct DeckFilter: Codable, Equatable {
    var lowCut: Int = 0     // HP, 0 = off
    var highCut: Int = 0    // LP, 0 = off
    var q: Int = 15
    // Optional additions keep 0.4.64's two-value snapshots readable.
    var bands: [TonePoint]? = nil
    var deboom: Int? = nil
    var nodes: [TonePoint] {
        get { bands ?? TonePoint.neutral }
        set { bands = newValue == TonePoint.neutral ? nil : newValue }
    }
    var boom: Int {
        get { deboom ?? 0 }
        set { deboom = newValue == 0 ? nil : newValue }
    }
    var valid: Bool {
        guard (0...1000).contains(lowCut), (0...1000).contains(highCut), (0...100).contains(q), (0...100).contains(boom),
              nodes.count == 3 else {return false}
        for (i,n) in nodes.enumerated() {
            guard TonePoint.ranges[i].contains(n.hz), (-120...120).contains(n.gain),
                  (30...1000).contains(n.width) else {return false}
            if i>0 && Double(nodes[i-1].hz)*1.7 > Double(n.hz) {return false}
        }
        return true
    }
    var hasEQ: Bool { nodes.contains { $0.gain != 0 } }
    var active: Bool { lowCut != 0 || highCut != 0 || boom > 0 || hasEQ }
    var summary: String {
        var parts = [String]()
        if hasEQ { parts.append("三段 EQ") }
        if lowCut != 0 { parts.append("低切 "+lowLabel) }
        if highCut != 0 { parts.append("高切 "+highLabel) }
        if boom > 0 { parts.append("底鼓消嗡 \(boom)") }
        return parts.isEmpty ? "直通" : parts.joined(separator:" · ")
    }
    var stored: DeckFilter? { self == DeckFilter() ? nil : self }
    var resonance: Double { Double(sprout_dj_q(Int32(q))) }
    private func cutoffText(_ amount:Int) -> String {
        guard amount != 0 else{return "关"}
        let f=Double(sprout_dj_hz(Int32(amount)))
        return f >= 1000 ? String(format:"%.2f kHz",f/1000) : String(format:"%.0f Hz",f)
    }
    var lowLabel:String {cutoffText(lowCut)}
    var highLabel:String {cutoffText(-highCut)}

    // Log positions correspond to the same 20 Hz ... 20 kHz scale as the EQ.
    static let lowSpan=log10(700.0)/3, highSpan=log10(500.0)/3
    var leftEdge:Double {Double(lowCut)*Self.lowSpan/1000}
    var rightEdge:Double {1-Double(highCut)*Self.highSpan/1000}
    enum Grip {case low, high, band, width}
    // Keep a small separation so that either handle stays reachable. Moving
    // one cut never writes the other. Dragging the band preserves its width.
    func moved(_ grip:Grip, by dx:Double) -> DeckFilter {
        var v=self
        let l=leftEdge,r=rightEdge,gap=0.038
        func low(_ x:Double)->Int {Int((max(0,min(1,x/Self.lowSpan))*1000).rounded())}
        func high(_ x:Double)->Int {Int((max(0,min(1,(1-x)/Self.highSpan))*1000).rounded())}
        switch grip {
        case .low: v.lowCut=low(min(r-gap,l+dx))
        case .high: v.highCut=high(max(l+gap,r+dx))
        case .band:
            if lowCut==0 && highCut==0 {
                return moved(dx>=0 ? .low:.high,by:dx)
            }
            let lower=max(-l,1-Self.highSpan-r)
            let upper=min(1-r,Self.lowSpan-l)
            let shift=min(upper,max(lower,dx))
            v.lowCut=low(l+shift);v.highCut=high(r+shift)
        case .width:
            let d=min(dx,(r-l-gap)/2)
            v.lowCut=low(l+d);v.highCut=high(r-d)
        }
        return v
    }
}

// 0.4.64–66 used a signed DJ control. Decode it without changing the
// cutoff, Q, three EQ nodes or de-boom. Save both edges independently.
extension DeckFilter {
    private enum OldKey:String,CodingKey {case sweep}
    init(from decoder:Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        if c.contains(.lowCut) || c.contains(.highCut) {
            lowCut=try c.decode(Int.self,forKey:.lowCut)
            highCut=try c.decode(Int.self,forKey:.highCut)
        } else {
            let old=try decoder.container(keyedBy:OldKey.self)
            let sweep=try old.decode(Int.self,forKey:.sweep)
            guard (-1000...1000).contains(sweep) else {
                throw DecodingError.dataCorruptedError(forKey:.sweep,in:old,debugDescription:"Invalid filter sweep")
            }
            lowCut=max(0,sweep);highCut=max(0,-sweep)
        }
        q=try c.decode(Int.self,forKey:.q)
        bands=try c.decodeIfPresent([TonePoint].self,forKey:.bands)
        deboom=try c.decodeIfPresent(Int.self,forKey:.deboom)
    }
}
// Stable IDs preserve sessions and projects from 0.5.23.
// Timing uses a separate integer grid so 1.25x needs no rounding.
enum DeckSpeed:Int,CaseIterable,Codable {
    case half=12,threeQuarter=8,normal=6,oneAndQuarter=5,oneAndHalf=4,double=3
    var ticks:Int {
        switch self {
        case .half:return 60
        case .threeQuarter:return 40
        case .normal:return Int(DeckNormalTicks)
        case .oneAndQuarter:return 24
        case .oneAndHalf:return 20
        case .double:return 15
        }
    }
    init?(ticks:Int){
        guard let value=Self.allCases.first(where:{$0.ticks==ticks}) else{return nil}
        self=value
    }
    var factor:Double{Double(DeckNormalTicks)/Double(ticks)}
    var label:String {
        switch self {
        case .half:return "x0.5"
        case .threeQuarter:return "x0.75"
        case .normal:return "x1"
        case .oneAndQuarter:return "x1.25"
        case .oneAndHalf:return "x1.5"
        case .double:return "x2"
        }
    }
    var stored:DeckSpeed?{self == .normal ? nil:self}
}
struct Memory:Codable {
    var seed:Int
    var controls:[Double]
    var bpm:Double
    var feel:String?
    var pitch:Double?
    var tape:Bool?
    var scatterMode:Int?
    var otherKit:Bool?
    var pedal:PedalBank?
    var room2016:Int?
    var meter:BarChoice?
    var sound:CookSound?
    var pitchLinked:Bool?=nil
    var meterLinked:Bool?=nil
    var patternLinked:Bool?=nil
    var glue:Int?=nil
    var workingFX:FXState?=nil
    var sequence:[BarChoice]?=nil
    var standby:[BarChoice]?=nil
    var dj:DeckFilter?=nil
    var speed:DeckSpeed?=nil
    var valid:Bool {
        (dj?.valid ?? true) &&
        BarChoice.validPattern(sequence ?? [meter ?? .recorded]) && BarChoice.validStandby(standby) &&
        validPerformance(seed) && controls.count==4 &&
        controls.allSatisfy{(0...100).contains($0)} && (40...240).contains(bpm) &&
        (-12...12).contains(pitch ?? 0) &&
        Player.scatterNames.indices.contains(scatterMode ?? 0) && (pedal?.valid ?? true) && (0...100).contains(room2016 ?? 0) && (0...100).contains(glue ?? 0) && (workingFX?.valid ?? true)
    }
}
enum TriggerMode:String,Codable,CaseIterable {case follow,momentary,toggle}

struct Session:Codable {
    var paths:[String], lengths:[Int]
    var kind:Int
    var current:Memory
    var locked:Bool
    var saved:Memory?
    var volume:Double
    var lockTempo:Bool?
    var cooked:CookRecipe?
    var voicePath:String?
    var regionID:String?
    var quick:QuickSettings?
    var duet:SavedUnison?=nil
    var trackLevel:Double?=nil
    var unmuteLevel:Double?=nil
    var second:TrackRecord?=nil
    var selectedB:Bool?=nil
    var toggleFX:Bool?=nil
    // Sparse, by pad ID. Unknown future policies should not block session recovery.
    var triggerOverrides:[Int:String]?=nil
    var downbeats:[String:Int]?=nil
    var unfocused:Set<String>?=nil
    var projectAudio:String?=nil
    var selectionID:UUID?=nil
    var projectMix:ProjectCookMix?=nil
    var phraseSettings:PhraseSettings?=nil
    var importGrid:NativeGrid?=nil

    var valid:Bool {
        (1...96).contains(paths.count) && lengths.count==paths.count &&
        lengths.allSatisfy{$0>=16} && Kind(rawValue:kind) != nil &&
        current.valid && (saved?.valid ?? true) && (0...100).contains(volume)
    }
    func matches(_ bank:Bank)->Bool {
        valid && bank.skipped==0 && bank.files.map{$0.n}==lengths
    }
}
// Only the four small marks observe this object. A device update inside
// a sixteenth must not invalidate the deck, both waveforms or the inspector.
final class TurnClock: ObservableObject {
    struct Reading: Equatable {
        var number=0
        var fraction=0.0
        var previous=0.0
    }
    // Keep sample-accurate position for the transport. Only a change of
    // square or its brief fade needs to invalidate the indicator.
    let objectWillChange=ObservableObjectPublisher()
    private(set) var reading=Reading(){
        willSet {
            if reading.number != newValue.number || reading.previous != newValue.previous {
                objectWillChange.send()
            }
        }
    }
    private var handoff:Int64?
    func clear(){
        handoff=nil
        if reading.number != 0 {reading=Reading()}
    }
    func follow(_ point:SproutCursor, at frame:Int64){
        let turn=Int(point.turn)
        guard turn>0,point.turnLength>0,point.stepFrames>0,frame>=point.frame else{clear();return}
        // The queued next loop can already be ready. Never light it until
        // its first audible frame, or move while the device clock is stalled.
        let offset=min(1,Double(frame-point.frame)/point.stepFrames)
        let fraction=(Double(point.turnStep)+offset)/Double(point.turnLength)
        if turn != reading.number {
            let adjacent=reading.number>0 && turn==reading.number%4+1
            handoff=adjacent && point.turnStep==0 ? point.frame : nil
        }
        var previous=0.0
        if let start=handoff{
            let t=min(1,max(0,Double(frame-start)/4800)) // 100 ms at 48 kHz
            previous=1-t*t*(3-2*t)
            if t==1 {handoff=nil}
        }
        let next=Reading(number:turn,fraction:fraction,previous:previous)
        if reading != next {reading=next}
    }
}

final class Player:ObservableObject {
    // Only the leader owns a device, performance effects and recording.
    weak var leader:Player?
    var secondPlayer:Player?
    var trackUpdates:AnyCancellable?
    @Published var editB=false
    static let triggerPads=[6,10,2,4,9,5,8,11]
    @Published private var triggerOverrides=[Int:TriggerMode]()
    @Published var toggleFX=false {
        didSet{
            guard oldValue != toggleFX else{return}
            for pad in Self.triggerPads where triggerMode(pad) == .follow {releasePad(pad)}
        }
    }
    func triggerMode(_ pad:Int)->TriggerMode{triggerOverrides[pad] ?? .follow}
    func isToggle(_ pad:Int)->Bool{
        switch triggerMode(pad){
        case .follow:return toggleFX
        case .momentary:return false
        case .toggle:return true
        }
    }
    func setTriggerMode(_ pad:Int,_ mode:TriggerMode){
        guard Self.triggerPads.contains(pad),mode != triggerMode(pad) else{return}
        let wasToggle=isToggle(pad)
        triggerOverrides[pad]=mode == .follow ? nil:mode
        if wasToggle != isToggle(pad){releasePad(pad)}
        #if !CHECK
        scheduleToneWrite()
        #endif
    }
    @Published var pitchLinked=true {
        didSet{
            guard leader==nil else{return}
            sprout_pitch_link(pool.core,pitchLinked ? 1:0)
            if pitchLinked{secondPlayer?.pitch=pitch}
        }
    }
    @Published var meterLinked=true {
        didSet{if leader==nil && !restoringLinks{syncTrackMeter()}}
    }
    @Published var patternLinked=false {
        didSet{
            guard leader==nil,!restoringLinks else{return}
            // Keep the only running sequence, even when B owns it. A wins
            // a tie. Restoring a saved performance never adopts a live draft.
            if patternLinked && !oldValue && !patternEnabled,
               let b=secondPlayer,b.ready,b.patternEnabled {
                setMeterPattern(b.meterPattern)
            }else{syncTrackMeter()}
        }
    }
    private var restoringLinks=false
    func restoreMeterLinks(fixed:Bool,pattern:Bool){
        restoringLinks=true
        meterLinked=fixed
        patternLinked=pattern
        restoringLinks=false
        syncTrackMeter()
    }
    @Published var showDJ = false
    @Published var dj = DeckFilter() { didSet { sendDJ() } }
    func sendDJ() {
        let v = dj.valid ? dj : DeckFilter()
        sprout_dj_dual(pool.core, Int32(v.lowCut), Int32(v.highCut), Int32(v.q))
        for (i,b) in v.nodes.enumerated() {
            sprout_eq_set(pool.core, Int32(i), Int32(b.hz), Int32(b.gain), Int32(b.width))
        }
        sprout_boom_set(pool.core, Int32(v.boom))
    }
    // The return level belongs to this track. Starting a drag at 75
    // and ending at zero must remember 75, not the last slider step.
    private var faderOrigin:Double?
    private var returnLevel=100.0
    var unmuteLevel:Double? {trackGain==0 ? returnLevel:nil}
    @Published var trackGain=100.0 {
        didSet {
            if trackGain==0 && oldValue>0 {returnLevel=faderOrigin ?? oldValue}
            sendGain()
        }
    }
    func trackFaderEditing(_ active:Bool){
        faderOrigin=active && trackGain>0 ? trackGain:nil
    }
    func toggleTrackMute(){
        faderOrigin=nil
        trackGain=trackGain>0 ? 0:returnLevel
    }
    func restoreTrackGain(_ gain:Double,unmute:Double?){
        faderOrigin=nil
        trackGain=(0...100).contains(gain) ? gain:100
        returnLevel=unmute.flatMap{(1...100).contains($0) ? $0:nil} ?? 100
    }
    @Published var inspector=0
    // These are view state only. Never store guide progress in a performance.
    @Published var guideStep=0
    @Published var guidePaused=false
    var guideReturn=0
    @Published var cookPage:CookPage = .small
    var cookUnisonPage:Bool {
        get { cookPage == .unison }
        set { cookPage = newValue ? .unison:.small }
    }
    @Published var phraseLoop:PhraseTake?
    @Published var phraseSettings=PhraseSettings() {
        didSet { sendPhraseControls() }
    }
    @Published var phraseCapturing=false {
        didSet { if oldValue != phraseCapturing { sendPhraseControls() } }
    }
    @Published var phrasePending=false
    let phraseHead=PhraseSourceHead()
    @Published var materialSpread=0 {
        didSet{sendSpread()}
    }
    func sendSpread(){
        sprout_material_spread(pool.core,Int32(materialSpread))
    }
    @Published var materialVariation=0 {
        didSet{sprout_material_variation(pool.core,Int32(materialVariation))}
    }
    @Published var grooveStyle=1 {
        didSet{sprout_material_style(pool.core,Int32(grooveStyle))}
    }
    @Published var materialDensity=100 {
        didSet{sprout_material_density(pool.core,Int32(materialDensity))}
    }
    @Published var voiceRoles=[0,0,0,0]
    @Published var voiceRole = -1
    @Published var longSounding=false
    @Published var pool=Pool([], .auto)
    @Published var bank=Bank()
    @Published var mode:Kind = .auto
    @Published var values=[78.0,45.0,34.0,12.0] {didSet{update()}}
    // Momentary rates have independent keyboard and pointer owners.
    // Only the permanent rate is ever copied to Q/R, sessions or projects.
    static let speedPointer=UInt16.max
    @Published private(set) var speedHolds:[(key:UInt16,rate:DeckSpeed)]=[]
    var speedTarget:DeckSpeed{speedHolds.last?.rate ?? speed}
    var speedBorrowed:Bool{!speedHolds.isEmpty || (playing && cursor?.borrowed==1)}
    private func sendHeldSpeed(){
        sprout_deck_hold(pool.core,Int32(speedHolds.last?.rate.ticks ?? 0))
    }
    @discardableResult func holdSpeed(_ rate:DeckSpeed,key:UInt16)->Bool{
        let root=leader ?? self
        guard ready,playing,!busy,root.canEditSpeed,!freeCook,!meterPending,
              !speedPending || speedBorrowed else{return false}
        if speedHolds.contains(where:{$0.key==key}){return true}
        speedHolds.append((key,rate));sendHeldSpeed()
        return true
    }
    @discardableResult func releaseSpeed(_ key:UInt16)->Bool{
        guard let i=speedHolds.firstIndex(where:{$0.key==key}) else{return false}
        speedHolds.remove(at:i);sendHeldSpeed();return true
    }
    func cancelSpeedHolds(){
        if !speedHolds.isEmpty{speedHolds.removeAll();sendHeldSpeed()}
        secondPlayer?.cancelSpeedHolds()
    }
    @discardableResult func speedKey(_ code:UInt16,_ down:Bool)->Bool{
        if !down{return releaseSpeed(code) || secondPlayer?.releaseSpeed(code)==true}
        guard let index=FXDigit.codes[code],index<DeckSpeed.allCases.count,
              let lane=editB ? secondPlayer:self else{return false}
        return lane.holdSpeed(DeckSpeed.allCases[index],key:code)
    }
    @Published var speed:DeckSpeed = .normal {
        didSet {
            if !speedHolds.isEmpty{speedHolds.removeAll();sendHeldSpeed()}
            sprout_deck_ticks(pool.core,Int32(speed.ticks))
        }
    }
    var activeSpeed:DeckSpeed {
        if freeCook{return .normal}
        if playing,let point=cursor,let actual=DeckSpeed(ticks:Int(point.ticks)){return actual}
        return speed
    }
    var speedPending:Bool{playing && !freeCook && speedTarget != activeSpeed}
    var deckBPM:Double{bpm*activeSpeed.factor}
    var canEditSpeed:Bool{!busy && cooking == .idle && !dubArmed && !recordWaiting && !phraseCapturing}
    func setSpeed(_ value:DeckSpeed){
        let master=leader ?? self
        guard ready,!busy,master.canEditSpeed,!freeCook,speed != value else{return}
        speed=value
        #if !CHECK
        master.scheduleToneWrite()
        #endif
    }
    private(set) var substepFrames=0.0
    private(set) var substepTicks=0
    var stepFrames:Double {cursor?.stepFrames ?? 720000.0/deckBPM}
    @Published var bpm=98.0 {didSet{update();secondPlayer?.bpm=bpm}}
    @Published var pitch=0.0 {didSet{pool.set(39,Int((pitch*10).rounded()));if pitchLinked{secondPlayer?.pitch=pitch}}}
    @Published var tape=false {didSet{pool.set(40,tape ? 1:0);secondPlayer?.tape=tape}}
    @Published private(set) var meterPattern:[BarChoice] = [.recorded]
    // The transport sees only its requested plan. Editing the inactive
    // list cannot change a running grid, invalidate a take, or switch it on.
    @Published private(set) var patternDraft=BarChoice.initialSequence
    @Published private(set) var fixedMeter:BarChoice = .recorded
    var patternEnabled:Bool{meterPattern.count>1}
    var standbySequence:[BarChoice]?{
        !patternEnabled && patternDraft != BarChoice.initialSequence ? patternDraft:nil
    }
    var meter:BarChoice {
        get {meterPattern[0]}
        set {setMeterPattern([newValue])}
    }
    // Changing the underlying signature is independent of the alternating
    // switch. With the switch on this edits only the future return meter.
    func setFixedMeter(_ choice:BarChoice){
        if let leader,leader.meterLinked{leader.setFixedMeter(choice);return}
        guard ready,!busy,fixedMeter != choice else{return}
        if patternEnabled{fixedMeter=choice;syncTrackMeter()}
        else{setMeterPattern([choice])}
        (leader ?? self).scheduleToneWrite()
    }
    func setPatternEnabled(_ enabled:Bool){
        if let leader,leader.patternLinked{leader.setPatternEnabled(enabled);return}
        guard ready,!busy,enabled != patternEnabled else{return}
        setMeterPattern(enabled ? patternDraft:[fixedMeter])
        (leader ?? self).scheduleToneWrite()
    }
    func savePatternDraft(_ choices:[BarChoice]){
        if let leader,leader.patternLinked{leader.savePatternDraft(choices);return}
        guard ready,!busy,choices.count>1,BarChoice.validPattern(choices),patternDraft != choices else{return}
        if patternEnabled{setMeterPattern(choices)}
        else{patternDraft=choices;syncTrackMeter()}
        (leader ?? self).scheduleToneWrite()
    }
    // Older sessions already stored the first signature in meter. It
    // becomes the fallback for a sequence that predates the on/off switch.
    func restoreMeter(_ fixed:BarChoice,sequence:[BarChoice]?,standby:[BarChoice]?){
        guard BarChoice.validPattern(sequence ?? [fixed]),BarChoice.validStandby(standby) else{return}
        let choices=sequence ?? [fixed]
        let draft=choices.count>1 ? choices:(standby ?? BarChoice.initialSequence)
        if fixedMeter != fixed{fixedMeter=fixed}
        if patternDraft != draft{patternDraft=draft}
        if meterPattern != choices{setMeterPattern(choices)}
        else{syncTrackMeter()}
    }
    func setMeterPattern(_ choices:[BarChoice]){
        guard BarChoice.validPattern(choices) else{return}
        if choices.count==1{if fixedMeter != choices[0]{fixedMeter=choices[0]}}
        else if patternDraft != choices{patternDraft=choices}
        meterPattern=choices
        pool.setPattern(choices,live:playing)
        syncTrackMeter()
        if !playing{hasCapture=sprout_saved_frames(pool.core)>0}
    }
    // Use the step reaching the output, never a mix of the new render
    // bar and a previous UI pulse. Offline tests have no audio device.
    private(set) var cursor:SproutCursor?
    // Use the same sample position as the bar lights. The absolute tick
    // keeps quarter notes steady through odd-eighth and mixed bar wraps.
    @Published private(set) var stepAttack=false
    var bpmFlash:Bool {
        let source=gridLeader
        guard playing,!freeCook,let cursor=source.cursor,cursor.ticks>0 else{return false}
        let grid=cursor.stepFrames/Double(cursor.ticks)
        let position=Double(cursor.gridTick%120)*grid+source.substepFrames
        return position.truncatingRemainder(dividingBy:120*grid)<min(4320,30*grid)
    }
    // A+B takes the leader's bar lines. Only the B-only route follows
    // the second lane's independent meter, never the waveform selection.
    var unisonMeterSource:Player{
        if route(.unison) == .b,let b=secondPlayer,b.ready{return b}
        return self
    }
    var unisonLane:String{unisonMeterSource === self ? "A":"B"}
    var unisonStartLabel:String{unisonLane+(unisonMeterSource.freeCook ? " 轨下一轮":" 轨下一小节第一拍")}
    var recordingMeterSource:Player{dubArmed || phraseCapturing ? self:unisonMeterSource}
    // The renderer can already be past the downbeat while the output queue
    // is still playing the previous bar, or even a previous U press.
    private func currentUnison(_ point:SproutCursor)->Bool{
        playing && unisonEnabled && !unisonPending && point.unisonStep>=0 &&
            point.unisonToken==sprout_unison_token(pool.core)
    }
    var unisonWaiting:Bool{playing && unisonEnabled && unisonScoreStep==nil}
    // U can enter after playback has started and span several loops of A.
    // Read the actual scheduled U step at the device's presented position.
    var unisonScoreStep:Int?{
        guard let point=unisonMeterSource.cursor,currentUnison(point) else{return nil}
        return Int(point.unisonStep)
    }
    // Only the score strip observes fractional ticks. Do not redraw
    // both decks for every subdivision inside a triplet.
    let scoreClock=PhraseHead()
    let scoreLayout=RhythmScore.Cache()
    var unisonScoreBar:Int{
        guard unisonScoreStep != nil,let point=unisonMeterSource.cursor,point.unisonBar>0 else{return unisonMeterSource.displayBarSize}
        return Int(point.unisonBar)
    }
    var displayBarSize:Int{cursor.map{Int($0.bar)} ?? pool.barSize}
    let turnClock=TurnClock()
    var displayTurn:Int{playing && !held ? turnClock.reading.number:0}
    var displayCycle:Int{cursor.map{Int($0.cycle)} ?? pool.cycle}
    var displayOrigin:Int{Int(cursor?.origin ?? sprout_active_origin(pool.core))}
    var displaySource:Int{Int(cursor?.source ?? -1)}
    var displaySourceBarOffset:Int{Int(cursor?.barOffset ?? 0)}
    var mixedActive:Bool{cursor.map{$0.count>1} ?? (sprout_meter_position(pool.core)>=0)}
    var barInPattern:Int{cursor.map{Int($0.position)} ?? max(0,Int(sprout_meter_position(pool.core)))}
    var displayCount:Int{Int(cursor?.count ?? sprout_meter_count(pool.core))}
    var displayAccents:UInt64{
        if var step=cursor{return sprout_cursor_accents(pool.core,&step)}
        return sprout_accent_marks(pool.core,playing ? 0:1)
    }
    private var unfocused=Set<String>()
    @Published private(set) var focusOn=true
    private var focusKey:String? {
        guard pool.focusBand != 0,bank.files.count==1 else{return nil}
        return portablePaths.first
    }
    func restoreFocus(){
        guard let key=focusKey else{return}
        focusOn = !(leader ?? self).unfocused.contains(key)
        sprout_focus_enable(pool.core,focusOn ? 1:0)
    }
    func setFocus(_ enabled:Bool){
        guard let key=focusKey,!busy else{return}
        let root=leader ?? self
        if enabled {root.unfocused.remove(key)} else {root.unfocused.insert(key)}
        restoreFocus()
        let other=leader ?? secondPlayer
        if let other,other.focusKey==key{other.restoreFocus()}
        root.scheduleToneWrite()
    }
    private var downbeats=[String:Int]()
    @Published private(set) var beatOrigin=0
    var canAlignBeat:Bool{isLoop && !cookActive && ready && bank.files.count==1 && pool.ranges.count>1}
    var originPending:Bool{canAlignBeat && beatOrigin != displayOrigin}
    private var alignmentKey:String?{
        guard canAlignBeat,let path=portablePaths.first else{return nil}
        return path+"|"+String(bank.files[0].n)+"|"+String(pool.ranges.count)
    }
    func restoreOrigin(){
        let stored=alignmentKey.flatMap{(leader ?? self).downbeats[$0]} ?? 0
        beatOrigin=pool.ranges.indices.contains(stored) ? stored:0
        sprout_set_origin(pool.core,Int32(beatOrigin),playing ? 1:0)
    }
    // Only the waveform toggles. The cut panel's arrows and explicit reset
    // are absolute edits. A pending change can be cancelled before it sounds.
    func tapBeatOrigin(_ index:Int){
        guard canAlignBeat,pool.ranges.indices.contains(index) else{return}
        let target=index == beatOrigin ? (originPending ? displayOrigin:0):index
        if beatOrigin != target{setBeatOrigin(target)}
    }
    func setBeatOrigin(_ n:Int){
        let root=leader ?? self
        guard root.canSwitch,!busy,let key=alignmentKey else{return}
        let count=pool.ranges.count
        let at=(n%count+count)%count
        if at==0{root.downbeats.removeValue(forKey:key)}
        else{root.downbeats[key]=at}
        restoreOrigin()
        let other=leader ?? secondPlayer
        if let other,other.alignmentKey==key{other.restoreOrigin()}
        root.scheduleToneWrite()
    }
    var gridBeats:Int{mixedActive ? activeMeter.beats:meter == .recorded ? pool.sourceBar/pool.sourceUnit:meter.beats}
    var meterText:String{activeMeter == .recorded ? pool.sourceFraction:activeMeter.fraction}
    var activeUnit:Int{activeMeter == .recorded ? pool.sourceUnit:activeMeter.unit}
    var meterPending:Bool{
        guard playing else{return false}
        if let cursor{return sprout_cursor_pending(pool.core,cursor.plan) != 0}
        return sprout_meter_pending(pool.core) != 0
    }
    var activeMeter:BarChoice{
        let code=cursor.map{Int($0.signature)} ?? pool.get(Int(MeterActive))
        return BarChoice.byCode[code] ?? .recorded
    }
    @Published var cooking:CookStage = .idle
    @Published var recordWaiting=false
    var recordGate:RecordGate?
    var recordingUnit=4
    // Shared by the three record pages, never recalled by a project or on launch.
    @Published var inputMonitor=0
    var previousInputMonitor=35
    @Published var monitorPeak=0.0
    @Published var monitorPending=false
    @Published var monitorReturn=false
    var inputPreview:StandbyInput?
    var monitorGeneration=0
    @Published var cookLevel:Float=0
    @Published var cookElapsed=0.0
    @Published var detectedChannel=0
    // Gain belongs to the current physical input, never to the project.
    @Published private(set) var inputGainDB=0
    var inputChannelTitle:String{"输入 \(cookChannel)" + (inputGainDB==0 ? "":" +\(inputGainDB)")}
    var canSetInputGain:Bool{
        cooking == .idle && capture == nil && !dubArmed && !followPending && !recordWaiting
    }
    func setInputGainDB(_ value:Int){
        guard canSetInputGain,CookInputLevel.gainSteps.contains(value),value != inputGainDB else{return}
        inputGainDB=value
        updateInputMonitor()
    }
    // Old sessions used 0 for automatic routing. Normalize before publishing
    // the choice, so preview, phrase, U and overdub always open the same input.
    @Published private var selectedInput=1
    var cookChannel:Int {
        get{selectedInput}
        set{
            let channel=min(QuickSettings.maxInput,max(1,newValue))
            guard selectedInput != channel else{return}
            selectedInput=channel
            inputGainDB=0
            stopInputPreview()
            if followAmount>0{setFollow(0,discard:true);notice="输入通道已切换，点「叠录」可继续录音。"}
        }
    }
    @Published var followAmount=0
    @Published var followListening=false
    @Published var followPending=false
    @Published var followLevel=0.0
    @Published var followHits=0
    @Published var dubArmed=false
    @Published var dubProgress=0.0
    @Published var unisonFollow=100 {
        didSet{sprout_unison_follow(pool.core,Int32(unisonFollow))}
    }
    @Published var unison:UnisonTrack?
    @Published var unisonEnabled=false
    @Published var unisonPending=false
    @Published var unisonSound:CookSound = .both
    var hasBlendSource:Bool{dubLayers>0 || unison != nil || phraseLoop != nil}
    var unisonClock=TakeClock(bar:16,step:15/96.0,phase:0)
    static let groupSize=4
    static let dubNames=["主打","点缀"]
    static let dubCapacity=groupSize*dubNames.count
    @Published var dubLayers=0
    @Published var dubCounts=[0,0]
    @Published var dubTarget=0
    @Published var dubSlot:Int?
    @Published var dubMasks=[0,0]
    @Published var dubRestoreMasks=[0,0]
    @Published var dryDubSlots=0
    @Published var auditionAddress:Int?
    let dubAudition=DubAudition()
    @Published var lastDubSlot = -1
    @Published var dubRestorable=false
    @Published var dubLevels=[100,75]
    @Published var dubMuted=[false,false]
    @Published var lastDubGroup = -1
    @Published var voiceMix=QuickSettings.factory.mix
    @Published var dubSolo=false
    @Published var materialPaused=false{
        didSet{sprout_material_playback(pool.core,materialPaused ? 0:1)}
    }
    @Published var dubPulse=false
    var lastVoiceMix=QuickSettings.factory.lastMix
    var lastDubHits=0
    var dubPulseUntil=0.0
    var followInput:FollowInput?
    var followGeneration=0
    var dubID:UInt32=0
    @Published var cookActive=false
    @Published var cookSound:CookSound = .drums {
        didSet{if cookActive{pool.set(Int(CookSource),cookSound.rawValue)}}
    }
    var voice:CookVoice?{
        if let u=unison{return u.voice}
        return cookActive ? pool.speech:cookSlot?.other.speech
    }
    // A legacy session can contain a rhythm plan but no playable recording.
    // Resolve the same source for notation, project saves and the U controls.
    var hasUnisonRecording:Bool{voice != nil && (unison != nil || cookSlot != nil)}
    var timedCook:Bool{cookActive && cookSlot?.recipe.timing != nil}
    var freeCook:Bool{timedCook && activeMeter == .recorded}
    var freeSelected:Bool{timedCook && meter == .recorded}
    @Published var cookSlot:CookSlot?
    var capture:MicCapture?
    var cookGeneration=0
    var beganForCook=false
    var resumeUnisonAfterCancel=false
    var recordingBPM=0.0
    var recordingBeats=4
    @Published var projects=PlaybackProjects()
    var activeProjectAudio:String?
    var quickAudioEdited=false
    var toneTargets=[Int]()
    @Published var fxDigits=[FXDigit]()
    @Published var tones=FXBank()
    var toneWrite:DispatchWorkItem?
    @Published var fxPage:FXKind = .onward
    @Published var glue=0 {didSet{syncGlue()}}
    func syncGlue(){sprout_glue(pool.core,Float(glue)/100)}
    @Published var room2016=0 {didSet{pool.set(Int(RoomKey),room2016)}}
    @Published var pedal=PedalBank(){didSet{syncPedal()}}
    func syncPedal(){
        // Publish one complete preset for both channels in a single transaction.
        let values=previewSlot(.onward).map{storedTone(.onward,$0)} ?? pedal.active
        let controls=values.map{Int32($0)}
        sprout_pedal(pool.core,controls,Int32(controls.count))
    }
    func editPedal(_ index:Int,_ amount:Int){
        let range=PedalBank.ranges[index],slot=pedal.slot
        let x=max(range.lowerBound,min(range.upperBound,amount))
        if pedal.voices[slot][index] != x {pedal.voices[slot][index]=x}
    }
    func resetPedal(){
        let slot=pedal.slot
        pedal.voices[slot]=PedalBank.defaults(slot)
    }
    func selectPedal(_ slot:Int){
        guard pedal.voices.indices.contains(slot), slot != pedal.slot else{return}
        pedal.slot=slot
    }
    static let scatterNames=["混合","减音","换位","微切","倒放","连打","加速","双击","半速","搓碟"]
    @Published var scatterMode=0 {didSet{pool.set(42,performanceScatter)}}
    // Preserve the legacy snapshot field without sourcing a second kit.
    var otherKit=false
    @Published var freezing=false
    @Published var freezeStage=0
    @Published var volume=65.0 {didSet{update();updateInputMonitor()}}
    @Published var playing=false
    @Published var held=false
    @Published var sparse=false
    @Published var thin=0
    @Published var replyStage=0
    @Published var replyLeft=0
    @Published private(set) var replyOnB=false
    @Published var cutting=false
    @Published var cutStage=0
    @Published var onwardMeter=0
    @Published var echoOnward=false
    @Published var roomOnward=false
    @Published var echoing=false
    @Published var scattering=false
    @Published var reverberating=false
    @Published private(set) var resonate=false
    @Published var echoTail=false
    @Published var reverbTail=false
    @Published var space=0
    @Published var lockTempo=false
    @Published var profile=0 {didSet{pool.set(15,profile);secondPlayer?.profile=profile}}
    var feelName:String?{Feel.name(profile)}
    @Published var china=ChinaBank.all {didSet{secondPlayer?.china=china}}
    @Published var fieldGroups=World.fieldGroups {didSet{secondPlayer?.fieldGroups=fieldGroups}}
    var libraryFilter=LibraryFilter()
    @Published private(set) var region:Groove?
    var worldItem:Groove?{
        if let region{return region}
        guard bank.paths.count==1,let path=bank.paths.first else{return nil}
        if bank.importGrid != nil{return UserGrooves.find(path)?.groove}
        if let g=World.files[path]{return g}
        if path.contains("/Lion/"){return china.first{$0.url.path==path}}
        return fieldGroups.flatMap{$0.1}.first{$0.url.path==path}
    }
    var browsing:[Groove]{
        if region != nil{return World.regions}
        if let item=worldItem,item.native != nil{
            if item.userInfo != nil{return LibraryFilter(mine:true).rows.map(\.groove)}
            if item.preview{return World.booth}
            if item.group=="延音"{return World.direct}
            if item.source==SignatureDrums.source{return World.signature}
            if item.url.path.contains("/Lion/"){return china}
            if World.latin.contains(where:{$0.id==item.id}){return World.latin}
            return fieldGroups.flatMap{$0.1}
        }
        if worldItem?.caf != nil{return World.apple}
        if worldItem?.preview==true{return World.previews}
        if !World.direct.isEmpty{return World.direct}
        return World.apple.isEmpty ? World.previews:World.apple
    }
    var worldIndex:Int?{
        guard let item=worldItem else{return nil}
        return browsing.firstIndex{$0.id==item.id}
    }
    var editBPM=false
    // Keep the transport and keyboard free of text-editor keystrokes.
    func setBPM(_ value:Double){
        guard value.isFinite,!dubArmed,cooking == .idle else{return}
        bpm=(min(240,max(40,value))*10).rounded()/10
    }
    func setPitch(_ value:Double){
        guard value.isFinite else{return}
        pitch=(min(12,max(-12,value))*10).rounded()/10
    }
    @discardableResult func typePitch(_ input:String)->Bool {
        let text=input.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:",",with:".").replacingOccurrences(of:"，",with:".")
            .replacingOccurrences(of:"。",with:".").replacingOccurrences(of:"−",with:"-")
        guard let n=Double(text),n.isFinite,n >= -12,n<=12 else{return false}
        setPitch(n);return true
    }
    @discardableResult func typeBPM(_ input:String)->Bool{
        let text=input.trimmingCharacters(in:.whitespacesAndNewlines)
          .replacingOccurrences(of:",",with:".").replacingOccurrences(of:"，",with:".")
          .replacingOccurrences(of:"。",with:".")
        guard let n=Double(text),n.isFinite,n>=40,n<=240 else{return false}
        setBPM(n);return true
    }
    func stepWorld(_ dir:Int){
        let n=browsing.count
        guard !busy,n>0 else{return}
        let pos=worldIndex ?? (dir<0 ? 0:-1)
        choose(browsing[(pos+dir+n)%n])
    }
    func choose(_ item:Groove,filter:LibraryFilter = .init()){
        guard !busy else{return}
        load([item.url],catalog:true,preset:item.regionalMeter == nil && item.userInfo==nil ? nil:item,filter:filter)
    }
    func setFeel(_ title:String?){
        if title=="原奏强调"{profile=23;return}
        if let jazz=JazzFeel.allCases.first(where:{$0.title==title}){profile=jazz.rawValue;return}
        profile=Feel.list.first{$0.title==title}?.style.rawValue ?? 0
    }
    @Published var compare=false
    @Published var memory:Memory?
    @Published var busy=false
    @Published var notice=""
    // Route hints share the status strip, without overwriting a load or
    // recording error. A second press starts a new display interval.
    @Published private(set) var routeWarning=""
    private var routeWarningID=0
    func warnRoute(_ text:String=""){
        guard !text.isEmpty || !routeWarning.isEmpty else{return}
        routeWarningID &+= 1
        let token=routeWarningID
        routeWarning=text
        if !text.isEmpty{
            DispatchQueue.main.asyncAfter(deadline:.now()+2.5){[weak self] in
                guard let self,self.routeWarningID==token else{return}
                self.routeWarning=""
            }
        }
    }
    @Published var pulse = -1
    @Published var clip = -1
    @Published var stamp = 0
    @Published var hasCapture=false
    @Published var flash = -1
    private var flashTime:Double = 0
    // Keep the session schema and legacy keys, but write only to OOF!'s
    // own defaults domain. The previous app can still be used independently.
    private static let storage="OOFSessionV536"
    // 0.5.7 and 0.5.8 kept the 0.5.6 session key in their own domains.
    // Read the newest domain before considering an older performance.
    static func priorSession(_ version:Int,domain:[String:Any]?)->Data?{
        if let data=domain?["OOFSessionV\(version)"] as? Data{return data}
        guard version==507 || version==508 else{return nil}
        return domain?["OOFSessionV506"] as? Data
    }
    static func previousSetting(_ key:String)->Data?{
        for domain in ["local.jiwan.OOF.v535","local.jiwan.OOF.v534","local.jiwan.OOF.v533","local.jiwan.OOF.v532","local.jiwan.OOF.v531","local.jiwan.OOF.v530","local.jiwan.OOF.v529","local.jiwan.OOF.v528","local.jiwan.OOF.v527","local.jiwan.OOF.v526","local.jiwan.OOF.v525","local.jiwan.OOF.v524","local.jiwan.OOF.v523","local.jiwan.OOF.v522","local.jiwan.OOF.v521","local.jiwan.OOF.v520","local.jiwan.OOF.v519","local.jiwan.OOF.v518","local.jiwan.OOF.v517","local.jiwan.OOF.v516","local.jiwan.OOF.v515","local.jiwan.OOF.v514","local.jiwan.OOF.v513","local.jiwan.OOF.v512","local.jiwan.OOF.v511","local.jiwan.OOF.v510","local.jiwan.OOF.v509","local.jiwan.OOF.v508","local.jiwan.OOF.v507","local.jiwan.OOF.v506","local.jiwan.OOF.v505","local.jiwan.OOF.v504","local.jiwan.OOF.v503","local.jiwan.OOF.v502","local.jiwan.OOF.v501","local.jiwan.OOF.v500","local.jiwan.OOF.v499","local.jiwan.OOF.v498","local.jiwan.OOF.v497","local.jiwan.OOF.v496","local.jiwan.OOF.v495","local.jiwan.OOF.v494","local.jiwan.OOF.v493","local.jiwan.OOF.v492","local.jiwan.OOF.v491","local.jiwan.OOF.v490","local.jiwan.OOF.v489","local.jiwan.OOF.v488","local.jiwan.OOF.v487","local.jiwan.OOF.v486","local.jiwan.OOF.v485","local.jiwan.OOF.v484","local.jiwan.OOF.v483","local.jiwan.OOF.v482","local.jiwan.OOF.v481","local.jiwan.OOF.v480","local.jiwan.OOF.v479","local.jiwan.OOF.v478","local.jiwan.OOF.v477","local.jiwan.OOF.v476","local.jiwan.OOF.v475","local.jiwan.OOF.v474","local.jiwan.OOF.v473","local.jiwan.OOF.v472","local.jiwan.OOF.v471","local.jiwan.OOF.v470","local.jiwan.OOF.v469","local.jiwan.OOF.v468","local.jiwan.OOF.v467","local.jiwan.OOF.v466","local.jiwan.OOF.v465","local.jiwan.OOF.v464","local.jiwan.OOF.v463","local.jiwan.OOF.v462","local.jiwan.OOF.v461","local.jiwan.OOF.v460","local.jiwan.OOF.v459","local.jiwan.OOF.v458","local.jiwan.OOF.v457","local.jiwan.OOF.v456","local.jiwan.OOF.v455","local.jiwan.OOF.v454","local.jiwan.OOF.v453","local.jiwan.OOF.v452","local.jiwan.OOF.v451","local.jiwan.OOF.v450","local.jiwan.OOF.v449","local.jiwan.OOF.v448","local.jiwan.OOF.v447","local.jiwan.OOF.share.v447"] {
            if let data=UserDefaults.standard.persistentDomain(forName:domain)?[key] as? Data{return data}
        }
        if let data=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v446")?[key] as? Data{return data}
        if let data=UserDefaults.standard.persistentDomain(forName:"local.jiwan.OOF.v445")?[key] as? Data{return data}
        for version in (432...444).reversed(){
            let domain="local.jiwan.Sprout.v\(version)"
            if let data=UserDefaults.standard.persistentDomain(forName:domain)?[key] as? Data{return data}
        }
        return nil
    }
    private var device:OpaquePointer?
    func armRecording()->RecordGate{
        cancelSpeedHolds()
        stopInputPreview()
        let gate=RecordGate(compensation:InputTiming.savedOffset(channel:cookChannel))
        detectedChannel=0
        recordGate=gate;recordWaiting=true
        if let device,playing{updateRecordingClock(sprout_presented_frame(device))}
        return gate
    }
    private func updateRecordingClock(_ frame:Int64){
        guard let gate=recordGate,gate.window==nil else{return}
        let now=RecordGate.now
        let host=device.flatMap{InputTiming.presentationTime($0,now:now)} ?? now
        guard let plan=RecordWindow.next(recordingMeterSource,frame:frame,host:host) else{return}
        if !dubArmed{
            if !phraseCapturing {recordingBPM=15/plan.step;unisonClock=TakeClock(bar:plan.bar,step:plan.step,phase:0,pattern:plan.pattern)}
            recordingUnit=plan.unit;recordingBeats=plan.bar/plan.unit
        }
        gate.schedule(plan)
    }
    func clearRecordingGate(){
        recordGate=nil;recordWaiting=false
    }
    var ready:Bool {!pool.ranges.isEmpty}
    var isLoop:Bool {pool.kind == .loop}
    var dialDefaults:[Double] {
        if !cookActive && region?.id==Factory.regionID && region?.url==Factory.drum?.url && isLoop{return Factory.sound.controls}
        return normal
    }
    var normal:[Double] {
        if cookActive || (isLoop && worldItem != nil) {return [100,0,0,0]}
        return isLoop ? [100,25,30,8] : [78,54,38,12]
    }
    var name:String {
        guard let s=bank.files.first else{return "拖入音频，或点这里选择"}
        if let g=worldItem{return g.title}
        return bank.files.count>1 ? "\(s.name)  +\(bank.files.count-1)" : s.name
    }
    var snapshot:Memory {Memory(seed:pool.get(8),controls:values,bpm:bpm,feel:feelName,pitch:pitch,tape:tape,scatterMode:scatterMode,otherKit:otherKit,pedal:pedal,room2016:room2016,meter:fixedMeter,sound:cookActive ? cookSound:nil,pitchLinked:pitchLinked,meterLinked:meterLinked,patternLinked:patternLinked,glue:glue,workingFX:tones.live,sequence:patternEnabled ? meterPattern:nil,standby:standbySequence,dj:dj.stored,speed:speed.stored)}
    var demo:URL? {LocalExtras.resource("Sprout-Reggae-96bpm.wav")}
    var stateText:String {
        if compare{return "正在对比原鼓  ·  松开返回"}
        if echoOnward || roomOnward{
            let send=echoOnward && roomOnward ? "回声 + 大混响" : echoOnward ? "回声":"大混响"
            return "ONWARD  →  "+send
        }
        if cutStage<0 || freezeStage<0{return "Onward 暂不可用"}
        if freezing || freezeStage>0 || cutting || cutStage>0{
            let g=cutting || cutStage>0, f=freezing || freezeStage>0
            return "ONWARD  ·  "+(g && f ? "切片 + 定格":g ? "切片":"定格")
        }
        if unisonEnabled{
            if voiceMix==0{return "齐奏已静音  ·  调高 Quick Cook 音量"}
            if unisonWaiting{return "齐奏  ·  等"+unisonStartLabel}
            return playing ? "齐奏  ·  跟随原律动":"齐奏就绪"
        }
        if replyStage != 0{return fillStatus}
        if sparse{return thin>=8 ? "留白  ·  只留重音":"留白  ·  逐渐减少弱音"}
        if scattering{return "变形  ·  "+Self.scatterNames[performanceScatter]+(echoing ? "  +  回声":"")+(reverberating ? "  +  大混响":"")}
        if resonate{return routedStatus(.resonate,"共振  ·  "+performanceName(.resonate))}
        if echoing && reverberating{return "回声 + 大混响"}
        if echoing{return "左右回声"}
        if reverberating && pool.get(149) != 0{return "大混响  ·  "+performanceName(.space)}
        if reverberating{return space<98 ? "大混响  ·  空间展开中":"大混响  ·  空间已展开"}
        if echoTail && reverbTail{return "回声与混响  ·  余音"}
        if echoTail{return "回声余音"}
        if reverbTail{return "混响余音"}
        if freeCook,let timing=cookSlot?.recipe.timing{
            return String(format:"自由循环  ·  每轮 %.2f 秒",timing.duration(at:bpm))
        }
        if values[0]==0{return "原鼓静音  ·  调高密度可恢复"}
        // Q holds the random seed across laps. The tempo lock is separate.
        if held{return "律动已锁定  ·  按 Q 解锁"}
        if pitch != 0{return String(format:"移调  ·  %+.1f 半音",pitch)}
        if tape && isLoop{return "音高跟随  ·  加速升调，减速降调"}
        if cookActive,let c=cookSlot{return cookSound.name+"  ·  "+String(c.recipe.hits.count)+" 个落点"}
        if feelName != nil{return "风格  ·  "+Feel.displayTitle(profile)}
        if values[1]==0 && values[0]==100 && values[2]==0 && values[3]==0 && isLoop && meter == .recorded{return "原始律动"}
        if values[2]==0{return "重复当前律动  ·  调高演变可自动变化"}
        return "律动自动演变  ·  按 Q 锁定"
    }
    var bars:String{
        guard ready,!freeCook else{return ""}
        if mixedActive{return "\(barInPattern+1) / \(displayCount) 小节"}
        let cycle=displayCycle,size=displayBarSize
        guard cycle>0 else{return ""}
        let total=(cycle+size-1)/size
        let current=min(total,max(0,pulse)/size+1)
        return "\(current) / \(total) 小节"
    }
    func update(){
        pool.set(0,Int((bpm*10).rounded()))
        sprout_deck_ticks(pool.core,Int32(speed.ticks))
        for i in 0...3 {pool.set(i+1,Int(values[i]))}
        pool.set(5,Int(volume))
    }
    func select(){
        guard !busy,cooking == .idle else{return}
        releaseMomentary()
        let p=NSOpenPanel()
        p.allowedContentTypes=[.audio];p.allowsMultipleSelection=true
        p.prompt="放入采样器"
        if p.runModal() == .OK{load(p.urls)}
    }
    func load(_ urls:[URL],restoring session:Session?=nil,catalog:Bool=false,preset:Groove?=nil,factory:Factory.Source?=nil,
              filter:LibraryFilter = .init(),preservingEffects:Bool=false,onInvalidSession:(()->Void)?=nil,restoredSource:SavedSource?=nil){
        guard !busy,!urls.isEmpty || restoredSource?.canLoad == true,cooking == .idle else{return}
        // A file and several meter arrangements can share the same recording.
        // Only a deliberate library selection overrides the playing plan.
        let selection:BarChoice?
        if !catalog || session != nil || factory != nil {selection=nil}
        else if preset?.userInfo != nil{selection = .recorded}
        else if let target=preset?.regionalMeter{selection=target}
        else if let region,urls==[region.url]{selection = .recorded}
        else{selection=nil}
        if let leader {
            leader.loadSecondary(urls,kind:catalog ? .auto:mode,preset:preset,selection:selection,filter:filter)
            return
        }
        editB=false
        setFollow(0,discard:true)
        busy=true;notice=""
        let requested=catalog ? Kind.auto : (session.flatMap{Kind(rawValue:$0.kind)} ?? mode)
        let comparing=session==nil && !cookActive && cookSlot != nil
        let carry=session==nil ? cookSlot?.recipe:session?.cooked.flatMap{$0.valid ? $0:nil}
        let carryValues=comparing ? (cookSlot?.values ?? values):values
        let carryProfile=comparing ? (cookSlot?.feel ?? profile):profile
        let currentVoice=session==nil ? (cookActive ? pool.speech:cookSlot?.other.speech):nil
        let carrySound=cookSound
        let oldUnison=session==nil ? unison:nil
        let backingFiles:[Sample] = session==nil && factory==nil ? (secondPlayer?.bank.files ?? []):[]
        let savedDuo=session?.duet
        DispatchQueue.global(qos:.userInitiated).async{
            let b=restoredSource?.read() ?? Bank.read(urls,importGrid:session?.importGrid ?? preset?.userInfo?.grid)
            let p=Pool(b.files,requested)
            // Don't restore B, beat offsets or a voice plan against an A
            // recording which was replaced on disk between launches.
            if let session, p.ranges.isEmpty || (restoredSource == nil && !session.matches(b)) {
                DispatchQueue.main.async {
                    self.busy=false
                    if let onInvalidSession { onInvalidSession() }
                    else { self.restoreFactory(preservingEffects:true) }
                }
                return
            }
            // Keep the session's deck edits and device preferences. Reopen
            // only the last explicitly saved audio, never the live input.
            let recovered = session?.projectAudio.flatMap {
                try? ProjectAudioStore.prepare($0,mix:session?.projectMix,pool:p,files:b.files)
            }
            let retained = recovered != nil ? nil : (currentVoice ?? CookVoice.reopen(session?.voicePath,for:carry))
            var duet:UnisonTrack?
            if recovered == nil,let plan=oldUnison?.plan ?? savedDuo?.plan,plan.valid {
                let speech=oldUnison?.voice ?? CookVoice.reopen(savedDuo?.path,for:plan.recipe)
                duet=UnisonTrack(plan,voice:speech,files:b.files,secondary:backingFiles)
            }
            let readyDuet=duet
            let fresh = recovered != nil ? nil : carry.flatMap{$0.makePool(b.files,baseBar:p.sourceBar,voice:retained)}
            DispatchQueue.main.async{
                if let factory, !factory.accepts(b,p) {
                    self.busy=false
                    self.factoryUnavailable(factory,preservingEffects:preservingEffects)
                    return
                }
                if (factory != nil || selection != nil) && carry != nil && fresh == nil {
                    self.busy=false
                    self.notice="暂时无法换鼓，已保留你的 Quick Cook 录音"
                    return
                }
                // Reject a failed import before changing the live unison
                // donors or stopping a playing Quick Cook comparison.
                guard !p.ranges.isEmpty else{
                    self.busy=false
                    self.notice="无法读取，请选择较短的单声道或立体声音频"
                    return
                }
                let replay=self.playing
                let restoreFX = session==nil && factory==nil && self.ready ? self.heldFXSnapshot(keepUnison:false):nil
                if (fresh != nil || factory != nil || session != nil) && replay{self.stop()}
                let selected=preset ?? session?.regionID.flatMap{id in World.regions.first{$0.id==id}}
                if let session {
                    self.resetProjectCook(recovered ?? .empty)
                    self.activeProjectAudio = recovered == nil ? nil : session.projectAudio
                }
                if recovered == nil {
                    self.unison=readyDuet
                    if let savedDuo{self.unisonSound=savedDuo.sound;self.unisonEnabled=false}
                }
                if factory != nil {self.resetSecondary();self.trackGain=100}
                self.install(b,p,requested,true,preset:selected,selection:selection,filter:filter,
                             keepFlavor:session==nil && factory==nil && !self.cookActive,keepDubs:session==nil,restart:false)
                if let recovered { self.applyProjectCook(recovered,session:true) }
                else if let recipe=carry,let cooked=fresh {
                    self.installRecipe(recipe,cooked)
                    if session==nil {
                        // Preserve the Quick Cook slot for comparison, but do
                        // not impose an old voice tempo on a native performance.
                        let audition=factory != nil || selection != nil || (catalog && b.files.first?.native != nil)
                        self.values=carryValues
                        self.profile=carryProfile
                        if cooked.speech != nil && !cooked.voiceOnly{self.cookSound=carrySound}
                        if comparing || audition{self.swapCook()}
                    }
                }else if carry != nil{self.notice="素材里没有清楚的音头，已回到原律动"}
                if let factory {
                    self.applyFactory(factory,preservingEffects:preservingEffects)
                }else if let s=session, self.ready {
                    if recovered == nil { self.phraseSettings=s.phraseSettings.flatMap{$0.valid ? $0:nil} ?? PhraseSettings() }
                    self.apply(s.current)
                    self.volume=s.volume;self.lockTempo=s.lockTempo ?? false
                    self.restoreTrackGain(s.trackLevel ?? 100,unmute:s.unmuteLevel)
                    // The recording and mix are one snapshot. Only the device's
                    // input channel belongs to the current Mac.
                    if let mix=recovered?.mix {
                        if let q=s.quick,q.valid{self.cookChannel=q.channel}
                        self.applyQuick(mix.quick,keepInput:true)
                    } else if let q=s.quick,q.valid{self.applyQuick(q)}
                    self.triggerOverrides=(s.triggerOverrides ?? [:]).compactMapValues{TriggerMode(rawValue:$0)}
                        .filter{Self.triggerPads.contains($0.key) && $0.value != .follow}
                    self.toggleFX=s.toggleFX ?? false
                    self.memory=s.saved
                    self.lock(s.locked)
                    if s.projectAudio != nil && recovered == nil {
                        self.notice="未找到完整的 Quick Cook 工程音频，请检查本机工程文件"
                    }else if s.cooked != nil && s.current.sound != nil && s.current.sound != .drums && self.voice==nil{
                        self.notice="齐奏录音未保存或文件已移动，已保留节奏。右键 Quick Cook 可重新导入。"
                    }
                }
                if let s=session,let saved=s.second{self.reopenSecondary(saved,selected:s.selectedB==true)}
                restoreFX?()
                if replay && !self.playing {self.start()}
            }
        }
    }
    func change(_ m:Kind) {
        guard !busy, m != mode,cooking == .idle,cookSlot==nil else{return}
        guard ready else{mode=m;return}
        if let leader {
            leader.loadSecondary(bank.paths.map{URL(fileURLWithPath:$0)},kind:m,preset:region,recut:true)
            return
        }
        busy=true
        let b=bank
        DispatchQueue.global(qos:.userInitiated).async{
            let p=Pool(b.files,m)
            DispatchQueue.main.async{
                if p.kind==self.pool.kind {self.mode=m;self.busy=false}
                else {
                    let replay=self.playing,restore=self.heldFXSnapshot(keepUnison:false)
                    self.install(b,p,m,false,keepFlavor:true,restart:false)
                    if !p.ranges.isEmpty {restore()}
                    if replay && !self.playing {self.start()}
                }
            }
        }
    }
    func install(_ b:Bank,_ p:Pool,_ m:Kind,_ fresh:Bool,preset:Groove?=nil,selection:BarChoice?=nil,
                 filter:LibraryFilter = .init(),keepFlavor:Bool=false,keepDubs:Bool=true,restart:Bool=true) {
        busy=false
        guard !p.ranges.isEmpty else {notice="无法读取，请选择较短的单声道或立体声音频";return}
        let resume=playing,keepSpeed=lockTempo && ready
        let oldTempo=bpm
        let selectedFlavor=keepFlavor ? profile:0
        let keepControls=(secondPlayer?.ready==true || (keepFlavor && selectedFlavor != 0)) && ready && !cookActive ? values:nil
        stop()
        cookSlot=nil;cookActive=false
        if secondPlayer?.ready==true{sprout_pair(pool.core,nil)}
        if keepDubs{sprout_dub_move(pool.core,p.core)}
        pool=p;bank=b;mode=m;held=false;memory=nil;hasCapture=false
        if unison != nil{reattachUnison()}
        if fresh{
            libraryFilter=filter
            let prior=region?.regionalMeter
            region=preset.flatMap{$0.regionalMeter == nil ? nil:$0}.flatMap{b.paths==[$0.url.path] ? $0:nil}
            if let selection {
                applyLibraryMeter(selection)
            }else if meterPattern.count==1 {
                if let target=region?.regionalMeter{meter=target}
                else if b.files.first?.native != nil{meter = .recorded}
                else if let prior,meter==prior{meter = .recorded}
            }
        }
        dubLayers=Int(sprout_dub_layers(p.core));syncVoiceMix()
        pool.setPattern(meterPattern,live:false)
        restoreOrigin();restoreFocus()
        syncPedal();pool.set(Int(RoomKey),room2016);syncGlue();syncFX()
        pool.set(42,performanceScatter)
        pool.set(39,Int((pitch*10).rounded()));pool.set(40,tape ? 1:0)
        profile=selectedFlavor
        // Only the BPM padlock overrides the new source tempo. The dub
        // and Quick Cook layers move with the new clock.
        bpm=keepSpeed ? oldTempo:(p.bpm*10).rounded()/10;values=keepControls ?? normal
        update()
        pool.set(8,Int.random(in:1...Int(Int32.max)))
        stamp=pool.get(8)
        notice=b.skipped>0 ? "跳过 \(b.skipped) 个不支持或超出容量的文件" : ""
        syncTracks()
        // The file loader restores latched pads before the first audio callback.
        if resume && restart {start()}
    }
    func start(){
        guard leader == nil else{return}
        guard cooking == .idle || cooking == .permission else{return}
        guard ready else{select();return}
        guard !playing else{return}
        endDubAudition()
        syncVoiceMix()
        syncTracks()
        sprout_reset(pool.core)
        lastDubHits=0
        device=sprout_open(pool.core)
        playing=device != nil
        if let b=secondPlayer,b.ready{b.playing=playing}
        if playing {notice=""}else{notice="无法打开音频输出，请检查 Mac 声音设置"}
    }
    func stop(){
        cancelSpeedHolds()
        endDubAudition()
        setFollow(0,discard:true)
        phraseHead.reset();phrasePending=false
        dubPulse=false;dubPulseUntil=0;longSounding=false
        sprout_close(device);device=nil;cursor=nil;turnClock.clear();stepAttack=false;playing=false;clip = -1;pulse = -1;releaseEffects();echoTail=false;reverbTail=false;space=0;cutStage=0;freezeStage=0;onwardMeter=0;flash = -1
        pool.setPattern(meterPattern,live:false)
        sprout_set_origin(pool.core,Int32(beatOrigin),0)
        if let b=secondPlayer,b.ready {
            // A normal stop keeps the last complete stereo take available.
            b.cursor=nil;b.turnClock.clear();b.playing=false;b.pulse = -1;b.clip = -1
            sprout_set_origin(b.pool.core,Int32(b.beatOrigin),0)
            b.pool.setPattern(b.meterPattern,live:false)
        }
        hasCapture=sprout_saved_frames(pool.core)>0
    }
    deinit {followInput?.close(commit:false);sprout_close(device)}
    func toggle(){if playing{stop()}else{start()}}
    func showPosition(_ frame:Int64){
        var point=SproutCursor()
        guard sprout_cursor(pool.core,frame,&point) != 0 else{return}
        if playing && !held {turnClock.follow(point,at:frame)}else{turnClock.clear()}
        let oldFlash=bpmFlash,previous=substepTicks
        substepFrames=Double(frame-point.frame)+point.frameOffset
        substepTicks=min(max(0,Int(point.ticks)-1),Int(floor(substepFrames*Double(point.ticks)/max(1,point.stepFrames)+1e-9)))
        let score=unisonMeterSource === self ? point:unisonMeterSource.cursor ?? point
        if currentUnison(score) && score.stepFrames>0 {
            let fraction=Double(max(0,frame-score.unisonFrame))/score.stepFrames
            scoreClock.set(Float(min(5,floor(fraction*6)))/6)
        } else if scoreClock.phase != 0 {scoreClock.reset()}
        // A flash lasts up to 90 ms, always ending by the next sixteenth.
        let lit=frame-point.frame < 4320
        if lit != stepAttack{stepAttack=lit}
        else if cursor?.frame==point.frame && (oldFlash != bpmFlash ||
            (previous != substepTicks && (point.ticks != Int32(DeckNormalTicks) || secondPlayer?.activeSpeed != .normal && secondPlayer != nil))) {
            objectWillChange.send()
        }
        guard cursor?.frame != point.frame || cursor?.unisonStep != point.unisonStep ||
              cursor?.unisonBar != point.unisonBar || cursor?.unisonToken != point.unisonToken else{return}
        let i=Int(point.pulse),j=Int(point.clip)
        if i==pulse && j==clip {objectWillChange.send()}
        cursor=point
        if pulse != i{pulse=i}
        if clip != j{clip=j}
    }
    func refresh(presented:Int64?=nil){
        if let device,sprout_output_failed(device) != 0{
            cancelCook(resume:false)
            if playing{stop()}
            notice="音频输出中断，请检查输出设备后重新播放"
            return
        }
        if followListening{pollFollow()}
        if inputMonitor>0{pollInputMonitor()}
        if playing && (dubLayers>0 || followListening || dubPulse || longSounding){
            let sustained=sprout_material_holding(pool.core) != 0
            if longSounding != sustained{longSounding=sustained}
            let count=Int(sprout_material_hits(pool.core))
            let now=ProcessInfo.processInfo.systemUptime
            if count>lastDubHits{
                dubPulseUntil=now+0.11
                let role=Int(sprout_material_last(pool.core))
                if voiceRole != role{voiceRole=role}
            }
            lastDubHits=count
            if dubPulse != (now<dubPulseUntil){dubPulse=now<dubPulseUntil}
        }
        if cooking == .listening {pollMic()}
        if unisonPending && sprout_unison_waiting(pool.core)==0{unisonPending=false}
        if flash != -1 && ProcessInfo.processInfo.systemUptime>flashTime {flash = -1}
        guard playing else{return}
        let frame=presented ?? device.map{sprout_presented_frame($0)}
        if phraseLoop != nil {refreshPhrase(presented:frame)}
        if let b=secondPlayer,b.playing{b.refresh(presented:frame)}
        if let frame{
            if recordWaiting{updateRecordingClock(frame)}
            showPosition(frame)
        }
        else{
            let i=pool.get(9),j=pool.get(10)
            if i != pulse{pulse=i}
            if j != clip{clip=j}
        }
        let a=pulse,s=pool.get(8)
        if s != stamp{stamp=s}
        let peer=secondPlayer?.ready==true ? secondPlayer?.pool:nil
        let thinRoute=route(.thin), replyRoute=route(.reply)
        // The audio driver can have rendered the next meter before its
        // first note reaches the output. Read G and S on the waveform clock.
        func gestures(_ lane:Player?)->(thin:Int,stage:Int,left:Int) {
            guard let lane,lane.ready else{return (0,0,0)}
            if let frame {
                guard frame>=0,let step=lane.cursor else{return (0,0,0)}
                return (Int(step.thin),Int(step.fillStage),Int(step.fillLeft))
            }
            return (lane.pool.get(27),lane.pool.get(29),lane.pool.get(30))
        }
        let main=gestures(self),second=gestures(secondPlayer)
        let reduction=max(thinRoute == .b ? 0:main.thin,thinRoute == .a ? 0:second.thin)
        let aStage=main.stage,bStage=second.stage
        let fromB=replyRoute == .b || (replyRoute == .both && peer != nil &&
            (bStage>1 || (aStage<=1 && bStage==1) || (aStage==0 && bStage<0)))
        if fromB != replyOnB{replyOnB=fromB}
        let response=fromB ? second:main
        let reply=response.stage
        if reduction != thin{thin=reduction}
        if reply != replyStage{replyStage=reply}
        let left=reply>0 ? response.left:0
        if left != replyLeft{replyLeft=left}
        let stage=pool.get(22),ice=pool.get(35),level=max(pool.get(23),pool.get(36))
        if ice != freezeStage{freezeStage=ice}
        if stage != cutStage{cutStage=stage}
        if level != onwardMeter{onwardMeter=level}
        let echo=pool.get(16)>0
        if echo != echoTail{echoTail=echo}
        let verb=pool.get(20)>0
        if verb != reverbTail{reverbTail=verb}
        let width=pool.get(17)
        if width != space{space=width}
        if !hasCapture && sprout_saved_frames(pool.core)>0 {hasCapture=true}
        else if hasCapture && a==0 && sprout_saved_frames(pool.core)==0 {hasCapture=false}
    }
    // Preserve global effects without copying drum edits, a Q snapshot,
    // live gates or recordings from a half-loaded project.
    func captureEffects(into m:inout Memory) {
        m.workingFX=tones.live
        m.scatterMode=scatterMode
        m.pedal=pedal
        m.room2016=room2016
        m.glue=glue
    }
    func lock(_ flag:Bool){
        held=flag;pool.set(6,held ? 1:0)
        if flag{turnClock.clear()}
        if let b=secondPlayer,b.ready{b.lock(flag)}
    }
    func apply(_ saved:Memory) {
        guard saved.valid else{return}
        if leader==nil {
            if saved.pitchLinked == false{pitchLinked=false}
            restoreMeterLinks(fixed:false,pattern:false)
        }
        restoreMeter(saved.meter ?? .recorded,sequence:saved.sequence,standby:saved.standby)
        dj=saved.dj ?? DeckFilter()
        speed=saved.speed ?? .normal
        values=saved.controls;bpm=saved.bpm;setFeel(saved.feel)
        setPitch(saved.pitch ?? 0);tape=saved.tape ?? false
        if leader==nil {
            if saved.pitchLinked ?? true{pitchLinked=true}
            restoreMeterLinks(fixed:saved.meterLinked ?? true,pattern:saved.patternLinked ?? false)
        }
        if let state=saved.workingFX{tones.live=state;syncFX()}
        var restoredPedal=(saved.pedal ?? PedalBank()).expanded
        // A session and the tone bank can be restored separately. Preserve
        // the sound even if its stored slot is no longer available.
        if !hasTone(.onward,restoredPedal.slot) {
            restoredPedal.voices[0]=restoredPedal.active
            restoredPedal.slot=0
        }
        pedal=restoredPedal
        for fx in FXKind.allCases where !hasTone(fx,tones.live.selected[fx.rawValue]){
            tones.live.selected[fx.rawValue]=0
        }
        tones.live.selected[FXKind.onward.rawValue]=pedal.slot
        room2016=saved.room2016 ?? 0;glue=saved.glue ?? 0
        scatterMode=saved.scatterMode ?? 0;otherKit=saved.otherKit ?? false
        if cookActive{cookSound=pool.speech==nil ? .drums:(pool.voiceOnly ? .voice:(saved.sound ?? .voice))}
        pool.set(8,saved.seed);stamp=saved.seed
    }
    // The renderer can be one turn ahead in the queued output buffers.
    // Capture both loops at the same presentation frame when Q is pressed.
    private func pinHeardTurn(_ frame:Int64?){
        guard playing, isLoop else{return}
        var point=SproutCursor()
        if let frame, sprout_cursor(pool.core,frame,&point) != 0 {
            stamp=Int(point.seed)
        }else if let cursor{
            stamp=Int(cursor.seed)
        }else{return}
        if pool.get(8) != stamp {pool.set(8,stamp)}
    }
    func act(_ i:Int){
        guard ready else{return}
        flash=i;flashTime=ProcessInfo.processInfo.systemUptime+0.18
        switch i {
        case 0:
            lock(!held)
            if held {
                let frame=device.map{sprout_presented_frame($0)}
                pinHeardTurn(frame)
                secondPlayer?.pinHeardTurn(frame)
                memory=snapshot;rememberSecond()
            }
        case 3:
            guard let memo=memory else{return}
            releaseEffects();lock(true);apply(memo)
            if let b=secondPlayer,b.ready,let back=b.memory{
                if !pitchLinked{b.setPitch(back.pitch ?? 0)}
                // Either the fixed meter or the sequence can belong to B.
                // Restore B's snapshot, then project only the linked fields.
                b.restoreMeter(back.meter ?? .recorded,sequence:back.sequence,standby:back.standby)
                syncTrackMeter()
                b.dj=back.dj ?? DeckFilter()
                b.speed=back.speed ?? .normal
                b.values=back.controls;b.pool.set(8,back.seed);b.stamp=back.seed
            }
        default:break
        }
    }
    // C and Shift+E may overlap. Releasing one never cancels the other.
    private var directScatter=false,shortcutScatter=false
    private func syncScatter(){
        let on=directScatter || shortcutScatter
        if on != scattering{scattering=on;pool.set(7,on ? 2:0)}
    }
    func pressScatter(_ down:Bool){
        directScatter=down && ready && !compare
        syncScatter()
    }
    // Latch Shift on the initial press. Changing modifiers while holding
    // a pad never flips a scatter into an echo or vice versa.
    func pressE(_ down:Bool,shift:Bool=false,fromOnward:Bool?=nil){
        if down && (echoing || shortcutScatter){return}
        let on=down && ready && !compare
        shortcutScatter=on && shift;syncScatter()
        let send=on && !shift
        if echoing != send {
            if send{echoOnward=fromOnward ?? (cutting || freezing)}
            echoing=send;pool.set(echoOnward ? 24:14,send ? 1:0)
            if !send{echoOnward=false}
        }
    }
    func reverb(_ down:Bool,fromOnward:Bool?=nil){
        let on=down && ready && !compare
        if on != reverberating {
            if on{roomOnward=fromOnward ?? (cutting || freezing)}
            reverberating=on;pool.set(roomOnward ? 25:19,on ? 1:0)
            if !on{roomOnward=false}
        }
    }
    private func pressResonate(_ down:Bool){
        let on=down && ready && !compare
        guard on != resonate else{return}
        resonate=on
        pool.set(163,on ? 1:0)
        if on && route(.resonate) == .b && secondPlayer?.ready != true {
            warnRoute("共振 · 请先载入 B 轨或选 A+B")
        }
    }
    // The return target is latched at E or D key-down. Releasing F first
    // leaves that throw on the captured sound until E or D is released.
    func cut(_ down:Bool){
        let on=down && ready && !compare && pool.get(22)>=0
        if cutting != on{cutting=on;pool.set(21,on ? 1:0)}
    }
    func freeze(_ down:Bool){
        let on=down && ready && !compare && pool.get(35)>=0
        if freezing != on {freezing=on;pool.set(34,on ? 1:0)}
    }
    func spaceOut(_ down:Bool){
        let on=down && ready && !compare
        if sparse != on {sparse=on;pool.set(26,on ? 1:0)}
    }
    func answer(){
        guard ready,!compare else{return}
        let choice=route(.reply)
        let b=secondPlayer
        if choice == .b && b?.ready != true {warnRoute("过门 · 请先载入 B 轨或选 A+B");return}
        let lane=choice == .b ? b:self
        if choice != .both,let lane {
            if lane.trackGain.rounded()==0 {warnRoute("过门 · "+choice.label+" 轨已静音");return}
            if lane.pool.get(1)==0 {warnRoute("过门 · "+choice.label+" 轨密度为 0");return}
        }else if (trackGain.rounded()==0 || pool.get(1)==0) &&
                    (b?.ready != true || b?.trackGain.rounded()==0 || b?.pool.get(1)==0){
            warnRoute("过门 · 请调高一轨的音量和密度");return
        }
        warnRoute()
        if previewSlot(.reply)==nil{sprout_fill_preset(pool.core,-1,0,0)}
        pool.set(28,1)
    }
    private func clearPhrase(){
        spaceOut(false)
        pool.set(28,2)
        thin=0;replyStage=0;replyLeft=0;replyOnB=false
    }
    func original(_ enable:Bool){
        let flag=enable && anyLoop
        if flag != compare{
            if flag{clearActivePads()}
            compare=flag;pool.set(13,flag ? 1:0)
        }
    }
    // A held input owns the action it started. Shift+E belongs to C even
    // when Shift comes up first. The onscreen pad and keyboard may overlap.
    private struct Press:Hashable { let pad:Int;let pointer:Bool }
    private var heldInputs=[Press:Int]()
    private func releasePad(_ pad:Int){
        heldInputs=heldInputs.filter{$0.value != pad}
        switch pad{
        case 2:pressE(false)
        case 4:reverb(false)
        case 5:cut(false)
        case 6:spaceOut(false)
        case 8:freeze(false)
        case 9:pressScatter(false)
        case 10:releaseUnisonPad()
        case 11:pressResonate(false)
        default:break
        }
        focusTonePad(pad,false)
    }
    func fxEdge(_ pad:Int,_ down:Bool,shift:Bool=false,pointer:Bool=false){
        let source=Press(pad:pad,pointer:pointer)
        if !down{
            guard let action=heldInputs.removeValue(forKey:source),
                  !heldInputs.values.contains(action) else{return}
            releasePad(action)
            return
        }
        guard heldInputs[source]==nil,!compare else{return}
        let action=pad==2 && shift ? 9:pad
        // Keyboard and pointer share a single G press. Only the first
        // edge toggles the fill and only the last release ends its preview.
        if action==7{
            guard playing else{return}
            let first = !heldInputs.values.contains(action)
            heldInputs[source]=action
            if first {focusTonePad(action,true);answer()}
            return
        }
        let latch=isToggle(action)
        func state(_ active:Bool)->Bool{latch ? !active:true}
        // Publish a pre-held number before the gate's first render block,
        // including the initial capture for F/V. On release close the gate
        // first, then put the original working parameters back.
        func gate(_ active:Bool,_ set:(Bool)->Void){
            let on=state(active)
            if on && ready {focusTonePad(action,true)}
            set(on)
            if !on {focusTonePad(action,false)}
        }
        switch action{
        case 2:gate(echoing){pressE($0)}
        case 4:gate(reverberating){reverb($0)}
        case 5:gate(cutting,cut)
        case 6:gate(sparse,spaceOut)
        case 8:gate(freezing,freeze)
        case 9:gate(scattering,pressScatter)
        case 11:gate(resonate,pressResonate)
        case 10:
            guard cooking == .idle,!busy,!dubArmed else{return}
            guard canUnison || unisonPadOn else{
                cookUnisonPage=true
                #if !CHECK
                showCookPanel(openOnly:true)
                #endif
                return
            }
            if state(unisonPadOn) != unisonPadOn{
                let legacy=unison==nil
                if legacy{legacyPadActive=false}
                toggleUnison()
                if legacy{legacyPadActive=cookActive}
            }
        default:return
        }
        guard ready else{return}
        if !latch {heldInputs[source]=action}
    }
    var unisonPadOn:Bool{unison == nil ? cookActive:unisonEnabled}
    private func releaseUnisonPad(){
        if unisonEnabled{setUnisonEnabled(false)}
        if legacyPadActive && cookActive {
            legacyPadActive=false
            swapCook()
        }
    }
    var legacyPadActive=false
    func releaseMomentary(){
        cancelSpeedHolds()
        clearToneDigits()
        releasePad(7)
        for pad in Self.triggerPads where !isToggle(pad){releasePad(pad)}
        if compare{original(false)}
    }
    private func clearActivePads(){
        clearToneDigits()
        toneTargets.removeAll()
        heldInputs.removeAll()
        releaseUnisonPad();pressScatter(false);pressE(false);reverb(false);pressResonate(false)
        cut(false);freeze(false);clearPhrase()
    }
    func releaseEffects(){clearActivePads();original(false)}
    // Carry only latched gestures across a graph rebuild. Keep each throw
    // on its original source even when the F/V key was already released.
    func heldFXSnapshot(keepUnison:Bool=true)->()->Void{
        let e=echoing && isToggle(2),d=reverberating && isToggle(4)
        let f=cutting && isToggle(5),v=freezing && isToggle(8)
        let s=sparse && isToggle(6),c=scattering && isToggle(9)
        let u=keepUnison && unisonEnabled && isToggle(10)
        let h=resonate && isToggle(11)
        let sendE=echoOnward,sendD=roomOnward
        // A project or file change restores held gates in signal order.
        // Preserve the player's last target, but never a held digit.
        let savedOrder=toneTargets.filter{$0 != 7 && isToggle($0)}
        return { [weak self] in
            guard let self else{return}
            if f{self.cut(true)}
            if v{self.freeze(true)}
            if e{self.pressE(true,fromOnward:sendE)}
            if d{self.reverb(true,fromOnward:sendD)}
            if s{self.spaceOut(true)}
            if c{self.pressScatter(true)}
            if h{self.pressResonate(true)}
            self.toneTargets=savedOrder
            if u{self.setUnisonEnabled(true)}
        }
    }
    func persist(_ defaults:UserDefaults = .standard){
        guard ready,!bank.paths.isEmpty else{return}
        tones.persist(defaults)
        if busy {
            // A global edit can complete while the next bank loads. Keep
            // only these fields current in the last committed session.
            if let bytes=defaults.data(forKey:Self.storage),
               var old=try? JSONDecoder().decode(Session.self,from:bytes),old.valid {
                captureEffects(into:&old.current)
                old.toggleFX=toggleFX
                old.triggerOverrides=triggerOverrides.isEmpty ? nil:triggerOverrides.mapValues{$0.rawValue}
                if old.valid,let data=try? JSONEncoder().encode(old){defaults.set(data,forKey:Self.storage)}
            }
            return
        }
        projects.persist(defaults)
        var session=Session(paths:portablePaths,lengths:bank.files.map{$0.n},kind:mode.rawValue,
            current:snapshot,locked:held,saved:memory,volume:volume,lockTempo:lockTempo,cooked:cookActive ? cookSlot?.recipe:nil,voicePath:cookActive ? pool.speech?.savedURL?.path:nil,regionID:region?.id,quick:quickSettings,duet:savedUnison,trackLevel:trackGain,unmuteLevel:unmuteLevel,second:secondRecord,selectedB:editB,toggleFX:toggleFX,
            triggerOverrides:triggerOverrides.isEmpty ? nil:triggerOverrides.mapValues{ $0.rawValue },downbeats:downbeats.isEmpty ? nil:downbeats,unfocused:unfocused.isEmpty ? nil:unfocused)
        session.importGrid=bank.importGrid
        session.selectionID=projects.selectionID
        session.phraseSettings=phraseSettings
        if let key=activeProjectAudio,!key.isEmpty {
            let selected=projects.slots[projects.selected]
            if selected?.quickAudio == key, let mix=selected?.quickMix {
                session.projectAudio=key
                session.projectMix=quickAudioEdited ? mix : ProjectCookMix(self)
                // Never attach an unsaved second recording, its path or its plan
                // to an archived voice. The archive owns all source audio.
                session.duet=nil
                session.voicePath=nil
                session.cooked=nil
                if quickAudioEdited {
                    var savedMix=mix.quick
                    savedMix.channel=cookChannel
                    session.quick=savedMix
                    session.phraseSettings=mix.phraseSettings
                    session.current.sound=mix.active ? mix.sound:nil
                    if let side=mix.active ? mix.cookedSide : mix.originalSide {
                        session.current.seed=side.seed
                        session.current.controls=side.controls
                        session.current.feel=side.feel
                        session.locked=side.locked
                        session.saved=side.locked ? session.current:nil
                    }
                }
            }
        }
        if let data=try? JSONEncoder().encode(session){defaults.set(data,forKey:Self.storage)}
    }
    var portablePaths:[String]{
        bank.paths.map{path -> String in
            if path==demo?.path{return "@demo"}
            if region?.id==Factory.regionID && path==Factory.drum?.url.path{return "@factory-drum"}
            if let clip=World.signature.first(where:{$0.url.path==path}){return "@signature/"+clip.url.lastPathComponent.lowercased()}
            if let clip=World.latin.first(where:{$0.url.path==path}){return "@latin/"+clip.url.lastPathComponent}
            if let clip=china.first(where:{$0.url.path==path}){return "@lion/"+clip.url.lastPathComponent}
            if let clip=fieldGroups.flatMap({$0.1}).first(where:{$0.url.path==path}){return "@odd/"+clip.url.deletingPathExtension().lastPathComponent}
            return path
        }
    }
    func reopen(_ defaults:UserDefaults = .standard){
        ProjectAudioStore.pruneRetired(defaults,sessionData:defaults.data(forKey:Self.storage))
        let existingShelf=defaults.data(forKey:PlaybackProjects.key) != nil
        let storedSelection=projects.restore(defaults)
        ProjectAudioStore.retainOlderFiles(projects)
        restoreTones(defaults)
        // Resume the last four-knob version, including its locked performance.
        // Never write into either of the older preference domains.
        var saved=defaults.data(forKey:Self.storage)
        let upgrading = saved == nil && !(existingShelf && storedSelection) && Factory.canMigrate(defaults)
        if upgrading {
            for version in (447...535).reversed() where saved==nil {
                saved=Self.priorSession(version,domain:defaults.persistentDomain(forName:"local.jiwan.OOF.v\(version)"))
            }
            if saved==nil {saved=defaults.persistentDomain(forName:"local.jiwan.OOF.share.v447")?["OOFSessionV447"] as? Data}
            if saved==nil {saved=defaults.persistentDomain(forName:"local.jiwan.OOF.v446")?["OOFSessionV446"] as? Data
                ?? defaults.persistentDomain(forName:"local.jiwan.OOF.v445")?["SproutSessionV445"] as? Data}
            for version in (424...444).reversed() where saved==nil{
                let domain="local.jiwan.Sprout.v\(version)"
                if let bytes=defaults.persistentDomain(forName:domain)?["SproutSessionV\(version)"] as? Data{
                    saved=bytes
                    break
                }
            }
        }
        func recoverSelection() {
            if storedSelection || (saved == nil && defaults === UserDefaults.standard) {
                self.recallProject(self.projects.selected,firstLaunch:true,defaults:defaults)
            } else {
                self.restoreFactory(preservingEffects:saved != nil || defaults.data(forKey:FXBank.storage) != nil)
            }
        }
        if let data=saved,
           var s=try? JSONDecoder().decode(Session.self,from:data),
           s.valid {
            downbeats=s.downbeats ?? [:]
            unfocused=s.unfocused ?? []
            if upgrading { ProjectAudioStore.migrateSession(&s,shelf:projects) }
            // A stale resume key must not load a different slot's recording.
            if (storedSelection && projects.selectionID != nil && s.selectionID != projects.selectionID)
                || ProjectAudioStore.hasStaleSession(s,shelf:projects,defaults:defaults) {
                recallProject(projects.selected,firstLaunch:true,defaults:defaults)
                return
            }
            let source=SavedSource(self,paths:s.paths,lengths:s.lengths,grid:s.importGrid)
            if source.canLoad {
                load(source.originals,restoring:s,onInvalidSession:recoverSelection,restoredSource:source)
                return
            }
        }
        recoverSelection()
    }
    func resolveTracks(_ paths:[String])->[URL]{
        paths.compactMap{p in
                if p=="@demo" {return demo}
                if p=="@factory-mix" {return nil}
                if p=="@factory-drum" {return Factory.drum?.url}
                if p.hasPrefix("@signature/"){return World.signature.first{"@signature/"+$0.url.lastPathComponent.lowercased()==p}?.url}
                if p.hasPrefix("@latin/"){return World.latin.first{"@latin/"+$0.url.lastPathComponent==p}?.url}
                if p.hasPrefix("@lion/"){return china.first{"@lion/"+$0.url.lastPathComponent==p}?.url}
                if p.hasPrefix("@odd/"),let id=Int(p.dropFirst(5)){return FieldBank.installed(id)}
                guard p.hasPrefix("/") else{return nil}
                return URL(fileURLWithPath:p)
            }
    }
    // Copy the last complete performance *before* opening the save panel.
    // The capture is pre-monitor volume. No render-thread file I/O.
    func take()->[Float]?{
        let maxFrames=48_000*24+16
        guard sprout_saved_frames(pool.core)>0 else{return nil}
        var samples=[Float](repeating:0,count:2*maxFrames)
        let n=Int(sprout_copy(pool.core,&samples,Int32(maxFrames)))
        guard n>0 else{return nil}
        samples.removeLast(samples.count-n*2)
        return samples
    }
    static func write(_ samples:[Float],to url:URL)throws{
        let n=samples.count/2
        guard n>0,samples.count.isMultiple(of:2),n<=Int(AVAudioFrameCount.max),
              let f=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2),
              let b=AVAudioPCMBuffer(pcmFormat:f,frameCapacity:AVAudioFrameCount(n)) else{
            throw CocoaError(.fileWriteUnknown)
        }
        b.frameLength=b.frameCapacity
        let left=b.floatChannelData![0],right=b.floatChannelData![1]
        for i in 0..<n{left[i]=samples[2*i];right[i]=samples[2*i+1]}
        try writeWAV(b,to:url)
    }
    // Write, close and verify a sibling first. A failed write (e.g. disk
    // full) must never truncate a previous export of the same name.
    static func writeWAV(_ pcm:AVAudioPCMBuffer,to url:URL)throws{
        guard url.isFileURL,url.pathExtension.lowercased()=="wav",Bank.validPCM(pcm) else{
            throw CocoaError(.fileWriteUnknown)
        }
        let fm=FileManager.default
        let temp=url.deletingLastPathComponent().appendingPathComponent("."+UUID().uuidString+".wav")
        defer{try? fm.removeItem(at:temp)}
        let format:[String:Any]=[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:pcm.format.sampleRate,
            AVNumberOfChannelsKey:Int(pcm.format.channelCount),AVLinearPCMBitDepthKey:24,AVLinearPCMIsFloatKey:false,
            AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false]
        try autoreleasepool {
            let file=try AVAudioFile(forWriting:temp,settings:format,commonFormat:.pcmFormatFloat32,interleaved:false)
            try file.write(from:pcm)
        }
        let verify=try AVAudioFile(forReading:temp)
        guard verify.length==Int64(pcm.frameLength), verify.processingFormat.channelCount==pcm.format.channelCount,
              verify.processingFormat.sampleRate==pcm.format.sampleRate else{throw CocoaError(.fileWriteUnknown)}
        if fm.fileExists(atPath:url.path) {
            let attributes=try fm.attributesOfItem(atPath:url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else{throw CocoaError(.fileWriteUnknown)}
            _=try fm.replaceItemAt(url,withItemAt:temp)
        } else {
            try fm.moveItem(at:temp,to:url)
        }
    }
    // Both save panels protect both decks, including paths that resolve
    // to the same file via a symlink, case variation, or hard link.
    func overwritesSource(_ url:URL,includeVoice:Bool)->Bool{
        var paths=bank.paths+(secondPlayer?.bank.paths ?? [])
        // Quick Cook and Unison can hold two different recordings. When
        // saving a voice only that same take may replace its own file.
        let saving=includeVoice ? nil:voice
        for clip in [pool.speech,cookSlot?.other.speech,unison?.voice] {
            if clip !== saving,let saved=clip?.savedURL{paths.append(saved.path)}
        }
        let dest=url.resolvingSymlinksInPath()
        let ident=(try? dest.resourceValues(forKeys:[.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
        return paths.contains{ path in
            let source=URL(fileURLWithPath:path).resolvingSymlinksInPath()
            if dest.path==source.path{return true}
            guard let ident,let other=try? source.resourceValues(forKeys:[.fileResourceIdentifierKey]).fileResourceIdentifier else{return false}
            return ident.isEqual(other)
        }
    }
    func export(){
        guard let audio=take() else {notice="播完一轮后就能保存";return}
        releaseMomentary()
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.wav]
        let df=DateFormatter();df.dateFormat="yyyyMMdd-HHmmss"
        panel.nameFieldStringValue="OOF-Loop-\(df.string(from:Date())).wav"
        panel.title="保存最近一次完整循环"
        panel.message=String(format:"已截取 %.2f 秒 · 48 kHz / 24 bit · 立体声",Double(audio.count)/96000)
        guard panel.runModal() == .OK, let dest=panel.url else{return}
        if overwritesSource(dest,includeVoice:true){
            notice="请另存，避免覆盖正在使用的素材";return
        }
        do{
            try Self.write(audio,to:dest)
            notice=String(format:"已保存 %.2f 秒 WAV",Double(audio.count)/96000)
        } catch {notice="写入失败，请换一个保存位置"}
    }
}
