import Foundation

// Display metadata only. The original title, source, URL and regional IDs
// still identify takes in saved performances and are available for search.
enum GrooveCategory: String, CaseIterable, Hashable {
    case kits = "鼓组"
    case hands = "手鼓"
    case tops = "小打击"
    case bands = "合奏"
}

extension Groove {
    var arrangedMeter:BarChoice? {
        guard let meter=regionalMeter,meter != .recorded else{return nil}
        return meter
    }
    var libraryID:String {arrangedMeter == nil ? url.path:id}
    var libraryName: String {
        if userInfo != nil {return title}
        guard arrangedMeter != nil else{return libraryLabel.name}
        // Keep the existing internal keys, including punctuation, for projects.
        switch title {
        case "Buchimish · 十五拍":return "Buchimish"
        case "Aksak · 九拍":return "Aksak"
        case "赛乃姆 · 四拍":return "赛乃姆"
        case "九拍 · 长在第三组":return "九拍第三组长"
        default:return title.replacingOccurrences(of:" · ",with:"")
        }
    }
    // A technique is optional. Never infer one from a genre, instrument
    // tradition, region, tempo, or which drum happens to back a meter.
    var technique:String? {
        if let u=userInfo {return u.technique.isEmpty ? nil:u.technique}
        guard arrangedMeter == nil else{return nil}
        switch title {
        case "Jazz Brushes · 鼓刷","钟声与鼓刷","Mountain Plateau","No Standing","Minimum Wage":return "鼓刷演奏"
        case "Brush Train 01","Brush Train 05","Brush Train 27":return "鼓刷火车节奏"
        case "Afrobeat · 击边","Sidestick":return "横击鼓边"
        case "Ghosts · 弱音":return "轻击幽灵音"
        case "Funk · 轻打":return "轻击"
        case "Hi-hat · 开合":return "开合踩镲"
        case "邦戈鼓 · 手击":return "手击"
        case "Flamenco · 拍手","拍手与 Caixa":return "拍手"
        case "Merengue · Güiro I","Merengue · Güiro II","刮瓜","Güiro":return "刮奏"
        case "Cumbia · 刮瓜与牛铃":return "刮奏配牛铃"
        default:return nil
        }
    }
    var libraryAlias: String { libraryLabel.alias }
    var libraryCategory: GrooveCategory { libraryLabel.category }

    private typealias Label = (name: String, alias: String, category: GrooveCategory)
    private var libraryLabel: Label {
        if let u=userInfo{return (title,u.notes,GrooveCategory(rawValue:u.category) ?? .kits)}
        // Regional meter presets share a recording with their original.
        if regionalMeter != nil, let original = World.lookup(url.path) {
            return original.libraryLabel
        }
        if source==SignatureDrums.source {return (title,"爵士鼓 架子鼓",.kits)}
        if source.contains("Drum Booth") {
            // Strip only the grid and tempo suffix. Keep the original kit,
            // section name and number, e.g. "Simple Seven 02 Verse".
            let name = url.lastPathComponent.split(separator:" ").dropLast(3).joined(separator:" ")
            let style = group.contains("简约") ? "简约" : native?.numerator == 5 ? "五拍摇滚" : "七拍摇滚"
            return (name.isEmpty ? title : name, style + title, .kits)
        }
        if preview {
            switch title {
            case "Pandeiro · 框鼓": return ("Samba 1 Tambourim Pandeiro", "桑巴框鼓", .hands)
            case "Agogô · 双铃": return ("Afoxé Agogô", "阿福谢双铃", .tops)
            case "Baião": return ("Baião B", "巴伊昂合奏", .bands)
            default: break
            }
        }
        if let label = Self.names[title] { return label }
        let first = title.components(separatedBy: " · ").first ?? title
        return (first, title, .bands)
    }

