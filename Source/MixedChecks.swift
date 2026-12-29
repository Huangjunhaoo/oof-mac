import Foundation
import AVFoundation

// Offline only. Drive the native renderer directly, including the sample
// immediately before and after a change. No output device or microphone.
enum MixedChecks {
    static func run(_ bank:Bank) {
        let a=Player()
        a.install(bank,Pool(bank.files,.auto),.auto,true)
        a.values=[100,0,0,0];a.volume=100;a.lock(true)
        precondition(a.ready && a.bpm==96)
        let step=7500 // one sixteenth at 96 BPM, 48 kHz
        let pair:[BarChoice]=[.four,.five]
        let other:[BarChoice]=[.three,.middleSeven8,.sixPairs8]
        func waitFor(_ p:Player) {
            let end=Date().addingTimeInterval(18)
            while p.busy && Date()<end {RunLoop.current.run(until:Date().addingTimeInterval(0.02))}
            precondition(!p.busy && p.ready && !p.playing)
        }
        @discardableResult func render(_ frames:Int,block:Int=257)->[Float] {
            var left=[Float](repeating:0,count:block),right=left,out=[Float]()
            out.reserveCapacity(2*frames)
            for i in stride(from:0,to:frames,by:block) {
                let count=min(block,frames-i)
                sprout_run(a.pool.core,Int32(count),&left,&right)
                for j in 0..<count {
                    precondition(left[j].isFinite && right[j].isFinite)
                    out.append(left[j]);out.append(right[j])
                }
            }
            return out
        }
        func check(_ p:Player,_ pos:Int,_ signature:BarChoice,_ index:Int) {
            let clock=sprout_live_clock(p.pool.core)
            precondition(p.mixedActive && p.barInPattern==pos && p.activeMeter==signature)
            precondition(p.activeUnit==signature.unit && p.pool.barSize==signature.steps)
            precondition(p.pool.get(9)==index && clock.bar==signature.steps)
        }

        a.setMeterPattern(pair)
        precondition(a.meterPattern==pair && a.pool.takeSteps==36)
        sprout_reset(a.pool.core)
        var full=render(16*step)
        check(a,0,.four,15)
        precondition(sprout_saved_frames(a.pool.core)==0)
        full+=render(1)
        check(a,1,.five,0)
        full+=render(20*step-1)
        check(a,1,.five,19)
        precondition(full.contains{abs($0)>0.005} && a.take()==full)
        render(1)
        check(a,0,.four,0)
        precondition(sprout_live_clock(a.pool.core).tick==36)
        sprout_reset(a.pool.core)
        precondition(render(36*step,block:511)==full)
        print("PASS: 4/4 → 5/4 downbeats, uninterrupted clock, 36-step stereo take and block independence")

        // Long patterns must still commit complete measures. Equal lengths
        // do not imply equal pulses, groupings or locations in the pattern.
        let long:[BarChoice]=[.two2,.four,.fourSplit,.three,.six8,.five8,.fifteenTurn,.seven8]
        a.setMeterPattern(long)
        sprout_reset(a.pool.core)
        for (i,sig) in long.enumerated() {
            let piece=render(sig.steps*step,block:431)
            check(a,i,sig,sig.steps-1)
            precondition(a.take()==piece)
        }
        render(1);check(a,0,.two2,0)
        print("PASS: eight-bar wrap, cut time, grouped quarters and eighths, bar-aligned long captures")

        // B is already in its second bar when the link closes. It must
        // join A's second signature on A's next downbeat, not start bar 1.
        let b=a.layerB
        let donor=World.latin.first.map{Bank.read([$0.url])} ?? bank
        b.install(donor,Pool(donor.files,.auto,secondary:true),.auto,true)
        a.meterLinked=false
        a.setMeterPattern(pair);b.setMeterPattern(other)
        a.syncTracks();sprout_reset(a.pool.core)
        a.playing=true;b.playing=true
        render(13*step)
        check(a,0,.four,12);check(b,1,.middleSeven8,0)
        // Editing the shared fallback while the two sequences are live
        // must not align either clock, change either list or queue a cut.
        a.meterLinked=true
        b.setFixedMeter(.three)
        precondition(a.fixedMeter == .three && b.fixedMeter == .three)
        precondition(!a.patternLinked && !a.activeMeterLinked)
        precondition(a.meterPattern==pair && b.meterPattern==other)
        precondition(!a.meterPending && !b.meterPending)
        render(step)
        check(a,0,.four,13);check(b,1,.middleSeven8,1)
        a.patternLinked=true
        precondition(a.activeMeterLinked)
        render(2*step)
        check(a,0,.four,15);check(b,1,.middleSeven8,3)
        render(1)
        check(a,1,.five,0);check(b,1,.five,0)
        precondition(b.meterPattern==pair && !a.meterPending && !b.meterPending)
        b.setPatternEnabled(false)
        precondition(a.meterPending && b.meterPending && a.activeMeterLinked)
        render(20*step-1)
        check(a,1,.five,19);check(b,1,.five,19)
        render(1)
        for lane in [a,b] {
            precondition(!lane.mixedActive && !lane.meterPending && lane.activeMeter == .three)
            precondition(lane.pool.get(9)==0 && lane.pool.barSize==12)
        }
        a.playing=false;b.playing=false;a.stop()
        print("PASS: split mixed A/B, live re-link to the current pattern position, queued exit to 3/4")

        let suite="SproutMixedChecks."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        defer{prefs.removePersistentDomain(forName:suite)}
        func verify(_ p:Player) {
            precondition(!p.meterLinked && !p.patternLinked && !p.activeMeterLinked)
            precondition(p.meterPattern==pair && p.layerB.meterPattern==other)
            precondition(!p.pitchLinked && p.pitch == -2.5 && p.layerB.pitch==3.5)
            precondition(p.pool.takeSteps==36 && p.layerB.pool.takeSteps==38)
        }
        a.meterLinked=false;a.patternLinked=false;a.pitchLinked=false
        a.setMeterPattern(pair);b.setMeterPattern(other)
        a.setPitch(-2.5);b.setPitch(3.5)
        a.lock(false);a.act(0)
        a.meter = .seven8;a.meterLinked=true;a.patternLinked=true;a.pitchLinked=true
        a.act(3);verify(a)
        precondition(a.saveProject(8,defaults:prefs))
        a.persist(prefs)
        let reopened=Player()
        reopened.reopen(prefs);waitFor(reopened);verify(reopened)
        reopened.meterLinked=true;reopened.patternLinked=true;reopened.meter = .three
        reopened.recallProject(8,defaults:prefs);waitFor(reopened);verify(reopened)
        let oldA=a.bank.files[0].data,oldB=b.bank.files[0].data
        precondition(a.canSwapFiles)
        a.swapFiles();waitFor(a);verify(a)
        precondition(a.bank.files[0].data===oldB && b.bank.files[0].data===oldA)
        print("PASS: independent mixed patterns and pitches retained on Q/R, session, project and A/B file swap")
        // Saving lists in standby must not enable them or clear the take.
        a.meterLinked=false;a.meter = .seven8;b.meter = .three
        a.savePatternDraft(other);b.savePatternDraft(pair)
        precondition(!a.patternEnabled && !b.patternEnabled && a.meter == .seven8 && b.meter == .three)
        precondition(a.patternDraft==other && b.patternDraft==pair)
        a.setPatternEnabled(true)
        precondition(a.patternEnabled && a.meterPattern==other && b.meter == .three)
        a.setPatternEnabled(false)
        b.setPatternEnabled(true)
        precondition(a.meter == .seven8 && b.patternEnabled && b.meterPattern==pair)
        precondition(a.saveProject(7,defaults:prefs))
        a.persist(prefs)
        func checkSwitches(_ t:Player){
            precondition(t.meter == .seven8 && t.patternDraft==other && !t.patternEnabled)
            precondition(t.layerB.meterPattern==pair && t.layerB.fixedMeter == .three)
            t.layerB.setPatternEnabled(false);t.setPatternEnabled(true)
            precondition(t.layerB.meter == .three && t.meterPattern==other)
        }
        let resumed=Player()
        resumed.reopen(prefs);waitFor(resumed);checkSwitches(resumed)
        resumed.recallProject(7,defaults:prefs);waitFor(resumed);checkSwitches(resumed)
        resumed.meterLinked=true
        precondition(resumed.layerB.meter == .seven8 && !resumed.activeMeterLinked)
        precondition(resumed.layerB.patternDraft==pair && resumed.meterPattern==other)
        resumed.patternLinked=true
        precondition(resumed.layerB.meterPattern==other && resumed.activeMeterLinked)
        resumed.layerB.setPatternEnabled(false)
        for t in [resumed,resumed.layerB] {
            precondition(!t.patternEnabled && t.meter == .seven8 && t.patternDraft==other)
        }
        resumed.savePatternDraft(pair)
        resumed.meterLinked=false
        precondition(resumed.patternLinked && !resumed.activeMeterLinked)
        resumed.patternLinked=false
        resumed.layerB.setPatternEnabled(true)
        precondition(resumed.meter == .seven8 && resumed.layerB.meterPattern==pair)
        print("PASS: independent standby patterns, Link, return to fixed meters and recall after project/session changes")

        a.meter = .four;b.meter = .six8
        sprout_reset(a.pool.core)
        a.playing=true;b.playing=true
        render(step)
        a.savePatternDraft(pair)
        precondition(!a.meterPending && !a.patternEnabled)
        a.setPatternEnabled(true)
        render(15*step)
        precondition(a.meterPending && !a.mixedActive)
        render(1)
        precondition(a.mixedActive && !a.meterPending && a.pool.get(9)==0)
        a.setPatternEnabled(false)
        render(16*step-1)
        precondition(a.meterPending && a.mixedActive && a.pool.get(9)==15)
        render(1)
        precondition(!a.meterPending && !a.mixedActive && a.activeMeter == .four)
        precondition(b.activeMeter == .six8 && !b.mixedActive)
        a.stop()
        print("PASS: live alternating switches commit on the bar line, leaving the other lane alone")

        // Ordinary Link remains on. B starts alternating at its own bar
        // line. At tick 32 A starts its next 4/4 while B is 4 steps into
        // its own 4/4. A stale DSP link would see equal signatures and
        // incorrectly cut that bar short.
        a.meterLinked=true
        b.savePatternDraft([.three,.four])
        sprout_reset(a.pool.core)
        a.playing=true;b.playing=true
        render(step)
        b.setPatternEnabled(true)
        precondition(a.meterLinked && !a.activeMeterLinked && !a.meterPending && b.meterPending)
        render(15*step+1)
        check(b,0,.three,0)
        render(16*step)
        check(b,1,.four,4)
        precondition(a.activeMeter == .four && a.pool.get(9)%16==0)
        a.refresh(presented:Int64(32*step))
        precondition(a.convergence != nil)
        a.stop()
        print("PASS: ordinary Link leaves B's live mixed bars, downbeats and meeting counter independent")
        checkLinkMatrix(a)
        checkLinkRecall(a,prefs,waitFor)
    }

