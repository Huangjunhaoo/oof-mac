import Foundation

enum ConvergenceChecks {
    // Independent reference: enumerate every grid tick in a full repeat.
    // Unlike the display, this never searches backwards or takes an LCM.
    private static func verify(_ a: [Int], _ b: [Int], scaledUnit: Int? = nil) {
        func advance(_ bars: [Int], _ pos: inout Int, _ phase: inout Int) {
            phase += 1
            if phase == bars[pos] { phase = 0; pos = (pos+1) % bars.count }
        }
        func rotated(_ bars: [Int], _ start: Int) -> [Int] {
            Array(bars[start...] + bars[..<start])
        }
        var i = 0, j = 0, x = 0, y = 0
        var segment = [Convergence](), barsA = 0, barsB = 0
        repeat {
            let c = Convergence(rotated(a,i),phaseA:x,rotated(b,j),phaseB:y,playing:true,resolution:scaledUnit == nil ? 1:30)
            segment.append(c)
            advance(a,&i,&x); advance(b,&j,&y)
            if x == 0 { barsA += 1 }
            if y == 0 { barsB += 1 }
            if x == 0 && y == 0 {
                let unit = scaledUnit ?? (segment.count % 4 == 0 ? 4 : 2)
                precondition(segment.count % unit == 0)
                for (t,point) in segment.enumerated() {
                    precondition(point.reachable && point.together == (t==0))
                    precondition(point.barsA == barsA && point.barsB == barsB)
                    precondition(point.elapsed == t && point.span == segment.count)
                    precondition(point.current == t / unit + 1 && point.total == segment.count / unit)
                    precondition(point.current >= 1 && point.current <= point.total)
                    precondition(point.flashes(atAttack:true) == (t % unit == 0))
                    precondition(!point.flashes(atAttack:false))
                }
                segment.removeAll(keepingCapacity:true)
                barsA = 0; barsB = 0
            }
        } while i != 0 || j != 0 || x != 0 || y != 0
    }
    static func run(_ bank: Bank) {
        let lengths = Set(BarChoice.allCases.filter{$0 != .recorded}.map(\.steps))
        for x in lengths { for y in lengths { verify([x],[y]) } }
        verify([16,20],[16])
        verify([10,14,18],[22,12])
        verify([16,16,12,14,20,12,22,30],[18,28,20,16,10,20,12,30])
        verify([10],[14])
        print("PASS: count-up reference across \(lengths.count*lengths.count) fixed length pairs, odd eighths and alternating bars")

        // A fast shared start can be followed by a later meeting before
        // the full pattern repeats. The counter must show the nearer one.
        let mixed = Convergence([16,20], phaseA: 0, [16], phaseB: 0, playing: true)
        precondition(mixed.together && mixed.steps == 16 && mixed.barsA == 1 && mixed.barsB == 1)
        precondition(mixed.cycleA == 8 && mixed.cycleB == 9)
        let after = Convergence([20,16], phaseA: 0, [16], phaseB: 0, playing: true)
        precondition(after.steps == 128 && after.barsA == 7 && after.barsB == 8)
        precondition(mixed.current == 1 && mixed.total == 4 && after.total == 32)
        let odd = Convergence([10], phaseA: 9, [14], phaseB: 13, playing: true)
        precondition(odd.current == 35 && odd.total == 35 && odd.unit == 2)
        let offset = Convergence([16], phaseA: 2, [12], phaseB: 0, playing: true)
        precondition(!offset.reachable && !offset.together && offset.steps == 0)
        let shifted = Convergence([16], phaseA: 4, [12], phaseB: 0, playing: true)
        precondition(shifted.reachable && shifted.steps == 12 && shifted.barsA == 3 && shifted.barsB == 4)

        // Enumerate each microtick of a speed-scaled cycle, including
        // mixed bars and intervals ending between quarter notes.
        let rates: [DeckSpeed] = [.half,.threeQuarter,.normal,.oneAndQuarter,.oneAndHalf,.double]
        precondition(rates.map(\.ticks) == [60,40,30,24,20,15])
        for left in rates { for right in rates {
            let x = 16*left.ticks, y = 16*right.ticks
            var shared = x
            while shared % y != 0 { shared += x }
            let unit = shared % 120 == 0 ? 120 : (shared % 80 == 0 ? 80 : 96)
            verify([x],[y],scaledUnit:unit)
        } }
        verify([10*15],[14*15],scaledUnit:30)
        verify([10*20],[14*20],scaledUnit:40)
        verify([10*30],[14*15],scaledUnit:60)
        verify([18*30,14*30],[16*40],scaledUnit:120)
        verify([12*24],[16*24],scaledUnit:96)
        verify([14*24],[18*24],scaledUnit:48)
        verify([12*24,18*24],[16*30],scaledUnit:120)
        let off = Convergence([480],phaseA:0,[640],phaseB:1,playing:true,resolution:30)
        precondition(!off.reachable && off.current==0 && !off.flashes(atAttack:true))
        let moved = Convergence([480],phaseA:160,[640],phaseB:0,playing:true,resolution:30)
        precondition(moved.elapsed==640 && moved.steps==1280 && moved.current==6 && moved.total==16)
        print("PASS: all 36 speed pairs in 4/4, 1.25× mixed and odd meters on the 30-tick grid")

        let a = Player()
        a.install(bank, Pool(bank.files,.auto), .auto, true)
        a.meterLinked = false
        precondition(a.convergence == nil)
        let b = a.layerB
        b.install(bank, Pool(bank.files,.auto,secondary:true), .auto, true)
        a.meter = .recorded; b.meter = .four
        precondition(a.convergence == nil)
        a.meter = .three; b.meter = .six8
        precondition(a.convergence?.steps == 12)
        a.meter = .eleven8
        a.syncTracks()
        func check(_ tick: Int, live: Bool) {
            guard let c = a.convergence else { preconditionFailure("Missing convergence") }
            let phase = tick % 132
            precondition(c.reachable && c.cycleA == 6 && c.cycleB == 11)
            precondition(c.barsA == 6 && c.barsB == 11 && c.elapsed == phase)
            precondition(c.current == 1 + phase / 4 && c.total == 33 && c.unit == 4)
            precondition(c.steps == 132 - phase && c.together == (live && phase == 0))
        }
        check(0,live:false)
        // Drive the actual renderer over repeated source wraps, presenting
        // both channels at the same frame, independently of the render head.
        let step = 7500
        precondition(a.bpm == 96)
        sprout_reset(a.pool.core)
        a.playing = true; b.playing = true
        var l = [Float](repeating:0,count:step), r = l
        for tick in 0...132 {
            sprout_run(a.pool.core,Int32(step),&l,&r)
            a.refresh(presented:Int64(tick*step))
            check(tick,live:true)
            precondition(a.bpmFlash == (tick%4==0))
            precondition(a.convergence?.flashes(atAttack:a.stepAttack) == (tick%4==0))
            a.refresh(presented:Int64(tick*step+4319))
            precondition(a.bpmFlash == (tick%4==0))
            a.refresh(presented:Int64(tick*step+4320))
            precondition(!a.bpmFlash && !a.stepAttack)
        }
        a.setMeterPattern([.four,.five])
        precondition(a.meterPending && a.convergence == nil)
        a.stop()
        precondition(a.convergence?.steps == 36 && a.convergence?.barsA == 2 && a.convergence?.barsB == 3)
        precondition(a.fixedMeter == .eleven8)
        a.setFixedMeter(.four)
        precondition(a.meterPattern == [.four,.five] && a.convergence?.steps == 36)
        a.meterLinked = true
        precondition(!a.activeMeterLinked && a.convergence?.total == 4 && b.meter == .four)
        a.patternLinked = true
        precondition(a.activeMeterLinked && a.convergence == nil)
        a.patternLinked=false; a.meterLinked=false
        a.setPatternEnabled(false); b.setPatternEnabled(false)
        a.setFixedMeter(.five8); b.setFixedMeter(.seven8)
        sprout_reset(a.pool.core)
        a.playing=true; b.playing=true
        a.refresh(presented:-1)
        precondition(!a.bpmFlash && !a.stepAttack)
        // Render ahead of the output cursor. The meeting can itself fall
        // between two quarter notes, even though BPM never moves off-grid.
        for _ in 0...72 { sprout_run(a.pool.core,Int32(step),&l,&r) }
        for tick in 0...72 {
            a.refresh(presented:Int64(tick*step))
            guard let c=a.convergence else { preconditionFailure("odd meeting missing") }
            precondition(c.current == (tick%70)/2+1 && c.total==35)
            precondition(a.bpmFlash == (tick%4==0))
            precondition(c.flashes(atAttack:a.stepAttack) == (tick%2==0))
            precondition(c.together == (tick%70==0))
        }
        a.stop()
        precondition(!a.bpmFlash && !a.stepAttack && a.convergence?.current==1)
        a.setFixedMeter(.four); b.setFixedMeter(.six8)
        a.setSpeed(.normal);b.setSpeed(.normal)
        let pairs=[(3,2),(1,1),(3,4),(3,5),(1,2),(3,8)]
        for (rate,pair) in zip(DeckSpeed.allCases,pairs){
            let forecast=b.speedMeeting(rate)!
            precondition(forecast.barsA==pair.0 && forecast.barsB==pair.1)
        }
        precondition(a.speedMeeting(.oneAndHalf)?.barsA==9 && a.speedMeeting(.oneAndHalf)?.barsB==8)
        a.syncTracks();sprout_reset(a.pool.core)
        a.playing=true;b.playing=true;a.editB=true
        precondition(a.speedKey(19,true) && b.speedTarget == .threeQuarter && a.speedTarget == .normal)
        precondition(a.speedKey(22,true) && b.speedTarget == .double)
        a.editB=false
        precondition(a.speedKey(18,true) && a.speedTarget == .half)
        precondition(a.speedKey(22,false) && b.speedTarget == .threeQuarter)
        precondition(a.snapshot.speed == nil && b.snapshot.speed == nil)
        let saved=PlaybackProject.capture(a)
        precondition(saved.a.speed == nil && saved.b?.speed == nil)
        a.releaseMomentary()
        precondition(!a.speedBorrowed && !b.speedBorrowed)
        a.recordWaiting=true
        precondition(!a.speedKey(23,true))
        a.recordWaiting=false
        a.stop()
        print("PASS: six A 4/4 + B 6/8 forecasts, independent key holds, stacked release and project isolation")
        // Two linked 4/4 meters, A at half speed. The bar lights split
        // and the fraction advances every master beat, without doubling
        // the denominator or blinking at the faster lane's bar wrap.
        a.setFixedMeter(.four); b.setFixedMeter(.four)
        a.meterLinked=true
        a.setSpeed(.half); b.setSpeed(.normal)
        a.syncTracks()
        precondition(a.meterLinked && a.convergence?.total==8)
        sprout_reset(a.pool.core)
        a.playing=true; b.playing=true
        for tick in 0...32 {
            sprout_run(a.pool.core,Int32(step),&l,&r)
            a.refresh(presented:Int64(tick*step))
            guard let c=a.convergence else {preconditionFailure("Missing half-speed meeting")}
            precondition(c.reachable && c.current==(tick%32)/4+1 && c.total==8)
            precondition(c.barsA==1 && c.barsB==2 && c.together==(tick%32==0))
            precondition(a.meetingFlash(c)==(tick%4==0))
        }
        a.stop()
        // Four master bars coincide with five 1.25× bars. Check both the
        // counter and the visible pulse across the exact 16-beat wrap.
        a.setSpeed(.normal); b.setSpeed(.oneAndQuarter)
        a.syncTracks()
        sprout_reset(a.pool.core)
        a.playing=true; b.playing=true
        for tick in 0...64 {
            sprout_run(a.pool.core,Int32(step),&l,&r)
            a.refresh(presented:Int64(tick*step))
            guard let c=a.convergence else {preconditionFailure("Missing 1.25× meeting")}
            precondition(c.unit==120 && c.current==(tick%64)/4+1 && c.total==16)
            precondition(c.barsA==4 && c.barsB==5 && c.together==(tick%64==0))
            precondition(a.meetingFlash(c)==(tick%4==0))
            a.refresh(presented:Int64(tick*step+4320))
            guard let late=a.convergence else {preconditionFailure("Missing 1.25× pulse")}
            precondition(!a.meetingFlash(late))
        }
        a.stop()
        a.setSpeed(.threeQuarter);b.setSpeed(.oneAndHalf)
        precondition(a.convergence?.total==8 && a.convergence?.beatName=="四分三连音")
        a.lock(false); a.act(0)
        a.setSpeed(.double); b.setSpeed(.half)
        a.act(3)
        precondition(a.speed == .threeQuarter && b.speed == .oneAndHalf)
        a.setSpeed(.normal); b.setSpeed(.normal)
        precondition(a.convergence==nil)
        print("PASS: Q/R restores both deck speeds independently with linked meters")
        print("PASS: linked meters with independent speeds, triplet and sixteenth meetings, phase offsets and microtick display")
        print("PASS: independent quarter and eighth-note flashes, audio cursor, odd wraps, decay and stop")
        print("PASS: 11/8 + 6/8 output cursor count-up, mixed cycles, shifted phases, link and pending meters")
    }
}
