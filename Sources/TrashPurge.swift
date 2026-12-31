import Foundation
import Darwin

// Legacy catalog input. New deletions never create these records.
struct PurgeRecord:Codable {
    struct Location:Codable {
        var name:String
        var paths:[String]
        var checked:Date?
    }
    let name:String
    let size:Int64
    let year:Int
    let motion:String?
    let date:Date
    var reimported:Date?
    var locations = [String:Location]()
}

// A single packed sequence of SHA-256 digests. No per-deletion metadata.
struct DeletionIndex:Codable {
    var ids = Set<String>()
    init() {}
    init(from decoder:Decoder) throws {
        let data = try decoder.singleValueContainer().decode(Data.self)
        guard data.count % 32 == 0 else { throw CatalogError("删除指纹数据不完整。") }
        let digits = Array("0123456789abcdef".utf8)
        for start in stride(from:0,to:data.count,by:32) {
            var hex = [UInt8]()
            hex.reserveCapacity(64)
            for byte in data[start..<(start+32)] {
                hex.append(digits[Int(byte >> 4)])
                hex.append(digits[Int(byte & 15)])
            }
            ids.insert(String(decoding:hex,as:UTF8.self))
        }
    }
    func encode(to encoder:Encoder) throws {
        var data = Data(capacity:ids.count*32)
        for id in ids.sorted() {
            guard id.utf8.count == 64 else { throw CatalogError("删除指纹长度无效。") }
            var high:UInt8?
            for digit in id.utf8 {
                let value:UInt8
                switch digit {
                case 48...57: value = digit-48
                case 97...102: value = digit-87
                case 65...70: value = digit-55
                default: throw CatalogError("删除指纹无效。")
                }
                if let previous = high { data.append(previous << 4 | value); high = nil }
                else { high = value }
            }
        }
        var container = encoder.singleValueContainer()
        try container.encode(data)
    }
}

struct CleanupItem:Codable {
    struct Location:Codable {
        var name:String
        var paths:[String]
        var apple:Bool
        var uncertain:Bool = false
        var missing:Bool = false
    }
    var name:String
    var locations = [String:Location]()
}

extension AssetLibrary {
    mutating func migrateDeletions(demo:Bool) {
        for (id,record) in purgeHistory ?? [:] where record.reimported == nil {
            rememberDeletion(id,motion:record.motion,demo:demo)
            var item = CleanupItem(name:record.name)
            for (key,location) in record.locations where location.checked == nil && !location.paths.isEmpty {
                let apple = sources.contains { $0.id == key && $0.isApplePhotos }
                item.locations[key] = .init(name:location.name,paths:location.paths,apple:apple)
            }
            if !item.locations.isEmpty {
                if pendingCleanup == nil { pendingCleanup = [:] }
                pendingCleanup?[id] = item
            }
        }
        purgeHistory = nil
        let hidden = suppressedIDs
        for i in sources.indices where sources[i].isApplePhotos {
            sources[i].compactAppleMatches(hidden)
        }
    }

    mutating func rememberDeletion(_ id:String,motion:String?,demo:Bool) {
        if demo {
            if removedSamples == nil { removedSamples = [] }
            removedSamples?.insert(id)
        } else {
            if deletedHashes == nil { deletedHashes = DeletionIndex() }
            deletedHashes?.ids.insert(id)
            if let motion { deletedHashes?.ids.insert(motion) }
        }
    }

    mutating func recordReimports(_ rows:[ImportRow]) {
        for row in rows where row.previouslyDeleted {
            for part in row.incoming.files {
                deletedHashes?.ids.remove(part.hash)
                removedSamples?.remove(part.hash)
                pendingCleanup?[part.hash] = nil
            }
        }
        if deletedHashes?.ids.isEmpty == true { deletedHashes = nil }
        if pendingCleanup?.isEmpty == true { pendingCleanup = nil }
    }

    var suppressedIDs:Set<String> { deletedHashes?.ids ?? removedSamples ?? [] }
    var suppressedPreviews:Set<String> { suppressedIDs }

