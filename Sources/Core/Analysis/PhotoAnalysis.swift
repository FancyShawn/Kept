import Foundation
import ImageIO
import Vision
import Combine

enum ImageCategory:String,Codable,CaseIterable {
    case screenshot = "截图", sticker = "表情包", ordinary = "普通照片"
}

enum ImageHint:String,Codable {
    case screenshotName, stickerName, screenshotScene, caption, smallGraphic

    var category:ImageCategory {
        self == .screenshotName || self == .screenshotScene ? .screenshot : .sticker
    }
    var reason:String {
        switch self {
        case .screenshotName: return "文件名或所在目录带有截屏标记"
        case .stickerName: return "文件名或所在目录带有表情包标记"
        case .screenshotScene: return "Vision 在预览中识别出屏幕界面"
        case .caption: return "近方形画面，有大字和成片的纯色背景"
        case .smallGraphic: return "小尺寸方形图，带有插画特征或纯色背景"
        }
    }
    static func name(_ file:String) -> Self? {
        let path = file.lowercased() as NSString
        let stem = (path.lastPathComponent as NSString).deletingPathExtension
        let folder = (path.deletingLastPathComponent as NSString).lastPathComponent
        if ["截图","截屏","屏幕截图","屏幕快照","screenshots","screen shots"].contains(folder) ||
            ["截图","截屏","屏幕截图","屏幕快照","微信截图","qq截图","微信截屏","screenshot","screen shot","screen_shot","screen capture","screencapture","snipaste_"].contains(where:stem.hasPrefix) {
            return .screenshotName
        }
        if ["表情","表情包","贴纸","斗图","stickers","memes","emoji","emoticons"].contains(folder) ||
            ["表情包","斗图","微信表情","贴纸","表情_","表情-"].contains(where:stem.hasPrefix) ||
            ["meme","sticker","emoji","emoticon","mmexportemoji"].contains(where:{ key in
                guard stem.hasPrefix(key) else { return false }
                guard let next = stem.dropFirst(key.count).first else { return true }
                return next.isNumber || "_- (.".contains(next)
            }) { return .stickerName }
        return nil
    }
}

extension Model {
    func automaticHint(_ asset:Asset) -> ImageHint? {
        guard asset.kind == .photo else { return nil }
        if let hint = asset.nameHint { return hint }
        guard let hint = photoIndex.photos[asset.id]?.visualHint else { return nil }
        let part = asset.files[0]
        if hint == .smallGraphic && (!["PNG","WEBP","GIF"].contains(part.ext) || part.size > 600_000) { return nil }
        return hint
    }
    func category(_ asset:Asset) -> ImageCategory {
        cat.current.imageCategories?[asset.id] ?? automaticHint(asset)?.category ?? .ordinary
    }
    func setCategory(_ category:ImageCategory?,for ids:Set<String>) {
        guard !busy, !importWorking, !ids.isEmpty,
              ids.isSubset(of:visible.lazy.filter { $0.kind == .photo && $0.deleted == nil }.map(\.id)) else { return }
        var next = cat
        var changes = next.current.imageCategories ?? [:]
        for id in ids { changes[id] = category }
        next.libraries[next.activeIndex].imageCategories = changes.isEmpty ? nil : changes
        perform {
            try commit(next)
            note(category.map { "已将 \(ids.count) 项标为\($0.rawValue)" } ?? "已恢复自动分类")
        }
    }
}

// Derived exclusively from the display preview. Never used as file identity.
struct PhotoAnalysis:Codable {
    let tags:[String]
    let fingerprint:UInt64
    let tones:[UInt8]
    let sharpness:Int
    let clipping:Int
    let classified:Bool
    var visualHint:ImageHint?

