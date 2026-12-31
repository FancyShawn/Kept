import Foundation

// A portable subset of a library. File names, mount paths and inventory
// matches alone never identify an item when it comes back into the catalog.
struct ProjectBackup:Codable {
    struct Entry:Codable,Equatable {
        let id:UUID
        let name:String
        let keepLocal:Bool
        let separateFolder:Bool?
        let members:[String]
        let archived:[String]
        let excluded:[String]
    }
    struct Payload:Codable {
        let workspace:UUID
        let library:UUID
        let storage:UUID
        let revision:Int
        let main:Bool
        let sample:Bool
        let projects:[Entry]
        var updatedAt:Int64?
        var states:[String:FolderMetadata.Status]?
    }
    let payload:Payload
    let checksum:String
    // Only populated from files verified in the current scan.
    var folderItems:[String:FolderMetadata.Item] = [:]
    var versions = [String:Int]()
    var inactive:[String:FolderMetadata.Status] { payload.states?.filter { $0.value != .active } ?? [:] }
    enum CodingKeys:String,CodingKey { case payload,checksum }

    init(checked value:Payload) throws {
        payload = value
        checksum = try Self.digest(value)
        try validate(workspace:value.workspace,library:value.library,storage:value.storage,revision:value.revision)
    }

    private static func digest(_ payload:Payload) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        return DeviceMetadata.digest(try encoder.encode(payload))
    }

    init(catalog:Catalog,device:UUID,assets:[Asset]) throws {
        let library = catalog.current
        let linked = library.sources.filter { $0.deviceID == device }
        let locations = Set(linked.map(\.id))
        var available = Set<String>()
        for source in linked {
            if let inventory = source.inventory {
                available.formUnion(inventory.files.compactMap(\.sha256))
            } else {
                available.formUnion(source.catalogView.copies.map(\.id))
            }
        }
        var memberships = [UUID:Set<String>]()
        var covered = Set<String>()
        let suppressed = library.suppressedIDs
        for item in assets where item.deleted == nil && !suppressed.contains(item.id) {
            guard available.contains(item.id) || !item.listedSources.isDisjoint(with:locations) else { continue }
            covered.insert(item.id)
            for project in item.projects { memberships[project.id,default:[]].insert(item.id) }
        }
        let entries = catalog.projects.compactMap { project -> Entry? in
            let ids = memberships[project.id] ?? []
            let excluded = project.excluded.intersection(covered)
            guard !ids.isEmpty || !excluded.isEmpty else { return nil }
            return Entry(id:project.id,name:project.name,keepLocal:project.keepLocal,separateFolder:project.separateFolder,members:ids.sorted(),
                         archived:(project.archiveIDs ?? []).intersection(ids).sorted(),excluded:excluded.sorted())
        }
        var states = [String:FolderMetadata.Status]()
        for source in linked where source.inventory == nil {
            let withdrawn = source.withdrawnFiles
            for copy in source.copies {
                if library.deleted[copy.id] != nil || suppressed.contains(copy.id) { states[copy.id] = .deleted }
                else if available.contains(copy.id) { states[copy.id] = .active }
                else if withdrawn.contains(ImportFile(copy.files[0])) { states[copy.id] = .withdrawn }
                else { states[copy.id] = source.backupHidden?[copy.id] ?? .excluded }
            }
        }
        payload = Payload(workspace:catalog.workspaceID,library:library.id,storage:device,revision:library.revision,
                          main:catalog.isMainLibrary,sample:catalog.demo,projects:entries,updatedAt:FolderMetadata.now,states:states)
        checksum = try Self.digest(payload)
    }

    func validate(workspace:UUID,library:UUID,storage:UUID,revision:Int) throws {
        let value = payload
        let invalid = CatalogError("介质中的相册记录不完整或已变化，未恢复。")
        guard value.workspace == workspace, value.library == library, value.storage == storage,
              value.revision == revision, revision > 0, try Self.digest(value) == checksum else { throw invalid }
        var ids = Set<UUID>(), names = Set<String>(), archived = Set<String>()
        func valid(_ hash:String) -> Bool {
            value.sample ? Int(hash) != nil : hash.utf8.count == 64 && hash.allSatisfy(\.isHexDigit)
        }
        guard value.states?.keys.allSatisfy(valid) != false, (value.updatedAt ?? 1) > 0 else { throw invalid }
        for entry in value.projects {
            let members = Set(entry.members)
            guard ids.insert(entry.id).inserted, Catalog.validateName(entry.name),
                  names.insert(entry.name.lowercased()).inserted, members.count == entry.members.count,
                  members.allSatisfy(valid), entry.excluded.allSatisfy(valid), members.isDisjoint(with:entry.excluded),
                  Set(entry.archived).isSubset(of:members), archived.isDisjoint(with:entry.archived),
                  (entry.archived.isEmpty && entry.separateFolder != true) || ArchiveRule.validProject(entry.name) else { throw invalid }
            archived.formUnion(entry.archived)
        }
    }
}

