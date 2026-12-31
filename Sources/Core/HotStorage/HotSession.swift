import Foundation
import Darwin

// A target exists only for the lifetime of one preview. Never trust the last
// "connected" bit or bring a remote volume online for a capacity estimate.
struct HotTarget {
    let source:Source
    let identity:DirectoryIdentity?
    var directory:DirectoryIdentity {
        get throws {
            guard let identity else { throw CatalogError("模拟位置没有可读写的目录。") }
            return identity
        }
    }
    let volume:HotAllocator.Volume
    var id:String { source.id }

    static func space(_ identity:DirectoryIdentity) throws -> (total:Int64,free:Int64) {
        let fd = try identity.openCurrent()
        defer { close(fd) }
        var fs = statfs()
        guard fstatfs(fd,&fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0,
              fs.f_bsize > 0, fs.f_blocks > 0 else { throw CatalogError("无法读取本地磁盘可用空间。") }
        return (Int64(fs.f_blocks)*Int64(fs.f_bsize),Int64(fs.f_bavail)*Int64(fs.f_bsize))
    }
    static func check(_ source:Source,in library:Catalog) throws {
        let mounts = PreviewMounts()
        guard !library.demo, !source.remote, library.acceptsImport(source), mounts.localWorkDirectory(source.path),
              library.canPreviewDisk(source,mounts:mounts) else { throw CatalogError("未接入或卷标识不匹配") }
        if source.managedLocation == .package {
            guard let device = library.device(source.deviceID), device.root == source.path,
                  device.savedDigest != nil, device.volumeID == source.diskUUID, device.volumeID != nil,
                  source.path == (MountedDisk.root(of:source.path) ?? "") + "/" + ManagedLocation.packageName else {
                throw CatalogError("硬盘图库身份不完整，请重新核对。")
            }
        }
        try source.requireDisk()
        try library.checkDisk(at:source.path)
        try LocalImport.validate(source,library:library)
        guard URL(fileURLWithPath:source.path,isDirectory:true).resolvingSymlinksInPath().path == source.path
        else { throw CatalogError("目录发生变化，请重新设置「日常存储」。") }
        try DeviceMetadata.requireIdentity(for:source.path,catalog:library)
    }
}

struct HotDistribution {
    let incoming:[String:[ImportRow]]
    let moves:[String:[ImportRow]]
    let unplaced:[ImportRow]
    let destinations:[UUID:String]
    var moveCount:Int { moves.values.reduce(0){ $0 + $1.count } }
    var moveBytes:Int64 { moves.values.reduce(0){ $0 + Self.bytes($1) } }
    static func bytes(_ rows:[ImportRow]) -> Int64 { rows.reduce(0){ $0 + $1.bytes } }
}

// Reclassify the *same* source rows against all possible destinations. A known
// duplicate or Live Photo anchor takes precedence over finding a convenient disk.
struct HotSession {
    let catalog:Catalog
    let settings:HotSettings
    let input:DirectoryIdentity?
    let targets:[HotTarget]
    let previews:StagedPreviews
    let skipped:[String]
    let recentSince:String
    let plan:ImportPlan
    let choices:[UUID:[String:ImportRow]]
    let candidates:[HotAllocator.Item]
    let transfers:[UUID:[String:ImportRow]]
    var optimizing:Bool { input == nil && plan.input.copies.isEmpty }
    var mac:HotTarget? { targets.first { $0.id == settings.macID } }
    var volumes:[HotAllocator.Volume] { targets.map(\.volume) }