    mutating func resolveCleanup(_ sourceID:String,for id:String) {
        pendingCleanup?[id]?.locations[sourceID] = nil
        if pendingCleanup?[id]?.locations.isEmpty == true { pendingCleanup?[id] = nil }
        if pendingCleanup?.isEmpty == true { pendingCleanup = nil }
    }

    // Create tasks only from positive evidence at purge time. A later scan
    // can update an open location, never recreate a dismissed reminder.
    func cleanupItems(_ items:[Asset]) -> [String:CleanupItem] {
        var records = [String:CleanupItem]()
        var names = [InventoryIndex.Key:Set<String>](), hashes = [String:Set<String>]()
        for item in items {
            records[item.id] = CleanupItem(name:item.name)
            for file in item.files where file.ext != "XMP" {
                names[.init(name:file.name.lowercased(),size:file.size),default:[]].insert(item.id)
                hashes[file.hash,default:[]].insert(item.id)
            }
        }
        for source in sources where !source.isManagedOriginals {
            var found = [String:Set<String>]()
            var verified = Set<String>()
            for copy in source.copies {
                let matches = Set(copy.files.flatMap { hashes[$0.hash] ?? [] })
                for id in matches {
                    found[id,default:[]].formUnion(copy.files.map { source.isApplePhotos ? $0.name : $0.file })
                    verified.insert(id)
                }
            }
            func check(_ inventory:Inventory) {
                for entry in inventory.files {
                    let key = InventoryIndex.Key(name:(entry.path as NSString).lastPathComponent.lowercased(),size:entry.size)
                    let matches = entry.sha256.map { hashes[$0.lowercased()] ?? [] } ?? names[key] ?? []
                    for id in matches {
                        found[id,default:[]].insert(entry.path)
                        if entry.sha256 != nil { verified.insert(id) }
                    }
                }
            }
            if let listing = source.inventory { check(listing) }
            for run in source.annualChecks?.values ?? [:].values {
                if let receipt = run.currentReceipt { check(receipt) }
            }
            for (id,paths) in found {
                records[id]?.locations[source.id] = .init(name:source.name,paths:paths.sorted(),
                    apple:source.isApplePhotos,uncertain:!verified.contains(id))
            }
        }
        return records.filter { !$0.value.locations.isEmpty }
    }

    mutating func refreshPurgeLocations(_ inputs:[Source]) {
        guard var records = pendingCleanup else { return }
        for source in inputs where !source.isManagedOriginals {
            let ids = Set(records.compactMap { $0.value.locations[source.id] == nil ? nil : $0.key })
            guard !ids.isEmpty else { continue }
            var paths = [String:Set<String>]()
            for copy in source.copies where ids.contains(copy.id) {
                paths[copy.id,default:[]].formUnion(copy.files.map { source.isApplePhotos ? $0.name : $0.file })
            }
            // Only a successful refresh of the same Photos library is
            // authoritative. A backup listing can only report a missing copy.
            let listings = [source.inventory].compactMap { $0 } + (source.annualChecks ?? [:]).values.compactMap(\.currentReceipt)
            var listed = Set<String>()
            for listing in listings {
                for entry in listing.files {
                    if let hash = entry.sha256?.lowercased(), ids.contains(hash) {
                        paths[hash,default:[]].insert(entry.path)
                    } else if entry.sha256 == nil { listed.insert(entry.path) }
                }
            }
            for id in ids {
                guard var location = records[id]?.locations[source.id] else { continue }
                location.name = source.name
                if let hits = paths[id] {
                    location.paths = hits.sorted()
                    location.uncertain = false
                    location.missing = false
                } else if source.isApplePhotos {
                    records[id]?.locations[source.id] = nil
                    if records[id]?.locations.isEmpty == true { records[id] = nil }
                    continue
                } else if source.connected || !listings.isEmpty {
                    location.missing = listed.isDisjoint(with:location.paths)
                }
                records[id]?.locations[source.id] = location
            }
        }
        pendingCleanup = records.isEmpty ? nil : records
    }

