import Foundation

struct PhotoReviewRequest:Identifiable {
    enum Content {
        case time([Asset],suggestions:Bool)
        case versions([VersionMatch])
    }
    let id = UUID()
    let token:LibraryEditToken
    let content:Content
}

// Persist only decisions on pairs of content IDs. Candidate scores, paths
// and images belong to the current library's disposable index.
struct VersionDecision:Codable,Equatable {
    var source:String
    var variant:String
    var linked:Bool
    var key:Set<String> { [source,variant] }
}

struct VersionMatch:Identifiable {
    let source:String
    let variant:String
    let reason:String
    var confirmed = false
    var id:Set<String> { [source,variant] }
    var ids:[String] { [source,variant] }
}

struct LibraryEditToken:Equatable {
    let workspace:UUID
    let library:UUID
    let revision:Int
    init(_ cat:Catalog) {
        workspace = cat.workspaceID
        library = cat.current.id
        revision = cat.current.revision
    }
}

struct PhotoRelations {
    let items:[String:Asset]
    let pairs:[VersionMatch]
    let related:[String:[VersionMatch]]
    let repairs:[TimeSuggestion]
    let suggestions:[String:TimeSuggestion]
    let confirmed:Set<String>
    let folded:[[String]]

    init(items live:[Asset],library:AssetLibrary,photos:PhotoIndex,insights:InsightIndex) {
        let active = live.filter { $0.deleted == nil }
        let assets = Dictionary(uniqueKeysWithValues:active.map { ($0.id,$0) })
        items = assets
        var seen = Set<Set<String>>()
        var matches = [VersionMatch]()
        var links = [String:[VersionMatch]]()
        func add(_ a:String,_ b:String,_ reason:String,confirmed:Bool = false,hidden:Bool = false) {
            guard a != b, let first = assets[a], let second = assets[b], first.kind != .video, second.kind != .video,
                  seen.insert([a,b]).inserted, !hidden else { return }
            let match = VersionMatch(source:a,variant:b,reason:reason,confirmed:confirmed)
            matches.append(match)
            for id in [a,b] { links[id,default:[]].append(match) }
        }
        for pair in library.versionDecisions ?? [] {
            add(pair.source,pair.variant,"手动确认",confirmed:true,hidden:!pair.linked)
        }
        let manual = matches
        confirmed = Set(manual.flatMap(\.ids))
        for group in photos.groups {
            guard let comp = PhotoComparison(group.compactMap { assets[$0] },index:photos),
                  !comp.burst, let main = comp.items.first else { continue }
            for other in comp.items.dropFirst() {
                if (library.imageCategories?[other.id] ?? other.nameHint?.category ?? photos.photos[other.id]?.visualHint?.category) == .screenshot {
                    add(main.id,other.id,"疑似截图 · 画面接近")
                } else if comp.compressed.contains(other.id) {
                    add(main.id,other.id,"疑似压缩版 · 画面接近，文件更小、清晰度更低")
                } else if other.stem.hasPrefix(main.stem+"_") || other.stem.hasPrefix(main.stem+"-") {
                    add(main.id,other.id,"疑似转存版 · 画面和文件名接近")
                }
            }
        }
        let raw = Set(["DNG","ARW","NEF","CR2","CR3","RAF","RW2","ORF"])
        let stills = active.filter { $0.kind == .photo && $0.day.count == 10 && !$0.dateDisputed }
        for group in Dictionary(grouping:stills,by:{ $0.day+"|"+$0.stem.lowercased() }).values where group.count > 1 {
            let originals = group.filter { raw.contains($0.files[0].ext) }
            if originals.count == 1 {
                for image in group where ["JPG","JPEG","HEIF","HEIC"].contains(image.files[0].ext) {
                    add(originals[0].id,image.id,"疑似 RAW 成片 · 同日同名")
                }
            }
        }
        for group in insights.versions {
            let frames = group.compactMap { assets[$0] }.filter { !$0.stem.uppercased().contains("_BURST") }
            guard let main = frames.max(by:{ $0.files[0].size < $1.files[0].size }) else { continue }
            for item in frames where item.id != main.id {
                let screen = (library.imageCategories?[item.id] ?? item.nameHint?.category ?? photos.photos[item.id]?.visualHint?.category) == .screenshot
                add(main.id,item.id,screen ? "疑似截图 · 画面特征接近" : "疑似编辑版 · 可能经过裁剪、调色或加水印")
            }
        }
        pairs = matches
        related = links
        folded = Self.stacks(photos.groups,manual:manual,assets:assets)
        repairs = TimeSuggestion.build(active,links:links,assets:assets,library:library)
        suggestions = Dictionary(uniqueKeysWithValues:repairs.map { ($0.id,$0) })
    }

