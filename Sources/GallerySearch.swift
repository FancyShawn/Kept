import Foundation
import ImageIO

// Fold only complete, already analysed same-day matches on the timeline.
// The display list also defines the order of range selection and preview.
struct GalleryResults {
    struct Stack {
        let key:String
        let count:Int
        let expanded:Bool
    }
    let items:[Asset]
    let count:Int
    let bytes:Int64
    let stacks:[String:Stack]
    let summary:String

    init(_ filtered:[Asset],groups:[[String]] = [],expanded:Set<String> = [],summary:String = "") {
        self.summary = summary
        count = filtered.count
        bytes = filtered.reduce(0) { $0+$1.bytes }
        guard !groups.isEmpty, filtered.count > 1 else {
            items = filtered
            stacks = [:]
            return
        }
        let indexed = Dictionary(uniqueKeysWithValues:filtered.map { ($0.id,$0) })
        var covers = [String:Stack]()
        var members = [String:[Asset]]()
        var grouped = Set<String>()
        for group in groups {
            guard let first = group.first, let cover = indexed[first], cover.day.count == 10,
                  !cover.dateDisputed, cover.year > 0 else { continue }
            let matches = group.compactMap { indexed[$0] }.filter { $0.day == cover.day && !$0.dateDisputed }
            guard matches.count > 1 else { continue }
            let key = matches.map(\.id).sorted().joined(separator:",")
            let open = expanded.contains(key)
            covers[first] = Stack(key:key,count:matches.count,expanded:open)
            members[first] = open ? matches : [cover]
            grouped.formUnion(matches.map(\.id))
        }
        var timeline = [Asset]()
        for item in filtered {
            if let stack = members[item.id] { timeline += stack }
            else if !grouped.contains(item.id) { timeline.append(item) }
        }
        items = timeline
        stacks = covers
    }
}

// Parse a small, explicit vocabulary once per query. Unrecognised words,
// quoted literals, paths, OCR text and #tags still use the ordinary search.
struct GalleryQuery {
    private enum Condition {
        case year(Int), months(Set<Int>), since(String,String)
        case favorite(Bool), backed(Bool), kind(Kind), category(ImageCategory)
        case similar, burst, compressed, large, unassigned, chat
    }
    private static let aliases = ["海边":["海滩","海岸","海洋","海浪"],"猫咪":["猫"],"小猫":["猫"],"小狗":["狗"],
                                  "狗狗":["狗"],"宠物":["猫","狗"],"吃的":["美食"],"花朵":["花卉","玫瑰","向日葵"]]
    private var conditions = [Condition]()
    private var labels = [String]()
    private var words = [String]()
    private var bursts = Set<String>()
    private var compressed = Set<String>()
    var summary:String { labels.joined(separator:" · ") }