    mutating func forgetMetadata(_ gone:Set<String>) {
        guard !gone.isEmpty else { return }
        versionDecisions?.removeAll { gone.contains($0.source) || gone.contains($0.variant) }
        captureEdits = captureEdits?.filter { !gone.contains($0.key) }
        lastCaptureEdit = lastCaptureEdit?.filter { !gone.contains($0.key) }
        favorites.subtract(gone)
        clearedFavorites?.subtract(gone)
        clearedCategories?.subtract(gone)
        clearedDates?.subtract(gone)
        restoredRevisions = restoredRevisions?.filter { !gone.contains($0.key) }
        annualArchiveIDs?.subtract(gone)
        ignoredCleanup = ignoredCleanup?.compactMapValues { ids in
            let kept = ids.subtracting(gone)
            return kept.isEmpty ? nil : kept
        }
        unstarredApplePhotos?.subtract(gone)
        phoneHistory.subtract(gone)
        for id in gone {
            deleted[id] = nil
            releasedMedia[id] = nil
            originInfo[id] = nil
            imageCategories?[id] = nil
            yearOverrides?[id] = nil
            migratedPhotoDays?[id] = nil
        }
        mediaProjects = mediaProjects?.map { project in
            var cleaned = project
            cleaned.archiveIDs?.subtract(gone)
            cleaned.members.subtract(gone)
            cleaned.excluded.subtract(gone)
            cleaned.exports = project.exports?.compactMap { record in
                var kept = record
                kept.completed.removeAll { gone.contains($0.id) }
                kept.remaining.removeAll { gone.contains($0) }
                return kept.completed.isEmpty && kept.remaining.isEmpty ? nil : kept
            }
            return cleaned
        }
    }
}

// Freeze the exact trash selection and physical copies shown in the sheet.
// Inventories and historical filenames never authorize file operations.
struct TrashPlan:Identifiable {
    struct Target:Identifiable {
        let source:Source
        let files:[Component]
        var id:String { source.id }
        var bytes:Int64 { files.reduce(0) { $0 + $1.size } }
    }
    let id = UUID()
    let catalog:Catalog
    let requested:Set<String>
    let ids:Set<String>
    let pending:[String:CleanupItem]
    var retained:Set<String> { Set(pending.keys) }
    let items:[Asset]
    let targets:[Target]
    let favorites:Int
    var skipped:Int { requested.count - ids.count }
    var bytes:Int64 { targets.reduce(0) { $0 + $1.bytes } }
    var count:Int { targets.reduce(0) { $0 + $1.files.count } }
    var demo:Bool { catalog.demo }

    init(_ selection:Set<String>,in value:Catalog) throws {
        guard value.isMainLibrary, !selection.isEmpty, selection.isSubset(of:value.deleted.keys) else {
            throw CatalogError("只能彻底删除回收站中的素材。")
        }
        try value.validate()
        let items = value.assets().filter { selection.contains($0.id) }
        guard items.count == selection.count else { throw CatalogError("回收站内容已变化，请重新选择。") }
        var accepted = Set<String>()
        var bySource = [String:[Component]]()
        for item in items {
            let copies = item.locations.filter { $0.source.storesOriginals(inSample:value.demo) }
            guard !item.appleControlled, !item.locations.isEmpty, copies.isEmpty || !item.conflict else { continue }
            accepted.insert(item.id)
            for location in copies {
                bySource[location.source.id,default:[]] += location.copy.files
            }
        }
        targets = try value.sources.compactMap { source in
            guard let files = bySource[source.id] else { return nil }
            if !value.demo {
                // Match the unfiltered index too. A withdrawn component,
                // shared path or hidden sibling must never be swept up.
                let paths = Set(files.map { $0.file.lowercased() })
                let raw = source.copies.filter { accepted.contains($0.id) }.flatMap(\.files)
                guard paths.count == files.count, files.count == raw.count, Set(files) == Set(raw),
                      !source.copies.contains(where:{ copy in
                          !accepted.contains(copy.id) && copy.files.contains { paths.contains($0.file.lowercased()) }
                      }) else { throw CatalogError("「\(source.name)」存在共享路径或隐藏组件，请先核对导入记录。") }
            }
            return Target(source:source,files:files)
        }
        catalog = value
        requested = selection
        ids = accepted
        self.items = items.filter { accepted.contains($0.id) }
        var remainder = value.current
        let removing = Set(targets.map(\.id))
        remainder.sources.removeAll { removing.contains($0.id) }
        pending = remainder.cleanupItems(self.items)
        favorites = items.filter { accepted.contains($0.id) && $0.favorite }.count
    }

