import Foundation

struct GrooveTempoResult {
    let bpm:Double
    let meter:String
    let bars:Int
    let confident:Bool
}

// Offline, for a complete loop. Duration fixes the exact clock of a candidate;
// attacks decide which clock is supported. No resampling or time stretching.
enum GrooveTempo {
    private struct Hit {
        let time:Double, weight:Double
    }
    private static func attacks(_ sample:Sample)->[Hit] {
        let rate=sample.sr,hop=max(1,Int(rate*0.005)),l=sample.l,r=sample.r
        defer{withExtendedLifetime(sample){}}
        // A peak envelope and a separate high-frequency envelope catch kicks
        // and quiet hats alike. Never sum the channels (antiphase recordings).
        var body=0.0,edge=0.0,lastL=0.0,lastR=0.0,peak=0.0
        var hits=[Hit]()
        for start in stride(from:0,to:sample.n,by:hop){
            var level=0.0,change=0.0
            for i in start..<min(sample.n,start+hop) {
                let a=Double(l[i]),b=Double(r[i])
                level=max(level,abs(a),abs(b))
                change=max(change,abs(a-lastL),abs(b-lastR))
                lastL=a;lastR=b
            }
            let flux=max(0,level-body)+0.55*max(0,change-edge)
            body=max(level,body*0.91)
            edge=max(change,edge*0.87)
            guard flux>0.00001 else{continue}
            let hit=Hit(time:Double(start)/rate,weight:flux)
            peak=max(peak,flux)
            if let last=hits.last,hit.time-last.time<0.038 {
                if flux>last.weight {hits[hits.count-1]=hit}
            }else{hits.append(hit)}
        }
        return hits.filter{$0.weight>=peak*0.085}
    }

    private struct Meter {
        let text:String
        let steps:Int
        let pulse:Int
        init?(_ text:String){
            let fields=text.split(separator:"/",omittingEmptySubsequences:false)
            guard fields.count==2,let n=Int(fields[0]),let d=Int(fields[1]),
                  (2...15).contains(n),[2,4,8].contains(d),n*16/d<=60 else{return nil}
            self.text="\(n)/\(d)"
            steps=n*16/d
            pulse=d==8 ? (n%3==0 ? 6:2):(d==2 ? 8:4)
        }
    }
    private static let meters=["4/4","3/4","6/8","7/8","5/8","5/4","9/8","11/8","13/8","15/8"].compactMap{Meter($0)}
    private struct Candidate {
        let result:GrooveTempoResult
        let score:Double
    }

    static func detect(_ sample:Sample,bpm:Double?,meter:String?)->GrooveTempoResult? {
        let seconds=sample.duration
        guard (8000...384000).contains(sample.sr),(0.24...384.01).contains(seconds),
              sample.n<=9_000_000 else{return nil}
        let hits=attacks(sample)
        guard let first=hits.first,let last=hits.last,hits.count>=2,
              last.time-first.time>seconds*0.22 else{return nil}
        let total=hits.reduce(0){$0+$1.weight}
        let reference=hits.reduce(0.0){max($0,$1.weight)}*0.7
        let hint=bpm.flatMap{(40...240).contains($0) ? $0:nil}
        let explicit=meter.flatMap{Meter($0)}
        var best:Candidate?,second:Candidate?
        for grid in explicit.map({[$0]}) ?? meters {
            for bars in 1...(1024/grid.steps) {
                let steps=grid.steps*bars
                let tempo=Double(steps)*15/seconds
                guard tempo>=39.995 && tempo<=240.005 else{continue}
                let tagged=hint.map{abs($0-tempo)<=max(0.12,tempo*0.01)} ?? false
                let pulseCount=steps/grid.pulse
                let units=Double(steps)/seconds
                let tolerance=min(0.34,max(0.14,0.031*units))
                var fit=0.0,strong=0.0,eighths=0.0,barsHit=0.0,occupied=0.0,previous = -1
                for hit in hits {
                    let x=hit.time*units
                    let point=Int(x.rounded())
                    let distance=abs(x-Double(point))
                    let weight=hit.weight*max(0,min(1,1.5-distance/tolerance))
                    fit+=weight
                    if point.isMultiple(of:2){eighths+=weight}
                    if point.isMultiple(of:grid.steps){barsHit+=weight}
                    if point.isMultiple(of:grid.pulse) {
                        strong+=weight
                        if weight>0.5*hit.weight && point != previous && point<steps {
                            occupied+=min(1,weight/reference)
                            previous=point
                        }
                    }
                }
                fit/=total
                strong/=total
                let coverage=occupied/Double(pulseCount)
                // Reward strong attacks on the pulse, not just ever-finer
                // subdivisions. Balance double time against empty beats.
                // Match the preferred pulse in quarter notes, dotted quarters or half notes.
                let centre=grid.pulse==8 ? 210.0 : (grid.pulse==6 ? 154:113)
                let comfort=max(0,1-abs(log2(tempo/centre)))
                let common=grid.text=="4/4" ? 0.078 : grid.steps==12 ? 0.052 : 0
                let regularBars=bars.nonzeroBitCount==1 ? 0.06 : 0
                let rhythm=0.40*fit+0.13*strong+0.27*coverage+0.06*barsHit/total+0.04*eighths/total
                // A slow quarter-note pulse also fits dotted quarters
                // at 1.5× the speed. Look for intervening eighths before
                // inferring compound time from the audio by itself.
                let missingTriplets=grid.pulse==6 && eighths/total-strong<0.08
                let penalty=missingTriplets && explicit==nil ? 0.115:0
                let slow=tempo<60 ? (60-tempo)*0.010:0
                let score=rhythm+0.14*comfort+common+regularBars+(tagged ? 1.4:0)-penalty-slow
                let solid=fit>0.70 && coverage>=0.45 && hits.count>=4
                let confident=tagged || (hint==nil && solid && (55...190).contains(tempo))
                let result=GrooveTempoResult(bpm:min(240,max(40,tempo)),meter:grid.text,bars:bars,confident:confident)
                let candidate=Candidate(result:result,score:score)
                if score>(best?.score ?? -1){second=best;best=candidate}
                else if score>(second?.score ?? -1){second=candidate}
            }
        }
        guard let winner=best,winner.score>(explicit==nil ? 0.50:0.44),hits.count>=3 || winner.score>=1.35 else{return nil}
        let r=winner.result
        let ambiguous=second.map{winner.score-$0.score<0.045} ?? false
        return GrooveTempoResult(bpm:r.bpm,meter:r.meter,bars:r.bars,confident:r.confident && !ambiguous)
    }
}