    var score:Int { sharpness - clipping }
    var usable:Bool {
        classified && tones.count == 81 && (0...320).contains(sharpness) && (0...100).contains(clipping)
    }
    private static let chinese:[String:String] = [
        "lake":"湖泊","mountain":"山脉","mountain_range":"山脉","volcano":"火山",
        "ocean":"海洋","sea":"海洋","water_body":"水域","river":"河流","waterfall":"瀑布",
        "beach":"海滩","coast":"海岸","island":"岛屿","wave":"海浪","boat":"船",
        "sunset_sunrise":"日出日落","sunset":"日落","sunrise":"日出","cloudy":"云层",
        "sky":"天空","night_sky":"星空","star":"星空","moon":"月亮","snow":"雪景",
        "forest":"森林","woodland":"森林","tree":"树木","plant":"植物","flower":"花卉",
        "grass":"草地","field":"田野","desert":"沙漠","landscape":"风景","rock":"岩石",
        "building":"建筑","architecture":"建筑","city":"城市","cityscape":"城市",
        "skyscraper":"高楼","street":"街道","bridge":"桥梁","road":"公路","tower":"塔",
        "house":"房屋","temple":"寺庙","sign":"招牌","billboards":"广告牌","night":"夜景",
        "person":"人物","people":"人物","human":"人物","baby":"宝宝","crowd":"人群",
        "dog":"狗","cat":"猫","pet":"宠物","bird":"鸟","animal":"动物","horse":"马",
        "food":"美食","meal":"美食","fruit":"水果","cake":"蛋糕","drink":"饮品",
        "coffee":"咖啡","pizza":"披萨","hamburger":"汉堡","rose":"玫瑰","sunflower":"向日葵",
        "strawberry":"草莓","fox":"狐狸","leopard":"豹","automobile":"汽车",
        "car":"汽车","vehicle":"车辆","train":"火车","airplane":"飞机","bicycle":"自行车",
        "document":"文档","text":"文字","book":"书籍","indoor":"室内","outdoor":"户外"
    ]
    static func labels(_ observations:[VNClassificationObservation]) -> [String] {
        var tags = [String]()
        for hit in observations where hit.confidence >= 0.32 {
            guard let name = chinese[hit.identifier], !tags.contains(name) else { continue }
            tags.append(name)
        }
        let broad = ["户外","天空","水域","植物","动物","车辆"]
        return Array((tags.filter { !broad.contains($0) } + tags.filter { broad.contains($0) }).prefix(5))
    }

    static func read(_ url:URL) -> Self? {
        guard LocalPreview.present(url),
              let src = CGImageSourceCreateWithURL(url as CFURL,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceThumbnailMaxPixelSize:640,
                kCGImageSourceCreateThumbnailWithTransform:true
              ] as CFDictionary) else { return nil }
        let request = VNClassifyImageRequest()
        let classified:Bool
        do {
            try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
            classified = true
        } catch { classified = false }
        let hits = request.results ?? []
        return measure(image,tags:labels(hits),classified:classified,
                       screen:hits.contains { $0.identifier == "screenshot" && $0.confidence >= 0.55 },
                       illustration:hits.contains { $0.identifier == "illustrations" && $0.confidence >= 0.35 })
    }

    static func measure(_ image:CGImage,tags:[String],classified:Bool = true,
                        screen:Bool = false,illustration:Bool = false) -> Self? {
        func gray(_ n:Int) -> [UInt8]? {
            guard let c = CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n,
                                    space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
                  let bytes = c.data else { return nil }
            c.interpolationQuality = .high
            c.draw(image,in:CGRect(x:0,y:0,width:n,height:n))
            return Array(UnsafeBufferPointer(start:bytes.assumingMemoryBound(to:UInt8.self),count:n*n))
        }
        let n = 192
        guard let g = gray(n), let small = gray(9) else { return nil }
        var hash:UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                let i = y*9+x
                hash = (hash << 1) | (small[i] > small[i+1] ? 1 : 0)
            }
        }
        // Clip extreme responses so a few hard edges cannot dominate the whole frame.
        var edges = 0, blown = 0, flat = 0
        for y in 1..<(n-1) {
            for x in 1..<(n-1) {
                let i = y*n+x, p = Int(g[i])
                if p < 6 || p > 249 { blown += 1 }
                if g[i] == g[i+1] && g[i] == g[i+n] { flat += 1 }
                let sides = Int(g[i-1]) + Int(g[i+1]) + Int(g[i-n]) + Int(g[i+n])
                edges += min(80,abs(4*p-sides))
            }
        }
        let pixels = (n-2)*(n-2)
        var hint:ImageHint?
        let side = max(image.width,image.height)
        if screen { hint = .screenshotScene }
        else if min(image.width,image.height)*5 >= side*4, edges > pixels*2,
                flat > pixels/4 || illustration {
            // Detect layout only. Never transcribe or store the caption.
            let text = VNDetectTextRectanglesRequest()
            try? VNImageRequestHandler(cgImage:image,options:[:]).perform([text])
            let boxes = text.results ?? []
            if boxes.count <= 5, boxes.contains(where:{
                let r = $0.boundingBox
                return r.width > max(0.16,r.height*1.3) && (0.08...0.34).contains(r.height) && (r.midY < 0.32 || r.midY > 0.68)
            }) {
                hint = .caption
            } else if side <= 512 && (illustration || flat > pixels/2) {
                hint = .smallGraphic
            }
        }
        return Self(tags:tags,fingerprint:hash,tones:small,sharpness:edges*4/pixels,
                    clipping:blown*100/pixels,classified:classified,visualHint:hint)
    }

    func resembles(_ other:Self) -> Bool {
        guard (fingerprint ^ other.fingerprint).nonzeroBitCount <= 7,
              tones.count == 81, other.tones.count == 81,
              let low = tones.min(), let high = tones.max(), Int(high)-Int(low) >= 24 else { return false }
        var distance = 0
        for i in tones.indices { distance += abs(Int(tones[i])-Int(other.tones[i])) }
        return distance <= 81*14
    }
}