    init(_ text:String,now:Date = Date(),enabled:Bool = true,photos:PhotoIndex = PhotoIndex(),items:[Asset] = []) {
        guard !text.isEmpty else { return }
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = .current
        let year = calendar.component(.year,from:now)
        func stamp(_ day:Date) -> String {
            let c = calendar.dateComponents([.year,.month,.day],from:day)
            return String(format:"%04d-%02d-%02d",c.year!,c.month!,c.day!)
        }
        let today = stamp(now)
        for token in text.split(whereSeparator:\.isWhitespace) {
            var rest = String(token)
            if rest.count >= 2, rest.first == "\"", rest.last == "\"" {
                words.append(String(rest.dropFirst().dropLast()))
                continue
            }
            guard enabled, !rest.hasPrefix("#"), !rest.contains("."), !rest.contains("/"),
                  !rest.contains("_") else { words.append(rest); continue }
            for prefix in ["帮我找一下","帮我找","找一下","查找","筛选"] where rest.hasPrefix(prefix) && rest.count > prefix.count {
                rest.removeFirst(prefix.count)
                break
            }
            func consume(_ prefix:String,_ condition:Condition,_ label:String) {
                conditions.append(condition)
                labels.append(label)
                rest.removeFirst(prefix.count)
                if rest.hasPrefix("拍的") { rest.removeFirst(2) }
                else if rest.first == "的" { rest.removeFirst() }
            }
            let rules:[(String,Condition,String)] = [
                ("去年",.year(year-1),"\(year-1) 年"),("今年",.year(year),"\(year) 年"),("前年",.year(year-2),"\(year-2) 年"),
                ("春天",.months([3,4,5]),"3–5 月"),("春季",.months([3,4,5]),"3–5 月"),
                ("夏天",.months([6,7,8]),"6–8 月"),("夏季",.months([6,7,8]),"6–8 月"),
                ("秋天",.months([9,10,11]),"9–11 月"),("秋季",.months([9,10,11]),"9–11 月"),
                ("没有备份",.backed(false),"未核实独立备份"),("未备份",.backed(false),"未核实独立备份"),
                ("没备份",.backed(false),"未核实独立备份"),("已备份",.backed(true),"已有独立备份"),
                ("未收藏",.favorite(false),"未收藏"),("没有收藏",.favorite(false),"未收藏"),
                ("已收藏",.favorite(true),"已收藏"),("我收藏",.favorite(true),"已收藏"),("收藏",.favorite(true),"已收藏"),
                ("未归类",.unassigned,"未加入相册"),("大文件",.large,"≥ 100 MB"),
                ("实况照片",.kind(.live),"实况"),("实况",.kind(.live),"实况"),
                ("视频",.kind(.video),"视频"),("照片",.kind(.photo),"照片"),
                ("截图",.category(.screenshot),"截图"),("截屏",.category(.screenshot),"截图"),
                ("表情包",.category(.sticker),"表情包"),("聊天图片",.chat,"聊天图片"),
                ("连拍",.burst,"连拍"),("压缩版",.compressed,"疑似压缩副本"),("疑似压缩副本",.compressed,"疑似压缩副本"),
                ("压缩副本",.compressed,"疑似压缩副本"),("相似照片",.similar,"相似照片")
            ]
            while !rest.isEmpty {
                if let match = rules.first(where:{ rest.hasPrefix($0.0) }) {
                    consume(match.0,match.1,match.2)
                } else if let word = ["上个月","上月","这个月","本月"].first(where:rest.hasPrefix),
                          let date = calendar.date(byAdding:.month,value:word.hasPrefix("上") ? -1 : 0,to:now) {
                    let month = calendar.component(.month,from:date)
                    let y = calendar.component(.year,from:date)
                    conditions.append(.year(y))
                    consume(word,.months([month]),"\(y) 年 \(month) 月")
                } else if let word = ["今天","昨天","前天","最近一周","近一周"].first(where:rest.hasPrefix),
                          let start = calendar.date(byAdding:.day,value:["今天":0,"昨天":-1,"前天":-2][word] ?? -6,to:now) {
                    consume(word,.since(stamp(start),word.hasSuffix("周") ? today : stamp(start)),word)
                } else if rest.hasPrefix("冬天") || rest.hasPrefix("冬季") {
                    consume(String(rest.prefix(2)),.months([12,1,2]),"12、1、2 月")
                } else if let n = Int(rest.prefix(4)), (1000...9999).contains(n), rest.dropFirst(4).first == "年" {
                    consume(String(rest.prefix(5)),.year(n),"\(n) 年")
                } else if let n = Int(rest.prefix(while:\.isNumber)), (1...12).contains(n),
                          rest.drop(while:\.isNumber).first == "月" {
                    consume(String(rest.prefix(while:\.isNumber))+"月",.months([n]),"\(n) 月")
                } else if let prefix = ["最近","近"].first(where:rest.hasPrefix),
                          let n = Int(rest.dropFirst(prefix.count).prefix(while:\.isNumber)), (1...3650).contains(n),
                          rest.hasPrefix(prefix+"\(n)天"), let start = calendar.date(byAdding:.day,value:1-n,to:now) {
                    consume(prefix+"\(n)天",.since(stamp(start),today),"近 \(n) 天")
                } else {
                    if let suffix = ["实况照片","照片","视频"].first(where:rest.hasSuffix), rest.count > suffix.count {
                        rest.removeLast(suffix.count)
                        if rest.last == "的" { rest.removeLast() }
                        conditions.append(.kind(suffix == "实况照片" ? .live : suffix == "视频" ? .video : .photo))
                        labels.append(suffix)
                    }
                    words.append(rest)
                    break
                }
            }
        }
        if conditions.contains(where:{ condition in
            switch condition {
            case .burst,.compressed: return true
            default: return false
            }
        }) {
            let byID = Dictionary(uniqueKeysWithValues:items.map { ($0.id,$0) })
            for group in photos.groups {
                guard let comparison = PhotoComparison(group.compactMap { byID[$0] },index:photos) else { continue }
                if comparison.burst { bursts.formUnion(group) }
                compressed.formUnion(comparison.compressed)
            }
        }
    }

