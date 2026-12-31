import Foundation
import CryptoKit

// A run covers one target and one natural year. No network paths are inspected
// when constructing a plan, loading a receipt, or resuming an interrupted run.
struct ManualRun:Codable {
    var fingerprint:String
    var started = Date()
    var replacesObservation:Bool? = nil
    var transferred:Date?
    var totals:Totals?
    var receipt:Inventory?
    var receiptFolder:String?
    struct Totals:Codable {
        let count:Int
        let bytes:Int64?
        var date = Date()
    }
    var observed:Date? { [transferred,totals?.date,receipt?.date].compactMap { $0 }.max() }
    var currentReceipt:Inventory? {
        guard let receipt, receipt.date == observed else { return nil }
        return receipt
    }
}

extension Source {
    func activeManual(_ year:Int) -> ManualRun? {
        guard let run = annualChecks?[year], let when = run.observed ?? (run.replacesObservation == true ? run.started : nil), when > (lastCheck ?? .distantPast) else { return nil }
        return run
    }
    var latestManual:Int? { annualChecks?.max { ($0.value.observed ?? $0.value.started) < ($1.value.observed ?? $1.value.started) }?.key }
}

struct ManualPlan {
    enum State:String {
        case pending = "待核实", missing = "待补传", conflict = "有冲突", review = "待核对"
        case extra = "仅目标端", deleted = "删除待核", match = "清单匹配", digest = "内容相符"
        var ok:Bool { self == .match || self == .digest }
    }
    struct Row:Identifiable {
        let id:Int
        let path:String
        let detail:String
        let state:State
        var file:File? = nil
        var destination:String? = nil
        var placement:String? = nil
        var suggestedDirectory:String? = nil
        var batch:UploadBatch? {
            guard state == .missing, let file, let destination else { return nil }
            return UploadBatch(sourceID:file.sourceID,from:(file.original as NSString).deletingLastPathComponent,
                               to:(destination as NSString).deletingLastPathComponent)
        }
    }
    struct UploadBatch:Hashable {
        let sourceID:String
        let from:String
        let to:String
    }
    struct File:Encodable {
        let path:String
        let source:String
        let sourceID:String
        let root:String
        let original:String
        let names:[String]
        let size:Int64
        let hash:String
        let asset:String
        var project:String? = nil
        var month:String { (path as NSString).deletingLastPathComponent }
        var from:String { UploadLayout.join(root.isEmpty ? source : root,original) }
    }
    let year:Int
    let target:String
    let directory:String
    let relativeFolder:String?
    let includesProjects:Bool
    var needsWholePosition:Bool { year == 0 || includesProjects }
    var period:String { year == 0 ? ArchiveRule.undated : "\(year) 年" }
    let misplaced:[Row]
    let evidence:String?
    let uploads:[Row]
    let batches:[UploadBatch:[File]]
    let uploadBytes:Int64
    let files:[File]
    let assets:Int
    let bytes:Int64
    let fingerprint:String
    let rows:[Row]
    let removed:[String]
    let run:ManualRun?
    let stale:Bool
    let superseded:Bool
    let issues:Int
    let blocked:Int
    let matchedAssets:[String:String]
    var aligned:Bool { evidence != nil && issues == 0 && !files.isEmpty }
    var status:String {
        if aligned && !misplaced.isEmpty { return "已匹配 · 目录待整理" }
        if aligned { return rows.allSatisfy { $0.state == .digest } ? (run?.currentReceipt != nil && !superseded ? "回读内容相符" : "内容相符") : "清单匹配" }
        if evidence != nil { return "有差异" }
        if stale { return "计划已变化" }
        if superseded { return "已有更新盘点" }
        if run == nil { return "未校验" }
        if let totals = run?.totals, totals.date == run?.observed {
            if blocked > 0 { return "来源待核对" }
            return totals.count == files.count && (totals.bytes == nil || totals.bytes == bytes) ? "数量相符 · 待复核" : "数量或大小不符"
        }
        return "待复核"
    }
    var step:Int {
        if run == nil || stale || superseded { return 1 }
        if run?.currentReceipt != nil { return 4 }
        return run?.observed == nil ? 2 : 3
    }
    init(source:Source,group:StorageGroup,year:Int,now:Int,all:[Asset],rule:ArchiveRule? = nil,ambiguousKeys:Set<InventoryIndex.Key>? = nil) {
        self.year = year
        target = source.name
        let rule = rule ?? ArchiveRule(source,library:"人生相册")
        let root = rule.root
        let layout = rule.template
        let saved = source.annualChecks?[year]
        var expected = [File](), review = [String](), deletions = Set<String>(), optional = Set<String>()
        var count = 0
        let selected = all.filter { asset in
            asset.year == year && (group.applies(asset,now) || (asset.deleted != nil && asset.locations.contains { $0.source.id == source.id }))
        }
        let mixed = selected.contains { $0.archiveProject != nil }
        includesProjects = mixed
        for asset in selected {
            let folder = rule.relativeDirectory(year,project:asset.archiveProject)
            if asset.deleted != nil {
                for location in asset.locations {
                    for part in location.copy.files {
                        deletions.insert(UploadLayout.join(folder ?? "",rule.proposal(part,asset:asset)))
                        if location.source.id == source.id { deletions.insert(part.file) }
                    }
                }
                continue
            }
            // A verified target-only asset needs no outgoing transfer.
            if source.verifiedIndex &&
                asset.locations.allSatisfy({ $0.source.id == source.id }) && !asset.locations.isEmpty { continue }
            count += 1
            let required = asset.files.filter { group.requireXMP || $0.ext != "XMP" }
            // Never construct a Live Photo by mixing two incomplete copies.
            let choices = asset.locations.filter { loc in
                loc.source.id != source.id && loc.source.verifiedIndex && loc.source.activeManual(year) == nil &&
                !asset.releasedIDs.contains(loc.source.id) && loc.copy.missingLivePart == nil &&
                required.allSatisfy { file in loc.copy.files.contains { $0.hash == file.hash } }
            }
            guard !asset.conflict, let chosen = choices.first(where:{ !$0.source.remote }) ?? choices.first else {
                review.append(asset.name+" · "+(asset.conflict ? "来源冲突" : "缺少另一份完整来源"))
                continue
            }
            if !group.requireXMP {
                for part in chosen.copy.files where part.ext == "XMP" { optional.insert(UploadLayout.join(folder ?? "",rule.proposal(part,asset:asset))) }
            }
            let components = chosen.copy.files.filter { group.requireXMP || $0.ext != "XMP" }
            if Set(components.map { ($0.file as NSString).deletingLastPathComponent }).count > 1 {
                review.append(asset.name+" · 组件分散在多个目录")
                continue
            }
            for part in components {
                let names = Set(choices.flatMap { $0.copy.files.filter { $0.hash == part.hash }.map { $0.name.lowercased() } })
                expected.append(File(path:rule.proposal(part,asset:asset),source:chosen.source.name,
                                     sourceID:chosen.source.id,root:chosen.source.path,original:part.file,names:names.sorted(),
                                     size:part.size,hash:part.hash,asset:asset.id,project:asset.archiveProject))
            }
        }
        expected.sort { ($0.path,$0.asset) < ($1.path,$1.asset) }
        let folder = mixed ? nil : rule.relativeDirectory(year)
        relativeFolder = folder
        directory = mixed ? rule.album : rule.directory(year)
        assets = count
        files = expected
        removed = deletions.sorted()
        bytes = expected.reduce(Int64(0)) { $0 + $1.size }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func signature(_ layout:UploadLayout,_ identity:[String],_ removed:[String]) -> String {
            var digest = SHA256()
            for part in [try? encoder.encode(identity),try? encoder.encode(layout),
                         try? encoder.encode(group),try? encoder.encode(expected),try? encoder.encode(review.sorted()),
                         try? encoder.encode(removed)] {
                if let part { digest.update(data:part) } else { digest.update(data:Data(UUID().uuidString.utf8)) }
            }
            return Data(digest.finalize()).base64EncodedString()
        }
        let identity = [source.id,source.name,root,group.id.rawValue,String(year),directory]
        let stamp = signature(layout,identity,removed)
        fingerprint = stamp
        stale = saved.map { $0.fingerprint != stamp || $0.receiptFolder != folder } ?? false
        superseded = saved.map { ($0.observed ?? $0.started) < (source.lastCheck ?? .distantPast) } ?? false
        run = saved
        let receipt = mixed || stale || superseded ? nil : saved?.currentReceipt
        let index = AnnualIndex(target:source,receipt:receipt,directory:folder ?? "",usePosition:source.activeManual(year) == nil)
        evidence = index?.caption
        let analysis = Self.compare(expected,rule:rule,year:year,index:index,review:review,
                                    removed:deletions,optional:optional,all:all,ambiguousKeys:ambiguousKeys)
        rows = analysis.rows
        misplaced = rows.filter { $0.placement != nil }
        matchedAssets = analysis.hits
        blocked = rows.filter { $0.state == .review || $0.state == .conflict }.count
        issues = rows.filter { !$0.state.ok }.count
        uploads = rows.filter { $0.state == .missing }.sorted {
            guard let a = $0.file, let b = $1.file else { return $0.id < $1.id }
            return (a.root,a.original) < (b.root,b.original)
        }
        var grouped = [UploadBatch:[File]]()
        for row in uploads {
            if let batch = row.batch, let part = row.file { grouped[batch,default:[]].append(part) }
        }
        batches = grouped
        uploadBytes = uploads.reduce(0) { $0 + ($1.file?.size ?? 0) }
    }

