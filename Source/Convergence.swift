// Each fraction spans two adjacent shared downbeats, independent of file
// wraps. At different speeds all bar edges are on the same integer grid:
// 30 ticks per master sixteenth, so a 1.25× sixteenth lasts 24 ticks.
struct Convergence: Equatable {
    let elapsed: Int, steps: Int     // since previous / until next shared start
    let barsA: Int, barsB: Int       // complete bars between those two starts
    let cycleA: Int, cycleB: Int     // full pattern repeat (can span several meetings)
    let together: Bool
    let resolution: Int             // ticks per master sixteenth, 1 or 30
    var reachable: Bool { steps > 0 }
    var span: Int { elapsed + steps }
    func flashes(atAttack: Bool) -> Bool { atAttack && reachable && elapsed % unit == 0 }
    // Prefer the BPM pulse. Shorten the counting unit only when the
    // next downbeat falls between beats, e.g. 4/4 at ¾× against 1½×.
    var unit: Int {
        if span % (4*resolution) == 0 { return 4*resolution }
        if span % (2*resolution) == 0 { return 2*resolution }
        if resolution == DeckSpeed.normal.ticks {
            if span % 80 == 0 { return 80 }
            if span % 40 == 0 { return 40 }
            // At 1.25× two different meters can meet between master
            // subdivisions. Count their local beats without rounding.
            if span % 96 == 0 { return 96 }
            if span % 48 == 0 { return 48 }
        }
        return resolution
    }
    var beatName: String {
        switch unit * DeckSpeed.normal.ticks / resolution {
        case 120: return "四分音符"
        case 96: return "1.25 倍速四分音符"
        case 80: return "四分三连音"
        case 60: return "八分音符"
        case 48: return "1.25 倍速八分音符"
        case 40: return "八分三连音"
        default: return "十六分音符"
        }
    }
    var total: Int { span / unit }
    var current: Int { reachable ? elapsed / unit + 1 : 0 }

    private static func gcd(_ x: Int, _ y: Int) -> Int {
        var a = x, b = y
        while b != 0 { (a,b) = (b,a % b) }
        return a
    }

    // Both lists start with the current bar. Scan bar edges in both
    // directions, always including "now" on the past side only. This
    // keeps the denominator stable across source wraps, UI frame skips,
    // and intermediate meetings within a pair of mixed-meter sequences.
    init(_ a: [Int], phaseA: Int, _ b: [Int], phaseB: Int, playing: Bool, resolution: Int = 1) {
        self.resolution = resolution
        let lengthA = a.reduce(0,+), lengthB = b.reduce(0,+)
        let common = Self.gcd(lengthA,lengthB)
        let limitA = (lengthB / common) * a.count
        let limitB = (lengthA / common) * b.count
        cycleA = limitA
        cycleB = limitB
        together = playing && phaseA == 0 && phaseB == 0

        func meeting(forward: Bool) -> (ticks: Int, left: Int, right: Int)? {
            var i = forward ? 1 : 0, j = i
            var x = forward ? a[0] - phaseA : phaseA
            var y = forward ? b[0] - phaseB : phaseB
            while x != y {
                if x < y {
                    guard i < limitA else { return nil }
                    x += a[(forward ? i : limitA - i - 1) % a.count]
                    i += 1
                } else {
                    guard j < limitB else { return nil }
                    y += b[(forward ? j : limitB - j - 1) % b.count]
                    j += 1
                }
            }
            return (x,i,j)
        }
        if let next = meeting(forward: true), let previous = meeting(forward: false) {
            elapsed = previous.ticks
            steps = next.ticks
            barsA = previous.left + next.left
            barsB = previous.right + next.right
        } else {
            // Some live edits leave the lanes permanently out of phase.
            elapsed = 0
            steps = 0
            barsA = 0
            barsB = 0
        }
    }
}

extension Player {
    private struct Signature: Equatable {
        let steps: Int, unit: Int
    }

    private var displayedSignatures: [Signature] {
        guard mixedActive else { return [Signature(steps: displayBarSize, unit: activeUnit)] }
        let first = playing && pulse >= 0 ? barInPattern : 0
        return meterPattern.indices.map { offset in
            let meter = meterPattern[(first + offset) % meterPattern.count]
            return Signature(steps: meter.steps, unit: meter.unit)
        }
    }

