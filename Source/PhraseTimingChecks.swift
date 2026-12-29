import Foundation
import AVFoundation

enum PhraseTimingChecks {
    static func run(){
        func take(_ n:Int,_ hits:[Int])->Sample {
            let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
            let p=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n))!
            p.frameLength=p.frameCapacity
            let data=p.floatChannelData!
            for c in 0..<2 {data[c].initialize(repeating:0,count:n)}
            for i in hits{data[0][i]=0.25;data[1][i] = -0.25}
            return Sample(data:p,name:"Timing fixture")
        }
        let four=RecordWindow(host:0,step:0.125,bar:16,unit:4)
        let hits=[720,12100,22848,31600,49248,72192]
        let clip=take(96000,hits)
        let map=PhraseTiming.markers(clip,window:four,bars:1)
        precondition(map.map{$0.source}==[720,22848,49248])
        precondition(map.map{$0.target}==[202,23677,48349])
        for i in hits{precondition(clip.l[i]==0.25 && clip.r[i] == -0.25)}
        for point in map{precondition(clip.peak(Int(point.target))==0)}
        // No quantization of the rests, triplets or the laid-back eighths.
        let swung=take(96000,[0,12900,24000,37020,48000,60960,72000,80000,88000])
        precondition(PhraseTiming.markers(swung,window:four,bars:1).isEmpty)
        let held=take(96000,[])
        for i in 6000..<96000 {held.l[i]=0.25*sin(2*Float.pi*Float(i-6000)/800)}
        precondition(PhraseTiming.markers(held,window:four,bars:1).isEmpty)

        let mixed=RecordWindow(host:0,step:0.125,bar:10,unit:2,pattern:[10,14])
        let pickup=take(144000,[58848,89170,142848])
        let marks=PhraseTiming.markers(pickup,window:mixed,bars:2)
        precondition(marks.count==1 && marks[0].source==89170 && marks[0].target==89768)
        // 3/4 -> 3/8. 400 ms of late stop crosses the short measure's
        // midpoint; an empty capture must not become a new 750 ms bar.
        let uneven=RecordWindow(host:0,step:0.125,bar:12,unit:4,pattern:[12,6])
        let (stopped,one)=uneven.phraseAudio(take(91_200,[12_000,70_800]))!
        precondition(one==1 && stopped.n==72_000 && stopped.peak(70_800)==0.25)
        let (rest,two)=uneven.phraseAudio(take(108_000,[12_000]))!
        precondition(two==2 && rest.n==108_000)
        // A new phrase needs its own bar, even when we stop immediately
        // after it, or the entire measure before its onset was silent.
        for attacks in [[12_000,96_000],[96_000]]{
            let (continued,count)=four.phraseAudio(take(99_840,attacks))!
            precondition(count==2 && continued.n==192_000 && continued.r[96_000] == -0.25)
        }
        let ringing=take(99_840,[])
        for i in 84_000..<ringing.n {
            ringing.l[i]=0.20*sinf(Float(i-84_000)*Float.pi/80)
            ringing.r[i] = -ringing.l[i]
        }
        let (sustain,count)=four.phraseAudio(ringing)!
        precondition(count==1 && sustain.n==ringing.n && sustain.l[99_800]==ringing.l[99_800])
        print("PASS: late stop after a short bar, exact trailing rest, new downbeat and stereo sustain across the boundary")
        let second=take(144000,[60900])
        let start=PhraseTiming.markers(second,window:mixed,bars:2)
        precondition(start.count==1 && start[0].target==60252)
        let fast=RecordWindow(host:0,step:0.0625,bar:16,unit:4)
        let run=take(576000,(0..<192).map{$0*3000+480})
        let edits=PhraseTiming.markers(run,window:fast,bars:12)
        precondition(edits.count==128)
        for i in 1..<edits.count{
            precondition(edits[i-1].source<edits[i].source && edits[i-1].target<edits[i].target)
        }
        precondition(edits.last!.source>560_000)

        // Regression: the straight sixteenth grid previously *increased*
        // timing error for slightly late triplets. Check destinations in
        // frames, with an eighth rest, a swung beat and a second meter.
        let drift=[720,720,600,520,-420,540,570,480,540,-540,620,480]
        func correct(_ expected:[Int],_ offsets:[Int],_ window:RecordWindow=four,
                     bars:Int=1,n:Int=96000)->[Int]{
            let source=zip(expected,offsets).map(+)
            let audio=take(n,source)
            let marks=PhraseTiming.markers(audio,window:window,bars:bars)
            let table=Dictionary(uniqueKeysWithValues:marks.map{(Int($0.source),Int($0.target))})
            let actual=source.map{table[$0] ?? $0}
            precondition(actual==actual.sorted() && actual.count==expected.count)
            for i in source{precondition(audio.l[i]==0.25 && audio.r[i] == -0.25)}
            return actual
        }
        func error(_ actual:[Int],_ reference:[Int])->Double{
            let total=zip(actual,reference).reduce(0){$0+abs($1.0-$1.1)}
            return Double(total)/(48*Double(reference.count))
        }
        for gap in [4_000,8_000,16_000]{
            let pattern=(0..<min(12,96000/gap)).map{$0*gap}
            let result=correct(pattern,drift)
            let ms=error(result,pattern)
            precondition(ms<2.5)
            print("PASS: local triplet gap",gap,"mean absolute destination error (ms)",ms)
        }
        let rests=(0..<6).map{12000+$0*8000}
        let shifted=correct(rests,drift)
        precondition(shifted[0]>=12000 && error(shifted,rests)<2.5)
        let twoBars=[60_000,68_000,76_000,84_000,92_000,100_000]
        let found=correct(twoBars,drift,mixed,bars:2,n:144000)
        precondition(found[0]>=60_000 && error(found,twoBars)<2.5)
        let duple=[0,12_000,24_000,36_000,48_000,60_000,72_000,84_000]
        let late=correct(duple,[1920,2160,2070,2000,1900,2050,2100,1920])
        precondition(error(late,duple)<7)
        let swing=[0,15_000,24_000,39_000,48_000,63_000,72_000,87_000]
        let corrected=correct(swing,Array(repeating:720,count:8))
        precondition(error(corrected,swing)<2.5)
        let flam=take(96000,[12000,14112])
        precondition(PhraseTiming.markers(flam,window:four,bars:1).isEmpty)
        // One bar which really changes subdivision.
        let changes=[0,6000,12000,18000,24000,32000,40000,48000,60000,72000,84000]
        precondition(error(correct(changes,drift),changes)<3.5)
        print("PASS: independent straight, swing and triplet positions, flams, shifted pickups and a silent first bar")
        print("PASS: phrase onset correction keeps stereo PCM, pickups, rests, swing, triplets and sustained tones; mixed 5/8+7/8 and bounded dense edits")
    }
}