    // Use the simulated backup's own copies, never the expected file list.
    func sampleReceipt(from source:Source,in catalog:Catalog,recovered:Bool) throws -> Inventory {
        guard catalog.demo, source.connected, source.remote else { throw CatalogError("请先接入模拟备份位置。") }
        let ids = Set(catalog.assets().filter { $0.year == year }.map(\.id))
        let directory = catalog.archiveRule(source).relativeDirectory(year)
        let entries = source.copies.filter { ids.contains($0.id) }.flatMap { copy in
            copy.files.compactMap { part -> Inventory.Entry? in
                guard let directory else { return nil }
                let prefix = directory.isEmpty ? "" : directory+"/"
                guard part.file.hasPrefix(prefix) else { return nil }
                return Inventory.Entry(path:String(part.file.dropFirst(prefix.count)),size:part.size,
                                              sha256:recovered ? part.hash : nil) }
        }
        let receipt = Inventory(date:Date(),origin:recovered ? "模拟回读" : "模拟年度清单",files:entries)
        try receipt.validate()
        return receipt
    }

    // Only the current observation can influence status. A transfer declaration
    // invalidates an older receipt until the user supplies fresh evidence.
    func updating(_ action:Action) throws -> ManualRun {
        if case .prepare = action {
            let prior = !superseded && (run?.observed != nil || run?.replacesObservation == true)
            return ManualRun(fingerprint:fingerprint,replacesObservation:prior,receiptFolder:relativeFolder)
        }
        // A first or replacement receipt can start a run atomically. No
        // persisted "transferred" state is needed before the user supplies it.
        var value:ManualRun
        if let run, !superseded, !stale {
            value = run
        } else if case .receipt(let inventory) = action {
            guard inventory.date > (run?.observed ?? .distantPast) else { throw CatalogError("请使用最新的目标清单。") }
            value = ManualRun(fingerprint:fingerprint,started:inventory.date)
        } else { throw CatalogError("计划有变化，请重新生成。") }
        switch action {
        case .prepare: break
        case .transfer: value.transferred = Date()
        case .totals(let count,let bytes):
            guard count >= 0, (bytes ?? 0) >= 0 else { throw CatalogError("请输入非负整数。") }
            value.totals = .init(count:count,bytes:bytes)
        case .receipt(let inventory):
            guard !needsWholePosition else { throw CatalogError("单个年份清单无法覆盖所有目录，请盘点整个位置。") }
            guard let relativeFolder else { throw CatalogError("当前盘点位置未包含标准年份目录。请先核对接入位置。") }
            value.receiptFolder = relativeFolder
            try inventory.validate()
            guard inventory.date >= (value.observed ?? value.started) else { throw CatalogError("请使用本轮同步之后的目标清单。") }
            value.receipt = inventory
        }
        return value
    }
    enum Action {
        case prepare, transfer, totals(Int,Int64?), receipt(Inventory)
    }
    func report() -> Data {
        func safe(_ value:String) -> String { value.components(separatedBy:.controlCharacters).joined(separator:" ") }
        var lines = ["在册 · \(period)补传核对单","目标位置　\(safe(target))","新增目录　\(safe(directory))",
                     "按核对单中的目录存放，每项只传一份。",
                     "依据　\(safe(evidence ?? "无有效清单，待核实"))","状态　\(status)",
                     "计划范围　\(assets) 项素材，\(files.count) 个文件，\(bytes) 字节",
                     evidence == nil ? "补传数量待核实" : "待补传　\(uploads.count) 个文件，\(uploadBytes) 字节",
                     "仅按上次记录比对。请先排除改名和漏扫，不覆盖、不删除。只传下列文件，不要整目录拖入。",
                     "本单含本机路径，不能用作目标端证据。传完后重新盘点目标位置。",""]
        var last = ""
        for row in uploads {
            guard let part = row.file, let to = row.destination else { continue }
            let header = "从　"+safe(part.source)+"　"+safe((part.from as NSString).deletingLastPathComponent)
                + "\n到　"+safe((to as NSString).deletingLastPathComponent)
            if header != last { lines += ["",header]; last = header }
            lines.append("□ \(safe(part.from))  →  \(safe(to))  ·  \(part.size) 字节")
        }
        lines += ["","目录待整理　\(misplaced.count) 个文件（已找到，不要重复上传）"]
        for row in misplaced {
            lines.append("[\(row.placement ?? "") · \(row.state.rawValue)] 现存 \(safe(row.path))  →  建议目录 \(safe(row.suggestedDirectory ?? directory))")
        }
        lines += ["","以下项目暂不传输"]
        for row in rows where !row.state.ok && row.state != .missing {
            let from = row.file.map { safe($0.from)+"  →  " } ?? ""
            lines.append("[\(row.state.rawValue)] "+from+safe(row.path)+"    "+safe(row.detail))
        }
        if !removed.isEmpty { lines += ["","全局删除记录涉及的路径（仅作提醒）"] + removed.map(safe) }
        lines += ["","文件明细 · 来源 → 目标（已匹配显示实际路径）· 字节 · SHA-256"]
        for row in rows {
            guard let part = row.file else { continue }
            lines.append("[\(row.state.rawValue)] \(safe(part.from))  →  \(safe(row.path))    \(part.size)    \(part.hash)")
        }
        return Data(lines.joined(separator:"\n").utf8)
    }
}

