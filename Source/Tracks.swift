import Foundation
import Combine

// Store paths, seeds and controls. No duplicate audio or second audio device.
struct TrackRecord:Codable {
    let paths:[String], lengths:[Int], kind:Int
    let current:Memory, saved:Memory?
    let regionID:String?
    let gain:Double
    var unmuteLevel:Double?=nil
    var importGrid:NativeGrid?=nil
    var valid:Bool{
        !paths.isEmpty && paths.count<=96 && paths.count==lengths.count &&
        lengths.allSatisfy{$0>=16} && Kind(rawValue:kind) != nil &&
        current.valid && (saved?.valid ?? true) && (0...100).contains(gain)
    }
}

extension Player {
    var layerB:Player {
        if let track=secondPlayer{return track}
        let track=Player()
        track.leader=self
        track.trackGain=65
        track.values=[100,0,0,0]
        trackUpdates=track.objectWillChange.sink{[weak self] _ in self?.objectWillChange.send()}
        secondPlayer=track
        return track
    }
    var selectedTrack:Player{editB ? layerB:self}
    var anyLoop:Bool{isLoop || secondPlayer?.isLoop==true}
    var canSwitch:Bool{!busy && cooking == .idle && !dubArmed}
    func stepSelected(_ direction:Int){
        stepLibrary(direction,second:editB)
    }
    func stepLibrary(_ direction:Int,second:Bool){
        guard canSwitch, !second || ready, direction == -1 || direction == 1 else{return}
        let lane=second ? layerB:self
        guard !lane.busy else{return}
        let current=lane.worldItem?.libraryID
        var filter=lane.libraryFilter
        var rows=filter.rows
        var position=rows.firstIndex{$0.id==current}
        // A single search hit has no neighbours. Continue around the full
        // library from that hit. An empty lane starts at the first/last row.
        if filter != LibraryFilter(),rows.count<2 || position==nil {
            filter=LibraryFilter()
            rows=filter.rows
            position=rows.firstIndex{$0.id==current}
        }
        guard !rows.isEmpty else{return}
        let start=position ?? (direction>0 ? -1:0)
        let entry=rows[(start+direction+rows.count)%rows.count]
        selectLibrary(entry,second:second,filter:filter)
    }
    func selectLibrary(_ entry:LibraryEntry,second:Bool,filter:LibraryFilter){
        guard canSwitch, !second || ready else{return}
        let lane=second ? layerB:self
        guard !lane.busy else{return}
        editB=second
        // Different arrangements can share the same file. Re-selecting a
        // modified arrangement also restores its meter, just like a row tap.
        let reapply=entry.groove.arrangedMeter.map{lane.fixedMeter != $0 || lane.patternEnabled} ?? false
        let revised=entry.groove.userInfo != nil && (lane.bank.importGrid != entry.groove.native || lane.patternEnabled || lane.fixedMeter != .recorded)
        if lane.cookActive || lane.worldItem?.libraryID != entry.id || reapply || revised {
            lane.choose(entry.groove,filter:filter)
        }else{
            lane.libraryFilter=filter
        }
    }
    func selectTrackFile(second:Bool){
        guard canSwitch else{return}
        releaseMomentary()
        editB=second && ready
        selectedTrack.select()
    }
    func loadTrack(_ urls:[URL],second:Bool){
        guard canSwitch,!urls.isEmpty else{return}
        editB=second && ready
        selectedTrack.load(urls)
    }
    func sendGain(){
        sprout_track_gain(pool.core,Int32(max(0,min(100,trackGain)).rounded()))
    }
    // Shared tempo never implies shared bar lines. Only link the DSP's
    // downbeat when the two *playing plans* use the same linked mode.
    var activeMeterLinked:Bool{
        guard let b=secondPlayer,b.ready,!freeSelected,!b.freeSelected,
              patternEnabled==b.patternEnabled else{return false}
        return patternEnabled ? patternLinked:meterLinked
    }
    private func updateDownbeatLink(){
        sprout_meter_link(pool.core,activeMeterLinked ? 1:0)
    }
    private func linkedFixed(_ fixed:BarChoice,to b:Player)->BarChoice {
        guard fixed == .recorded,
              pool.sourceBar != b.pool.sourceBar || pool.sourceUnit != b.pool.sourceUnit else{return fixed}
        return BarChoice.allCases.first{
            $0 != .recorded && $0.steps==pool.sourceBar && $0.unit==pool.sourceUnit
        } ?? .four
    }
    // Called only after a successful library load, with playback stopped and
    // the new source grid installed. Do not propagate a local choice to the
    // other lane or let a linked A plan immediately overwrite B's choice.
    func applyLibraryMeter(_ choice:BarChoice){
        let a=leader ?? self
        if let b=a.secondPlayer,b.ready {
            let fromA=self === a ? choice:a.fixedMeter
            let onB=self === b ? choice:b.fixedMeter
            let keepFixed=a.meterLinked && a.linkedFixed(fromA,to:b)==onB
            let keepPattern=a.patternLinked && !a.patternEnabled && !b.patternEnabled
            if keepFixed != a.meterLinked || keepPattern != a.patternLinked {
                a.restoreMeterLinks(fixed:keepFixed,pattern:keepPattern)
            }
        }
        // Setting one fixed choice suspends the sequence but keeps its draft.
        meter=choice
    }
    func syncTrackMeter(){
        // Edits of independent B plans can enable/disable the effective
        // clock link. Never propagate back while projecting A onto B.
        if let leader{leader.updateDownbeatLink();return}
        guard let b=secondPlayer,b.ready else{return}
        var fixed=b.fixedMeter
        // A recorded free-time take has no fixed signature to impose on B.
        // A sequence still links normally while its return meter is free.
        if meterLinked && !(timedCook && fixedMeter == .recorded){
            fixed=linkedFixed(fixedMeter,to:b)
        }
        let source=patternLinked ? self:b
        if fixed != b.fixedMeter || b.patternEnabled != source.patternEnabled || b.patternDraft != source.patternDraft {
            b.restoreMeter(fixed,sequence:source.patternEnabled ? source.meterPattern:nil,standby:source.standbySequence)
        }
        updateDownbeatLink()
    }
    // Graph mutations happen only when the sole AudioQueue is closed.
    // secondPlayer retains its current pool for the entire callback lifetime.
    func syncTracks(){
        guard !playing else{return}
        sendGain();sendDJ()
        guard leader==nil,let b=secondPlayer,b.ready else{return}
        b.bpm=bpm;b.tape=tape;b.profile=profile
        if pitchLinked{b.pitch=pitch}
        b.lock(held)
        syncTrackMeter()
        b.sendGain();b.sendDJ()
        sprout_pair(pool.core,b.pool.core)
        sprout_pitch_link(pool.core,pitchLinked ? 1:0)
    }
    func rememberSecond(){
        if let b=secondPlayer,b.ready{b.memory=b.snapshot}
    }
    func resetSecondary(){
        guard !playing else{return}
        sprout_pair(pool.core,nil)
        hasCapture=sprout_saved_frames(pool.core)>0
        editB=false
        trackUpdates=nil
        secondPlayer?.leader=nil
        secondPlayer=nil
    }
    func clearSecondary(){
        guard canSwitch,secondPlayer?.ready==true else{return}
        let resume=playing,restore=playing ? heldFXSnapshot(keepUnison:false):nil
        if resume{stop()}else{releaseMomentary()}
        resetSecondary()
        if let u=unison,!u.backing.isEmpty{
            unison=UnisonTrack(u.plan,voice:u.voice,files:bank.files)
            reattachUnison()
        }
        restore?()
        if resume{start()}
        notice=""
    }
    func loadSecondary(_ urls:[URL],kind:Kind,preset:Groove?=nil,selection:BarChoice?=nil,recut:Bool=false,
                       restoring saved:TrackRecord?=nil,selected:Bool=true,filter:LibraryFilter = .init(),restoredSource:SavedSource?=nil){
        guard canSwitch,!urls.isEmpty || restoredSource?.canLoad == true else{return}
        guard ready else{load(urls,catalog:true,preset:preset);return}
        let b=layerB
        let localBank=recut ? b.bank:nil
        let duet=unison,kitA=bank.files
        editB=selected
        busy=true;b.busy=true
        // A valid B deck must not clear a missing Quick Cook warning on A.
        if saved == nil { notice="" }
        DispatchQueue.global(qos:.userInitiated).async{
            let bank=localBank ?? restoredSource?.read() ?? Bank.read(urls,importGrid:saved?.importGrid ?? preset?.userInfo?.grid)
            let next=Pool(bank.files,kind,secondary:true)
            let refreshed=duet.map{UnisonTrack($0.plan,voice:$0.voice,files:kitA,secondary:bank.files)}
            DispatchQueue.main.async{
                self.busy=false;b.busy=false
                guard self.secondPlayer===b else{return}
                guard !next.ranges.isEmpty,
                      saved == nil || restoredSource != nil || (bank.skipped==0 && bank.files.map{$0.n}==saved?.lengths) else{
                    if saved == nil { self.notice="无法读取 B 轨素材，已保留原设置" }
                    else { self.addRestoreNotice("B 轨文件已移动或更改，已恢复 A 轨") }
                    if !b.ready{self.editB=false}
                    return
                }
                if recut && next.kind==b.pool.kind {b.mode=kind;return}
                let resume=self.playing
                let restore=resume && saved==nil ? self.heldFXSnapshot(keepUnison:false):nil
                if resume{self.stop()}else if saved==nil{self.releaseMomentary()}
                sprout_pair(self.pool.core,nil)
                self.hasCapture=false
                let keep=b.ready ? b.values:nil
                b.install(bank,next,kind,!recut,preset:preset,selection:selection,filter:filter)
                if let refreshed,self.unison === duet{self.unison=refreshed;self.reattachUnison()}
                if let saved {
                    b.apply(saved.current)
                    b.memory=saved.saved
                    b.restoreTrackGain(saved.gain,unmute:saved.unmuteLevel)
                }else{
                    if let keep{b.values=keep}
                    else if b.region?.id==Factory.regionID && b.region?.url==Factory.drum?.url{b.values=Factory.sound.controls}
                    if self.pitchLinked{b.pitch=self.pitch}
                    self.syncTrackMeter()
                    if self.memory != nil{b.memory=b.snapshot}
                }
                self.syncTracks()
                restore?()
                if resume{self.start()}
                if !b.notice.isEmpty{self.notice="B 轨 · "+b.notice}
            }
        }
    }
    var secondRecord:TrackRecord?{
        guard let b=secondPlayer,b.ready else{return nil}
        return TrackRecord(paths:b.portablePaths,lengths:b.bank.files.map{$0.n},kind:b.mode.rawValue,
                           current:b.snapshot,saved:b.memory,regionID:b.region?.id,gain:b.trackGain,unmuteLevel:b.unmuteLevel,importGrid:b.bank.importGrid)
    }
    private func addRestoreNotice(_ message:String) {
        notice = notice.isEmpty ? message : notice + "。 " + message
    }
    func reopenSecondary(_ saved:TrackRecord,selected:Bool){
        guard saved.valid,let kind=Kind(rawValue:saved.kind) else{
            addRestoreNotice("B 轨设置不完整，已恢复 A 轨")
            return
        }
        let source=SavedSource(self,paths:saved.paths,lengths:saved.lengths,grid:saved.importGrid)
        guard source.canLoad else{addRestoreNotice("找不到 B 轨素材，已恢复 A 轨");return}
        let preset=saved.regionID.flatMap{id in World.regions.first{$0.id==id}}
        loadSecondary(source.originals,kind:kind,preset:preset,restoring:saved,selected:selected,restoredSource:source)
    }
}

