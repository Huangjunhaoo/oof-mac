import Foundation

// Persist musical preferences only. Recording, monitoring, permissions and
// the microphone's live level must never be restored as side effects.
struct QuickSettings:Codable,Equatable {
    let mix:Int, lastMix:Int
    var channel:Int
    let style:Int
    // Before 0.4.95 only style 3 used this stored value. The other three
    // modes always played their full pattern, even when density read 0%.
    var density:Int?=nil
    var materialDensity:Int?=nil
    var materialPaused:Bool?=nil
    var activeStyle:Int{style == 3 ? 1:style}
    var activeDensity:Int{materialDensity ?? (style == 3 ? (density ?? 50):100)}
    var groupLevels:[Int]?=nil
    var variation:Int?=nil
    var spread:Int?=nil
    var unisonFollow:Int?=nil
    static let maxInput=32
    static let factory=QuickSettings(mix:46,lastMix:46,channel:1,style:1,materialDensity:100)
    var valid:Bool {
        (0...100).contains(mix) && (1...100).contains(lastMix) &&
        (0...Self.maxInput).contains(channel) && (0...3).contains(style) && (0...100).contains(density ?? 50) &&
        (0...100).contains(activeDensity) && (0...100).contains(unisonFollow ?? 100) &&
        (0...100).contains(variation ?? 0) && (0...100).contains(spread ?? 0) &&
        (groupLevels.map{ $0.count==2 && $0.allSatisfy{(0...100).contains($0)} } ?? true)
    }
}

enum Factory {
    // Only the test harness can hide optional packs and existing preferences.
    #if CHECK
    static let isolatedTest = ProcessInfo.processInfo.environment["OOF_PORTABLE_TEST"]=="1"
    #else
    static let isolatedTest = false
    #endif
    static func canMigrate(_ defaults:UserDefaults)->Bool{
        false // This package has its own preferences and three supplied projects.
    }
    static let regionID="北非/摩洛哥 · 六拍"
    static let drum=World.regions.first{$0.id==regionID && $0.caf != nil}
    static let volume=75.20153985507247
    static let sound=Memory(seed:584056578,controls:[100,35,39,0],bpm:100.8,
        feel:nil,pitch:0,tape:false,scatterMode:1,otherKit:false,pedal:PedalBank(),
        room2016:65,meter:.six8,sound:nil)
    enum Source {
        case drums, fallback
        func accepts(_ b:Bank,_ p:Pool)->Bool{
            guard !p.ranges.isEmpty,b.skipped==0,!b.files.isEmpty else{return false}
            switch self {
            case .drums:return p.kind == .loop && b.paths.first==Factory.drum?.url.path && abs(p.bpm-100.8)<0.06
            case .fallback:return true
            }
        }
    }
}

extension Player{
    var quickSettings:QuickSettings{
        QuickSettings(mix:voiceMix,lastMix:lastVoiceMix,channel:cookChannel,style:grooveStyle,materialDensity:materialDensity,materialPaused:materialPaused ? true:nil,groupLevels:dubLevels,variation:materialVariation,spread:materialSpread,unisonFollow:unisonFollow)
    }
    func applyQuick(_ settings:QuickSettings,keepInput:Bool=false){
        guard settings.valid else{return}
        voiceMix=settings.mix;lastVoiceMix=settings.lastMix
        if !keepInput{cookChannel=settings.channel}
        grooveStyle=settings.activeStyle;materialDensity=settings.activeDensity
        materialPaused=settings.materialPaused ?? false
        materialVariation=settings.variation ?? 0
        materialSpread=settings.spread ?? 0
        unisonFollow=settings.unisonFollow ?? 100
        // Keep live mute and record selection local to this performance.
        if dubLayers==0 {dubLevels=settings.groupLevels ?? [100,75]}
        dubSolo=false;syncVoiceMix()
    }
    func restoreFactory(preservingEffects:Bool=false){
        guard !busy,cooking == .idle,!dubArmed else{return}
        guard let drum=Factory.drum else{factoryUnavailable(.drums,preservingEffects:preservingEffects);return}
        load([drum.url],catalog:true,preset:drum,factory:.drums,preservingEffects:preservingEffects)
    }
    func factoryUnavailable(_ source:Factory.Source,preservingEffects:Bool=false){
        // Never replace a working deck with a different take on a failed recall.
        if !ready && source != .fallback {
            // The shareable edition needs neither external sound libraries
            // nor the optional legacy demo on first launch.
            let local=china.first{$0.url.lastPathComponent=="792545_2_32_1690.wav"} ?? china.first
            if let backup=demo ?? local?.url ?? World.direct.first?.url {
                load([backup],catalog:true,factory:.fallback,preservingEffects:preservingEffects);return
            }
        }
        notice="找不到鼓声，请从律动库选择或打开音频文件"
    }
    func applyFactory(_ source:Factory.Source,preservingEffects:Bool=false){
        var m=Factory.sound
        let q=QuickSettings.factory
        if source == .fallback {
            m.bpm=(pool.bpm*10).rounded()/10;m.meter = .recorded;m.controls=normal
        }
        setUnisonEnabled(false)
        if preservingEffects {captureEffects(into:&m)}
        apply(m);volume=Factory.volume;lockTempo=false;lock(false)
        applyQuick(q,keepInput:true)
        if source == .fallback{notice="原厂素材不可用，已载入备用鼓声"}
    }
}