    func matches(_ current:Catalog) -> Bool {
        current.workspaceID == catalog.workspaceID && current.demo == demo &&
        current.current.id == catalog.current.id && current.current.revision == catalog.current.revision &&
        requested.allSatisfy { current.deleted[$0] == catalog.deleted[$0] }
    }

    func result() throws -> Catalog {
        guard !ids.isEmpty else { throw CatalogError("没有可清理的素材。") }
        var next = catalog
        var library = catalog.current
        for i in library.sources.indices {
            var source = library.sources[i]
            if targets.contains(where:{ $0.id == source.id }) {
                let removed = Set(source.copies.filter { ids.contains($0.id) }.flatMap { $0.files.map(ImportFile.init) })
                source.copies.removeAll { ids.contains($0.id) }
                source.batches = source.batches?.compactMap { batch in
                    var updated = batch
                    updated.files.removeAll { removed.contains($0) }
                    return updated.files.isEmpty ? nil : updated
                }
            }
            source.compactAppleMatches(ids)
            source.previousCopies?.removeAll { ids.contains($0.id) }
            library.sources[i] = source
        }
        for item in items {
            library.rememberDeletion(item.id,motion:item.kind == .live ? item.motionHash : nil,demo:demo)
        }
        if !pending.isEmpty {
            library.pendingCleanup = (library.pendingCleanup ?? [:]).merging(pending) { _,new in new }
        }
        library.forgetMetadata(ids)
        next.libraries[next.activeIndex] = library
        try next.validate()
        return next
    }

    func cleanPreviews(in cache:URL,after next:Catalog) -> Bool {
        next.cleanUnusedPreviews(Set(items.flatMap { $0.files.map(\.hash) }),in:cache)
    }

