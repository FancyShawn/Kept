import Foundation

enum CleanupTopic:String,CaseIterable {
    case similar, temporary, quality, video, space
    var title:String {
        switch self {
        case .similar: return "相似照片"
        case .temporary: return "临时图片"
        case .quality: return "画面质量"
        case .video: return "重复视频"
        case .space: return "空间占用"
        }
    }
    var compares:Bool { self == .similar || self == .video }
}

struct CleanupEntry:Identifiable {
    let items:[Asset]
    var tags:[String]
    let reason:String
    var compressed = Set<String>()
    var candidates = Set<String>()
    var id:String { items.map(\.id).sorted().joined(separator:",") }
    var ids:Set<String> { Set(items.map(\.id)) }
    var keeper:String? { items.count > 1 ? items.first?.id : nil }
}

struct CleanupPlan {
    private(set) var sections = [CleanupTopic:[CleanupEntry]]()
    private(set) var protection = [String:String]()
    private(set) var ignored = [CleanupTopic:[CleanupEntry]]()
    // Even if the same asset is listed under another reason, never recommend
    // the representative or send a whole comparison set to the trash.
    private var comparisons = [Set<String>]()

    init(items:[Asset],photos:PhotoIndex,index:InsightIndex,hidden:[String:Set<String>],
         demo:Bool,confirmedVersions:Set<String> = [],category:(Asset)->ImageCategory) {
        let active = items.filter { $0.deleted == nil }
        let assets = Dictionary(uniqueKeysWithValues:active.map { ($0.id,$0) })
        let details = demo ? index.includingSampleMovies(assets) : index
        let rows = SmartCollections(items:active,photos:photos,index:details,page:.cleanup,category:category).rows
        var keep = Set<String>()
        var entries = [CleanupTopic:[CleanupEntry]]()
        var positions = [CleanupTopic:[String:Int]]()
        func add(_ topic:CleanupTopic,_ entry:CleanupEntry) {
            if let first = entry.keeper {
                comparisons.append(entry.ids)
                keep.insert(first)
            }
            entries[topic,default:[]].append(entry)
        }
        func single(_ topic:CleanupTopic,_ item:Asset,_ tag:String,_ reason:String,suggest:Bool = false) {
            if let n = positions[topic]?[item.id] {
                entries[topic]![n].tags.append(tag)
                if suggest { entries[topic]![n].candidates.insert(item.id) }
                return
            }
            positions[topic,default:[:]][item.id] = entries[topic]?.count ?? 0
            add(topic,CleanupEntry(items:[item],tags:[tag],reason:reason,candidates:suggest ? [item.id] : []))
        }
        for ids in photos.groups {
            guard let group = PhotoComparison(ids.compactMap { assets[$0] },index:photos),
                  group.id == ids.first else { continue }
            var tags = [String]()
            if group.burst { tags.append("连拍") }
            if !group.compressed.isEmpty { tags.append("疑似压缩副本") }
            if group.unpicked { tags.append("尚未收藏") }
            let others = group.items.dropFirst().filter { $0.kind == .photo && category($0) == .ordinary }
            add(.similar,CleanupEntry(items:group.items,tags:tags,reason:"按预览清晰度和曝光推荐",
                compressed:group.compressed,candidates:Set(others.map(\.id))))
        }
        for item in active where item.kind == .photo {
            switch category(item) {
            case .screenshot: single(.temporary,item,"截图","按文件名、画面或手动标记归类")
            case .sticker: single(.temporary,item,"表情包","按文件名、画面或手动标记归类")
            case .ordinary: break
            }
        }
        for row in rows {
            guard let topic = row.cleanupTopic else { continue }
            if topic.compares {
                let movie = topic == .video
                let list = row.items.sorted { a,b in
                    let left = photos.photos[a.id]?.score ?? 0, right = photos.photos[b.id]?.score ?? 0
                    return left == right ? a.bytes > b.bytes : left > right
                }
                let simulated = demo && movie && row.ids == ["1","501"]
                add(topic,CleanupEntry(items:list,tags:[row.title],
                    reason:simulated ? "模拟转存视频 · 静态封面示例，需手动选择" : row.reason))
            } else {
                for item in row.items {
                    single(topic,item,row.title,row.reason,suggest:row.suggestions.contains(item.id))
                }
            }
        }
        for topic in CleanupTopic.allCases {
            let skipped = hidden[topic.rawValue] ?? []
            for var entry in entries[topic] ?? [] {
                if entry.ids.isSubset(of:skipped) {
                    ignored[topic,default:[]].append(entry)
                    continue
                }
                for item in entry.items {
                    if confirmedVersions.contains(item.id) {
                        protection[item.id] = "已确认版本"
                    } else if let label = Self.protected(item,info:index.entries[item.id],demo:demo) {
                        protection[item.id] = label
                    }
                }
                entry.candidates = entry.candidates.filter { !keep.contains($0) && protection[$0] == nil && !skipped.contains($0) }
                sections[topic,default:[]].append(entry)
            }
        }
        // Show immediately actionable comparisons first, preserving quality order.
        if let groups = sections[.similar] {
            sections[.similar] = groups.filter { !$0.candidates.isEmpty } + groups.filter { $0.candidates.isEmpty }
        }
    }