    // Simulated mounts supply the same allocator with an index and capacity,
    // without manufacturing a path, a volume identity or a file handle.
    static func sample(from incoming:Source?,library:Catalog,cache:URL,project:MediaProject? = nil,only:String? = nil) throws -> Self {
        guard library.demo, let settings = library.storagePreferences, incoming?.path.isEmpty != false else {
            throw CatalogError("请重新选择演示来源。")
        }
        var targets = [HotTarget]()
        var skipped = [String]()
        for id in settings.memberIDs where only == nil || only == id {
            guard let source = library.sources.first(where:{ $0.id == id }) else { continue }
            guard source.connected else { skipped.append(source.displayName+" · 离线"); continue }
            let mac = id == settings.macID
            let space = StorageCapacity(sampleMac:mac)
            targets.append(HotTarget(source:source,identity:nil,volume:.init(id:id,total:space.total,free:space.free,
                reserve:mac ? settings.reserveBytes : space.total/20)))
        }
        guard !targets.isEmpty, incoming != nil || targets.contains(where:{ $0.id == settings.macID }) else {
            throw CatalogError("请先在存储管理中接入所选设备。")
        }
        let source = incoming ?? Source(name:"将 Mac 原件移至移动硬盘",groupID:.local)
        return Self(catalog:library,settings:settings,input:nil,source:source,targets:targets,
                    previews:try StagedPreviews(cache:cache),skipped:skipped,recentSince:cutoff(settings),project:project)
    }

    private static func cutoff(_ settings:HotSettings) -> String {
        let calendar = Calendar(identifier:.gregorian)
        let recent = calendar.date(byAdding:.month,value:-settings.recentMonths,to:Date()) ?? Date()
        let parts = calendar.dateComponents([.year,.month,.day],from:recent)
        return String(format:"%04d-%02d-%02d",parts.year!,parts.month!,parts.day!)
    }

    static func preview(from incoming:Source?,library:Catalog,cache:URL,project:MediaProject? = nil,only:String? = nil,localInputOnly:Bool = false,
                        progress:@escaping @Sendable (String)->Void) async throws -> HotSession {
        if library.demo { return try sample(from:incoming,library:library,cache:cache,project:project,only:only) }
        guard let settings = library.hotSettings else {
            throw CatalogError("请先在「存储设置」中配置日常存储。")
        }
        let previews = try StagedPreviews(cache:cache)
        let input:DirectoryIdentity?
        var src:Source
        if let incoming, incoming.isApplePhotos {
            guard let registered = library.appleSources.first(where:{ $0.id == incoming.id }),
                  registered.appleLibraryID == incoming.appleLibraryID, registered.diskUUID == incoming.diskUUID,
                  let mounted = registered.mountedPhotos(MountedDisk.list()),
                  !DirectoryIdentity.overlaps(cache.deletingLastPathComponent().path,mounted.path)
            else { throw CatalogError("找不到关联的 Apple 照片图库，请确认图库和硬盘已接入。") }
            progress("正在核对「\(mounted.name)」中的原件…")
            let package = try ApplePackage(mounted)
            input = package.identity
            src = try package.migrationSource(mounted)
            guard !src.copies.isEmpty else { throw CatalogError("没有可迁移的项目，请先同步这个图库。") }
        } else if let incoming {
            let path = incoming.path
            if localInputOnly && !library.canAutoInspect(incoming) { throw ImportAccessRequired() }
            guard !DeviceMetadata.isReservedPath(path), !ManagedLocation.insidePackage(path),
                  !DirectoryIdentity.overlaps(cache.deletingLastPathComponent().path,path),
                  URL(fileURLWithPath:path,isDirectory:true).resolvingSymlinksInPath().path == path
            else { throw CatalogError("请重新选择独立的来源目录。") }
            try incoming.requireDisk()
            try library.checkDisk(at:path)
            try DeviceMetadata.requireIdentity(for:path,catalog:library)
            input = try DirectoryIdentity(path)
            src = try await ScannerEngine.scan(incoming,cache:previews.root,forImport:true,reuseCache:cache,localInputOnly:localInputOnly) { progress("来源 · "+$0) }
            guard !src.copies.isEmpty else { throw CatalogError("来源里没有可识别的素材。") }
            if let input { close(try input.openCurrent()) }
        } else {
            input = nil
            src = Source(name:"将 Mac 原件移至移动硬盘",groupID:.local)
        }
        var targets = [HotTarget]()
        var skipped = [String]()
        for id in settings.memberIDs where only == nil || only == id {
            try Task.checkCancellation()
            guard let source = library.sources.first(where:{ $0.id == id }) else { continue }
            if let input, DirectoryIdentity.overlaps(input.path,source.path) {
                skipped.append(source.displayName+" 与来源重叠，仅作来源")
                continue
            }
            do {
                let support = cache.deletingLastPathComponent()
                guard source.isAppOriginals(in:support) ||
                        (source.managedLocation == .package && !DirectoryIdentity.overlaps(source.path,support.path))
                else { throw CatalogError("图库位置已变，请重新设置「日常存储」。") }
                try HotTarget.check(source,in:library)
                let identity = try DirectoryIdentity(source.path)
                guard !targets.contains(where:{ $0.identity?.device == identity.device }) else {
                    throw CatalogError("与已选位置共用同一卷")
                }
                guard !(input?.device == identity.device && input?.inode == identity.inode) else {
                    throw CatalogError("与来源或管理目录重叠")
                }
                progress("核对 "+source.displayName+" 的文件清单…")
                let scanned = try await ScannerEngine.scan(source,cache:previews.root,forImport:true,reuseCache:cache,reuseLocalIndex:true) {
                    progress(source.displayName+" · "+$0)
                }
                let space = try HotTarget.space(identity)
                let reserve = id == settings.macID ? settings.reserveBytes : space.total / 20
                targets.append(HotTarget(source:scanned,identity:identity,
                        volume:.init(id:id,total:space.total,free:space.free,reserve:reserve)))
            } catch is CancellationError { throw CancellationError() }
              catch { skipped.append(source.displayName+" · "+error.localizedDescription) }
        }
        guard !targets.isEmpty else { throw CatalogError("没有可写入的原件位置。"+skipped.joined(separator:"；")) }
        if input == nil && !targets.contains(where:{ $0.id == settings.macID }) {
            throw CatalogError("Mac 原件库不可用，请检查存储设置。")
        }
        try Task.checkCancellation()
        // Staging the last disk's posters can change the Mac's available space.
        targets = try targets.map { target in
            let space = try HotTarget.space(target.directory)
            return HotTarget(source:target.source,identity:target.identity,
                             volume:.init(id:target.id,total:space.total,free:space.free,reserve:target.volume.reserve))
        }
        progress("正在核对重复项与可迁移的原件…")
        let backup = src.isApplePhotos ? nil : input.flatMap { DeviceMetadata.projectsForImport(at:$0.path,catalog:library,copies:src.catalogView.copies) }
        return HotSession(catalog:library,settings:settings,input:input,source:src,targets:targets,
                          previews:previews,skipped:skipped,recentSince:cutoff(settings),project:project,projectBackup:backup)
    }