    // Verify every selected file before moving even the first one. Do not
    // keep one descriptor per file open for large selections.
    func stage(in support:URL) throws -> TrashStage {
        guard !demo, !targets.isEmpty else { throw CatalogError("演示库不能删除磁盘文件。") }
        var checked = [(Source,DirectoryIdentity,[(Component,MigrationStamp)])]()
        let mounts = PreviewMounts()
        for target in targets {
            let source = target.source
            guard source.isAppOriginals(in:support) ||
                    (source.managedLocation == .package && !DirectoryIdentity.overlaps(source.path,support.path))
            else { throw CatalogError("原件库位置不匹配。") }
            do { try HotTarget.check(source,in:catalog) }
            catch { throw CatalogError("请核对「\(source.name)」并连接原硬盘。\n"+error.localizedDescription) }
            let root = try DirectoryIdentity(source.path)
            guard try LocalImport.medium(at:root.path) == source.medium else { throw CatalogError("原件库介质类型已变化。") }
            let fd = try root.openCurrent()
            defer { close(fd) }
            let stamps = try target.files.map { part -> (Component,MigrationStamp) in
                try Task.checkCancellation()
                let failure = CatalogError("「\(part.name)」已变化或不可安全访问，请重新核对「\(source.name)」。")
                guard part.ext == (part.file as NSString).pathExtension.uppercased(),
                      ScannerEngine.images.contains(part.ext) || ScannerEngine.movies.contains(part.ext) || part.ext == "XMP",
                      !part.file.split(separator:"/").contains(where:{ $0.hasPrefix(".") }),
                      let info = mounts.regularFile(root.path+"/"+part.file), info.st_dev == root.device,
                      info.st_nlink == 1, info.st_size == part.size else { throw failure }
                let stamp = try MigrationStamp(info)
                let (parent,name) = try ImportSession.openParent(part.file,root:fd)
                defer { close(parent) }
                let file = openat(parent,name,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
                guard file >= 0 else { throw failure }
                let handle = FileHandle(fileDescriptor:file,closeOnDealloc:true)
                defer { try? handle.close() }
                guard try MigrationStamp(file) == stamp else { throw failure }
                try ImportSession.verifyContents(handle,expected:part)
                guard try MigrationStamp(file) == stamp else { throw failure }
                return (part,stamp)
            }
            checked.append((source,root,stamps))
        }
        let stage = TrashStage()
        do {
            for (source,root,entries) in checked {
                try Task.checkCancellation()
                try HotTarget.check(source,in:catalog)
                try stage.move(entries,from:root)
            }
            for (source,root,_) in checked {
                try HotTarget.check(source,in:catalog)
                close(try root.openCurrent())
            }
            try Task.checkCancellation()
            return stage
        } catch {
            try stage.finish(delete:false)
            throw error
        }
    }
}

extension Catalog {
    func cleanUnusedPreviews(_ candidates:Set<String>,in cache:URL) -> Bool {
        guard !candidates.isEmpty, !demo, PreviewMounts().localWorkDirectory(cache.path) else { return candidates.isEmpty }
        var unused = candidates
        var pending = Set<String>()
        for lib in libraries {
            if let tasks = lib.pendingCleanup { pending.formUnion(tasks.keys) }
            let hidden = lib.suppressedIDs
            var sources = lib.sources
            if let prior = lib.lastWithdrawal { sources.append(contentsOf:prior.members.map(\.source)) }
            for source in sources {
                for copy in source.copies + (source.previousCopies ?? []) {
                    if !source.isManagedOriginals && hidden.contains(copy.id) { continue }
                    unused.subtract(copy.files.map(\.hash))
                }
            }
        }
        let fd = open(cache.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var complete = true
        for hash in unused where hash.count == 64 && hash.allSatisfy(\.isHexDigit) {
            for ext in [".jpg",".mp4"] where ext != ".jpg" || !pending.contains(hash) {
                if unlinkat(fd,hash+ext,0) != 0 && errno != ENOENT { complete = false }
            }
        }
        return complete
    }
}

extension Model {
    func resolveCleanup(_ source:String,for hash:String) {
        guard section == .trash, !busy, !importWorking,
              cat.current.pendingCleanup?[hash]?.locations[source] != nil else { return }
        var next = cat
        next.libraries[next.activeIndex].resolveCleanup(source,for:hash)
        perform { try commit(next) }
    }
    func reviewTrash(_ ids:Set<String>) {
        guard !busy, !importWorking, section == .trash, panel == nil, trashPlan == nil,
              !ids.isEmpty, ids.isSubset(of:visible.map(\.id)) else { return }
        perform { trashPlan = try TrashPlan(ids,in:cat) }
    }

