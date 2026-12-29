import Foundation
import AVFoundation

// The render block retains just an immutable snapshot and its own reader.
// Releasing a stopped preview never starts the transport or resets a take.
private final class PreviewSamples {
    let raw:OpaquePointer
    init(_ raw:OpaquePointer){self.raw=raw}
    deinit{sprout_preview_free(raw)}
}

private final class StoppedPreview {
    private let samples:PreviewSamples
    #if !CHECK
    private let engine=AVAudioEngine()
    #endif

    init(taking raw:OpaquePointer){samples=PreviewSamples(raw)}
    func start(level:Double)throws{
        #if !CHECK
        let hardware=engine.outputNode.outputFormat(forBus:0)
        guard hardware.channelCount>0,hardware.sampleRate>0,
              let mono=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1) else{
            throw NSError(domain:NSOSStatusErrorDomain,code:Int(kAudio_ParamError))
        }
        let node=AVAudioSourceNode(format:mono){[samples] _,_,count,output in
            let dst=output.pointee.mBuffers.mData?.assumingMemoryBound(to:Float.self)
            sprout_preview_mono(samples.raw,dst,Int32(count))
            return noErr
        }
        engine.attach(node)
        let mixer=engine.mainMixerNode
        engine.connect(node,to:mixer,format:mono)
        mixer.outputVolume=Float(min(100,max(0,level)))*0.01
        try engine.start()
        #endif
    }
    func fadeOut(){
        sprout_preview_release(samples.raw)
        #if !CHECK
        DispatchQueue.main.asyncAfter(deadline:.now()+0.05){[engine] in engine.stop()}
        #endif
    }
}

final class DubAudition {
    private weak var running:Pool?
    private var stopped:StoppedPreview?

    func begin(_ pool:Pool,_ group:Int,_ slot:Int,playing:Bool,level:Double)throws->Bool{
        end()
        guard let raw=sprout_dub_preview(pool.core,Int32(group),Int32(slot)) else{return false}
        if playing{
            running=pool
            sprout_preview_publish(pool.core,raw)
        }else{
            let preview=StoppedPreview(taking:raw)
            try preview.start(level:level)
            stopped=preview
        }
        return true
    }
    func end(){
        if let p=running{sprout_preview_publish(p.core,nil);running=nil}
        stopped?.fadeOut();stopped=nil
    }
}

extension Player {
    func beginDubAudition(_ group:Int,_ slot:Int){
        guard ready,!busy,!dubArmed,!followListening,!followPending,cooking == .idle,
              dubMasks.indices.contains(group),(0..<Self.groupSize).contains(slot),
              dubOccupied(group,slot) else{return}
        do{
            if try dubAudition.begin(pool,group,slot,playing:playing,level:volume){
                auditionAddress=group*Self.groupSize+slot
            }else{endDubAudition()}
        }catch{endDubAudition();notice="无法试听，请检查音频输出。"}
    }
    func endDubAudition(){
        dubAudition.end()
        if auditionAddress != nil{auditionAddress=nil}
    }
}