    // The latest audible slice boundary sets the tempo of both decks.
    // A tempo edit can shorten or stretch the other deck's current step
    // after its cursor was published. Never advance those cursors using
    // two different sample durations for the same musical tick.
    var gridLeader: Player {
        guard playing, !freeCook, let b = secondPlayer, b.playing, !b.freeCook,
              let aStep = cursor, let bStep = b.cursor, bStep.frame > aStep.frame else { return self }
        return b
    }

    private func substeps(at clock: Player) -> Int {
        guard let start = cursor, let current = clock.cursor else { return substepTicks }
        let ticks = Int(current.gridTick - start.gridTick) + clock.substepTicks
        return min(max(0, ticks), activeSpeed.ticks - 1)
    }

    // This is a comparison of rates from a common starting downbeat.
    // It stays still as the transport moves, even in alternating meters.
    func speedMeeting(_ rate:DeckSpeed)->Convergence?{
        let a=leader ?? self
        guard let b=a.secondPlayer,a.ready,b.ready,!a.freeSelected,!b.freeSelected else{return nil}
        func bars(_ lane:Player)->[Int]{
            let ticks=(lane === self ? rate : lane.speed).ticks
            return lane.meterPattern.map{($0 == .recorded ? lane.pool.sourceBar : $0.steps)*ticks}
        }
        return Convergence(bars(a),phaseA:0,bars(b),phaseB:0,playing:false,resolution:DeckSpeed.normal.ticks)
    }

    var convergence: Convergence? {
        // While an edit is queued the next requested plan and the old
        // display cursor can disagree. Wait for the same commit as the LEDs.
        guard ready, let b = secondPlayer, b.ready, !meterPending, !b.meterPending,
              !speedPending, !b.speedPending, !freeCook, !b.freeCook else { return nil }
        // At equal speed a linked B rejoins A on A's next downbeat.
        // Until then leave the two moving lanes visible, but suppress
        // the misleading "no meeting" verdict for independent clocks.
        if activeMeterLinked && activeSpeed == b.activeSpeed && !speedBorrowed && !b.speedBorrowed { return nil }
        let aBars = displayedSignatures, bBars = b.displayedSignatures
        // Equivalent notation, including "follow source" and different
        // accent groupings, does not need an extra readout. Keep 3/4 and
        // 6/8 distinct even though their downbeats are a bar apart.
        let running = playing && b.playing && pulse >= 0 && b.pulse >= 0
        // Use the old units for a pair of ordinary synchronized clocks.
        // Even after both return to 1× their sub-step phases might differ.
        let clock = gridLeader
        let subA = running ? substeps(at:clock) : 0
        let subB = running ? b.substeps(at:clock) : 0
        let coarse = activeSpeed == .normal && b.activeSpeed == .normal && subA == subB
        let tickA = coarse ? 1 : activeSpeed.ticks
        let tickB = coarse ? 1 : b.activeSpeed.ticks
        let phaseA = running ? pulse % aBars[0].steps * tickA + (coarse ? 0 : subA) : 0
        let phaseB = running ? b.pulse % bBars[0].steps * tickB + (coarse ? 0 : subB) : 0
        // Meter Link shares the notation. It cannot force a slower track
        // to start the next bar early, nor can it merge two shifted lanes.
        guard tickA != tickB || phaseA != phaseB || (0..<(aBars.count * bBars.count)).contains(where: {
            aBars[$0 % aBars.count] != bBars[$0 % bBars.count]
        }) else { return nil }
        return Convergence(aBars.map { $0.steps * tickA }, phaseA: phaseA,
                           bBars.map { $0.steps * tickB }, phaseB: phaseB,
                           playing: running, resolution: coarse ? 1 : DeckSpeed.normal.ticks)
    }

    func meetingFlash(_ meeting: Convergence) -> Bool {
        guard playing, meeting.reachable else { return false }
        if meeting.resolution == 1 { return meeting.flashes(atAttack: stepAttack) }
        // A microtick can be shorter than a UI frame. Hold the flash across
        // ticks, with a dark gap even at the fastest sixteenth count.
        let clock = gridLeader
        guard clock.stepFrames > 0 else { return false }
        let tickFrames = clock.stepFrames / Double(clock.activeSpeed.ticks)
        let since = Double(meeting.elapsed % meeting.unit - clock.substepTicks) * tickFrames + clock.substepFrames
        return since >= -1 && since < min(4320, 0.6 * Double(meeting.unit) * tickFrames)
    }
}