    init(catalog:Catalog,settings:HotSettings,input:DirectoryIdentity?,source:Source,targets:[HotTarget],
         previews:StagedPreviews,skipped:[String],recentSince:String,project:MediaProject?,projectBackup:ProjectBackup? = nil) {
        self.catalog = catalog
        self.settings = settings
        self.input = input
        self.targets = targets
        self.previews = previews
        self.skipped = skipped
        self.recentSince = recentSince
        let options = targets.map { ImportPlan(input:source,destination:$0.source,library:catalog,project:project,projectBackup:projectBackup) }
        var choices = [UUID:[String:ImportRow]]()
        var rows = [ImportRow]()
        // A disconnected or explicitly unselected managed disk still owns
        // its indexed copies. Do not create a second original automatically.
        let scannedIDs = Set(targets.map(\.id))
        var otherManaged = Set<String>()
        for location in catalog.sources where location.storesOriginals(inSample:catalog.demo) && !scannedIDs.contains(location.id) {
            for copy in location.copies {
                for part in copy.files where part.ext != "XMP" { otherManaged.insert(part.hash) }
            }
        }
        for i in options[0].rows.indices {
            let variants = options.map { $0.rows[i] }
            let anchor = variants.first { $0.anchor != nil && $0.allowed }
            let blocked = variants.first { $0.kind == .removed } ?? variants.first { $0.kind == .duplicate }
            let particular = variants.first { $0.anchor != nil && !$0.allowed }
            let restore = variants.first { $0.kind == .restore }
            let sample = blocked ?? restore ?? anchor ?? particular ?? variants.first(where:\.allowed) ?? variants[0]
            // Check only new physical writes. A restore or supplement that
            // reuses an existing primary file does not duplicate that primary.
            if sample.writes.contains(where:{ $0.part.ext != "XMP" && otherManaged.contains($0.part.hash) }) {
                rows.append(ImportRow(incoming:sample.incoming,kind:.review,detail:"其他设备已记录此原件，请接入对应设备并重新检查。"))
                continue
            }
            rows.append(sample)
            guard sample.allowed else { continue }
            for (target,var row) in zip(targets,variants) where row.allowed && row.kind == sample.kind {
                // A supplement belongs with the exact original shown in the inspector.
                if sample.anchor != nil || row.anchor != nil {
                    guard row.id == sample.id else { continue }
                }
                row.id = sample.id
                choices[sample.id,default:[:]][target.id] = row
            }
        }
        self.choices = choices
        self.plan = ImportPlan(input:source,destination:targets[0].source,rows:rows,project:project,projectBackup:projectBackup)
        if source.isApplePhotos {
            // Copy only the selected originals. No rebalancing of unrelated files.
            candidates = []
            transfers = [:]
            return
        }
        let movement = Self.movable(catalog,targets:targets,macID:settings.macID,cutoff:recentSince,choices:choices,unscanned:otherManaged)
        candidates = movement.items
        transfers = movement.options
    }