extension DeviceDocument {
    // Selecting an existing backup on a replacement Mac can recover relationships
    // without adopting any paths, permissions or device bindings from the JSON.
    func projectBackup(for catalog:Catalog,allowReplacement:Bool) -> ProjectBackup? {
        guard catalog.photoLibrary else { return nil }
        let library = catalog.current
        if workspaceId == catalog.workspaceID {
            return libraries.first { $0.libraryId == library.id }?.projectBackup
        }
        guard allowReplacement, !catalog.demo, catalog.isMainLibrary,
              let backup = libraries.first(where:{ $0.projectBackup?.payload.main == true })?.projectBackup,
              !backup.payload.sample else { return nil }
        if let prior = library.projectOrigin {
            guard prior.workspace == workspaceId, prior.library == backup.payload.library else { return nil }
        } else if !catalog.projects.isEmpty { return nil }
        return backup
    }
}

struct ProjectOrigin:Codable {
    let workspace:UUID
    let library:UUID
}

extension Catalog {
    // Materialize derived folder and batch membership. The original folder
    // rules and import operations need not exist at the new location.
    @discardableResult
    mutating func recoverProjects(_ backup:ProjectBackup,matching selection:Set<String>? = nil) throws -> Int {
        let table = backup.payload
        guard photoLibrary, table.sample == demo,
              (table.workspace == workspaceID && table.library == current.id) ||
              (!demo && isMainLibrary && table.main && table.workspace != workspaceID &&
               (current.projectOrigin.map { $0.workspace == table.workspace && $0.library == table.library } ?? projects.isEmpty))
        else { throw CatalogError("相册记录与当前图库不匹配。") }
        var list = projects
        // Local decisions always win.
        var changed = 0
        var homes = Set(list.flatMap { $0.archiveIDs ?? [] })
        let blocked = current.suppressedIDs.union(deleted.keys).union(backup.inactive.keys)
        func allowed(_ id:String) -> Bool {
            !blocked.contains(id) && (selection?.contains(id) ?? true) &&
            (current.restoredRevisions?[id] ?? 0) <= (backup.versions[id] ?? table.revision)
        }
        for entry in table.projects {
            guard current.removedProjectIDs?.contains(entry.id) != true else { continue }
            let members = Set(entry.members.filter(allowed))
            let excluded = Set(entry.excluded.filter(allowed))
            guard !members.isEmpty || !excluded.isEmpty else { continue }
            let index = list.firstIndex { $0.id == entry.id } ?? list.count
            if index == list.count {
                guard !list.contains(where:{ $0.name.lowercased() == entry.name.lowercased() }) else { continue }
                list.append(MediaProject(id:entry.id,name:entry.name,keepLocal:entry.keepLocal,separateFolder:entry.separateFolder))
            }
            let before = list[index]
            list[index].members.formUnion(members.subtracting(before.excluded))
            list[index].excluded.formUnion(excluded.subtracting(before.members))
            let stored = Set(entry.archived).intersection(members).subtracting(before.excluded)
                .subtracting(homes).subtracting(current.annualArchiveIDs ?? [])
            if !stored.isEmpty && ArchiveRule.validProject(before.name) {
                list[index].archiveIDs = (before.archiveIDs ?? []).union(stored)
                homes.formUnion(stored)
            }
            if list[index] != before { changed += 1 }
        }
        var next = self
        var library = current
        for (id,item) in backup.folderItems where allowed(id) {
            if item.favorite && library.clearedFavorites?.contains(id) != true && library.unstarredApplePhotos?.contains(id) != true && library.favorites.insert(id).inserted { changed += 1 }
            if let category = item.category, library.clearedCategories?.contains(id) != true, library.imageCategories?[id] == nil {
                if library.imageCategories == nil { library.imageCategories = [:] }
                library.imageCategories?[id] = category
                changed += 1
            }
            if let stamp = item.correction, stamp.valid, library.clearedDates?.contains(id) != true, library.yearOverrides?[id] == nil, library.captureEdits?[id] == nil {
                if library.captureEdits == nil { library.captureEdits = [:] }
                if library.yearOverrides == nil { library.yearOverrides = [:] }
                library.captureEdits?[id] = stamp
                library.yearOverrides?[id] = Int(stamp.day.prefix(4))
                changed += 1
            }
        }
        guard changed > 0 else { return 0 }
        if table.workspace != workspaceID {
            var revisions = library.restoredRevisions ?? [:]
            for id in Set(table.projects.flatMap { $0.members+$0.excluded }).union(backup.folderItems.keys) where allowed(id) {
                revisions[id] = backup.versions[id] ?? table.revision
            }
            library.restoredRevisions = revisions
        }
        next.libraries[activeIndex] = library
        next.projects = list
        if table.workspace != workspaceID {
            next.libraries[activeIndex].projectOrigin = ProjectOrigin(workspace:table.workspace,library:table.library)
        }
        try next.validate()
        self = next
        return changed
    }
}

