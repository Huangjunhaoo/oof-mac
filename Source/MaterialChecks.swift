import Foundation

// Exercise the actual Quick Cook readers and capture path without an audio device.
enum MaterialChecks {
    static func run(_ b:Bank,voice:Sample){
        guard voice.sr==48000,voice.n>=960,
              let recipe=CookRecipe.detect(voice,bpm:110,beats:5),
              let speech=CookVoice(voice,recipe:recipe),
              let pool=recipe.makePool(b.files,baseBar:20,voice:speech),
              !pool.voiceOnly else{preconditionFailure("Quick Cook needs both voice and drum donors")}
        let player=Player(),core=pool.core
        defer{withExtendedLifetime((player,voice)){}}
        player.install(b,Pool(b.files,.auto),.auto,true)
        player.meter = .five
        player.setBPM(110)
        player.installSynced(recipe,pool)
        player.cookSound = .both
        player.volume=100
        player.lock(true)
        precondition(player.activeMeter.groups==[3,2] && pool.barSize==20 && pool.get(0)==1100)
        precondition(pool.get(Int(CookSource))==CookSound.both.rawValue)

        // A quiet excerpt from the same recording, not a synthetic test tone.
        let length=min(14400,voice.n)
        var peak=0
        for i in 0..<voice.n where abs(voice.l[i])>abs(voice.l[peak]){peak=i}
        let start=max(0,min(voice.n-length,peak-length/3))
        let gain:Float=0.02/abs(voice.l[peak])
        let mono=(0..<length).map{voice.l[start+$0]*gain}
        precondition(abs(abs(mono[peak-start])-0.02)<0.000001)

        // Quick Cook pulls each recorded attack partway toward a sixteenth.
        // Check the actual substep, including quiet gaps, not just the bar total.
        let steps=Double(pool.cycle),step=48000.0*15/110
        let frames=Int(ceil(steps*step))
        let positions=recipe.hits.map{Double($0.position)*steps}
        var attacks=[Int]()
        for (i,t) in positions.enumerated(){
            let before=i>0 ? positions[i-1]:0
            let after=i+1<positions.count ? positions[i+1]:steps
            let pull=(t.rounded()-t)*(0.52+0.32*Double(recipe.hits[i].level))
            let at=t+max(-0.38*(t-before),min(0.38*(after-t),pull))
            attacks.append(min(frames-1,Int((at*step).rounded())))
        }
        func render(_ mix:Int32,_ solo:Int32,withVoice:Bool,rests:Bool=false)->[Float]{
            sprout_material_mix(core,mix,solo)
            sprout_reset(core)
            var l=[Float](repeating:0,count:257),r=l,out=[Float]()
            out.reserveCapacity(2*frames)
            var cursor=0
            func advance(to end:Int){
                while cursor<end{
                    let n=min(257,end-cursor)
                    sprout_run(core,Int32(n),&l,&r)
                    for j in 0..<n{
                        precondition(l[j].isFinite && r[j].isFinite && max(abs(l[j]),abs(r[j]))<1)
                        out.append(l[j]);out.append(r[j])
                    }
                    cursor+=n
                }
            }
            var hits:Int32=0
            var lastTrigger = -frames
            for frame in attacks{
                advance(to:frame-1)
                precondition(sprout_material_hits(core)==hits,"Extra trigger before frame \(frame)")
                advance(to:min(frames,frame+2))
                let next=sprout_material_hits(core)
                // The two readers in .both share one attack. Closely spaced
                // syllables may share a single material trigger as well.
                precondition(next==hits || (withVoice && next==hits+1))
                if withVoice && Double(frame-lastTrigger)>=step{
                    precondition(next==hits+1,"Missed isolated attack at frame \(frame)")
                }
                if next>hits{lastTrigger=frame}
                hits=next
            }
            advance(to:frames)
            precondition(sprout_material_hits(core)==hits && (hits>0)==withVoice)
            precondition(pool.get(Int(CookHits))==(rests ? 0:recipe.hits.count))
            precondition(Int(sprout_saved_frames(core))==frames)
            return out
        }
        precondition(sprout_dub_layers(core)==0)
        let dry=render(72,0,withVoice:false)
        precondition(dry==player.take() && dry.contains{abs($0)>0.01})
        sprout_live_level(core,72)
        sprout_dub_target(core,0)
        precondition(sprout_material(core,mono,Int32(length),48000,8)==1)
        sprout_live_level(core,0)
        precondition(sprout_dub_layers(core)==1)
        let mixed=render(72,0,withVoice:true)
        precondition(mixed != dry && mixed==player.take())
        let hits=sprout_material_hits(core)
        let solo=render(72,1,withVoice:true)
        precondition(sprout_material_hits(core)==hits && solo != mixed && player.take()==mixed)
        // Ignore the monitor's initial crossfade so drum leakage cannot pass.
        let isolated=solo.dropFirst(2*2048)
        let soloPeak=isolated.reduce(Float(0)){max($0,abs($1))}
        let rms=sqrt(isolated.reduce(0.0){$0+Double($1)*Double($1)}/Double(isolated.count))
        precondition(soloPeak>0.06 && soloPeak<0.99 && rms>0.003,"Quiet input was inaudible in solo")
        precondition(render(0,0,withVoice:false)==dry && player.take()==dry)
        player.values=[0,0,0,0]
        precondition(render(72,0,withVoice:false,rests:true).allSatisfy{$0==0})
        // No overdubs yet: preview a sound on the original groove, then
        // switch the mic off. No fixed-time event may leak into later bars.
        let raw=Pool(b.files,.auto)
        let backing=Player()
        backing.install(b,raw,.auto,true)
        backing.values=[100,0,0,0];backing.volume=100;backing.lock(true)
        backing.meter = .five;backing.setBPM(110)
        let original=raw.core
        var left=[Float](repeating:0,count:256),right=left
        func runBar(){
            for _ in 0..<520{sprout_run(original,256,&left,&right)}
        }
        sprout_reset(original)
        sprout_live_level(original,72)
        sprout_dub_target(original,1)
        precondition(sprout_material(original,mono,Int32(length),48000,0)==1)
        runBar()
        let preview=sprout_material_hits(original)
        precondition(preview>0 && sprout_dub_layers(original)==0 && sprout_dub_last_group(original) == -1)
        sprout_live_level(original,0)
        runBar()
        precondition(sprout_material_hits(original)==preview)
        precondition(sprout_material(original,mono,Int32(length),48000,0)==0)
        // Keep targeting detail even after its fourth pass. Further passes
        // spill into main. A changed target between syllables must not
        // split a single recording or enforce the cap mid-recording.
        func submit(_ pass:UInt32)->Bool{
            sprout_material(original,mono,Int32(length),48000,pass)==1
        }
        func syllables()->Int {
            (0...3).reduce(0){$0+Int(sprout_material_count(original,Int32($1)))}
        }
        for pass in 1...8 {
            let id=UInt32(pass*8),group:Int32=pass<=4 ? 1:0
            sprout_dub_target(original,1)
            precondition(submit(id))
            sprout_dub_target(original,1-group)
            for _ in 1..<24 {precondition(submit(id))}
            precondition(!submit(id) && syllables()==pass*24)
            precondition(sprout_dub_layers(original)==Int32(pass) && sprout_dub_last_group(original)==group)
            precondition(sprout_dub_group_layers(original,1)==Int32(min(pass,4)))
            precondition(sprout_dub_group_layers(original,0)==Int32(max(pass-4,0)))
        }
        precondition(!submit(72) && syllables()==192 && sprout_dub_layers(original)==8)
        runBar()
        precondition(sprout_material_hits(original)>preview)
        sprout_dub_undo(original)
        precondition(syllables()==168 && sprout_dub_group_layers(original,0)==3)
        sprout_dub_target(original,1)
        precondition(submit(72) && sprout_dub_last_group(original)==0 && syllables()==169)
        sprout_dub_clear(original)
        precondition(syllables()==0 && sprout_dub_last_group(original) == -1)
        let cleared=sprout_material_hits(original)
        runBar()
        precondition(sprout_material_hits(original)==cleared)
        withExtendedLifetime(backing){}
        print("PASS: 5/4 loop, preview, 8×24 syllables, pass identity, spillover, ninth rejected, refill and clear")
        print("PASS: Quick Cook both, 110 BPM 5/4 (3+2), \(hits) material triggers, quiet voice solo peak \(soloPeak), RMS \(rms), mic off, dry null and full export")
    }
}
