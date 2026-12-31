import Foundation
import Darwin

struct StorageInsights {
    var categories = [SmartCollection]()
    var residuals = [String]()
    var sameLocation = [String]()
    var sidecars = [String]()
    var stale = [String]()

    init(_ cat:Catalog,items:[Asset],now:Date = Date(),safety:StorageSafety? = nil) {
        let current = Calendar(identifier:.gregorian).component(.year,from:now)
        let live = items.filter { $0.deleted == nil }
        func add(_ label:String,_ hint:String,_ found:[Asset]) {
            if !found.isEmpty { categories.append(SmartCollection(section:"存储管理",title:label,reason:hint,items:found)) }
        }
        let report = safety ?? StorageSafety(items:live)
        add("需要核对的素材","按全库上次核实记录，包含原件异常和未确认第二份的素材",report.risks.flatMap { report.groups[$0] ?? [] })
        let hot = cat.storagePreferences
        add("适合迁往移动硬盘","超过本机保留月份且未收藏、未加入相册，请在「存储设置」预览迁移",live.filter { item in
            guard let settings = hot, !item.favorite, item.projects.isEmpty, !item.needsReview,
                  item.locations.contains(where:{ $0.source.id == settings.macID }),
                  let day = SmartCollections.calendarDay(item.day),
                  let cutoff = Calendar(identifier:.gregorian).date(byAdding:.month,value:-settings.recentMonths,to:now)
            else { return false }
            return day < cutoff
        })
        add("可核对本地空间","已通过独立备份和保留期检查，请先核对原件保留明细",live.filter { !$0.favorite && $0.candidate(current) })
        let hidden = cat.current.suppressedIDs
        for source in cat.sources where !source.storesOriginals(inSample:cat.demo) && !source.isApplePhotos {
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
    // Keep findings for skipped devices and untested files across spot checks.
    struct Key:Hashable {
        let source:String
        let path:String
        let hash:String
        init(_ source:Source,_ part:Component) {
            self.source = source.id
            path = part.file
            hash = part.hash
        }
    }
    struct Failure {
        let missing:Bool
        let message:String
    }
    var failures = [Key:Failure]()
    var issues:[String] { failures.values.map(\.message).sorted() }
    var next = 0
    var date = Date()
    var sample = false

    static func run(_ cat:Catalog,root:URL,offset:Int?,previous:Self? = nil) throws -> Self {
        var report = Self()
        report.sample = offset != nil
        report.failures = previous?.failures ?? [:]
        for source in cat.sources where source.storesOriginals(inSample:cat.demo) {
            let mac = cat.demo ? source.medium == .mac : source.isAppOriginals(in:root)
            guard mac || (offset == nil && (cat.demo || source.managedLocation == .package)) else { continue }
            let parts = source.copies.flatMap(\.files)
            guard !parts.isEmpty else { continue }
            let count = offset == nil ? parts.count : min(20,parts.count)
            let first = max(0,offset ?? 0) % parts.count
            if cat.demo {
                guard source.connected else { report.skipped += parts.count; continue }
                for i in 0..<count {
                    try Task.checkCancellation()
                    let part = parts[(first+i)%parts.count]
                    if part.file.isEmpty || part.size <= 0 || Int(part.hash) == nil {
                        report.failures[Key(source,part)] = Failure(missing:false,message:source.name+" · "+part.file+" · 模拟记录不完整")
                    } else { report.failures[Key(source,part)] = nil }
                    report.checked += 1
                }
                report.next = (first+count)%parts.count
                continue
            }
            guard (try? HotTarget.check(source,in:cat)) != nil, let identity = try? DirectoryIdentity(source.path),
                  let fd = try? identity.openCurrent() else { report.skipped += parts.count; continue }
            defer { close(fd) }
            for i in 0..<count {
                try Task.checkCancellation()
                let part = parts[(first+i)%parts.count]
                var missing = false
                do {
                    let (parent,name) = try ImportSession.openParent(part.file,root:fd)
                    defer { close(parent) }
                    let file = openat(parent,name,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
                    guard file >= 0 else {
                        missing = errno == ENOENT
                        throw CatalogError(missing ? "未找到原件" : "无法打开")
                    }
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
                    report.failures[Key(source,part)] = nil
                } catch {
                    try Task.checkCancellation()
                    report.failures[Key(source,part)] = Failure(missing:missing,message:source.name+" · "+part.file+" · "+error.localizedDescription)
                }
                report.checked += 1
            }
            report.next = (first+count)%parts.count
        }
        return report
    }
}

extension Model {
    var auditKey:String { (demo ? "sample.originalAudit." : "originalAudit.")+cat.current.id.uuidString }
    func startAudit(sample:Bool) {
        guard cat.isMainLibrary, !busy, !importWorking, !auditRunning else { return }
        let context = cat, root = store.root, prior = auditReport
        let offset = sample ? defaults.integer(forKey:auditKey+".offset") : nil
        let token = UUID()
        auditToken = token
        auditRunning = true
        auditJob = Task.detached(priority:.background) { [weak self] in
            let report = try? OriginalAudit.run(context,root:root,offset:offset,previous:prior)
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
                if sample { self.track(.audit,.automatic) }
                if sample && report.checked > 0 {
                    self.defaults.set(report.next,forKey:self.auditKey+".offset")
                    self.defaults.set(report.date,forKey:self.auditKey+".last")
                }
                if !report.issues.isEmpty { self.note("原件核对发现 \(report.issues.count) 项异常，请查看存储管理") }
            }
        }
    }
    func checkAuditSchedule() {
        guard cat.isMainLibrary, defaults.bool(forKey:auditKey), !importing, !hotSetupRequired else { return }
        let last = defaults.object(forKey:auditKey+".last") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) >= 86400 { startAudit(sample:true) }
    }
}

// Per-item protection is independent of the daily range and of the number
// of backup rules. An offline index remains evidence from the last check.
struct StorageSafety {
    enum Risk:String,CaseIterable {
        case missing = "原件缺失"
        case backup = "仅在备份"
        case local = "仅在本地"
        case review = "待核实"
    }
    private(set) var total = 0
    private(set) var protected = 0
    private(set) var groups = [Risk:[Asset]]()
    private(set) var findings = [String:String]()
    var risks:[Risk] { Risk.allCases.filter { groups[$0] != nil } }
    var count:Int { total-protected }
    var onlyCopies:Bool { groups[.missing] == nil && groups[.review] == nil }
    var examples:[Asset] { Array(risks.flatMap { (groups[$0] ?? []).prefix(3) }.prefix(3)) }