    // All fixed/alternating mode pairs × both Link switches. Check the
    // sounding grid separately from the fallback used when a list stops.
    private static func checkLinkMatrix(_ a:Player) {
        let b=a.layerB
        let left:[BarChoice]=[.four,.five], right:[BarChoice]=[.seven8,.three]
        for mask in 0..<16 {
            let onA=mask&1 != 0, onB=mask&2 != 0
            let fixed=mask&4 != 0, sequence=mask&8 != 0
            a.patternLinked=false;a.meterLinked=false
            a.restoreMeter(.six8,sequence:onA ? left:nil,standby:onA ? nil:left)
            b.restoreMeter(.five8,sequence:onB ? right:nil,standby:onB ? nil:right)
            a.meterLinked=fixed
            precondition(a.patternEnabled==onA && b.patternEnabled==onB)
            precondition(a.patternDraft==left && b.patternDraft==right)
            a.patternLinked=sequence
            let shared=onB && !onA ? right:left
            let activeA=onA || (sequence && onB), activeB=onB || (sequence && onA)
            let sameClock=activeA && activeB ? sequence:(!activeA && !activeB && fixed)
            precondition(a.activeMeterLinked==sameClock)
            let fixedB:BarChoice=fixed ? .six8:.five8
            let listA=sequence ? shared:left, listB=sequence ? shared:right
            precondition(a.fixedMeter == .six8 && b.fixedMeter==fixedB)
            precondition(a.patternDraft==listA && b.patternDraft==listB)
            precondition(a.meterPattern==(activeA ? listA:[.six8]))
            precondition(b.meterPattern==(activeB ? listB:[fixedB]))
            precondition(a.pool.barSize==a.meter.steps && b.pool.barSize==b.meter.steps)
            b.setFixedMeter(.two2)
            precondition(a.fixedMeter==(fixed ? .two2:.six8) && b.fixedMeter == .two2)
            precondition(a.patternEnabled==activeA && b.patternEnabled==activeB)
            precondition(a.activeMeterLinked==sameClock)
            a.meterLinked=false;a.patternLinked=false
            precondition(a.patternDraft==listA && b.patternDraft==listB)
            precondition(a.patternEnabled==activeA && b.patternEnabled==activeB)
            b.setPatternEnabled(false);a.setPatternEnabled(false)
            precondition(a.meter==(fixed ? .two2:.six8) && b.meter == .two2)
        }
        print("PASS: 16 two-lane mode and Link combinations, B-led activation, fixed edits, disconnect and return")
    }