    private static func protected(_ item:Asset,info:MediaInsight?,demo:Bool) -> String? {
        if item.appleControlled { return "由 Apple 照片管理" }
        if item.favorite { return "已收藏" }
        if !item.projects.isEmpty { return "相册中的素材" }
        if info?.flags.contains("疑似重要文档") == true { return "疑似重要文档" }
        if item.needsReview { return "待核对" }
        let protection = item.copyProtection
        if protection != .independent { return protection.rawValue }
        if item.kind == .live { return "实况照片" }
        if ["DNG","ARW","NEF","CR2","CR3","RAF","RW2","ORF"].contains(item.files.first?.ext ?? "") { return "RAW 原片" }
        if !item.locations.contains(where:{ location in
            !item.releasedIDs.contains(location.source.id) &&
            location.source.storesOriginals(inSample:demo)
        }) { return "非受管原件" }
        return nil
    }

    func rows(_ topic:CleanupTopic,filter:String?) -> [CleanupEntry] {
        let list = sections[topic] ?? []
        guard let filter else { return list }
        return list.filter { $0.tags.contains(filter) }
    }
    func preservesCopies(_ ids:Set<String>) -> Bool {
        !comparisons.contains { $0.isSubset(of:ids) }
    }
}

// Keep navigation local to this filter. A deferred group is neither a
// persistent dismissal nor a candidate for this round's batch action.
struct CleanupRound {
    private var focus:String?
    private var deferred = Set<String>()
    private(set) var finished = Set<String>()

    func pending(_ rows:[CleanupEntry]) -> [CleanupEntry] {
        rows.filter { !deferred.contains($0.id) }
    }
    func position(in pending:[CleanupEntry]) -> Int {
        pending.firstIndex { $0.id == focus } ?? 0
    }
    mutating func move(_ offset:Int,in pending:[CleanupEntry]) {
        let next = position(in:pending) + offset
        if pending.indices.contains(next) { focus = pending[next].id }
    }
    mutating func advance(in pending:[CleanupEntry],later:Bool) {
        guard !pending.isEmpty else { return }
        let index = position(in:pending)
        let id = pending[index].id
        if later { deferred.insert(id) } else { finished.insert(id) }
        focus = pending.count > 1 ? pending[(index+1) % pending.count].id : nil
    }
    mutating func resume() {
        deferred.removeAll()
        focus = nil
    }
    mutating func refresh(_ rows:[CleanupEntry]) {
        let current = Set(rows.map(\.id))
        deferred.formIntersection(current)
        finished.subtract(current)
        // Starring a photo can reorder the recommendations. Keep the same
        // group visible unless it no longer matches the filter.
        if focus.map(current.contains) != true {
            focus = rows.first(where:{ !deferred.contains($0.id) })?.id
        }
    }
}

// Only explicit user actions add selections. Background analysis can remove
// stale candidates, but it must never enlarge a pending deletion.
struct CleanupSelection {
    private(set) var ids = Set<String>()
    private var keepers = [String:String]()
    private var manual = Set<String>()
    func keeper(_ row:CleanupEntry) -> String? {
        if let id = keepers[row.id], row.ids.contains(id) { return id }
        return row.keeper
    }
    func recommendations(_ rows:[CleanupEntry]) -> Set<String> {
        Set(rows.flatMap(\.candidates)).subtracting(rows.compactMap(keeper))
    }
    mutating func recommend(_ rows:[CleanupEntry]) {
        manual.removeAll()
        ids = recommendations(rows)
    }
    mutating func clear() {
        ids.removeAll()
        manual.removeAll()
    }
    mutating func keep(_ id:String,in row:CleanupEntry) {
        guard row.keeper != nil, row.ids.contains(id) else { return }
        keepers[row.id] = id
        ids.remove(id)
        manual.remove(id)
    }
    mutating func toggle(_ item:Asset) {
        guard !item.appleControlled else { return }
        if ids.remove(item.id) == nil {
            ids.insert(item.id)
            manual.insert(item.id)
        } else { manual.remove(item.id) }
    }
    func selected(_ rows:[CleanupEntry]) -> Set<String> {
        let allowed = Set(rows.flatMap(\.candidates)).union(manual)
        let available = Set(rows.flatMap(\.items).filter { !$0.appleControlled }.map(\.id))
        return ids.intersection(available).intersection(allowed).subtracting(rows.compactMap(keeper))
    }
    mutating func restrict(_ rows:[CleanupEntry]) {
        ids = selected(rows)
        manual.formIntersection(ids)
        let keys = Set(rows.map(\.id))
        keepers = keepers.filter { keys.contains($0.key) }
    }