    // Same-day confirmed versions can share a cover, without joining a
    // comparison set in cleanup or hiding a photo from a different date.
    private static func stacks(_ groups:[[String]],manual:[VersionMatch],assets:[String:Asset]) -> [[String]] {
        guard !manual.isEmpty else { return groups }
        var result = groups
        var owner = [String:Int]()
        for (i,group) in groups.enumerated() { for id in group { owner[id] = i } }
        for pair in manual {
            guard let a = assets[pair.source], let b = assets[pair.variant], !a.dateDisputed, !b.dateDisputed,
                  a.day.count == 10, a.day == b.day else { continue }
            let left = owner[a.id], right = owner[b.id]
            if left != nil && left == right { continue }
            let members = (left.map { result[$0] } ?? [a.id]) + (right.map { result[$0] } ?? [b.id])
            guard members.allSatisfy({ assets[$0]?.day == a.day }) else { continue }
            if let left { result[left] = [] }
            if let right { result[right] = [] }
            for id in members { owner[id] = result.count }
            result.append(members)
        }
        return result.filter { !$0.isEmpty }
    }
}

extension Model {
    func openReview(_ content:PhotoReviewRequest.Content) {
        guard !busy, !importWorking else { return }
        photoReview = PhotoReviewRequest(token:LibraryEditToken(cat),content:content)
    }
    var relations:PhotoRelations {
        if let cachedRelations { return cachedRelations }
        let result = PhotoRelations(items:all,library:cat.current,photos:photoIndex,insights:insights)
        cachedRelations = result
        return result
    }
    func validateEdits(_ token:LibraryEditToken,ids:Set<String>) throws {
        try requireEditablePhotoLibrary()
        guard token == LibraryEditToken(cat), !ids.isEmpty, ids.allSatisfy({ relations.items[$0] != nil }) else {
            throw CatalogError("图库或素材已变化，请重新打开核对。")
        }
    }
    func decideVersion(source:String,variant:String,linked:Bool,token:LibraryEditToken) throws {
        let pair = VersionDecision(source:source,variant:variant,linked:linked)
        try validateEdits(token,ids:pair.key)
        guard source != variant, pair.key.allSatisfy({ relations.items[$0]?.kind != .video }) else {
            throw CatalogError("请选择两张不同的照片。")
        }
        var decisions = (cat.current.versionDecisions ?? []).filter { $0.key != pair.key }
        if linked {
            let previous = decisions.filter(\.linked)
            guard !previous.contains(where:{ $0.variant == variant }) else {
                throw CatalogError("这张照片已关联其他原图，请先解除原关联。")
            }
            var parents = [String:String]()
            for link in previous { parents[link.variant] = link.source }
            var seen:Set<String> = [variant], cursor:String? = source
            while let current = cursor {
                guard seen.insert(current).inserted else { throw CatalogError("不能循环关联原图。") }
                cursor = parents[current]
            }
        }
        decisions.append(pair)
        var next = cat
        next.libraries[next.activeIndex].versionDecisions = decisions
        try commit(next)
        track(.versions,.gallery)
    }
}

extension AssetLibrary {
    mutating func migratePhotoEdits(from old:String,to new:String) {
        if let stamp = captureEdits?.removeValue(forKey:old), captureEdits?[new] == nil { captureEdits?[new] = stamp }
        if let before = lastCaptureEdit?.removeValue(forKey:old), lastCaptureEdit?[new] == nil { lastCaptureEdit?[new] = before }
        guard let decisions = versionDecisions else { return }
        var seen = Set<Set<String>>()
        versionDecisions = decisions.compactMap { original in
            var pair = original
            if pair.source == old { pair.source = new }
            if pair.variant == old { pair.variant = new }
            return pair.source != pair.variant && seen.insert(pair.key).inserted ? pair : nil
        }
    }
}