// Only interpret hints inside an already visually similar set. Neither a
// filename nor file size alone is sufficient to mark a duplicate.
struct PhotoComparison:Identifiable {
    let items:[Asset]
    let burst:Bool
    let compressed:Set<String>
    let id:String
    var unpicked:Bool { !items.contains(where:\.favorite) }

    init?(_ items:[Asset],index:PhotoIndex) {
        guard items.count > 1, let first = items.first, let metrics = index.photos[first.id] else { return nil }
        self.items = items
        id = first.id
        func series(_ item:Asset) -> String? {
            let stem = item.stem.uppercased()
            guard let range = stem.range(of:"_BURST",options:.backwards), range.lowerBound > stem.startIndex else { return nil }
            let frame = stem[range.upperBound...].prefix(while:\.isNumber)
            guard frame.count >= 2 else { return nil }
            return item.day+"-"+stem[..<range.lowerBound]
        }
        let sequence = series(first)
        let sameSeries = sequence != nil && items.allSatisfy { series($0) == sequence }
        burst = sameSeries
        compressed = sameSeries ? [] : Set(items.dropFirst().compactMap { item -> String? in
            guard let analysis = index.photos[item.id], analysis.sharpness < metrics.sharpness,
                  let still = item.files.first, ["JPG","JPEG","HEIC","HEIF","WEBP"].contains(still.ext),
                  still.size > 0, still.size <= first.files[0].size / 3 else { return nil }
            return item.id
        })
    }
}

struct PhotoIndex {
    var photos = [String:PhotoAnalysis]()
    var updatedTags = Set<String>()
    var groups = [[String]]()
    var members = Set<String>()
    var missing = 0
    var failed = 0
    var saveFailed = false

    mutating func restrict(to ids:Set<String>) {
        photos = photos.filter { ids.contains($0.key) }
        groups = groups.compactMap { group in
            let kept = group.filter(ids.contains)
            return kept.count > 1 && kept.first == group.first ? kept : nil
        }
        members = Set(groups.joined())
    }

    // Index representatives only. A match must resemble the group's recommended
    // photo directly, preventing long chains of gradually changing scenes.
    mutating func group() throws {
        var buckets = [UInt32:[Int]]()
        var sets = [[String]]()
        let ids = photos.keys.sorted {
            let a = photos[$0]!.score, b = photos[$1]!.score
            return a == b ? $0 < $1 : a > b
        }
        for id in ids {
            try Task.checkCancellation()
            let photo = photos[id]!
            var keys = [UInt32](), found:Int?
            // With <=7 bit changes, at least one 16-bit band differs by <=1 bit.
            search: for band in 0..<4 {
                let word = UInt32((photo.fingerprint >> (16*band)) & 0xffff) | UInt32(band << 16)
                keys.append(word)
                for bit in 0...16 {
                    let key = bit == 16 ? word : word ^ (1 << bit)
                    guard let bucket = buckets[key] else { continue }
                    for index in bucket where photo.resembles(photos[sets[index][0]]!) {
                        found = index
                        break search
                    }
                }
            }
            if let found { sets[found].append(id) }
            else {
                for key in keys {
                    // Bound work for large runs of flat frames.
                    if (buckets[key]?.count ?? 0) < 64 { buckets[key,default:[]].append(sets.count) }
                }
                sets.append([id])
            }
        }
        groups = sets.filter { $0.count > 1 }
        members = Set(groups.joined())
    }
}