    func matches(_ item:Asset,photos:PhotoIndex,info:MediaInsight?,category:(Asset)->ImageCategory) -> Bool {
        if conditions.isEmpty && words.isEmpty { return true }
        for condition in conditions {
            switch condition {
            case .year(let year): if item.year != year { return false }
            case .months(let months):
                guard let month = Int(item.day.dropFirst(5).prefix(2)), (1...12).contains(month),
                      months.contains(month) else { return false }
            case .since(let start,let end): if item.day.count != 10 || item.day < start || item.day > end { return false }
            case .favorite(let on): if item.favorite != on { return false }
            case .backed(let on): if item.onlyKnownCopy == on { return false }
            case .kind(let kind): if item.kind != kind { return false }
            case .category(let kind): if item.kind != .photo || category(item) != kind { return false }
            case .similar: if !photos.members.contains(item.id) { return false }
            case .burst: if !bursts.contains(item.id) { return false }
            case .compressed: if !compressed.contains(item.id) { return false }
            case .large: if item.bytes < 100_000_000 { return false }
            case .unassigned: if !item.projects.isEmpty { return false }
            case .chat: if !item.chatImage { return false }
            }
        }
        return words.allSatisfy { term in
            if ["截图","截屏","#截图","#截屏"].contains(term) { return item.kind == .photo && category(item) == .screenshot }
            if ["表情包","#表情包"].contains(term) { return item.kind == .photo && category(item) == .sticker }
            let tags = photos.photos[item.id]?.tags ?? []
            if term.hasPrefix("#") { return tags.contains(String(term.dropFirst())) }
            if let alternatives = Self.aliases[term], alternatives.contains(where:tags.contains) { return true }
            if info?.searchText.localizedCaseInsensitiveContains(term) == true { return true }
            return item.files.contains { $0.file.localizedCaseInsensitiveContains(term) } || item.locations.contains { loc in
                loc.copy.files.contains { $0.file.localizedCaseInsensitiveContains(term) } ||
                loc.copy.applePhoto?.albums.contains { $0.localizedCaseInsensitiveContains(term) } == true ||
                loc.source.name.localizedCaseInsensitiveContains(term)
            } || item.origin.localizedCaseInsensitiveContains(term) || item.place.localizedCaseInsensitiveContains(term)
                || item.projects.contains(where:{ $0.name.localizedCaseInsensitiveContains(term) })
                || item.day.contains(term) || tags.contains(where:{ $0.contains(term) })
        }
    }
}

// A query is held only for this view. No import, cache write or source scan.
struct PictureQuery {
    let id = UUID()
    let name:String
    let preview:CGImage
    let analysis:PhotoAnalysis
    let assetID:String?

    static func decode(file:URL? = nil,data:Data? = nil,name:String,assetID:String? = nil) -> Self? {
        let source:CGImageSource?
        if let file, file.isFileURL {
            source = CGImageSourceCreateWithURL(file as CFURL,nil)
        } else if let data {
            source = CGImageSourceCreateWithData(data as CFData,nil)
        } else { return nil }
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:640,
            kCGImageSourceCreateThumbnailWithTransform:true
        ] as CFDictionary), let analysis = PhotoAnalysis.measure(image,tags:[]) else { return nil }
        return Self(name:name,preview:image,analysis:analysis,assetID:assetID)
    }

    func ranked(_ items:[Asset],photos:PhotoIndex,versions:[[String]]) -> [Asset] {
        // Distinguish close versions from looser visual matches. Within a
        // close set, surface the sharper preview before a compressed copy.
        var close = Set<String>()
        var near = [String:Int]()
        if let assetID { close.insert(assetID) }
        for item in items where item.kind != .video {
            guard let other = photos.photos[item.id], other.tones.count == 81 else { continue }
            let bits = (analysis.fingerprint ^ other.fingerprint).nonzeroBitCount
            guard bits <= 13 else { continue }
            let delta = zip(analysis.tones,other.tones).reduce(0) { $0 + abs(Int($1.0)-Int($1.1)) }
            if bits == 0 && delta == 0 || analysis.resembles(other) { close.insert(item.id) }
            else if delta <= 81*18, let lo = analysis.tones.min(), let hi = analysis.tones.max(), Int(hi)-Int(lo) >= 32 {
                near[item.id] = bits*81+delta
            }
        }
        let seeds = close
        for group in photos.groups where !seeds.isDisjoint(with:group) { close.formUnion(group) }
        for group in versions where !seeds.isDisjoint(with:group) {
            for id in group where near[id] == nil { near[id] = Int.max }
        }
        return items.filter { $0.kind != .video && (close.contains($0.id) || near[$0.id] != nil) }.sorted { a,b in
            let l = close.contains(a.id) ? 0 : near[a.id] ?? Int.max
            let r = close.contains(b.id) ? 0 : near[b.id] ?? Int.max
            if l != r { return l < r }
            let left = photos.photos[a.id]?.score ?? -1000, right = photos.photos[b.id]?.score ?? -1000
            if left != right { return left > right }
            if a.files[0].size != b.files[0].size { return a.files[0].size > b.files[0].size }
            return a.id < b.id
        }
    }
}

extension Model {
    var timeline:Bool {
        section == .all && projectID == nil && groupFilter == nil && smartScope == nil
    }
    var canStack:Bool { timeline && pictureQuery == nil && search.isEmpty && kind != .video }
    var stackPreferenceKey:String { "foldSimilar."+cat.current.id.uuidString }

    func toggleStacks() {
        foldSimilar.toggle()
        defaults.set(foldSimilar,forKey:stackPreferenceKey)
        expandedStacks.removeAll()
        selected = nil
    }
    func toggleStack(_ stack:GalleryResults.Stack,cover:String) {
        guard canStack, foldSimilar, !previewing else { return }
        if !expandedStacks.insert(stack.key).inserted { expandedStacks.remove(stack.key) }
        selected = cover
    }
    func showPicture(_ query:PictureQuery) {
        track(.picture,.gallery)
        go(.all)
        pictureQuery = query
    }
}