    private static func checkLinkRecall(_ a:Player,_ prefs:UserDefaults,_ waitFor:(Player)->Void) {
        let b=a.layerB
        let left:[BarChoice]=[.three,.seven8], right:[BarChoice]=[.five8,.six8]
        // Save the two asymmetric Link combinations. Each may have a
        // different B list or a different B fallback, even under Q/R.
        for fixed in [false,true] {
            a.meterLinked=false;a.patternLinked=false
            a.restoreMeter(.four,sequence:nil,standby:left)
            b.restoreMeter(.seven8,sequence:right,standby:nil)
            a.meterLinked=fixed;a.patternLinked = !fixed
            func verifyLinks(_ p:Player) {
                let follower=p.layerB
                precondition(p.meterLinked==fixed && p.patternLinked != fixed && p.activeMeterLinked != fixed)
                precondition(p.fixedMeter == .four && follower.fixedMeter==(fixed ? .four:.seven8))
                precondition(p.patternDraft==(fixed ? left:right) && follower.patternDraft==right)
                precondition(p.meterPattern==(fixed ? [.four]:right) && follower.meterPattern==right)
            }
            verifyLinks(a)
            a.lock(false);a.act(0)
            a.meterLinked=true;a.patternLinked=true
            b.setPatternEnabled(false);b.setFixedMeter(.three);b.savePatternDraft(left)
            a.act(3);verifyLinks(a)
            precondition(a.saveProject(6,defaults:prefs))
            a.persist(prefs)
            let copy=Player()
            copy.reopen(prefs);waitFor(copy);verifyLinks(copy)
            copy.meterLinked = !fixed;copy.patternLinked=fixed
            copy.recallProject(6,defaults:prefs);waitFor(copy);verifyLinks(copy)
            precondition(copy.canSwapFiles)
            let source=copy.bank.files[0].data
            copy.swapFiles();waitFor(copy);verifyLinks(copy)
            precondition(copy.layerB.bank.files[0].data===source)
            copy.layerB.setPatternEnabled(false)
            precondition(copy.meter == .four && copy.layerB.meter==(fixed ? .four:.seven8))
        }
        var old=a.snapshot
        old.patternLinked=nil
        let data=try! JSONEncoder().encode(old)
        a.patternLinked=true
        a.apply(try! JSONDecoder().decode(Memory.self,from:data))
        precondition(a.meterLinked && !a.patternLinked)
        print("PASS: both asymmetric Link settings survive Q/R, session, project and file swap; legacy Link stays fixed-only")
    }
}