// Serialise checkpoint writes when a library change cancels an in-flight batch.
actor PhotoAnalyzer {
    static let shared = PhotoAnalyzer()
    private var running = [URL:UUID]()

    static func indexURL(_ catalog:Catalog,root:URL,version:Int = 2) -> URL {
        let scope = (catalog.demo ? "demo-pexels1" : "personal")+"-"+catalog.current.id.uuidString
        return root.appendingPathComponent("PhotoIndex-v\(version)-"+scope+".plist")
    }

    func remove(_ ids:Set<String>,from catalog:Catalog,root:URL) -> Bool {
        var complete = true
        for version in [1,2] {
            let file = Self.indexURL(catalog,root:root,version:version)
            running[file] = nil
            guard FileManager.default.fileExists(atPath:file.path) else { continue }
            do {
                guard try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]).isRegularFile == true,
                      try file.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else {
                    complete = false
                    continue
                }
                var photos = try PropertyListDecoder().decode([String:PhotoAnalysis].self,from:Data(contentsOf:file))
                if photos.keys.allSatisfy({ !ids.contains($0) }) { continue }
                for id in ids { photos[id] = nil }
                if photos.isEmpty { try FileManager.default.removeItem(at:file) }
                else { try PropertyListEncoder().encode(photos).write(to:file,options:.atomic) }
            } catch { complete = false }
        }
        return complete
    }

    func build(ids:[String],directory:URL,file:URL,
               update:@MainActor @Sendable (Int,PhotoIndex?) -> Void) async throws -> PhotoIndex {
        try Task.checkCancellation()
        let generation = UUID()
        running[file] = generation
        defer { if running[file] == generation { running[file] = nil } }
        var result = PhotoIndex()
        let prior = (try? PropertyListDecoder().decode([String:PhotoAnalysis].self,from:Data(contentsOf:file))) ?? [:]
        var pending = [String]()
        for id in ids {
            if let entry = prior[id], entry.usable { result.photos[id] = entry }
            else { pending.append(id) }
        }
        let cached = result.photos.count
        if !pending.isEmpty {
            try result.group()
            await update(cached,result)
        }
        var dirty = prior.count != cached
        func checkpoint() {
            guard dirty, running[file] == generation else { return }
            do {
                let data = try PropertyListEncoder().encode(result.photos)
                try data.write(to:file,options:.atomic)
                dirty = false
                result.saveFailed = false
            } catch { result.saveFailed = true }
        }
        var interval = 128
        for (i,id) in pending.enumerated() {
            if Task.isCancelled { checkpoint(); throw CancellationError() }
            let url = LocalPreview.poster(id,in:directory)
            if let entry = autoreleasepool(invoking:{ PhotoAnalysis.read(url) }) {
                result.photos[id] = entry
                if prior[id]?.tags != entry.tags { result.updatedTags.insert(id) }
                if !entry.classified { result.failed += 1 }
                dirty = true
            } else { result.missing += 1 }
            if i+1 == interval && i+1 < pending.count {
                checkpoint()
                try result.group()
                await update(cached+i+1,result)
                interval *= 2
            } else if (i+1).isMultiple(of:16) { await update(cached+i+1,nil) }
        }
        try Task.checkCancellation()
        checkpoint()
        try result.group()
        return result
    }
}

@MainActor final class AnalysisProgress:ObservableObject {
    @Published var done:Int?
}

extension Model {
    struct AnalysisJob:Equatable {
        let revision:Int
        let previews:Int
        let retry:Int
        let waiting:Bool
    }
    var analysisJob:AnalysisJob {
        AnalysisJob(revision:analysisRevision,previews:previewRevision,retry:analysisRetry,
                    waiting:analysisPaused || importWorking || busy)
    }
    func analyzePhotos() async {
        let job = analysisJob
        analysisProgress.done = nil
        guard !photoIDs.isEmpty, !job.waiting else { return }
        let directory = demo ? Bundle.main.resourceURL?.appendingPathComponent("Samples") : store.cache
        guard let directory else { return }
        // Demo IDs are numeric fixture keys, not content hashes. Invalidate
        // only the demo cache when the bundled set is revised.
        let file = PhotoAnalyzer.indexURL(cat,root:store.root)
        analysisProgress.done = 0
        do {
            try await Task.sleep(for:.milliseconds(200))
            let index = try await PhotoAnalyzer.shared.build(ids:photoIDs,directory:directory,file:file) { [weak self] count,partial in
                guard let self, !Task.isCancelled, self.analysisJob == job else { return }
                self.analysisProgress.done = count
                if let partial { self.photoIndex = partial }
            }
            guard !Task.isCancelled, analysisJob == job else { return }
            photoIndex = index
            let changed = index.updatedTags
            if !changed.isEmpty {
                var next = cat
                next.queueFolders(from:cat,oldAssets:all,newAssets:all,tags:changed)
                if next.current.pendingFolders != cat.current.pendingFolders {
                    cat = next
                    try store.checkpointFolders(next)
                }
                scheduleFolderRefresh()
            }
            analysisProgress.done = nil
        } catch {
            if !Task.isCancelled && analysisJob == job { analysisProgress.done = nil }
        }
    }
    func showTag(_ tag:String) {
        go(.all)
        search = "#"+tag
    }
}
