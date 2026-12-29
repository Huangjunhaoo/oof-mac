import Foundation
import AVFoundation

enum UnisonChecks {
    private static func scoreTiming(){
        func check(_ input:[Double],_ ticks:[Int],_ openingRest:Int?=nil){
            let grid=UnisonGrid.targets(input,length:16)
            precondition(grid.map{Int(($0*6).rounded())}==ticks)
            let book=RhythmScore(bar:16,bars:1,unit:4,groups:[4],positions:grid.map{$0/16})
            let marks=book.pages.flatMap{$0.marks}
            let notes=marks.filter{!$0.rest}
            precondition(notes.map{$0.step}==ticks && notes.map{$0.onset}==ticks)
            if let openingRest {
                precondition(marks[0].rest && marks[0].triplet && marks[0].duration==openingRest)
            }
        }
        check([0.01,2.49,4.02,6.51,8,10.5,12,14.5],[0,15,24,39,48,63,72,87])
        check([0.01,0.51,1.49,3.52],[0,3,9,21])
        check([2,15.8],[12,93])
        check([0.67,1.32],[4,8],4)
        check([1.34,2.65],[8,16],8)
        check([2.66,5.33],[16,32],16)
        print("PASS: score matches 32nd syncopation, swing, final pickup and three triplet rests")
        let cache=RhythmScore.Cache()
        func page(_ bar:Int=16,_ bars:Int=1,_ unit:Int=4,_ groups:[Int]=[4],_ last:Double=0.5)->RhythmScore{
            cache.score(bar:bar,bars:bars,unit:unit,groups:groups,positions:[0,last])
        }
        let first=page()
        for _ in 0..<96 {precondition(page() === first)}
        let other=page(16,1,4,[4],0.75)
        precondition(other !== first && other.pages[0].marks.last{!$0.rest}?.onset==72)
        let grouped=page(16,1,4,[2,2],0.75)
        let eighths=page(16,1,2,[2,2],0.75)
        let shorter=page(8,1,2,[2,2],0.75)
        let longer=page(8,2,2,[2,2],0.75)
        precondition(grouped !== other && eighths !== grouped && shorter !== eighths && longer !== shorter)
        precondition(longer.bars==2 && page() !== first)
        print("PASS: score reuses its pages across 96 ticks and refreshes on material and meter changes")
    }
    // Short, isolated test impulses. Their waveform and stereo traces let us
    // identify the actual chosen donor independently of its filename.
    static func checkKit(){
        scoreTiming()
        let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
        func fixture(_ name:String,_ freq:Double,_ level:Float,loop:Bool=false)->Sample{
            let n=loop ? 96_000:7200
            let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n))!
            pcm.frameLength=pcm.frameCapacity
            for c in 0...1{pcm.floatChannelData![c].initialize(repeating:0,count:n)}
            for start in (loop ? [0,24_000]:[0]){
                for i in 0..<6400{
                    let wave=sin(Double(i)*(2*Double.pi*freq/48000))
                    let v=level*Float(wave*exp(-Double(i)/1450))
                    pcm.floatChannelData![0][start+i]=start==0 ? v:v*0.25
                    pcm.floatChannelData![1][start+i]=start==0 ? v*0.25:v
                }
            }
            let grid=loop ? NativeGrid(numerator:4,denominator:4,bars:1,bpm:120):nil
            return Sample(data:pcm,name:name,native:grid)
        }
        let low=fixture("A",92,0.82),mid=fixture("B",1050,0.56),high=fixture("C",6400,0.22)
        let kit=[high,mid,low]
        do{
            // Feed the same gesture at two input gains. Alternating channel
            // polarity detects accidental mono summing in the touch reader.
            let levels:[Float]=[1,0.2,0.5,1,0.2,0.5]
            func measure(_ gain:Float,_ gesture:[Float])->UnisonTrack{
                let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:96000)!
                pcm.frameLength=pcm.frameCapacity
                let l=pcm.floatChannelData![0],r=pcm.floatChannelData![1]
                l.initialize(repeating:0,count:96000);r.initialize(repeating:0,count:96000)
                for (j,level) in gesture.enumerated(){
                    for k in 0..<2400{
                        let i=12000+j*12000+k
                        l[i]=gain*level*mid.l[k]
                        r[i]=j%2==0 ? -l[i]:l[i]
                    }
                }
                return UnisonTrack.analyze(Sample(data:pcm,name:"Velocity"),
                    clock:TakeClock(bar:16,step:0.125,phase:0),bpm:120,unit:4,
                    files:[mid],imported:true,secondary:[low])!
            }
            let take=measure(1,levels),quiet=measure(0.25,levels)
            precondition(take.eventCount==6 && quiet.eventCount==6 && take.grid==quiet.grid)
            precondition(take.drumGains==take.backingGains && take.drumGains==quiet.drumGains)
            let decoded=try! JSONDecoder().decode(UnisonPlan.self,from:JSONEncoder().encode(take.plan))
            let rebuilt=UnisonTrack(decoded,voice:take.voice,files:[mid])
            precondition(take.drumGains==rebuilt.drumGains && take.voice!.sample.data === rebuilt.voice!.sample.data)
            let pool=Pool([mid],.hits,secondary:true), core=pool.core
            sprout_set(core,0,1200);sprout_set(core,5,100);sprout_set(core,31,16);sprout_set(core,12,16)
            sprout_track_gain(core,0);sprout_material_mix(core,100,0);sprout_set(core,Int32(FXDrum),100)
            sprout_unison_publish(core,rebuilt.build()!);sprout_unison_follow(core,100)
            sprout_unison_mode(core,0);sprout_reset(core)
            var l=[Float](repeating:0,count:96000),r=l
            sprout_run(core,96000,&l,&r)
            precondition(sprout_unison_hits(core)==6 && l.prefix(12000).allSatisfy{$0==0})
            let peaks=levels.indices.map{j -> Float in
                let first=12000+j*12000
                return l[first..<(first+1200)].map{abs($0)}.max()!
            }
            for i in [0,3]{
                precondition(peaks[i]>0.4 && peaks[i+1]>0.07 && peaks[i]>3.2*peaks[i+1])
                precondition(peaks[i+2]>1.5*peaks[i+1] && peaks[i]>1.4*peaks[i+2])
            }
            print("PASS: U dynamic peaks",peaks,"same gesture at -12 dB, both kits, leading rest and project recall")
            // A single rimshot must not reduce the two soft rolls around
            // it to the same MIDI-like minimum. Inspect the rendered drum.
            let contour:[Float]=[0.035,0.06,0.09,1,0.09,0.06,0.035]
            let roll=measure(1,contour),soft=measure(0.25,contour)
            precondition(roll.eventCount==7 && roll.grid==soft.grid)
            precondition(roll.drumGains==soft.drumGains && roll.drumGains==roll.backingGains)
            sprout_unison_publish(core,roll.build()!);sprout_reset(core)
            sprout_run(core,96000,&l,&r)
            precondition(sprout_unison_hits(core)==7 && l.prefix(12000).allSatisfy{$0==0})
            let curve=contour.indices.map{j -> Float in
                let first=12000+j*12000
                return l[first..<(first+1200)].map{abs($0)}.max()!
            }
            print("U soft crescendo, accent and release",curve)
            for k in 0..<3{
                precondition(curve[k+1]>1.1*curve[k] && curve[5-k]>1.1*curve[6-k])
                precondition(abs(curve[k]-curve[6-k])<0.01)
            }
            precondition(curve[0]>0.12 && curve[3]>2.5*curve[2])
            let steady=measure(1,Array(repeating:0.5,count:7))
            precondition(steady.drumGains.max()!<=1.026*steady.drumGains.min()!)
            print("PASS: U preserves weak-note contours around a single accent without pumping even hits")
        }
        // At 120 BPM, 12,000 frames are an eighth note. The donor starts
        // at its first transient but the score must include that wait once.
        do{
            func analyze(_ attacks:[Int],frames:Int=96_000,imported:Bool)->UnisonTrack{
                let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames))!
                pcm.frameLength=pcm.frameCapacity
                for c in 0...1{
                    let channel=pcm.floatChannelData![c]
                    channel.initialize(repeating:0,count:frames)
                    for frame in attacks{
                        (channel+frame).update(from:mid.l,count:min(2_400,frames-frame))
                    }
                }
                let clock=TakeClock(bar:16,step:0.125,phase:imported ? 5:0)
                return UnisonTrack.analyze(Sample(data:pcm,name:"Lead-in"),clock:clock,bpm:120,unit:4,
                                           files:kit,imported:imported,signature:.four)!
            }
            // Twenty-four sixteenth triplets cannot be represented by
            // sixteen slots. The same take must support either dial end.
            let attacks=Array(stride(from:0,to:96_000,by:4000))
            let fine=analyze(attacks,imported:false)
            precondition(fine.plan.valid && fine.plan.played?.count==24 && fine.eventCount==24)
            precondition(fine.plan.events.count==16 && fine.eventCount==24)
            let archived=try! PropertyListEncoder().encode(fine.plan)
            let restoredFine=try! PropertyListDecoder().decode(UnisonPlan.self,from:archived)
            precondition(restoredFine.played==fine.plan.played && restoredFine.slots==fine.plan.slots)
            for (j,pos) in restoredFine.positions(barSize:16).enumerated(){
                precondition(abs(pos*96000-Double(attacks[j]))<=96)
            }
            let player=Player()
            let fixtureBank=Bank.read([URL(fileURLWithPath:"Sprout-Reggae-96bpm.wav")])
            player.install(fixtureBank,Pool(fixtureBank.files,.auto),.auto,true)
            let core=player.pool.core
            player.unisonFollow=63
            let stored=try! JSONDecoder().decode(QuickSettings.self,from:JSONEncoder().encode(player.quickSettings))
            player.unisonFollow=100;player.applyQuick(stored)
            precondition(player.unisonFollow==63)
            sprout_set(core,0,1200);sprout_set(core,31,16);sprout_set(core,12,16)
            sprout_track_gain(core,0);sprout_material_mix(core,100,0)
            sprout_unison_publish(core,fine.build()!);sprout_unison_mode(core,0)
            for amount in [0,100,0,100] {
                player.unisonFollow=amount
                sprout_reset(core)
                var left=[Float](repeating:0,count:96000),right=left
                sprout_run(core,96000,&left,&right)
                precondition(sprout_unison_hits(core)==fine.eventCount)
                do {
                    for t in attacks{
                        precondition(left[t..<(t+480)].contains{abs($0)>0.01})
                    }
                }
            }
            print("PASS: 24 triplet attacks survive the full follow range, exact time and preference round trips")
            let live=analyze([12_000,36_000],imported:false)
            let imported=analyze([12_000,36_000],imported:true)
            precondition(live.plan.slots==[2,6] && imported.plan.slots==live.plan.slots)
            precondition(analyze([0,24_000],imported:true).plan.slots==[0,4])
            precondition(analyze([12_000,94_800],imported:false).plan.slots==[2,15])
            let delayed=analyze([96_000],frames:108_000,imported:true)
            precondition(delayed.plan.bars==2 && delayed.plan.slots==[16])
            // A late stop must not promote an attack heard before the line.
            let late=analyze([12_000,94_800],frames:97_920,imported:false)
            precondition(late.plan.bars==1 && late.plan.slots==[2,15] && late.voice!.original.n==97_920)
            precondition(late.grid==[0.125,15.5/16])
            let oldTimes=late.plan.recipe.hits.map{hit in
                (Double(late.plan.recipe.timing!.offset)+(Double(late.voice!.sample.n)*Double(hit.position)).rounded())/192000
            }
            let broken=UnisonPlan(recipe:late.plan.recipe,bar:16,bars:2,slots:[2,16],unit:4,played:oldTimes)
            let repaired=UnisonTrack(broken,voice:late.voice,files:kit)
            precondition(repaired.plan.bars==1 && repaired.grid==late.grid)
            let next=analyze([0,95_200,104_000,112_000],frames:124_000,imported:false)
            precondition(next.plan.bars==2 && next.grid!.count==4)
            for (x,y) in zip(next.grid!,[0.0,16,16+4.0/3,16+8.0/3]){precondition(abs(x*32-y)<1e-6)}
            let line=analyze([864,11_244,24_860,34_997,48_744,59_633,72_640,83_196],imported:false)
            precondition(line.grid==[0,0.125,0.25,0.375,0.5,0.625,0.75,0.875])
            precondition(line.grid != line.plan.played)
            let repeatLine=UnisonTrack(try! JSONDecoder().decode(UnisonPlan.self,from:JSONEncoder().encode(line.plan)),voice:line.voice,files:kit)
            precondition(repeatLine.grid==line.grid && repeatLine.voice!.original.n==96_000)
            // Schedule actual U drums, rather than checking only the notation.
            let pulse=fixture("Grid drum",210,0.5)
            let u=UnisonTrack(line.plan,voice:line.voice,files:[pulse])
            sprout_unison_publish(core,u.build()!);sprout_unison_follow(core,100)
            sprout_unison_mode(core,0);sprout_reset(core)
            var out=[Float](repeating:0,count:96000),other=out
            sprout_run(core,96000,&out,&other)
            precondition(sprout_unison_hits(core)==8)
            for j in 0..<8 {
                let frame=j*12000
                precondition(out[frame..<(frame+96)].contains{abs($0)>0.15})
                if j>0{precondition(out[(frame-1536)..<frame].allSatisfy{$0==0})}
            }
            let restTriplet=UnisonGrid.targets([1.37,2.62,4.1,5.38,6.59],length:16)
            for (x,y) in zip(restTriplet,[4.0/3,8.0/3,4.0,16.0/3,20.0/3]){precondition(abs(x-y)<1e-5)}
            let tight=UnisonGrid.targets([0.01,0.39,1.1,3.97,4.34,7.93,8.29,15.76,15.95],length:16)
            precondition(zip(tight,tight.dropFirst()).allSatisfy{$0<$1} && tight.last!<16)
            let roll:[Double]=(0..<32).map{(i:Int) -> Double in
                let offset:Double=i % 2==0 ? 0.10 : -0.16
                return Double(i)*0.5+offset
            }
            let precise=UnisonGrid.targets(roll,length:16)
            for j in precise.indices{precondition(precise[j]==Double(j)*0.5)}
            let shorter=TakeClock(bar:12,step:0.125,phase:0,pattern:[12,6])
            let silence=analyze([12000,70800],frames:91200,imported:false)
            let timed=UnisonTrack.analyze(silence.voice!.original,clock:shorter,bpm:120,unit:4,files:kit,imported:true)!
            precondition(timed.plan.bars==1)
            // Two genuine bars in 4 + 5 have 36 steps, not 32.
            let mixed=analyze([12000,96800,192640],frames:216800,imported:false)
            let time=TakeClock(bar:16,step:0.125,phase:0,pattern:[16,20])
            let alternated=UnisonTrack.analyze(mixed.voice!.original,clock:time,bpm:120,unit:4,files:kit,imported:true)!
            precondition(alternated.plan.bars==2 && alternated.plan.recordedBars==[16,20])
            precondition(alternated.grid==[0.0625,0.5,0.9])
            print("PASS: grid-bound drums, pickup triplet, late stop, old score repair, close strikes, two-bar 4+5")
            let saved=try! PropertyListEncoder().encode(imported.plan)
            let decoded=try! PropertyListDecoder().decode(UnisonPlan.self,from:saved)
            let voice=imported.voice!
            let restored=UnisonTrack(decoded,voice:voice,files:kit)
            precondition(restored.plan.slots==[2,6] && restored.voice?.original.n==96_000)
            player.acceptUnison(restored,prepared:restored.build()!,choice:.both,enabled:false)
            player.setBPM(82)
            precondition(player.canReviewUnison)
            player.reviewUnison()
            let deadline=Date().addingTimeInterval(10)
            while player.cooking == .working && Date()<deadline{RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
            precondition(player.cooking == .idle && player.unison !== restored)
            precondition(player.unison?.plan.slots==[2,6] && player.unison?.plan.recipe.timing?.tempo10==1200)
            precondition(player.voice?.original.data === voice.original.data && !player.playing && !player.unisonEnabled)
            precondition(player.bpm==82 && player.unisonFollow==100 && player.capture==nil)
            print("PASS: score re-analysis keeps original stereo PCM, leading rest, 120 bpm timing over 82 bpm transport")
            let oldImport=UnisonPlan(recipe:decoded.recipe,bar:16,bars:1,slots:[0,4],unit:4)
            let upgraded=UnisonTrack(oldImport,voice:voice,files:kit)
            precondition(upgraded.plan.slots==[2,6] && upgraded.voice?.sample.n==voice.sample.n)
            let edited=UnisonPlan(recipe:decoded.recipe,bar:16,bars:1,slots:[0,7],unit:4)
            precondition(edited.restoringLeadIn(voice).slots==[0,7])
            let trimmed=CookVoice(saved:voice.sample,url:nil)
            precondition(oldImport.restoringLeadIn(trimmed).slots==[0,4])
            print("PASS: recorded, imported, reloaded and migrated U rests, immediate hits, late last stroke and whole-bar lead-in")
        }
        // Continuous stereo PCM across three drum cues, including two
        // source attacks quantized into one slot. After the real pause
        // the next group must land back on its own grid position.
        do{
            let frames=36_000,step=6_000
            let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames))!
            pcm.frameLength=pcm.frameCapacity
            let l=pcm.floatChannelData![0],r=pcm.floatChannelData![1]
            for i in 0..<frames{
                let amplitude:Float=(15_360..<24_000).contains(i) ? 0:0.35
                let phase=Float(i%192)*Float.pi/96
                l[i]=amplitude*sinf(phase);r[i]=amplitude*cosf(phase)
            }
            let onsets=[0,3600,5100,10_000,24_000]
            let hits=onsets.map{CookHit(position:Float($0)/Float(frames),level:0.8,color:0.3)}
            let sequence=UnisonPlan(recipe:CookRecipe(hits:hits,bars:1),bar:16,bars:1,slots:[0,1,1,2,5])
            let source=Sample(data:pcm,name:"Continuous U")
            let track=UnisonTrack(sequence,voice:CookVoice(saved:source,url:nil),files:kit)
            let pool=Pool(kit,.hits,secondary:true)
            let core=pool.core
            sprout_set(core,0,1200);sprout_set(core,5,100);sprout_set(core,39,120)
            sprout_track_gain(core,0);sprout_material_mix(core,100,0)
            sprout_set(core,Int32(FXVoice),100)
            sprout_unison_publish(core,track.build()!)
            sprout_unison_mode(core,1);sprout_reset(core)
            var left=[Float](repeating:0,count:8*step),right=left
            sprout_run(core,Int32(left.count),&left,&right)
            precondition(sprout_unison_hits(core)==4)
            let gain:Float=0.78/0.35
            for i in 32..<15_360 {
                precondition(abs(left[i]-l[i]*gain)<1e-5 && abs(right[i]-r[i]*gain)<1e-5)
            }
            for i in 15_360..<5*step{precondition(left[i]==0 && right[i]==0)}
            for i in 32..<11_760 {
                precondition(abs(left[5*step+i]-l[24_000+i]*gain)<1e-5)
                precondition(abs(right[5*step+i]-r[24_000+i]*gain)<1e-5)
            }
            precondition(source.n==frames && source.peak(0)==0.35)
            print("PASS: continuous U voice retains stereo PCM through overlapping drum cues, rests stay silent, next phrase reanchors")
        }
        func plan(_ slots:[Int],_ levels:[Float],_ colors:[Float],bar:Int=16,unit:Int?=4)->UnisonPlan{
            let hits=slots.indices.map{CookHit(position:Float($0)/Float(slots.count),level:levels[$0],color:colors[$0])}
            return UnisonPlan(recipe:CookRecipe(hits:hits,bars:1),bar:bar,bars:1,slots:slots,unit:unit)
        }
        // Same low drum twice in a single kit loop. The left-heavy hit
        // is slightly louder but a new attack interrupts it at 80 ms.
        // The right-heavy hit rings for 300 ms. Swap their order on B.
        do {
            func repeatedKit(_ shortFirst:Bool)->Sample{
                let s=fixture("Repeated",200,0,loop:true)
                for start in [0,24_000]{
                    let short=(start==0)==shortFirst
                    let stop=short ? 3_840:14_400
                    for i in 0..<stop{
                        let v=Float(sin(Double(i)*Double.pi/120)*exp(-Double(i)/5_760))
                        s.l[start+i]=v*(short ? 0.60:0.145)
                        s.r[start+i]=v*(short ? 0.15:0.58)
                    }
                    // A different stereo fingerprint exposes any next hit.
                    for i in 0..<960{
                        let z=0.32*sinf(Float(i)*Float.pi/4)*expf(-Float(i)/360)
                        s.l[start+stop+i]=z;s.r[start+stop+i]=z
                    }
                }
                return s
            }
            let a=repeatedKit(true),b=repeatedKit(false)
            let u=UnisonTrack(plan([0],[1],[0]),voice:nil,files:[a],secondary:[b])
            precondition(u.eventCount==1 && u.drums.count==1 && u.backing.count==1)
            for drum in [u.drums[0],u.backing[0]]{
                precondition(drum.n>=12_000)
                var energy:Float=0
                for i in 0..<drum.n{
                    precondition(abs(drum.l[i]-0.25*drum.r[i])<0.00001)
                    if (9_600..<12_000).contains(i){energy+=drum.r[i]*drum.r[i]}
                }
                precondition(energy>2 && drum.peak(drum.n-1)==0)
            }
            print("PASS: U chooses the intact 300 ms donor in either order, retains real energy at 200–250 ms and excludes the next strike")
        }
        let line=plan([0,1,4,6,8],[1,0.26,0.86,0.30,0.90],[0.40,0.83,0.40,0.83,0.22])
        let take=UnisonTrack(line,voice:nil,files:kit)
        let original=line.recipe.material(from:kit)
        precondition(take.hasDrums && take.drums.map{$0.name} == original.map{$0.name})
        // A change of meter or of landing alone cannot recolor the player.
        let moved=plan([1,4,7,8,13],line.recipe.hits.map{$0.level},line.recipe.hits.map{$0.color})
        let shifted=UnisonTrack(moved,voice:nil,files:kit)
        precondition(take.drums.map{$0.name} == shifted.drums.map{$0.name})
        for j in line.recipe.hits.indices{
            let originalTouch:Float=0.18+0.82*line.recipe.hits[j].level
            precondition(abs(take.drumGains[j]/originalTouch-1)<0.026)
        }
        let brightOnOne=plan([0,2,4,8],[1,1,1,1],[1,0,1,0])
        let colorTrack=UnisonTrack(brightOnOne,voice:nil,files:kit)
        precondition(colorTrack.drums.map{$0.name}==["C","A","C","A"])
        print("PASS: early color and touch mapping, same kit across syncopations, bright first hit, dark upbeat")
        precondition(take.drumGains[0]>take.drumGains[2] && take.drumGains[2]>take.drumGains[1]*2)
        precondition(take.drumGains.allSatisfy{$0.isFinite && $0>0 && $0<=1.1})
        precondition(take.drums[1].data === take.drums[3].data)
        // A loud stick spike and a soft drum body must survive together.
        // Confirm shaping is stereo-linked and never touches source or room.
        do{
            let stick=fixture("Stick",148,0.22)
            stick.l[75]=0.95;stick.r[75]=0.2375
            let pattern=plan([0,2,5],[1,0.22,0.85],[0.3,0.3,0.3])
            let old=pattern.recipe.material(from:[stick])[0]
            let result=UnisonTrack(pattern,voice:nil,files:[stick])
            let u=result.drums[0]
            precondition(result.drums.allSatisfy{$0.data === u.data})
            precondition(u.n==old.n && u.data !== stick.data && stick.l[75]==0.95)
            precondition(u.l[75]>1.24*old.l[75] && result.drumGains[0]>2.5*result.drumGains[1])
            var before:Float=0,after:Float=0
            for i in 0..<u.n{
                precondition(u.peak(i)<=0.84001 && abs(u.r[i]-u.l[i]*0.25)<0.00001)
                if (900..<2000).contains(i){before+=old.l[i]*old.l[i];after+=u.l[i]*u.l[i]}
                if i>=4416{precondition(u.l[i]==old.l[i])}
            }
            precondition(before>0 && after>before*2.15)
            let bed=fixture("Overhang",900,0.25)
            for i in 0..<1248{bed.l[i]=0.06;bed.r[i]=0.015}
            bed.l[1248]=0.3;bed.r[1248]=0.075
            let cut=CookRecipe.Attack(start:0,end:bed.n,level:1,color:0.5)
            precondition(UnisonStroke.aligned(bed,cut).start==1200)
            precondition(UnisonStroke.aligned(low,cut).start==0)
            print("PASS: U finds the strike after a ringing bed, lifts the stick and soft body independently, keeps stereo, touch, release and source")
        }
        // Use channel-isolated real PCM so a stale A donor on the B route
        // cannot pass just because both banks happen to have the same level.
        do{
            let a=fixture("Left",1400,0.65),b=fixture("Right",95,0.75)
            for i in 0..<a.n{a.r[i]=0;b.r[i]=b.l[i];b.l[i]=0}
            let seq=plan([0,4],[1,0.9],[0.40,0.55])
            let duo=UnisonTrack(seq,voice:nil,files:[a],secondary:[b])
            precondition(duo.drums.first?.name=="Left" && duo.backing.first?.name=="Right")
            let leader=Pool([a],.hits,secondary:true),other=Pool([b],.hits,secondary:true)
            let core=leader.core
            sprout_pair(core,other.core)
            defer{sprout_pair(core,nil);withExtendedLifetime((leader,other)){}}
            sprout_track_gain(core,0);sprout_track_gain(other.core,0)
            sprout_set(core,0,1200);sprout_set(core,5,100)
            sprout_material_mix(core,100,0);sprout_set(core,Int32(FXDrum),100)
            sprout_unison_publish(core,duo.build()!);sprout_unison_mode(core,2)
            for lane in 1...3{
                sprout_set(core,Int32(RouteUnison),Int32(lane));sprout_reset(core)
                var left=[Float](repeating:0,count:4096),right=left
                sprout_run(core,Int32(left.count),&left,&right)
                precondition(sprout_unison_hits(core)==1)
                for (k,ch) in [left,right].enumerated(){
                    let peak=ch.prefix(480).map{abs($0)}.max()!
                    precondition(lane & (1<<k) != 0 ? peak>0.12:peak<0.00001)
                    precondition(ch.allSatisfy{$0.isFinite && abs($0)<1})
                }
            }
            print("PASS: U follows A, B and A+B with independent stereo attacks, muted deck faders and one shared cue")
        }
        // With equal tone and strength, the earliest unused hit wins. The
        // stereo image flips on the second stroke, never on a repeated build.
        let loop=fixture("D",740,0.45,loop:true)
        let wrap=plan([4,4,0],[0.15,0.8,0.8],[0.8,0.5,0.5],unit:nil)
        let legacy=try! PropertyListDecoder().decode(UnisonPlan.self,from:PropertyListEncoder().encode(wrap))
        precondition(legacy.unit==nil && legacy.valid && legacy.events == [2,1])
        let aligned=UnisonTrack(legacy,voice:nil,files:[loop])
        precondition(aligned.eventCount==2 && aligned.drums[0].data === aligned.drums[1].data)
        for j in [1,2]{
            let s=aligned.drums[j]
            let left=(0..<s.n).map{abs(s.l[$0])}.max()!,right=(0..<s.n).map{abs(s.r[$0])}.max()!
            precondition(j==1 ? right>3*left:left>3*right)
        }
        guard let rebuilt=aligned.build() else{preconditionFailure("Missing legacy U drums")}
        sprout_unison_free(rebuilt)
        // A second drum can be missed by the 55 ms holdoff or disappear
        // in a mono sum. Keep the first body intact and lose just the
        // unwanted onset, on either kit and on repeated copies of a hit.
        do{
            func double(_ at:Int,_ polarity:Float)->Sample{
                let s=fixture("Flam",160,0.44)
                for i in 0..<960{
                    let x=0.56*sinf(Float(i)*Float.pi/6)*expf(-Float(i)/460)
                    s.l[at+i]+=x;s.r[at+i]+=polarity*x
                }
                return s
            }
            let a=double(1920,1),b=double(4608,-1)
            let pattern=plan([2,6],[1,1],[0.42,0.42])
            let u=UnisonTrack(pattern,voice:nil,files:[a],secondary:[b])
            precondition(u.eventCount==2 && u.drums.count==2 && u.backing.count==2)
            for (part,at,source) in [(u.drums,1920,a),(u.backing,4608,b)]{
                let drum=part[0]
                precondition(part[1].data === drum.data && drum.n<=at && drum.n>=at-240)
                precondition(drum.peak(drum.n-1)==0 && drum.peak(75)>0.5)
                precondition(source.n==7200 && source.peak(at+3)>0.4)
            }
            print("PASS: U isolates one attack per donor on A/B, including a 40 ms flam and a stereo-only strike")
        }
        // Two hits separated by 96 ms. A hard cut was previously audible
        // when the kit was isolated. Keep the clean ringing body, and
        // prove no frame from the following stroke enters the extension.
        do {
            let boundary=4_608
            let donor=fixture("Short ringing drum",125,0.45)
            for i in 0..<boundary{
                let v=Float(0.45*sin(Double(i)*Double.pi/192)*exp(-Double(i)/24_000))
                donor.l[i]=v;donor.r[i]=v*0.25
            }
            let cut=CookRecipe.Attack(start:0,end:boundary,level:1,color:0.4)
            let plain=CookRecipe.strokeSample(donor,cut)!
            let tail=CookRecipe.strokeSample(donor,cut,naturalRelease:true)!
            precondition(plain.n==boundary && tail.n>boundary+2_400 && tail.n<boundary+5_760)
            for i in boundary..<donor.n{donor.l[i]=0.95;donor.r[i] = -0.95}
            let poisoned=CookRecipe.strokeSample(donor,cut,naturalRelease:true)!
            precondition(poisoned.n==tail.n && tail.peak(tail.n-1)==0)
            var early:Float=0,late:Float=0,jump:Float=0
            for i in 0..<tail.n{
                if i<boundary-480{precondition(tail.l[i]==plain.l[i])}
                precondition(tail.l[i]==poisoned.l[i] && tail.r[i]==poisoned.r[i])
                precondition(abs(tail.r[i]-0.25*tail.l[i])<0.00001)
                if i>=boundary{jump=max(jump,abs(tail.l[i]-tail.l[i-1]))}
                if i>=boundary && i<boundary+960{early+=tail.l[i]*tail.l[i]}
                if i>=tail.n-960{late+=tail.l[i]*tail.l[i]}
            }
            precondition(early>4 && late<early*0.01 && jump<0.03)
            print("PASS: U keeps the original attack and adds one decaying stereo tail without reading the next hit")
        }
        // A stereo room tail continues beyond the old 420 ms limit. A
        // later, anti-phase strike cannot slip through a mono onset test.
        do {
            let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:72_000)!
            pcm.frameLength=pcm.frameCapacity
            let data=pcm.floatChannelData!
            for i in 0..<72_000{
                let v=Float(sin(Double(i)*Double.pi/120)*exp(-Double(i)/14_400)*0.64)
                data[0][i]=v;data[1][i]=v*0.25
            }
            data[0][40_800]=0.9;data[1][40_800] = -0.9
            let room=Sample(data:pcm,name:"Room")
            let first=plan([0],[1],[0.4])
            let drum=UnisonTrack(first,voice:nil,files:[room])
            guard let tail=drum.drums.first,let old=first.recipe.material(from:[room]).first else{
                preconditionFailure("Missing U decay")
            }
            precondition(tail.n>38_400 && tail.n<40_800 && old.n==tail.n)
            precondition(abs(tail.l[33_660])>0.05 && abs(tail.r[33_660]-0.25*tail.l[33_660])<0.00001)
            precondition(tail.peak(tail.n-1)==0 && data[0][40_800]==0.9)
            let short=CookRecipe.Attack(start:0,end:4_800,level:1,color:0.3)
            let close=CookRecipe.strokeSample(room,short)!
            precondition(close.n==4_800 && abs(close.l[4500]-tail.l[4500])<0.00001)
            print("PASS: U and legacy retain stereo decay past 700 ms, protect tight hits and stop before a stereo-only transient")
        }
        // Same number of sixteenths, different group accents.
        func touch(_ unit:Int)->Float{
            let p=plan([0,6],[0.8,0.8],[0.5,0.5],bar:12,unit:unit)
            let decoded=try! PropertyListDecoder().decode(UnisonPlan.self,from:PropertyListEncoder().encode(p))
            precondition(decoded.unit==unit)
            return UnisonTrack(decoded,voice:nil,files:[low]).drumGains[1]
        }
        precondition(touch(2)>touch(4))
        func grouped(_ meter:BarChoice)->[Float]{
            var p=plan([0,4,6],[0.72,0.72,0.72],[0.5,0.5,0.5],bar:14,unit:2)
            p.grouping=meter
            let saved=try! PropertyListDecoder().decode(UnisonPlan.self,from:PropertyListEncoder().encode(p))
            precondition(saved.valid && saved.grouping==meter)
            return UnisonTrack(saved,voice:nil,files:[low]).drumGains
        }
        let short=grouped(.seven8),long=grouped(.longSeven8)
        precondition(short[1]>long[1] && short[2]<long[2])
        print("PASS: U honors the selected 7/8 beat groups, 2+2+3 versus 3+2+2")
        print("PASS: U kit matching, source accents, compact ghost notes, stereo donors, wrapped collisions and legacy plans")
    }
    static func run(_ bank:Bank,voice sample:Sample){
        checkKit()
        let player=Player(),pool=Pool(bank.files,.auto)
        player.install(bank,pool,.auto,true)
        player.volume=100;player.values=[100,0,0,0];player.lock(true)
        let core=pool.core
        func idleBlend(){
            let tick=sprout_live_clock(core).tick,enabled=player.unisonEnabled
            let follow=player.followGeneration,cook=player.cookGeneration
            for level in [0,40,100]{
                player.setVoiceMix(level)
                precondition(player.voiceMix==level && player.unisonEnabled==enabled)
                precondition(!player.playing && player.pool===pool && sprout_live_clock(core).tick==tick)
                precondition(!player.followListening && !player.followPending && player.followInput==nil)
                precondition(!player.dubArmed && player.dubLayers==0 && player.capture==nil && player.cooking == .idle)
                precondition(player.followGeneration==follow && player.cookGeneration==cook)
            }
        }
        precondition(!player.hasBlendSource)
        idleBlend()
        player.fxEdge(10,true);player.fxEdge(10,false)
        precondition(player.cookUnisonPage && !player.unisonPadOn && !player.playing && !player.followPending && player.capture==nil)
        func render(_ frames:Int,_ size:Int=256)->[Float]{
            var l=[Float](repeating:0,count:size),r=l,out=[Float]()
            for i in stride(from:0,to:frames,by:size){
                let n=min(size,frames-i)
                sprout_run(core,Int32(n),&l,&r)
                for j in 0..<n{out.append(l[j]);out.append(r[j])}
            }
            precondition(out.allSatisfy{$0.isFinite && abs($0)<=0.991})
            return out
        }
        let step=15.0/96.0
        for meter in [BarChoice.six8,.seven8,.five]{
            if meter == .seven8{
                let b=player.layerB
                b.install(bank,Pool(bank.files,.field,secondary:true),.field,true)
                b.values=[100,55,0,9];b.trackGain=60
                player.syncTracks()
            }else if player.secondPlayer != nil{player.clearSecondary()}
            player.meter=meter
            player.setBPM(96)
            let bar=meter.steps,frames=bar*7500
            sprout_reset(core);player.setUnisonEnabled(false)
            let dry=render(frames*2)
            sprout_reset(core)
            let first=render(7501)
            let clock=sprout_live_clock(core)
            precondition(abs(sprout_unison_phase(core,clock.host)-1)<0.0001)
            precondition(abs(sprout_unison_phase(core,clock.host-step*2)-Double(bar-1))<0.0001)
            let time=TakeClock(bar:bar,step:step,phase:Double(meter.unit*2))
            guard let track=UnisonTrack.analyze(sample,clock:time,bpm:96,unit:meter.unit,files:bank.files,imported:false),
                let prepared=track.build(),let offset=track.plan.recipe.timing?.offset else{preconditionFailure("No live phrase")}
            precondition(track.hasDrums && track.plan.valid)
            let cycle=bar*track.plan.bars
            let expected=Int((time.phase+Double(offset)/sample.sr/step).rounded())%cycle
            precondition(track.plan.slots[0]==expected)
            player.acceptUnison(track,prepared:prepared,choice:.both,enabled:true)
            idleBlend()
            player.grooveStyle=1;player.materialDensity=0
            player.setVoiceMix(56)
            precondition(player.pool===pool && !player.followPending && player.followInput==nil && player.dubLayers==0)
            precondition(first.elementsEqual(dry.prefix(7501*2)))
            let wait=render(frames-7501,337)
            precondition(wait.elementsEqual(dry[7501*2..<frames*2]) && sprout_unison_hits(core)==0)
            let unison=render(cycle*7500,337)
            precondition(sprout_unison_waiting(core)==0 && sprout_unison_hits(core)==track.eventCount)
            var startPoint=SproutCursor()
            precondition(sprout_cursor(core,Int64(frames-1),&startPoint)==1 && startPoint.unisonStep == -1)
            precondition(sprout_cursor(core,Int64(frames),&startPoint)==1 && startPoint.unisonStep==0)
            precondition(!unison.prefix(frames*2).elementsEqual(dry.dropFirst(frames*2)))
            // With Blend at zero U must leave the dry performance untouched.
            player.setVoiceMix(0)
            sprout_reset(core)
            let cut=frames+3761
            precondition(render(cut,317).elementsEqual(dry.prefix(cut*2)))
            player.setUnisonEnabled(false)
            let restored=render(frames*2-cut,241)
            precondition(restored.elementsEqual(dry.dropFirst(cut*2)))
            player.setUnisonEnabled(true)
            let lanes=[core]+(player.secondPlayer.map{[$0.pool.core]} ?? [])
            let levels=[player.trackGain]+(player.secondPlayer.map{[$0.trackGain]} ?? [])
            for lane in lanes{sprout_track_gain(lane,0)}
            func solo(_ choice:CookSound)->[Float]{
                player.setVoiceMix(55)
                sprout_unison_mode(core,Int32(choice.rawValue))
                sprout_reset(core)
                let out=render(cycle*7500,429)
                precondition(sprout_unison_hits(core)==track.eventCount)
                return out
            }
            let a=solo(.voice),b=solo(.drums),c=solo(.both)
            precondition(a != b && a != c && b != c)
            // Check both stems land on identical PCM frames in the combined
            // render, omitting samples in the safety knee of any one path.
            var checked=0
            for i in c.indices where abs(a[i])<0.84 && abs(b[i])<0.84 && abs(c[i])<0.84{
                precondition(abs(c[i]-(0.79*a[i]+b[i]))<0.00001)
                if abs(a[i])>0.0001 && abs(b[i])>0.0001{checked+=1}
            }
            precondition(checked>48)
            // The two Quick Cook faders act on separate stems before Blend.
            if meter == .six8 {
                for (part,reference) in [a,b].enumerated() {
                    player.setFX(.unison,part,150); player.setFX(.unison,1-part,0)
                    precondition(player.voiceMix==55 && !player.playing && !player.followListening)
                    let isolated=solo(.both)
                    for i in reference.indices where abs(reference[i])<0.55 {
                        precondition(abs(isolated[i]-reference[i]*(part==0 ? 0.79:1)*1.5)<0.00002)
                    }
                }
                player.setFX(.unison,0,100); player.setFX(.unison,1,100)
                print("PASS: Quick Cook separately isolates voice and drums at 150% with Blend unchanged")
            }
            player.setBPM(120);sprout_reset(core);_=render(cycle*6000,513)
            precondition(sprout_unison_hits(core)==track.eventCount)
            // Place short cuts of the same actual donors far enough apart to
            // expose leakage between them, even if the original phrase is dense.
            player.setBPM(96)
            guard let voice=track.voice?.sample,let drum=track.drums.first,
                  let pair=sprout_unison_new(1) else{preconditionFailure("Missing unison donors")}
            precondition(voice.sr==48000 && drum.sr==48000)
            let slots=[2,bar-3],length=min(4800,voice.n,drum.n)
            precondition(length>512)
            for slot in slots{
                precondition(sprout_unison_event(pair,Double(slot)/Double(bar))==1)
                for (part,clip) in [drum,voice].enumerated(){
                    let ok=withExtendedLifetime(clip){
                        sprout_unison_part(pair,Int32(part),clip.l,clip.r,Int32(length),clip.sr,1)
                    }
                    precondition(ok==1)
                }
            }
            sprout_unison_publish(core,pair)
            sprout_reset(core)
            let spaced=render(frames,262)
            precondition(sprout_unison_hits(core)==slots.count)
            var last=0
            for slot in slots{
                let start=slot*7500
                precondition(spaced[(last*2)..<(start*2)].allSatisfy{$0==0})
                var v:Float=0,d:Float=0
                for i in 48..<(length-200){
                    let x=voice.l[i],y=drum.l[i]
                    v=max(v,abs(x));d=max(d,abs(y))
                    if abs(x)<0.95 && abs(y)<0.95{
                        let expected=(x*0.79+y)*0.55
                        precondition(abs(spaced[(start+i)*2]-expected)<0.00002)
                    }
                }
                precondition(v>0.001 && d>0.001)
                last=start+length
            }
            precondition(spaced[(last*2)...].allSatisfy{$0==0})
            // The score owns the audible rhythm at every follow setting.
            // Even a loud pair of decks must never leak through a pickup.
            for (lane,level) in zip(lanes,levels){sprout_track_gain(lane,Int32(level))}
            for amount in [100,90,35,0,100]{
                player.unisonFollow=amount
                sprout_reset(core)
                precondition(render(frames,251)==spaced)
            }
            print("PASS: every follow amount preserves the original U hits and the full pickup with both decks up")
            // Disable partway through a voiced hit without stopping, resetting
            // or seeking. Compare with the same point in the original drum take.
            let during=slots[0]*7500+713
            _=render(during,113)
            player.setUnisonEnabled(false)
            let resumed=render(frames-during,167)
            precondition(resumed.dropFirst(480*2).elementsEqual(dry.dropFirst((frames+during+480)*2)))
            let currentTick=sprout_live_clock(core).tick
            precondition(!player.unisonPadOn)
            player.fxEdge(10,true)
            precondition(player.unisonPadOn && player.unisonSound == .both)
            player.fxEdge(10,false)
            precondition(!player.unisonPadOn)
            player.toggleFX=true
            player.fxEdge(10,true);player.fxEdge(10,false)
            player.fxEdge(2,true);player.fxEdge(2,false)
            player.releaseMomentary()
            precondition(player.echoing && player.unisonPadOn && player.savedUnison?.enabled==false)
            player.fxEdge(10,true);player.fxEdge(10,false)
            precondition(!player.unisonPadOn && player.echoing)
            player.fxEdge(10,true);player.fxEdge(10,false)
            player.toggleFX=false
            precondition(!player.unisonPadOn && !player.echoing && sprout_live_clock(core).tick==currentTick)
            player.fxEdge(10,true);player.releaseMomentary()
            precondition(!player.unisonPadOn && player.unison === track)
            player.toggleFX=true;player.fxEdge(10,true);player.stop();player.toggleFX=false
            precondition(!player.unisonPadOn && player.unison === track)
            // U can be latched while the global switch is momentary, or
            // explicitly momentary while E and the other pads are latched.
            player.setTriggerMode(10,.toggle)
            player.fxEdge(10,true);player.fxEdge(10,false)
            player.fxEdge(2,true);player.releaseMomentary()
            precondition(player.unisonPadOn && !player.echoing && !player.playing)
            player.prepareCook();player.cooking = .permission
            precondition(!player.unisonPadOn && player.resumeUnisonAfterCancel)
            player.cancelCook()
            precondition(player.unisonPadOn && !player.playing && player.capture==nil)
            player.toggleFX=true
            precondition(player.unisonPadOn)
            player.setTriggerMode(10,.momentary)
            precondition(!player.unisonPadOn)
            player.fxEdge(10,true)
            precondition(player.unisonPadOn)
            player.prepareCook();player.cooking = .permission;player.cancelCook()
            precondition(!player.unisonPadOn && !player.playing && !player.followListening)
            player.fxEdge(10,false)
            player.setTriggerMode(10,.follow);player.toggleFX=false
            player.clearUnison();sprout_reset(core)
            precondition(player.unison==nil && !player.hasBlendSource)
        }
        print("PASS: U opens Quick Cook without capture, plays both stems, follows Toggle and Momentary, preserves clock and take")
        print("PASS: Blend 0/40/100 with and without a take leaves playback, mic, capture and the transport clock alone")
        print("PASS: sample-aligned voice and drum, silent rests, zero Blend, dry resumes in phase in 6/8, dual-track 7/8 and 5/4")
        let prefs="SproutManual."+UUID().uuidString
        let store=UserDefaults(suiteName:prefs)!
        defer{store.removePersistentDomain(forName:prefs)}
        player.materialDensity=73;player.materialVariation=81;player.persist(store)
        let other=Player()
        other.reopen(store)
        let until=Date().addingTimeInterval(8)
        while other.busy && Date()<until{RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
        precondition(other.grooveStyle==1 && other.materialDensity==73 && other.materialVariation==81 && !other.playing && !other.followPending)
        print("PASS: shared material density recalls independently of drum density and input permissions")
    }
}