    // Show one title in the original language. The second string keeps
    // existing Chinese search terms usable without a second visible name.
    private static let names: [String: Label] = [
        "Shaker and Stick": ("Shaker and Stick", "沙锤 鼓棒", .tops),
        "Hi-Hat Mega Swing": ("Hi-Hat Mega Swing", "摇摆 踩镲", .tops),
        // Drum kits
        "Jazz Brushes · 鼓刷": ("Jazz Brushes", "爵士鼓刷", .kits),
        "Soul Funk": ("Soul Funk No Dice", "灵魂放克", .kits),
        "Jazz Break": ("Jazz Break", "爵士过门", .kits),
        "牙买加 · Reggae Dub": ("Reggae Dub", "牙买加雷鬼", .kits),
        "Reggae · 快板": ("Reggae", "快板雷鬼", .kits),
        "Reggae · 上一版剪辑": ("Reggae Edit", "雷鬼鼓组", .kits),
        "Ghosts · 弱音": ("Break Ghosts", "弱音鼓组", .kits),
        "Round Break": ("Break 3 Round", "循环过门", .kits),
        "Funky · 八小节": ("Break Funky", "八小节放克", .kits),
        "Funk · 松拍": ("Funk Loose", "松拍放克", .kits),
        "Funk · 快板": ("Funk Fast", "快板放克", .kits),
        "Rock · 慢板": ("Rock", "慢板摇滚", .kits),
        "Drum & Bass · Live": ("Drum & Bass Live", "现场鼓打贝斯", .kits),
        "Games You Play": ("Break Games You Play", "游戏鼓组", .kits),
        "Afrobeat · 击边": ("Afrobeat Sidestick", "非洲节拍击边", .kits),
        "Afrobeat · 军鼓": ("Afrobeat Snare", "非洲节拍军鼓", .kits),
        "Afrobeat · 开场": ("Afrobeat Intro", "非洲节拍开场", .kits),
        "Soul": ("Soul A", "灵魂乐", .kits),
        "Funk · 轻打": ("Funk 2", "轻打放克", .kits),
        "Jazz Funk": ("Jazz Funk A", "爵士放克", .kits),
        "Latin Jazz": ("Latin Jazz", "拉丁爵士", .kits),
        "Soul · 变化": ("Soul B", "灵魂乐变奏", .kits),
        "Danza 01": ("Danza 01", "拉丁舞鼓组 1", .kits),
        "Danza 03": ("Danza 03", "拉丁舞鼓组 2", .kits),
        "Brush Train 01": ("Brush Train 01", "火车鼓刷 1", .kits),
        "Brush Train 05": ("Brush Train 05", "火车鼓刷 2", .kits),
        "Brush Train 27": ("Brush Train 27", "火车鼓刷 3", .kits),
        "Bebop 08": ("Bebop 08", "比波普爵士 1", .kits),
        "Bebop 09": ("Bebop 09", "比波普爵士 2", .kits),
        "Chicago Blues": ("Chicago Blues 01", "芝加哥布鲁斯", .kits),
        "60s Shuffle": ("60s Shuffle 01", "六十年代摇摆", .kits),
        "Funky Shuffle 01": ("Funky Shuffle 01", "放克摇摆 1", .kits),
        "Funky Shuffle 21": ("Funky Shuffle 21", "放克摇摆 2", .kits),
        "Half Time Funk": ("Half Time Funk 01", "半速放克", .kits),
        "Funked Out": ("Funked Out 02", "放克鼓组", .kits),
        "Sidestick": ("Sidestick 03", "军鼓边击", .kits),
        "Solid 70s 04": ("Solid 70s 04", "七十年代鼓组 1", .kits),
        "Solid 70s 37": ("Solid 70s 37", "七十年代鼓组 2", .kits),
        "Roots Songwriter": ("Roots Songwriter 05", "根源民谣", .kits),
        "Caixa · 巴西军鼓": ("Caixa 01", "巴西军鼓", .kits),
        "Surdo · 低音鼓": ("Samba 1 Surdo", "桑巴低音鼓", .kits),

        // Hand and frame drums
        "西非 · Djembe": ("Djembe", "西非金贝鼓", .hands),
        "Pandeiro · 框鼓": ("Pandeiro", "巴西框鼓", .hands),
        "Pandeiro · 快板": ("Pandeiro Fast", "巴西框鼓快板", .hands),
        "邦戈鼓 · 手击": ("Bongos", "手击邦戈鼓", .hands),
        "康加鼓 · 松拍": ("Conga", "松拍康加鼓", .hands),
        "康加鼓 · 快板": ("Congas", "快板康加鼓", .hands),
        "邦戈鼓 · 干声": ("Bongos Dry", "干声邦戈鼓", .hands),
        "Hip Hop Congas": ("Hip Hop Congas", "嘻哈康加鼓", .hands),
        "印度 · Tabla": ("Tabla", "印度塔布拉鼓", .hands),
        "南亚 · Dholak": ("Dholak", "南亚双面鼓", .hands),
        "Afro Jazz · 康加": ("Afro Jazz Quinto Conga Tumba", "非洲爵士康加鼓", .hands),
        "Cumbia · 康加": ("Cumbia Conga Tumba", "昆比亚康加鼓", .hands),
        "Talking Drum": ("Talking Drum 05", "非洲说话鼓", .hands),
        "Kpanlogo": ("Kpanlogo 01", "加纳手鼓", .hands),
        "Tsonshi": ("Tsonshi 01", "非洲手鼓", .hands),
        "Udu · 陶鼓": ("Udu Drum 01", "乌杜陶鼓", .hands),
        "Nile 01": ("Nile Darbouka 01", "埃及杯鼓 1", .hands),
        "Nile 02": ("Nile Darbouka 02", "埃及杯鼓 2", .hands),
        "Nile 03": ("Nile Darbouka 03", "埃及杯鼓 3", .hands),
        "Pakhawaj": ("Pakhawaj 04", "印度长桶鼓", .hands),
        "Dholak 03": ("Dholak 03", "印度双面鼓 1", .hands),
        "Dholak 13": ("Dholak 13", "印度双面鼓 2", .hands),
        "Khol 01": ("Khol 01", "孟加拉双面鼓 1", .hands),
        "Khol 02": ("Khol 02", "孟加拉双面鼓 2", .hands),
        "Timba Conga 01": ("Timba Conga 01", "古巴康加鼓 1", .hands),
        "Timba Conga 06": ("Timba Conga 06", "古巴康加鼓 2", .hands),
        "Timba Conga 10": ("Timba Conga 10", "古巴康加鼓 3", .hands),
        "Day Bongo 05": ("Day Bongo 05", "拉丁邦戈鼓 1", .hands),
        "Day Bongo 07": ("Day Bongo 07", "拉丁邦戈鼓 2", .hands),
        "Day Conga 01": ("Day Conga 01", "拉丁康加鼓 1", .hands),
        "Day Conga 03": ("Day Conga 03", "拉丁康加鼓 2", .hands),
        "Bongo Groove": ("Bongo Groove 02", "邦戈鼓", .hands),
        "Conga 02": ("Conga 02", "康加鼓 1", .hands),
        "Conga 04": ("Conga 04", "康加鼓 2", .hands),
        "Conga 07": ("Conga 07", "康加鼓 3", .hands),
        "Conga 08": ("Conga 08", "康加鼓 4", .hands),
        "Conga 11": ("Conga 11", "康加鼓 5", .hands),
        "Freestyle Conga": ("Freestyle Conga", "即兴康加鼓", .hands),
        "Daf": ("Daf", "达夫框鼓", .hands),
        "Daf · 慢": ("Daf Slow", "达夫框鼓慢板", .hands),
        "Daf · 快": ("Daf Fast", "达夫框鼓快板", .hands),
        "Tef": ("Tef", "土耳其铃鼓", .hands),
        "Bas Darbuka": ("Bas Darbuka", "低音杯鼓", .hands),
        "Bas Bendir": ("Bas Bendir", "低音框鼓", .hands),
        "Tiz Bendir": ("Tiz Bendir", "高音框鼓", .hands),

        // Small percussion and cymbals
        "Agogô · 双铃": ("Agogô Bells", "巴西双铃", .tops),
        "Latin Tops · 3/4": ("Latin Tops", "拉丁小打击", .tops),
        "刮瓜": ("Güiro", "刮瓜", .tops),
        "Flamenco · 拍手": ("Clapping Flamenco", "弗拉门戈拍手", .tops),
        "铃鼓": ("Tambourine", "铃鼓", .tops),
        "沙锤 · 八小节": ("Shaker 8 Bars", "八小节沙锤", .tops),
        "沙锤 · 空间": ("Shaker Ambient", "空间沙锤", .tops),
        "沙锤 · 松拍": ("Shaker Loose", "松拍沙锤", .tops),
        "沙锤 · 快板": ("Shaker Fast", "快板沙锤", .tops),
        "沙锤 · 短循环": ("Shaker Short", "短句沙锤", .tops),
        "Ride · 叮叮镲": ("Ride", "叮叮镲", .tops),
        "Hi-hat · 开合": ("Hi-Hat Acoustic", "开合踩镲", .tops),
        "三角铁": ("Triangle", "三角铁", .tops),
        "牛铃": ("Afro Cuban Cowbell", "古巴牛铃", .tops),
        "Caxixi · 篮铃": ("Caxixi 01", "篮铃", .tops),
        "Bembé · 牛铃": ("Bembé Cowbell", "本贝牛铃", .tops),
        "Maracas": ("Big Maracas 05", "拉丁沙球", .tops),
        "Claves": ("Clave 03", "响棒", .tops),
        "Cowbell": ("Cowbell Groove 01", "牛铃", .tops),
        "Güiro": ("Day Güiro 04", "拉丁刮瓜", .tops),
        "Shaker 01": ("Shaker 01", "沙锤 1", .tops),
        "Shaker 05": ("Shaker 05", "沙锤 2", .tops),
        "Tambourine": ("Tambourine 01", "快板铃鼓", .tops),
        "Merengue · Güiro I": ("Merengue Güiro I", "梅伦格刮瓜 1", .tops),
        "Merengue · Güiro II": ("Merengue Güiro II", "梅伦格刮瓜 2", .tops),

        // Ensembles and mixed percussion
        "安哥拉 · Semba 合奏": ("Semba Percussion", "安哥拉森巴合奏", .bands),
        "安哥拉 · Semba 打击乐": ("Perc Semba", "安哥拉森巴", .bands),
        "Agogô 与 Atabaques": ("Agogô Atabaques", "双铃与长鼓", .bands),
        "拍手与 Caixa": ("Claps and Caixa", "拍手与军鼓", .bands),
        "康加鼓与铃鼓": ("Conga and Tambourine", "康加鼓与铃鼓", .bands),
        "Akeem Groove": ("Akeem Groove", "阿基姆律动", .bands),
        "打击乐合奏": ("Percussion Ensemble", "打击乐合奏", .bands),
        "响棒与鼓组": ("Break Claves", "响棒与鼓组", .bands),
        "钟声与鼓刷": ("Bell Brush", "钟声与鼓刷", .bands),
        "Tabla 与 Dholak": ("Tabla and Dholak", "印度双鼓合奏", .bands),
        "Songo · 合奏": ("Songo 1 A", "松戈合奏", .bands),
        "Afro Cuban": ("Afro Cuban", "古巴鼓乐", .bands),
        "Bembé": ("Bembé", "本贝", .bands),
        "Cha-cha-chá": ("Cha-cha-chá 1", "恰恰", .bands),
        "Guajira": ("Guajira", "瓜希拉", .bands),
        "Son Montuno": ("Son Montuno", "古巴蒙图诺", .bands),
        "Guaguancó": ("Guaguancó 2", "古巴伦巴", .bands),
        "Descarga": ("Descarga A", "古巴即兴合奏", .bands),
        "Songo · 变化": ("Songo 2", "松戈变奏", .bands),
        "Charanga": ("Charanga Cha-cha-chá", "恰兰加", .bands),
        "Samba · 合奏": ("Samba 1", "桑巴合奏", .bands),
        "Afoxé": ("Afoxé A", "阿福谢", .bands),
        "Baião": ("Baião", "巴西巴伊昂", .bands),
        "Bossa Nova": ("Bossa Nova", "波萨诺瓦", .bands),
        "Samba · 深鼓": ("Samba 2", "桑巴低鼓合奏", .bands),
        "Afro Jazz · 合奏": ("Afro Jazz", "非洲爵士", .bands),
        "哥伦比亚 · Cumbia": ("Cumbia", "昆比亚", .bands),
        "乌拉圭 · Candombe": ("Candombe A", "坎东贝", .bands),
        "拉普拉塔河 · Murga": ("Murga A", "穆尔加", .bands),
        "Cumbia · 刮瓜与牛铃": ("Cumbia Güiro Cowbell", "刮瓜与牛铃", .bands),
        "Candombe · 变化": ("Candombe B", "坎东贝变奏", .bands),
        "特立尼达 · Calypso": ("Calypso A", "卡利普索", .bands),
        "波多黎各 · Plena": ("Plena", "普莱纳", .bands),
        "多米尼加 · Merengue": ("Merengue", "梅伦格", .bands),
        "波多黎各 · Bomba": ("Bomba 1", "邦巴", .bands),
        "Salsa": ("Salsa", "萨尔萨", .bands),
        "Calypso · 变化": ("Calypso B", "卡利普索变奏", .bands),
        "天巴鼓与响棒": ("Songo 1 A Timbales Claves", "天巴鼓与响棒", .bands),
        "King Ensemble 01": ("King Ensemble 01", "非洲鼓合奏 1", .bands),
        "King Ensemble 02": ("King Ensemble 02", "非洲鼓合奏 2", .bands),
        "Dulce 01": ("Dulce 01", "拉丁合奏", .bands),
        "Fire 01": ("Fire 01", "拉丁火舞 1", .bands),
        "Fire 03": ("Fire 03", "拉丁火舞 2", .bands),
        "Spice": ("Spice 01", "拉丁热舞", .bands),
        "Bongo Classic": ("Bongo Classic", "经典邦戈合奏", .bands),
        "Conga Madness": ("Conga Madness", "康加鼓合奏", .bands),
        "Clave Funk": ("Clave Funk", "响棒放克", .bands),
        "Funky Bell": ("Funky Bell", "铃声放克", .bands),
        "Güiro Funk": ("Güiro Funk", "刮瓜放克", .bands),
        "Little Conga": ("Little Conga", "小康加鼓合奏", .bands),
        "Freestyle Conga Break": ("Freestyle Conga Break", "康加鼓即兴合奏", .bands),
        "Genel · 合奏": ("Genel", "土耳其鼓合奏", .bands),
        "齐击 · 短句": ("醒狮齐击", "醒狮齐击", .bands),
        "鼓与钹": ("醒狮鼓钹", "醒狮鼓钹", .bands),
        "由疏入密 · 长句": ("醒狮由疏入密", "醒狮由疏入密", .bands),
        "鼓边问答": ("醒狮鼓边问答", "醒狮鼓边问答", .bands),
        "滚奏 · 短句": ("醒狮滚奏", "醒狮滚奏", .bands),
        "锣鼓交替": ("锣鼓交替", "锣鼓交替", .bands),
        "锣声展开 · 长句": ("醒狮长锣", "醒狮长锣", .bands),
        "新春醒狮 · 1": ("新春醒狮 1", "新春醒狮 1", .bands),
        "新春醒狮 · 2": ("新春醒狮 2", "新春醒狮 2", .bands),
        "新春醒狮 · 3": ("新春醒狮 3", "新春醒狮 3", .bands),
        "新春醒狮 · 4": ("新春醒狮 4", "新春醒狮 4", .bands),
        "Chacarera · 阿根廷": ("Chacarera", "阿根廷查卡雷拉", .bands),
        "Landó · 秘鲁": ("Landó", "秘鲁兰多", .bands),
        "Soca · 加勒比": ("Soca", "索卡", .bands),
        "Samba": ("Samba", "巴西桑巴", .bands),
        "Afro-Cuban": ("Afro-Cuban", "非裔古巴合奏", .bands),
        "Afro-Cuban · 快板": ("Afro-Cuban Fast", "非裔古巴快板", .bands),
        "Son-Pachanga": ("Son-Pachanga", "帕昌加", .bands),
        "Meren-Songo": ("Meren-Songo", "梅伦松戈", .bands),
        "Mozambique · 疏": ("Mozambique Sparse", "莫桑比克疏奏", .bands),
        "Mozambique · 合奏": ("Mozambique Ensemble", "莫桑比克合奏", .bands)
    ]
}
