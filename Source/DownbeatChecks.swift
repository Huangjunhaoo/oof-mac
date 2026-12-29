import Foundation

enum DownbeatChecks {
    static func run(_ bank:Bank) {
        let p=Pool(bank.files,.auto),step=7500 // 96 BPM, 48 kHz
        precondition(p.kind == .loop && p.cycle==32 && p.bpm==96)
        var left=[Float](repeating:0,count:step),right=left
        func render(_ core:OpaquePointer) {
            sprout_run(core,Int32(step),&left,&right)
        }
        p.set(0,960);p.set(5,100);p.set(6,1);p.set(8,5291)
        for (density,chaos,human) in [(100,0,0),(100,100,100),(1,100,100)] {
            p.set(1,density);p.set(2,chaos);p.set(4,human)
            sprout_reset(p.core)
            var edits=0
            for i in 0..<32 {
                render(p.core)
                precondition(p.get(9)==i)
                if i%16==0 || chaos==0 {precondition(p.get(10)==i)}
                if p.get(10) != i {edits+=1}
            }
            if chaos>0 {precondition(edits>0)}
        }
        p.setPattern([.four,.five],live:false)
        sprout_reset(p.core)
        for (length,source) in [(16,0),(20,16),(16,0)] {
            for i in 0..<length {
                render(p.core)
                precondition(p.get(9)==i)
                if i==0 {precondition(p.get(10)==source)}
            }
        }
        p.set(1,0);sprout_reset(p.core);render(p.core)
        precondition(p.get(10) == -1 && left.allSatisfy{$0==0})

        // A delayed template and maximum humanization must preserve the
        // recorded 4 ms lead-in, and leave the second bar's first cell empty.
        let d=sprout_new()!
        defer{sprout_free(d)}
        for i in 0..<32 {
            var clip=[Float](repeating:0,count:step)
            if i != 16 {for j in 192..<960 {clip[j]=0.2}}
            precondition(sprout_add(d,clip,clip,Int32(step),48000,0)==1)
        }
        for (k,v) in [(0,960),(1,100),(2,100),(4,100),(5,100),(6,1),(8,731),(12,32),(15,1),(31,16)] {
            sprout_set(d,Int32(k),Int32(v))
        }
        precondition(sprout_profile(d,1,1,[0.04],[1])==1)
        sprout_prepare(d);sprout_reset(d);render(d)
        precondition(left.firstIndex{abs($0)>0.0001}==192)
        for _ in 1...16 {render(d)}
        precondition(sprout_get(d,10)==16 && left.allSatisfy{abs($0)<0.0001})
        print("PASS: native and alternating 4/4 + 5/4 downbeats, shuffle, density, timing, rests and mute")
    }
}
