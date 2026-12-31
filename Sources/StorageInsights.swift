import Foundation
import Darwin

struct StorageInsights {
    var categories = [SmartCollection]()
    var residuals = [String]()
    var sameLocation = [String]()
    var sidecars = [String]()
    var stale = [String]()

    init(_ cat:Catalog,items:[Asset],now:Date = Date()) {
        let current = Calendar(identifier:.gregorian).component(.year,from:now)
        let live = items.filter { $0.deleted == nil }
        func add(_ label:String,_ hint:String,_ found:[Asset]) {
            if !found.isEmpty { categories.append(SmartCollection(section:"存储管理",title:label,reason:hint,items:found)) }
        }
        add("未确认第二份完整副本","按最近一次完整校验估算，目录清单无法证明内容相同",live.filter(\.onlyKnownCopy))
        let hot = cat.hotSettings
        add("适合迁往移动硬盘","超过本机保留月份且未收藏、未加入项目，请在「存储设置」预览迁移",live.filter { item in
            guard let settings = hot, !item.favorite, item.project == nil, !item.needsReview,
                  item.locations.contains(where:{ $0.source.id == settings.macID }),
                  let day = SmartCollections.calendarDay(item.day),
                  let cutoff = Calendar(identifier:.gregorian).date(byAdding:.month,value:-settings.recentMonths,to:now)
            else { return false }
            return day < cutoff
        })
        add("可核对本地空间","已通过独立备份和保留期检查，请先核对原件保留明细",live.filter { !$0.favorite && $0.candidate(current) })
        let hidden = cat.current.suppressedIDs
        for source in cat.sources where !source.isManagedOriginals && !source.isApplePhotos {
            if source.remote && now.timeIntervalSince(source.lastCheck ?? .distantPast) > 90*86400 { stale.append(source.name) }
            let paths = source.inventory?.files.map(\.path) ?? source.copies.flatMap { $0.files.map(\.file) }
            let stems = Set(paths.compactMap { file -> String? in
                let p = file as NSString
                return ScannerEngine.images.contains(p.pathExtension.uppercased()) ? p.deletingPathExtension.lowercased() : nil
            })
            for path in paths where (path as NSString).pathExtension.uppercased() == "XMP" {
                let stem = (path as NSString).deletingPathExtension.lowercased()
                if !stems.contains(stem) && !stems.contains((stem as NSString).deletingPathExtension) {
                    sidecars.append(source.name+" · "+path)
                }
            }
            var groups = [String:Set<String>]()
            if let listing = source.inventory {
                for row in listing.files {
                    if let id = row.sha256 { groups[id.lowercased(),default:[]].insert(row.path) }
                }
            } else {
                for copy in source.copies {
                    for part in copy.files where part.ext != "XMP" { groups[part.hash,default:[]].insert(part.file) }
                }
            }
            for (hash,paths) in groups {
                let name = source.name+" · "+paths.sorted().joined(separator:"\n")
                if hidden.contains(hash) { residuals.append(name) }
                if paths.count > 1 { sameLocation.append(name) }
            }
        }
        residuals.sort()
        sameLocation.sort()
    }

    // Count a physical destination file once across retries and resumes.
    static func growth(_ sources:[Source],now:Date = Date()) -> Int64 {
        var total:Int64 = 0
        for source in sources where source.isManagedOriginals {
            let recent = Set((source.batches ?? []).filter {
                !$0.withdrawn && $0.date <= now && now.timeIntervalSince($0.date) <= 90*86400
            }.flatMap(\.files))
            var seen = Set<ImportFile>()
            for copy in source.copies {
                for part in copy.files where recent.contains(ImportFile(part)) && seen.insert(ImportFile(part)).inserted {
                    total += part.size
                }
            }
        }
        return total/3
    }
}

struct OriginalAudit {
    var checked = 0
    var skipped = 0
    var issues = [String]()
    var next = 0
    var date = Date()
    var sample = false

    static func run(_ cat:Catalog,root:URL,offset:Int?) throws -> Self {
        var report = Self()
        guard !cat.demo else { return report }
        report.sample = offset != nil
        for source in cat.sources where source.isManagedOriginals {
            let mac = source.isAppOriginals(in:root)
            guard mac || (offset == nil && source.managedLocation == .package) else { continue }
            let parts = source.copies.flatMap(\.files)
            guard !parts.isEmpty else { continue }
            guard (try? HotTarget.check(source,in:cat)) != nil, let identity = try? DirectoryIdentity(source.path),
                  let fd = try? identity.openCurrent() else { report.skipped += parts.count; continue }
            defer { close(fd) }
            let count = offset == nil ? parts.count : min(20,parts.count)
            let first = max(0,offset ?? 0) % parts.count
            for i in 0..<count {
                try Task.checkCancellation()
                let part = parts[(first+i)%parts.count]
                do {
                    let (parent,name) = try ImportSession.openParent(part.file,root:fd)
                    defer { close(parent) }
                    let file = openat(parent,name,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
                    guard file >= 0 else { throw CatalogError("缺失或无法打开") }
                    let handle = FileHandle(fileDescriptor:file,closeOnDealloc:true)
                    defer { try? handle.close() }
                    var st = stat()
                    guard fstat(file,&st) == 0, st.st_dev == identity.device,
                          st.st_flags & UInt32(SF_DATALESS) == 0, st.st_size == part.size else {
                        throw CatalogError("位置、大小或下载状态发生变化")
                    }
                    let stamp = try MigrationStamp(st)
                    try ImportSession.verifyContents(handle,expected:part)
                    guard try MigrationStamp(parent,name) == stamp else { throw CatalogError("检查期间文件变化") }
                } catch {
                    try Task.checkCancellation()
                    report.issues.append(source.name+" · "+part.file+" · "+error.localizedDescription)
                }
                report.checked += 1
            }
            report.next = (first+count)%parts.count
        }
        return report
    }
}

extension Model {
    var auditKey:String { "originalAudit."+cat.current.id.uuidString }
    func startAudit(sample:Bool) {
        guard !demo, cat.isMainLibrary, !busy, !importWorking, !auditRunning else { return }
        let context = cat, root = store.root
        let offset = sample ? defaults.integer(forKey:auditKey+".offset") : nil
        let token = UUID()
        auditToken = token
        auditRunning = true
        auditJob = Task.detached(priority:.background) { [weak self] in
            let report = try? OriginalAudit.run(context,root:root,offset:offset)
            guard let self else { return }
            await MainActor.run {
                guard token == self.auditToken else { return }
                self.auditRunning = false
                self.auditJob = nil
                guard !Task.isCancelled, let report, self.cat.current.revision == context.current.revision else {
                    self.note("已停止检查或图库已变化，请重新检查")
                    return
                }
                self.auditReport = report
                if sample && report.checked > 0 {
                    self.defaults.set(report.next,forKey:self.auditKey+".offset")
                    self.defaults.set(report.date,forKey:self.auditKey+".last")
                }
                if !report.issues.isEmpty { self.note("原件核对发现 \(report.issues.count) 项异常，请查看存储管理") }
            }
        }
    }
    func checkAuditSchedule() {
        guard !demo, cat.isMainLibrary, defaults.bool(forKey:auditKey), !importing, !hotSetupRequired else { return }
        let last = defaults.object(forKey:auditKey+".last") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) >= 86400 { startAudit(sample:true) }
    }
}