    // A one-group decision never inherits checkmarks from a batch.
    func keepingOne(in row:CleanupEntry) -> Self? {
        guard let id = keeper(row), row.ids.contains(id), row.items.count > 1 else { return nil }
        var result = Self()
        result.keep(id,in:row)
        for item in row.items where item.id != id {
            guard !item.appleControlled, !keepers.values.contains(item.id) else { return nil }
            result.toggle(item)
        }
        return result
    }
}

extension Model {
    var cleanupPlan:CleanupPlan {
        CleanupPlan(items:visible,photos:photoIndex,index:insights,hidden:cat.current.ignoredCleanup ?? [:],
                    demo:demo,confirmedVersions:relations.confirmed,category:category)
    }
    func setIgnored(_ ids:Set<String>,topic:CleanupTopic,ignored:Bool) {
        guard !busy, !importWorking, section == .smart, smartPage == .cleanup,
              !ids.isEmpty, ids.isSubset(of:visible.map(\.id)) else { return }
        var catalog = cat
        var skipped = catalog.current.ignoredCleanup ?? [:]
        if ignored { skipped[topic.rawValue,default:[]].formUnion(ids) }
        else { skipped[topic.rawValue]?.subtract(ids) }
        skipped = skipped.filter { !$0.value.isEmpty }
        catalog.libraries[catalog.activeIndex].ignoredCleanup = skipped.isEmpty ? nil : skipped
        perform {
            try commit(catalog)
            note(ignored ? "已忽略，可在「已忽略」中恢复" : "已恢复清理建议")
        }
    }
    func finishComparison(_ row:CleanupEntry,selection:CleanupSelection,topic:CleanupTopic,filter:String?) -> Bool {
        guard topic.compares, let single = selection.keepingOne(in:row) else {
            note("请保留由 Apple 照片管理或在其他组指定保留的素材")
            return false
        }
        trashCleanup(single,topic:topic,filter:filter,comparison:row)
        return single.ids.allSatisfy { cat.deleted[$0] != nil }
    }
    func trashCleanup(_ selection:CleanupSelection,topic:CleanupTopic,filter:String?,comparison:CleanupEntry? = nil) {
        guard !busy, !importWorking, section == .smart, smartPage == .cleanup, !previewing else { return }
        let plan = cleanupPlan
        let candidates = plan.rows(topic,filter:filter)
        let ids = selection.selected(candidates)
        var keeping:String?
        if let comparison {
            guard let row = candidates.first(where:{ $0.id == comparison.id }),
                  let keeper = row.items.first(where:{ $0.id == selection.keeper(row) }),
                  ids == row.ids.subtracting([keeper.id]) else {
                note("分组已更新，请重新核对保留项")
                return
            }
            keeping = keeper.name
        }
        guard !ids.isEmpty, ids == selection.ids else { note("清理建议已更新，请重新核对选择"); return }
        guard plan.preservesCopies(ids) else { note("请为每组相似素材至少保留一项"); return }
        let items = visible.filter { ids.contains($0.id) }
        let estimate = CleanupEstimate(items:items,demo:demo)
        let protected = Set(ids.compactMap { plan.protection[$0] }).sorted()
        let warning = protected.isEmpty ? "" : "本次手动选择含受保护素材（"+protected.joined(separator:"、")+"）。请再次核对。\n\n"
        let size = estimate.bytes == 0 ? "没有可估算的受管原件。" : "之后彻底删除预计可释放 "+sizeText(estimate.bytes)+"，以原件复核为准。"
        mark(ids,restoring:false,cleanupDetail:warning+"本次不会释放空间。"+size+"\n\n",keeping:keeping) {
            // Both image analysis and in-memory OCR can finish inside runModal
            // without changing the catalog revision.
            guard self.section == .smart, self.smartPage == .cleanup, !self.previewing else { return false }
            let latest = self.cleanupPlan
            if let comparison, !latest.rows(topic,filter:filter).contains(where:{ $0.id == comparison.id }) { return false }
            return latest.preservesCopies(ids) &&
                selection.selected(latest.rows(topic,filter:filter)) == ids &&
                ids.allSatisfy { latest.protection[$0] == plan.protection[$0] }
        }
    }
}
