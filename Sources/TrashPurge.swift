import Foundation
import Darwin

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
    var pending:Bool { reimported == nil && locations.values.contains { $0.checked == nil } }
}

extension AssetLibrary {
    mutating func recordReimports(_ rows:[ImportRow]) {
        guard purgeHistory != nil else { return }
        let date = Date()
        for row in rows where row.previousDeletion != nil {
            for part in row.incoming.files where purgeHistory?[part.hash] != nil {
                purgeHistory?[part.hash]?.reimported = date
                removedSamples?.remove(part.hash)
            }
        }
    }
    var suppressedIDs:Set<String> {
        Set((purgeHistory ?? [:]).compactMap { $0.value.reimported == nil ? $0.key : nil })
    }
    var suppressedPreviews:Set<String> {
        var keys = suppressedIDs
        for record in (purgeHistory ?? [:]).values where record.reimported == nil {
            if let motion = record.motion { keys.insert(motion) }
        }
        return keys
    }

    // A listing can suggest a path, never prove that a remote file was
    // removed. Preserve the last known paths across missing/offline scans.
    mutating func refreshPurgeLocations(_ inputs:[Source],only ids:Set<String>? = nil) {
        guard var records = purgeHistory, !records.isEmpty else { return }
        let keys = ids ?? suppressedIDs
        guard !keys.isEmpty else { return }
        var names = [InventoryIndex.Key:[String]](), hashes = [String:[String]]()
        for id in keys {
            guard let record = records[id], record.reimported == nil else { continue }
            names[.init(name:record.name.lowercased(),size:record.size),default:[]].append(id)
            hashes[id,default:[]].append(id)
            if let motion = record.motion { hashes[motion,default:[]].append(id) }
        }
        for source in inputs where !source.isManagedOriginals {
            var found = [String:Set<String>]()
            var dates = [String:Date]()
            func add(_ id:String,_ path:String,_ date:Date) {
                found[id,default:[]].insert(path)
                dates[id] = max(date,dates[id] ?? .distantPast)
            }
            for copy in source.copies {
                if keys.contains(copy.id) {
                    for file in copy.files { add(copy.id,file.file,source.scanned) }
                } else {
                    for file in copy.files {
                        for id in hashes[file.hash] ?? [] { add(id,file.file,source.scanned) }
                    }
                }
            }
            func check(_ inventory:Inventory) {
                for entry in inventory.files {
                    let key = InventoryIndex.Key(name:(entry.path as NSString).lastPathComponent.lowercased(),size:entry.size)
                    let matches = entry.sha256.map { hashes[$0.lowercased()] ?? [] } ?? names[key] ?? []
                    for id in matches { add(id,entry.path,inventory.date) }
                }
            }
            if let listing = source.inventory { check(listing) }
            for run in source.annualChecks?.values ?? [:].values {
                if let receipt = run.currentReceipt { check(receipt) }
            }
            let medium = source.medium ?? groups.first(where:{ $0.id == source.groupID })?.medium
            let remote = source.remote || medium == .network || medium == .cloud || medium == .phone
            for id in keys {
                guard let record = records[id], record.reimported == nil else { continue }
                let previous = record.locations[source.id]
                guard remote || found[id] != nil || previous != nil else { continue }
                let paths = (found[id] ?? []).sorted()
                var checked = previous?.checked
                if let observed = dates[id], observed > (checked ?? .distantPast) { checked = nil }
                records[id]?.locations[source.id] = .init(name:source.name,
                    paths:paths.isEmpty ? previous?.paths ?? [] : paths,checked:checked)
            }
        }
        purgeHistory = records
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
    let retained:Set<String>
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
        var accepted = Set<String>(), others = Set<String>()
        var bySource = [String:[Component]]()
        for item in items {
            let copies = item.locations.filter { value.demo ? !$0.source.remote : $0.source.isManagedOriginals }
            guard !item.locations.isEmpty, value.demo || copies.isEmpty || !item.conflict else { continue }
            accepted.insert(item.id)
            if copies.count < item.locations.count { others.insert(item.id) }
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
        retained = others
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
            source.previousCopies?.removeAll { ids.contains($0.id) }
            library.sources[i] = source
        }
        let gone = ids
        let date = Date()
        if library.purgeHistory == nil { library.purgeHistory = [:] }
        for item in items {
            let main = item.files[0]
            library.purgeHistory?[item.id] = PurgeRecord(name:main.name,size:main.size,year:item.year,
                motion:item.kind == .live ? item.motionHash : nil,date:date)
        }
        library.refreshPurgeLocations(library.sources,only:gone)
        if demo { library.removedSamples = (library.removedSamples ?? []).union(gone) }
        library.favorites.subtract(gone)
        library.unstarredApplePhotos?.subtract(gone)
        library.phoneHistory.subtract(gone)
        for id in gone {
            library.deleted[id] = nil
            library.releasedMedia[id] = nil
            library.originInfo[id] = nil
            library.imageCategories?[id] = nil
            library.yearOverrides?[id] = nil
            library.projectEdits?[id] = nil
        }
        library.mediaProjects = library.mediaProjects?.map { project in
            var cleaned = project
            cleaned.members.subtract(gone)
            cleaned.excluded.subtract(gone)
            return cleaned
        }
        next.libraries[next.activeIndex] = library
        try next.validate()
        return next
    }

    func cleanPreviews(in cache:URL,after next:Catalog) -> Bool {
        guard !demo, PreviewMounts().localWorkDirectory(cache.path) else { return false }
        var unused = Set(items.flatMap { $0.files.map(\.hash) })
        for lib in next.libraries {
            var sources = lib.sources
            if let prior = lib.lastWithdrawal { sources.append(prior.source) }
            for source in sources {
                for copy in source.copies + (source.previousCopies ?? []) {
                    if lib.id == catalog.current.id && ids.contains(copy.id) { continue }
                    unused.subtract(copy.files.map(\.hash))
                }
            }
        }
        let fd = open(cache.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var complete = true
        for hash in unused where hash.count == 64 && hash.allSatisfy(\.isHexDigit) {
            for ext in [".jpg",".mp4"] {
                if unlinkat(fd,hash+ext,0) != 0 && errno != ENOENT { complete = false }
            }
        }
        return complete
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

extension Model {
    func checkPurgeLocation(_ source:String,for hash:String) {
        guard section == .trash, !busy, !importWorking,
              let record = cat.current.purgeHistory?[hash], record.reimported == nil,
              let location = record.locations[source] else { return }
        var next = cat
        next.libraries[next.activeIndex].purgeHistory?[hash]?.locations[source]?.checked = location.checked == nil ? Date() : nil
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
                    let summary = plan.count == 0 ? "已清理本机预览，其他位置的文件已保留" : "已删除 \(plan.count) 个原件文件，共 \(sizeText(plan.bytes))"
                    note(cleaned && indexClean ? summary : "删除已记录，部分本机缓存未能清理")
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
