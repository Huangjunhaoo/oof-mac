import Foundation

extension Groove {
    // Style / instrument traditions, not claims about a recording location.
    // Use the catalogue keys, independent of the displayed name and the
    // order in which optional packs are installed.
    var libraryRegion: String { geography.region }
    var libraryRegionGroup: String { geography.group }

    private var geography: (group: String, region: String) {
        // A meter reference has its own place. The borrowed recording
        // is identified separately in the row's help.
        if arrangedMeter != nil {
            switch group {
            case "通用":return (group,group)
            case "保加利亚":return ("欧洲",group)
            case "新疆","土耳其":return ("亚洲",group)
            case "北非":return ("非洲",group)
            default:break
            }
        }
        if regionalMeter != nil, let original = World.files[url.path] {
            return original.geography
        }
        if group.hasPrefix("拉丁实录") {
            // The excerpt manifest distinguishes Venezuelan merengue from
            // Dominican merengue and lists both Mozambique takes under Cuba.
            switch url.deletingPathExtension().lastPathComponent {
            case "L309", "L310": return ("拉丁美洲", "委内瑞拉")
            case "L315": return ("拉丁美洲", "阿根廷")
            case "L316": return ("拉丁美洲", "秘鲁")
            case "L306": return ("加勒比", "加勒比")
            case "L219", "L223": return ("拉丁美洲", "巴西")
            case "L210", "L211", "L105", "L109", "L125", "L125-B": return ("加勒比", "古巴")
            default: return ("拉丁美洲", "拉丁美洲")
            }
        }
        switch group {
        case "中国 · 香港醒狮": return ("亚洲", "中国香港")
        case "安纳托利亚 · 同组分轨": return ("亚洲", "土耳其")
        case "Daf · 框鼓实录": return ("亚洲", "西亚")
        case "印度 · 双面鼓": return ("亚洲", "印度")
        case "南亚": return ("亚洲", title.hasPrefix("印度") ? "印度" : "南亚")
        case "西班牙": return ("欧洲", "西班牙")
        case "非洲手鼓":
            if title.contains("Semba") { return ("非洲", "安哥拉") }
            return ("非洲", title.contains("Djembe") ? "西非" : "非洲")
        case "非洲与融合", "非洲 · 鼓与罐":
            if title.hasPrefix("Afrobeat") || title == "Talking Drum" || title.hasPrefix("Udu") {
                return ("非洲", "西非")
            }
            return ("非洲", title == "Kpanlogo" ? "加纳" : "非洲")
        case "埃及 · Darbouka": return ("非洲", "埃及")
        case "巴西": return ("拉丁美洲", "巴西")
        case "南美洲":
            if title.contains("Cumbia") { return ("拉丁美洲", "哥伦比亚") }
            if title.contains("Candombe") { return ("拉丁美洲", "乌拉圭") }
            return ("拉丁美洲", title.contains("Murga") ? "拉普拉塔河" : "南美洲")
        case "古巴与巴西":
            return title.hasPrefix("Caixa") ? ("拉丁美洲", "巴西") : ("加勒比", "古巴")
        case "古巴", "单件与小合奏": return ("加勒比", "古巴")
        case "加勒比":
            if title.contains("Reggae") { return ("加勒比", "牙买加") }
            if title.contains("Calypso") { return ("加勒比", "特立尼达") }
            if title.hasPrefix("波多黎各") { return ("加勒比", "波多黎各") }
            if title.hasPrefix("多米尼加") { return ("加勒比", "多米尼加") }
            return ("加勒比", "加勒比")
        case "拉丁打击乐", "拉丁 · 合奏", "拉丁 · 手鼓": return ("拉丁美洲", "拉丁美洲")
        case "沙锤与响棒" where ["Maracas", "Claves", "Güiro"].contains(title):
            return ("拉丁美洲", "拉丁美洲")
        case "爵士与灵魂乐", "爵士与布鲁斯", "北美与爵士", "爵士小打击", "Pastime Modal Jazz", "Shapes Avant Garde Jazz": return ("北美洲", "美国")
        case "Funk 与鼓组", "律动鼓组", "Vintage Breaks":
            if title.contains("Funk") { return ("北美洲", "北美洲") }
            if title.hasPrefix("Drum & Bass") { return ("欧洲", "英国") }
            return ("通用", "通用")
        default: return ("通用", "通用")
        }
    }
}