    func confirmPurge(_ plan:TrashPlan) {
        guard trashPlan?.id == plan.id, !plan.ids.isEmpty else { return }
        trashPlan = nil
        guard !busy, !importWorking, section == .trash, panel == nil, plan.matches(cat),
              plan.requested.isSubset(of:visible.map(\.id)) else { note("回收站已变化，请重新选择"); return }
        if demo {
            perform {
                try commit(plan.result())
                selected = nil
                note("已模拟彻底删除 \(plan.ids.count) 项，未触及磁盘原件")
            }
            return
        }
        purging = true
        progress = "正在核对 \(plan.count) 个文件…"
        let support = store.root, cache = store.cache
        job = Task.detached(priority:.userInitiated) { [self] in
            do {
                let next = try plan.result()
                let staged = plan.targets.isEmpty ? TrashStage() : try plan.stage(in:support)
                do {
                    try await MainActor.run {
                        try Task.checkCancellation()
                        guard plan.matches(cat), section == .trash,
                              let saved = try store.load(false), plan.matches(saved) else {
                            throw CatalogError("图库已变化，请重新选择。")
                        }
                        progress = "正在彻底删除…"
                        job = nil
                        try commit(next)
                        selected = nil
                        dismissImportNotice()
                    }
                } catch {
                    try staged.finish(delete:false)
                    throw error
                }
                let cleaned = plan.cleanPreviews(in:cache,after:next)
                let indexClean = await PhotoAnalyzer.shared.remove(plan.ids,from:next,root:support)
                try staged.finish(delete:true)
                await MainActor.run {
                    purging = false
                    progress = ""
                    var summary = plan.count == 0 ? "已从在册移除，其他位置的文件已保留" : "已删除 \(plan.count) 个原件文件，共 \(sizeText(plan.bytes))"
                    if !plan.pending.isEmpty { summary += "，\(plan.pending.count) 项待清理" }
                    note(cleaned && indexClean ? summary : "已删除，部分本机缓存未能清理")
                }
            } catch {
                await MainActor.run {
                    purging = false
                    progress = ""
                    job = nil
                    if error is CancellationError { note("已取消，原件已保留") }
                    else { perform { throw error } }
                }
            }
        }
    }
}

// One private staging directory per volume. Only unlink names successfully
// staged by this transaction, and only after the catalog save succeeded.
final class TrashStage {
    private final class Folder {
        let name = ".kept-delete-"+UUID().uuidString
        let root:FileHandle
        let directory:FileHandle
        let path:String
        let manifest = "original-paths.json"
        var wroteManifest = false
        var moved = [(file:String,temp:String,stamp:MigrationStamp)]()
        init(_ identity:DirectoryIdentity) throws {
            path = identity.path+"/"+name
            let fd = try identity.openCurrent()
            root = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            let failure = CatalogError("无法安全暂存原件，请检查磁盘写入权限。")
            guard mkdirat(fd,name,0o700) == 0 else { throw failure }
            let stage = openat(fd,name,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard stage >= 0 else { unlinkat(fd,name,AT_REMOVEDIR); throw failure }
            directory = FileHandle(fileDescriptor:stage,closeOnDealloc:true)
        }
    }
    private var folders = [Folder]()
    fileprivate func move(_ entries:[(Component,MigrationStamp)],from root:DirectoryIdentity) throws {
        let folder = try Folder(root)
        folders.append(folder)
        let stage = folder.directory.fileDescriptor
        // Keep the original names recoverable if the disk is unplugged or
        // the process is interrupted before rollback can run.
        let names = Dictionary(uniqueKeysWithValues:entries.enumerated().map {
            (String($0.offset)+"."+$0.element.0.ext,$0.element.0.file)
        })
        let fd = openat(stage,folder.manifest,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,0o600)
        guard fd >= 0 else { throw CatalogError("无法暂存原件路径，请检查磁盘空间。") }
        folder.wroteManifest = true
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        try handle.write(contentsOf:JSONEncoder().encode(names))
        try handle.synchronize()
        try handle.close()
        for (part,stamp) in entries {
            try Task.checkCancellation()
            let (parent,name) = try ImportSession.openParent(part.file,root:folder.root.fileDescriptor)
            defer { close(parent) }
            let temp = "\(folder.moved.count)."+part.ext
            let failure = CatalogError("无法安全移除「\(name)」，请核对文件或磁盘格式。")
            guard try MigrationStamp(parent,name) == stamp,
                  renameatx_np(parent,name,stage,temp,UInt32(RENAME_EXCL)) == 0 else { throw failure }
            folder.moved.append((part.file,temp,stamp))
            guard try MigrationStamp(stage,temp).sameFile(as:stamp) else { throw failure }
        }
    }
    func finish(delete:Bool) throws {
        var failed = [String]()
        for folder in folders {
            let root = folder.root.fileDescriptor, stage = folder.directory.fileDescriptor
            var complete = true
            for entry in folder.moved.reversed() {
                if delete {
                    guard let now = try? MigrationStamp(stage,entry.temp), now.sameFile(as:entry.stamp),
                          unlinkat(stage,entry.temp,0) == 0 else { complete = false; continue }
                } else {
                    guard let (parent,name) = try? ImportSession.openParent(entry.file,root:root) else { complete = false; continue }
                    defer { close(parent) }
                    if renameatx_np(stage,entry.temp,parent,name,UInt32(RENAME_EXCL)) != 0 { complete = false }
                }
            }
            if complete {
                if folder.wroteManifest { unlinkat(stage,folder.manifest,0) }
                unlinkat(root,folder.name,AT_REMOVEDIR)
            }
            else { failed.append(folder.path) }
        }
        folders.removeAll()
        if !failed.isEmpty {
            let detail = delete ? "图库已更新，部分文件未能清理，空间可能未完全释放。" : "部分文件无法移回原路径。"
            throw CatalogError(detail+"请在访达检查暂存目录\n"+failed.joined(separator:"\n"))
        }
    }
}
