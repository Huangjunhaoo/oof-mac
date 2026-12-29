import Foundation
import AVFoundation

func runGrooveTempoChecks() {
    // Synthetic drum impulses, no filenames or embedded clues. Invert the
    // right channel so a detector that sums to mono cannot pass by accident.
    func loop(_ bpm:Double,_ steps:Int,_ bars:Int,_ pulse:Int,_ rate:Double=48000)->Sample {
        let n=Int((Double(steps*bars)*15*rate/bpm).rounded())
        let format=AVAudioFormat(standardFormatWithSampleRate:rate,channels:2)!
        let p=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n))!
        p.frameLength=p.frameCapacity
        let s=Sample(data:p,name:"test.wav")
        s.l.initialize(repeating:0,count:n)
        s.r.initialize(repeating:0,count:n)
        for i in stride(from:0,to:steps*bars,by:2) {
            let t=Int((Double(i)*rate*15/bpm).rounded())
            let gain:Float=i%steps==0 ? 1 : i%steps%pulse==0 ? 0.75:0.25
            for j in 0..<min(600,n-t) {
                let v=gain*exp(-Float(j)/90)*sin(Float(j)*0.12)
                s.l[t+j]=v;s.r[t+j] = -v
            }
        }
        return s
    }
    for (tempo,steps,bars,pulse,signature) in [(72.5,16,2,4,"4/4"),(96.0,16,1,4,"4/4"),(123.4,16,4,4,"4/4"),
        (110,12,2,4,"3/4"),(105,12,4,6,"6/8"),(88,14,2,2,"7/8"),(128,10,4,2,"5/8")] {
        let clip=loop(tempo,steps,bars,pulse,44100)
        for hint in [nil,signature] {
            let got=GrooveTempo.detect(clip,bpm:nil,meter:hint)!
            precondition(abs(got.bpm-tempo)<0.05 && got.meter==signature && got.bars==bars,
                         "Expected \(tempo) \(signature) × \(bars), got \(got)")
        }
    }
    let plain=loop(125,16,2,4)
    let conflict=GrooveTempo.detect(plain,bpm:137,meter:"4/4")!
    precondition(!conflict.confident && abs(conflict.bpm-125)<0.05)
    let half=GrooveTempo.detect(plain,bpm:62.5,meter:"4/4")!
    precondition(half.confident && half.bars==1 && abs(half.bpm-62.5)<0.05)
    plain.l.update(repeating:0,count:plain.n);plain.r.update(repeating:0,count:plain.n)
    precondition(GrooveTempo.detect(plain,bpm:nil,meter:nil)==nil)
    plain.l[0]=1
    precondition(GrooveTempo.detect(plain,bpm:nil,meter:nil)==nil)
    print("PASS: PCM loop clock, unnamed 4/4, 3/4, 6/8, 7/8 and 5/8, tempo hint conflicts, silence and one-shot")
}