extension DeviceMetadata {
    // Look only inside the directory the user selected, never walk ancestors.
    // An unrelated folder or legacy device remains a normal photo source.
    static func projectsForImport(at root:String,catalog:Catalog,copies:[CopyInfo] = []) -> ProjectBackup? {
        FolderMetadata.restore(root:root,copies:copies,catalog:catalog,base:rootBackup(at:root,catalog:catalog))
    }

    static func rootBackup(at root:String,catalog:Catalog) -> ProjectBackup? {
        guard !catalog.demo, catalog.photoLibrary,
              let data = try? read(root:root), let doc = try? DeviceDocument.decode(data),
              let backup = doc.projectBackup(for:catalog,allowReplacement:true),
              !backup.payload.sample else { return nil }
        if let known = catalog.device(doc.storageId), let saved = known.savedDigest {
            guard saved == digest(data) else { return nil }
        }
        return backup
    }

    static func projectRestore(at url:URL,in catalog:Catalog) throws -> ProjectBackup {
        guard !catalog.demo else { throw CatalogError("演示库只读取模拟介质。") }
        let values = try url.resourceValues(forKeys:[.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard values.isSymbolicLink != true else { throw CatalogError("请选择实际的备份目录或文件。") }
        let directory = values.isDirectory == true
        if directory || url.lastPathComponent == FolderMetadata.filename {
            let root = directory ? url.path : url.deletingLastPathComponent().path
            if let backup = FolderMetadata.forKnownItems(root:root,catalog:catalog) { return backup }
        }
        let data:Data
        if directory {
            guard let bytes = try read(root:url.path) else { throw CatalogError("所选位置没有在册的介质记录。") }
            data = bytes
        } else {
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0, size <= 512*1024*1024 else { throw CatalogError("无法读取所选介质记录。") }
            data = try Data(contentsOf:url)
        }
        let document = try DeviceDocument.decode(data)
        guard let backup = document.projectBackup(for:catalog,allowReplacement:true),
              backup.payload.sample == catalog.demo else { throw CatalogError("没有适用于当前图库的相册记录。请核对备份位置和版本。") }
        return backup
    }
}

extension Model {
    func recoverProjectBackup(_ url:URL) {
        guard !busy, !importWorking else { return }
        let original = cat
        progress = "正在恢复相册关系…"
        job = Task {
            defer { progress = ""; job = nil }
            do {
                let (value,count) = try await Task.detached(priority:.userInitiated) {
                    let backup:ProjectBackup
                    if original.demo {
                        guard let data = original.devices.compactMap(\.simulatedMetadata).last,
                              let links = try DeviceDocument.decode(data).projectBackup(for:original,allowReplacement:false)
                        else { throw CatalogError("请先模拟写入一次介质元数据。") }
                        backup = links
                    } else {
                        backup = try DeviceMetadata.projectRestore(at:url,in:original)
                    }
                    var next = original
                    let count = try next.recoverProjects(backup)
                    // Only a deliberately chosen managed package can seed a
                    // replacement workspace. Never trust a JSON path as a mount.
                    if !original.demo, url.lastPathComponent == ManagedLocation.packageName, original.isMainLibrary,
                       original.devices.isEmpty, original.allSources.isEmpty, original.projects.isEmpty,
                       original.current.projectOrigin == nil, backup.payload.main {
                        next.workspaceID = backup.payload.workspace
                        next.libraries[0].id = backup.payload.library
                        next.libraries[0].projectOrigin = nil
                    }
                    try next.validate()
                    return (next,count)
                }.value
                try Task.checkCancellation()
                try checkHotContext(original)
                guard count > 0 || original.workspaceID != value.workspaceID else {
                    note("没有需要补回的相册关系")
                    return
                }
                try store.save(cat)
                try commit(value)
                note("已恢复相册关系，原片接入后自动匹配")
            } catch is CancellationError { note("已取消恢复") }
              catch { perform { throw error } }
        }
    }
}

extension DeviceMetadata {
    // A registered but unwritten location is read-only. Never open a cloud
    // client, start a mount, or create a missing identity during a refresh.
    static func refreshProjects(_ device:StorageDevice,in catalog:Catalog) throws -> StorageDevice? {
        guard device.syncProjects == true, let expected = device.savedDigest,
              catalog.links(device.id).contains(where:{ $0.0.kind == .photos && ($0.1.connected || (!catalog.demo && $0.1.maintainsFolders(in:catalog))) }) else { return nil }
        let prior:Data
        if catalog.demo {
            guard let bytes = device.simulatedMetadata else { return nil }
            prior = bytes
        } else {
            let mounts = PreviewMounts()
            switch device.medium {
            case .mac,.disk:
                guard mounts.localWorkDirectory(device.root) else { return nil }
            case .network:
                guard mounts.entries.contains(where:{ !$0.local && $0.root.hasPrefix("/Volumes/") &&
                    DirectoryIdentity.contains($0.root,device.root) }) else { return nil }
            default: return nil
            }
            try requireIdentity(for:device.root,catalog:catalog)
            guard let bytes = try read(root:device.root) else { return nil }
            prior = bytes
        }
        guard digest(prior) == expected else { throw CatalogError("介质记录已变化，未覆盖。") }
        let previous = try verify(prior,device:device,workspace:catalog.workspaceID)
        let proposed = try DeviceDocument(catalog:catalog,device:device)
        func entries(_ doc:DeviceDocument) -> [UUID:[ProjectBackup.Entry]] {
            Dictionary(uniqueKeysWithValues:doc.libraries.compactMap { lib in
                guard let list = lib.projectBackup?.payload.projects, !list.isEmpty else { return nil }
                return (lib.libraryId,list)
            })
        }
        func states(_ doc:DeviceDocument) -> [UUID:[String:FolderMetadata.Status]] {
            Dictionary(uniqueKeysWithValues:doc.libraries.compactMap { lib in
                guard let states = lib.projectBackup?.payload.states else { return nil }
                return (lib.libraryId,states)
            })
        }
        guard entries(previous) != entries(proposed) || states(previous) != states(proposed) else { return nil }
        return try catalog.demo ? simulateWrite(device.id,catalog:catalog) : write(device.id,catalog:catalog)
    }
}

extension Model {
    // Coalesce edits. Don't interrupt an import or write a stale version of
    // the catalog after switching libraries.
    func scheduleProjectRefresh() {
        projectRefresh?.cancel()
        let workspace = cat.workspaceID, sample = demo
        projectRefresh = Task { [weak self] in
            repeat {
                do { try await Task.sleep(for:.milliseconds(800)) } catch { return }
                guard let self, self.cat.workspaceID == workspace, self.demo == sample else { return }
                if !self.busy && !self.importWorking && !self.backingUp { break }
            } while !Task.isCancelled
            guard let self, !Task.isCancelled else { return }
            self.writingMetadata = true
            defer { self.writingMetadata = false }
            for device in self.cat.devices where device.syncProjects == true {
                let context = self.cat
                do {
                    guard let updated = try await Task.detached(priority:.utility,operation:{
                        try DeviceMetadata.refreshProjects(device,in:context)
                    }).value else { continue }
                    guard self.demo == context.demo, self.cat.workspaceID == workspace,
                          let i = self.cat.devices.firstIndex(where:{ $0.id == updated.id && $0.savedDigest == device.savedDigest }) else { return }
                    var next = self.cat
                    next.devices[i] = updated
                    try self.commit(next,bump:false)
                } catch { self.note("「"+device.name+"」相册记录未更新，请在介质管理中重试。") }
            }
        }
    }
}