enum ManualEvidence {
    static func json(_ url:URL,year:Int,after:Date?) throws -> Inventory {
        struct Entry:Decodable { let Path:String; let Size:Int64 }
        struct AnnualList:Decodable {
            let format:String
            let year:Int
            let createdAt:String
            let files:[Entry]
        }
        let data = try Data(contentsOf:url)
        let result:Inventory
        if let list = try? JSONDecoder().decode(AnnualList.self,from:data) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            guard list.format == "kept-annual-1" else { throw CatalogError("请用 Kept 的离线年度清单工具重新生成清单。") }
            guard list.year == year,
                  let created = formatter.date(from:list.createdAt), created <= Date().addingTimeInterval(300),
                  created >= (after ?? .distantPast) else {
                throw CatalogError("清单年份不符、已过期或设备时间异常，请在目标端重新生成。")
            }
            result = Inventory(date:Date(),origin:"目标清单 · "+created.formatted(date:.numeric,time:.shortened),
                               files:list.files.map { Inventory.Entry(path:$0.Path,size:$0.Size) })
        } else {
            if let after, let modified = try url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
               modified < after { throw CatalogError("清单早于本次传输，请重新导出。") }
            result = try Inventory.jsonData(data)
        }
        try result.validate()
        return result
    }

    // Compare a separate, user-selected annual folder. Never dereference any
    // configured network source just to test its availability.
    static func recovered(_ url:URL,library:Catalog,progress:(String)->Void) throws -> Inventory {
        let root = url.resolvingSymlinksInPath().standardizedFileURL
        guard !library.allSources.contains(where:{ !$0.path.isEmpty && DirectoryIdentity.overlaps($0.path,root.path) }),
              try root.resourceValues(forKeys:[.volumeIsLocalKey]).volumeIsLocal == true,
              !root.path.lowercased().contains("/library/cloudstorage/"),
              !root.path.lowercased().contains("/library/mobile documents/") else {
            throw CatalogError("请选独立下载到本地的年份目录，不能与已有来源重叠。")
        }
        let source = Source(name:"回读",groupID:.local,path:root.path)
        let inventory = try Inventory.folder(source,progress:progress)
        var entries = [Inventory.Entry]()
        for file in inventory.files {
            try Task.checkCancellation()
            if entries.count.isMultiple(of:25) { progress("正在校验 \(entries.count+1) / \(inventory.files.count)") }
            let item = root.appendingPathComponent(file.path)
            let keys:Set<URLResourceKey> = [.fileSizeKey,.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey,.isUbiquitousItemKey]
            let before = try item.resourceValues(forKeys:keys)
            guard item.resolvingSymlinksInPath().path == item.path, before.isRegularFile == true,
                  before.isSymbolicLink != true, before.isUbiquitousItem != true, before.fileSize == Int(exactly:file.size)
            else { throw CatalogError("回读目录中的文件已变化或不是普通本地文件。") }
            let hash = try ScannerEngine.digest(item)
            let after = try URL(fileURLWithPath:item.path).resourceValues(forKeys:keys)
            guard before.fileSize == after.fileSize, before.contentModificationDate == after.contentModificationDate,
                  after.isSymbolicLink != true else { throw CatalogError("回读期间文件发生变化，保留上次记录。") }
            entries.append(.init(path:file.path,size:file.size,sha256:hash))
        }
        let result = Inventory(date:Date(),origin:"本地回读",files:entries)
        try result.validate()
        return result
    }
}