    init(items:[Asset],audit:OriginalAudit? = nil) {
        for asset in items where asset.deleted == nil {
            total += 1
            let locations = asset.locations.filter { !asset.releasedIDs.contains($0.source.id) }
            let risk:Risk
            if let audit, !audit.failures.isEmpty, let problem = locations.lazy.compactMap({ location in
                location.copy.files.lazy.compactMap { audit.failures[OriginalAudit.Key(location.source,$0)] }.first
            }).first {
                let remaining = asset.verifiedLocations.filter { location in
                    !location.copy.files.contains { audit.failures[OriginalAudit.Key(location.source,$0)] != nil }
                }
                if remaining.count == 1 {
                    risk = (remaining[0].source.remote || remaining[0].source.backupFolder == true) ? .backup : .local
                } else {
                    risk = problem.missing && remaining.isEmpty ? .missing : .review
                }
                findings[asset.id] = remaining.count == 1 ? remaining[0].source.displayName+" · "+problem.message : problem.message
            } else if locations.isEmpty {
                risk = asset.inventoryHits.isEmpty ? .missing : .review
            } else {
                let verified = asset.verifiedLocations
                switch asset.protection(of:verified) {
                case .independent: protected += 1; continue
                case .shared, .unverified: risk = .review
                case .oneVerified, .single: risk = (verified[0].source.remote || verified[0].source.backupFolder == true) ? .backup : .local
                }
            }
            groups[risk,default:[]].append(asset)
        }
    }
}

struct EarlierOriginals {
    let items:[Asset]
    let onMac:Int
    let onDisk:Int
    init(_ assets:[Asset],group:StorageGroup,year:Int) {
        var mac = 0, disk = 0
        items = assets.filter { asset in
            guard group.scope == .recent, asset.deleted == nil, asset.year > 0,
                  !asset.dateDisputed, asset.year <= year-group.years else { return false }
            let sources = asset.locations.map(\.source).filter {
                $0.groupID == group.id && $0.storesOriginals(inSample:asset.sample) && !asset.releasedIDs.contains($0.id)
            }
            if sources.contains(where:{ $0.medium == .mac }) { mac += 1 }
            if sources.contains(where:{ $0.medium == .disk }) { disk += 1 }
            return !sources.isEmpty
        }
        onMac = mac
        onDisk = disk
    }
}