// Loading a new file normally adopts its native tempo and meter. Swapping
// instead pins the old lane's beat unit as well as its bar length. 3/4 and
// 6/8 are both twelve sixteenths, but aren't interchangeable.
private struct SwapLane {
    let values:[Double], seed:Int, fixed:BarChoice, sequence:[BarChoice]?, standby:[BarChoice]?
    var memory:Memory?
    static func pin(_ prior:Pool,_ incoming:Pool,free:Bool)->BarChoice {
        if free || (prior.sourceBar==incoming.sourceBar && prior.sourceUnit==incoming.sourceUnit){return .recorded}
        return BarChoice.allCases.first {
            $0 != .recorded && $0.steps==prior.sourceBar && $0.unit==prior.sourceUnit
        } ?? .four
    }
    init(_ lane:Player, incoming:Pool) {
        let prior=lane.pool
        let pinned=Self.pin(prior,incoming,free:lane.timedCook)
        fixed=lane.fixedMeter == .recorded ? pinned:lane.fixedMeter
        sequence=lane.patternEnabled ? lane.meterPattern:nil
        standby=lane.standbySequence
        values=lane.values
        seed=prior.get(8)
        memory=lane.memory
        if (memory?.meter ?? .recorded) == .recorded {memory?.meter=pinned}
    }
    func restore(_ lane:Player) {
        lane.restoreMeter(fixed,sequence:sequence,standby:standby)
        lane.values=values
        lane.pool.set(8,seed)
        lane.stamp=lane.pool.get(8)
        lane.memory=memory
    }
}