    func selecting(_ project:MediaProject?) -> HotSession {
        HotSession(catalog:catalog,settings:settings,input:input,source:plan.input,targets:targets,
                   previews:previews,skipped:skipped,recentSince:recentSince,project:project,projectBackup:plan.projectBackup)
    }

    func distribute(_ ids:Set<UUID>,balance:Bool) -> HotDistribution {
        let chosen = plan.rows.filter { ids.contains($0.id) && $0.allowed }
        let pinned = Set(chosen.compactMap { $0.anchor?.id })
        let eligible = candidates.filter { item in
            guard !pinned.isEmpty, let copy = transfers[item.id]?.values.first?.incoming else { return true }
            return !pinned.contains(copy.id)
        }
        let result:HotAllocator.Plan
        if optimizing {
            result = HotAllocator.optimize(macID:settings.macID,volumes:volumes,residents:eligible,recentSince:recentSince)
        } else {
            let years = catalog.current.yearOverrides ?? [:]
            let incoming = chosen.filter { $0.kind != .restore }.map { row -> HotAllocator.Item in
                let day = years[row.incoming.id].map(String.init) ?? row.incoming.day
                return .init(id:row.id,day:day,bytes:row.bytes,allowed:targets.compactMap { choices[row.id]?[$0.id] == nil ? nil : $0.id })
            }
            result = HotAllocator.allocate(macID:settings.macID,volumes:volumes,incoming:incoming,
                                           residents:eligible,recentSince:recentSince,balance:balance)
        }
        var additions = [String:[ImportRow]](), moves = [String:[ImportRow]](), unplaced = [ImportRow]()
        var destinations = result.incoming
        for row in chosen {
            // A restored asset already has a verified physical location. It
            // consumes no disk space and must never move to another target.
            if row.kind == .restore, let target = choices[row.id], target.count == 1, let pair = target.first {
                additions[pair.key,default:[]].append(pair.value)
                destinations[row.id] = pair.key
            } else if let id = result.incoming[row.id], let entry = choices[row.id]?[id] {
                additions[id,default:[]].append(entry)
            } else { unplaced.append(row) }
        }
        if balance && unplaced.isEmpty {
            for item in eligible {
                if let id = result.moves[item.id], let row = transfers[item.id]?[id] {
                    moves[id,default:[]].append(row)
                }
            }
        }
        return HotDistribution(incoming:additions,moves:moves,unplaced:unplaced,destinations:destinations)
    }
}

private extension HotSession {
    // Only files already in the active catalog AND seen unchanged in this scan
    // may leave the Mac. Excluded folders, uncertain dates/pairs, and a project's
    // keep-local flag are stronger than the recency policy.
    static func movable(_ library:Catalog,targets:[HotTarget],macID:String,cutoff:String,
                        choices:[UUID:[String:ImportRow]],unscanned:Set<String>) -> (items:[HotAllocator.Item], options:[UUID:[String:ImportRow]]) {
        guard let mac = targets.first(where:{ $0.id == macID }), targets.count > 1,
              let registered = library.sources.first(where:{ $0.id == macID }), !registered.copies.isEmpty else { return ([],[:]) }
        let others = targets.filter { $0.id != macID }
        let byHash = Dictionary(grouping:mac.source.copies,by:\.id)
        let tracked = Dictionary(grouping:registered.catalogView.copies,by:\.id)
        var occupied = [String:Set<String>]()
        var present = unscanned
        var sidecars = [String:Set<String>]()
        for target in others {
            let files = target.source.copies.flatMap(\.files)
            occupied[target.id] = Set(files.map { $0.stem.lowercased() })
            if let registered = library.sources.first(where:{ $0.id == target.id }) {
                for batch in registered.batches ?? [] where batch.withdrawn {
                    for file in batch.files { occupied[target.id,default:[]].insert((file.file as NSString).deletingPathExtension.lowercased()) }
                }
            }
            present.formUnion(files.lazy.filter { $0.ext != "XMP" }.map(\.hash))
            sidecars[target.id] = Set(files.lazy.filter { $0.ext == "XMP" }.map(\.hash))
        }
        for variants in choices.values {
            for (id,row) in variants where id != macID {
                for add in row.writes { occupied[id,default:[]].insert(add.output.stem.lowercased()) }
            }
        }
        var items = [HotAllocator.Item]()
        var options = [UUID:[String:ImportRow]]()
        for asset in library.assets() {
            guard asset.deleted == nil, !asset.conflict, !asset.dateDisputed, asset.retainedBy == nil,
                  asset.year >= 1900, asset.day < cutoff, let matches = byHash[asset.id], matches.count == 1,
                  let copy = matches.first, !copy.uncertain, copy.missingLivePart == nil,
                  let originals = tracked[asset.id], originals.count == 1,
                  Set(originals[0].files.map(ImportFile.init)) == Set(copy.files.map(ImportFile.init)),
                  Set(copy.files.map(\.hash)) == Set(asset.files.map(\.hash)),
                  copy.files.allSatisfy({ $0.size > 0 && $0.stem == copy.files[0].stem }),
                  Set(copy.files.map(\.ext)).count == copy.files.count,
                  !copy.files.contains(where:{ $0.ext != "XMP" && present.contains($0.hash) }),
                  registered.ruleForFile(copy.primary) == .year else { continue }
            let id = UUID()
            var allowed = [String]()
            for target in others {
                let archive = library.archiveRule(target.source)
                guard let prefix = archive.relativeDirectory(asset.year,project:asset.archiveProject),
                      !copy.files.contains(where:{ $0.ext == "XMP" && sidecars[target.id]?.contains($0.hash) == true }) else { continue }
                let suffix = archive.proposal(copy.files[0],asset:asset)
                let stem = UploadLayout.join(prefix,(suffix as NSString).deletingPathExtension)
                let writes = copy.files.map { Addition(part:$0,relative:stem+"."+($0.file as NSString).pathExtension) }
                guard !occupied[target.id,default:[]].contains(stem.lowercased()),
                      writes.allSatisfy({ target.source.ruleForFile($0.relative) == .year }) else { continue }
                occupied[target.id,default:[]].insert(stem.lowercased())
                options[id,default:[:]][target.id] = ImportRow(id:id,incoming:copy,kind:.fresh,detail:"迁移已有原件",writes:writes)
                allowed.append(target.id)
            }
            if !allowed.isEmpty { items.append(.init(id:id,day:asset.day,bytes:asset.bytes,allowed:allowed)) }
        }
        return (items,options)
    }
}