extension Player {
    var canSwapFiles:Bool {
        guard let b=secondPlayer else{return false}
        return canUseProjects && ready && b.ready && !b.busy && !bank.files.isEmpty && !b.bank.files.isEmpty
            && !compare && !legacyPadActive
    }

    // Retain the decoded buffers. Re-slice them using the destination's own
    // cut mode and prepare both graphs before touching the playing pair.
    func swapFiles() {
        guard canSwapFiles,let b=secondPlayer else{return}
        let bankA=bank, bankB=b.bank, modeA=mode, modeB=b.mode
        let regionA=region, regionB=b.region, existing=unison, slot=cookSlot
        let speech=cookActive ? pool.speech:slot?.other.speech
        busy=true; b.busy=true; notice=""
        DispatchQueue.global(qos:.userInitiated).async {
            let nextA=Pool(bankB.files,modeA)
            let nextB=Pool(bankA.files,modeB,secondary:true)
            let nextCook=slot?.recipe.makePool(bankB.files,baseBar:nextA.sourceBar,voice:speech)
            let nextUnison=existing.map {UnisonTrack($0.plan,voice:$0.voice,files:bankB.files,secondary:bankA.files)}
            DispatchQueue.main.async {
                self.busy=false; b.busy=false
                guard self.secondPlayer===b, self.canSwapFiles, self.unison===existing,
                      self.cookSlot===slot, !nextA.ranges.isEmpty, !nextB.ranges.isEmpty else {
                    self.notice="未能互换素材，已保留原双轨"
                    return
                }
                let active=self.cookActive, sound=self.cookSound
                let voiceOnly=active ? self.pool.voiceOnly:slot?.other.voiceOnly==true
                guard (slot==nil || (nextCook != nil && (voiceOnly || nextCook?.voiceOnly==false))),
                      (existing?.hasDrums != true || nextUnison?.hasDrums==true) else {
                    self.notice="新鼓声无法匹配 Quick Cook，已保留原双轨"
                    return
                }

                // Settings are sampled at commit time, including changes
                // made while the worker was preparing the two new pools.
                let resume=self.playing, restoreFX=self.heldFXSnapshot()
                let linked=self.meterLinked,patternLink=self.patternLinked,tempo=self.bpm, feel=self.profile, locked=self.held
                self.stop()
                let aState=SwapLane(self,incoming:active ? (nextCook ?? nextA):nextA)
                let bState=SwapLane(b,incoming:nextB)
                self.restoreMeterLinks(fixed:false,pattern:false)
                sprout_pair(self.pool.core,nil)
                let filterB=b.libraryFilter
                b.install(bankA,nextB,modeB,true,preset:regionA,filter:self.libraryFilter)
                self.unison=nextUnison
                self.install(bankB,nextA,modeA,true,preset:regionB,filter:filterB)
                if let slot,let nextCook {
                    // Keep the comparison recording and its own macros on A.
                    // Only its drum donors change with the underlying file.
                    if active {
                        self.installRecipe(slot.recipe,nextCook)
                        self.cookSound=sound
                    }else{
                        self.cookSlot=CookSlot(slot.recipe,other:nextCook,player:self)
                    }
                    if let restored=self.cookSlot {
                        restored.values=slot.values
                        restored.feel=slot.feel
                        restored.locked=slot.locked
                        restored.saved=slot.saved
                        if (restored.saved?.meter ?? .recorded) == .recorded {
                            restored.saved?.meter=SwapLane.pin(slot.other,restored.other,free:!active && slot.recipe.timing != nil)
                        }
                        restored.other.set(8,slot.other.get(8))
                    }
                }
                self.bpm=tempo; self.profile=feel
                aState.restore(self); bState.restore(b)
                self.restoreMeterLinks(fixed:linked,pattern:patternLink)
                self.lock(locked)
                self.syncTracks()
                restoreFX()
                self.notice=""
                if resume {self.start()}
            }
        }
    }
}
