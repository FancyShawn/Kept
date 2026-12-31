import Foundation
import Darwin

// The file is portable with its directory. Nothing in it is used as a path.
struct FolderMetadata:Codable {
    static let filename = ".kept.json"
    static let limit = 64 * 1024 * 1024
    enum Status:String,Codable { case active, withdrawn, deleted, excluded, inactive }
    static var now:Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    struct Part:Codable,Equatable {
        let name:String
        let sha256:String
        let bytes:Int64
        let liveID:String?
    }
    struct Item:Codable,Equatable {
        let files:[Part]
        let active:Bool
        let favorite:Bool
        let category:ImageCategory?
        let captured:CaptureStamp
        let correction:CaptureStamp?
        let tags:[String]
        var status:Status?
        var state:Status { status ?? (active ? .active : .inactive) }
    }
    struct Payload:Codable {
        let format:String
        let workspace:UUID
        let library:UUID
        let main:Bool
        let sample:Bool
        let items:[Item]
        let albums:[ProjectBackup.Entry]
        var revision:Int?
        var updatedAt:Int64?
    }
    let payload:Payload
    let checksum:String
    private static func encode<T:Encodable>(_ value:T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    private static var invalid:CatalogError { CatalogError("文件夹记录已变化或无法核验，未覆盖。") }
    static func decode(_ data:Data) throws -> Payload {
        let doc = try JSONDecoder().decode(Self.self,from:data)
        let p = doc.payload
        let legacy = p.format == "kept-folder-1" && p.revision == nil && p.updatedAt == nil
        guard legacy || (p.format == "kept-folder-2" && (p.revision ?? 0) > 0 && (p.updatedAt ?? 0) > 0),
              try DeviceMetadata.digest(encode(p)) == doc.checksum,
              p.items.allSatisfy({ !$0.files.isEmpty && $0.correction?.valid != false && ($0.state == .active) == $0.active }) else { throw invalid }
        return p
    }

    static func folder(_ copy:CopyInfo) -> String { (copy.primary as NSString).deletingLastPathComponent }
    static func document(_ copies:[CopyInfo],catalog:Catalog,assets:[String:Asset],visible:Set<ImportFile>,
                         photos:[String:PhotoAnalysis],source:Source? = nil,prior:Payload? = nil) throws -> Data {
        let library = catalog.current
        let withdrawn = source?.withdrawnFiles ?? []
        let deleted = library.suppressedIDs.union(library.deleted.keys)
        var members = [UUID:Set<String>](), covered = Set<String>()
        let items = copies.sorted { $0.primary < $1.primary }.map { copy -> Item in
            let asset = visible.contains(ImportFile(copy.files[0])) ? assets[copy.id] : nil
            if let asset {
                covered.insert(asset.id)
                for project in asset.projects { members[project.id,default:[]].insert(asset.id) }
            }
            let files = copy.files.map { Part(name:$0.name,sha256:$0.hash,bytes:$0.size,liveID:$0.liveID) }
            let correction = library.captureEdits?[copy.id] ?? library.yearOverrides?[copy.id].map { CaptureStamp(day:String($0)) }
            let state:Status
            if asset != nil { state = .active }
            else if deleted.contains(copy.id) { state = .deleted }
            else if withdrawn.contains(ImportFile(copy.files[0])) { state = .withdrawn }
            else if let saved = source?.backupHidden?[copy.id] { state = saved }
            else { state = .excluded }
            return Item(files:files,active:asset != nil,favorite:asset?.favorite ?? false,
                        category:asset == nil ? nil : library.imageCategories?[copy.id],
                        captured:CaptureStamp(day:copy.day,clock:copy.captureClock),
                        correction:asset == nil ? nil : correction,tags:asset == nil ? [] : photos[copy.id]?.tags ?? [],status:state)
        }
        let albums = catalog.projects.compactMap { project -> ProjectBackup.Entry? in
            let ids = members[project.id] ?? []
            let excluded = covered.intersection(project.excluded)
            guard !ids.isEmpty || !excluded.isEmpty else { return nil }
            return .init(id:project.id,name:project.name,keepLocal:project.keepLocal,separateFolder:project.separateFolder,
                         members:ids.sorted(),archived:ids.intersection(project.archiveIDs ?? []).sorted(),excluded:excluded.sorted())
        }
        let unchanged = prior?.items == items && prior?.albums == albums && prior?.revision != nil
        let payload = Payload(format:"kept-folder-2",workspace:catalog.workspaceID,library:library.id,
                              main:catalog.isMainLibrary,sample:catalog.demo,items:items,albums:albums,
                              revision:unchanged ? prior?.revision : library.revision,updatedAt:unchanged ? prior?.updatedAt : now)
        return try encode(Self(payload:payload,checksum:DeviceMetadata.digest(encode(payload))))
    }

    static func parent(_ folder:String,root:Int32) throws -> Int32 {
        let path = folder.isEmpty ? filename : folder+"/"+filename
        return try ImportSession.openParent(path,root:root).0
    }
    static func read(_ dir:Int32) throws -> Data? {
        let fd = openat(dir,filename,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw invalid }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_flags & UInt32(SF_DATALESS) == 0, info.st_size > 0, info.st_size <= limit,
              let bytes = try FileHandle(fileDescriptor:fd,closeOnDealloc:false).read(upToCount:Int(info.st_size)+1),
              bytes.count == info.st_size else { throw invalid }
        return bytes
    }

    private static func publish(_ data:Data,prior:Data?,dir:Int32) throws {
        let temp = ".kept-"+UUID().uuidString+".tmp"
        let fd = openat(dir,temp,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,0o600)
        guard fd >= 0 else { throw invalid }
        defer { close(fd); unlinkat(dir,temp,0) }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:false)
        try handle.write(contentsOf:data)
        try handle.synchronize()
        try Task.checkCancellation()
        guard try read(dir) == prior else { throw invalid }
        if prior == nil, try ManagedLocation.needsExclusiveCreate(dir) {
            let target = openat(dir,filename,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,0o600)
            guard target >= 0 else { throw invalid }
            defer { close(target) }
            do {
                let output = FileHandle(fileDescriptor:target,closeOnDealloc:false)
                try output.write(contentsOf:data)
                try output.synchronize()
            } catch { unlinkat(dir,filename,0); throw error }
        } else {
            guard renameatx_np(dir,temp,dir,filename,prior == nil ? UInt32(RENAME_EXCL) : 0) == 0 else { throw invalid }
        }
        guard try read(dir) == data else { throw invalid }
    }

    static func sync(_ source:Source,catalog:Catalog,root:URL,assets:[String:Asset],
                     photos:[String:PhotoAnalysis] = [:],previous:Set<String> = [],only:Set<String>? = nil,grant:BackupGrant? = nil,
                     completed:(String)->Void = { _ in }) throws -> Int {
        guard source.inPlace != true, catalog.photoLibrary, !source.isApplePhotos, source.medium != .phone, source.inventory == nil, source.listingOnly != true else { return 0 }
        let visible = Set(source.catalogView.copies.map { ImportFile($0.files[0]) })
        let groups = Dictionary(grouping:source.copies.filter { only?.contains(folder($0)) ?? true },by:folder)
        if catalog.demo {
            for (path,copies) in groups {
                _ = try decode(document(copies,catalog:catalog,assets:assets,visible:visible,photos:photos))
                completed(path)
            }
            return 0
        }
        let identity:DirectoryIdentity
        if source.isManagedOriginals {
            guard source.isAppOriginals(in:root) || source.managedLocation == .package else { throw invalid }
            try HotTarget.check(source,in:catalog)
            identity = try DirectoryIdentity(source.path)
        } else if source.backupMetadata == true && catalog.device(source.deviceID)?.syncProjects != true {
            guard (source.backupFolder == true || source.medium == .network),
                  source.metadataMounted(in:catalog,mounts:PreviewMounts()),
                  let verified = try grant?.verify(source,catalog:catalog) else { throw invalid }
            identity = verified
        } else {
            guard let device = catalog.device(source.deviceID), device.savedDigest != nil,
                  device.syncProjects == true, DirectoryIdentity.contains(device.root,source.path) else { return 0 }
            let mounts = PreviewMounts()
            switch device.medium {
            case .mac,.disk: guard mounts.localWorkDirectory(source.path) else { return 0 }
            case .network:
                guard mounts.entries.contains(where:{ !$0.local && $0.root.hasPrefix("/Volumes/") &&
                    DirectoryIdentity.contains($0.root,source.path) }) else { return 0 }
            default: return 0
            }
            guard URL(fileURLWithPath:source.path,isDirectory:true).resolvingSymlinksInPath().path == source.path else { throw invalid }
            try DeviceMetadata.checkPath(source.path)
            try DeviceMetadata.requireIdentity(for:source.path,catalog:catalog)
            identity = try DirectoryIdentity(source.path)
        }
        let fd = try identity.openCurrent()
        defer { close(fd) }
        var writes = 0, failed = false
        for path in (only ?? previous.union(groups.keys)).sorted() {
            try Task.checkCancellation()
            do {
                let dir = try parent(path,root:fd)
                defer { close(dir) }
                var info = stat()
                guard fstat(dir,&info) == 0, info.st_dev == identity.device else { throw invalid }
                let prior = try read(dir)
                let existing = try prior.map(decode)
                if let old = existing {
                    guard old.workspace == catalog.workspaceID, old.library == catalog.current.id, !old.sample, (old.revision ?? 0) <= catalog.current.revision else { throw invalid }
                }
                guard let copies = groups[path] else {
                    // A scan may have skipped a directory. Remove our stale
                    // record only when all its former files really are gone.
                    guard let prior, let existing, existing.items.allSatisfy({ item in
                        item.files.allSatisfy { part in
                            !part.name.contains("/") && !part.name.contains("\0") &&
                            fstatat(dir,part.name,&info,AT_SYMLINK_NOFOLLOW) != 0 && errno == ENOENT
                        }
                    }) else { completed(path); continue }
                    guard try read(dir) == prior, unlinkat(dir,filename,0) == 0 else { throw invalid }
                    completed(path)
                    continue
                }
                let data = try document(copies,catalog:catalog,assets:assets,visible:visible,photos:photos,source:source,prior:existing)
                guard data.count <= limit else { throw invalid }
                if data == prior { completed(path); continue }
                for copy in copies {
                    for part in copy.files {
                        guard (part.file as NSString).deletingLastPathComponent == path,
                              fstatat(dir,part.name,&info,AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG,
                              info.st_size == part.size, info.st_dev == identity.device else { throw invalid }
                    }
                }
                try publish(data,prior:prior,dir:dir)
                completed(path)
                writes += 1
            } catch is CancellationError { throw CancellationError() }
              catch { failed = true }
        }
        if failed { throw invalid }
        return writes
    }

    static func index(_ catalog:Catalog) -> [String:Asset] {
        let blocked = catalog.current.suppressedIDs
        return Dictionary(uniqueKeysWithValues:catalog.assets().filter { $0.deleted == nil && !blocked.contains($0.id) }.map { ($0.id,$0) })
    }
}

extension FolderMetadata {
    // Match a deliberately selected sidecar to catalogued content, even if
    // the backup file names differ or the originals have since moved.
    static func forKnownItems(root:String,catalog:Catalog) -> ProjectBackup? {
        guard !catalog.demo, let fd = try? DirectoryIdentity(root).openCurrent() else { return nil }
        defer { close(fd) }
        guard let bytes = try? read(fd), let p = try? decode(bytes) else { return nil }
        let hashes = Set(p.items.compactMap { $0.files.first?.sha256 })
        var copies = [CopyInfo]()
        for source in catalog.sources {
            for var copy in source.catalogView.copies where hashes.contains(copy.id) {
                copy.files[0].file = copy.files[0].name
                copies.append(copy)
            }
        }
        return restore(root:root,copies:copies,catalog:catalog,base:DeviceMetadata.rootBackup(at:root,catalog:catalog))
    }

    private struct Batch {
        let table:ProjectBackup.Payload
        let items:[String:Item]
        let ids:Set<String>
    }

    static func restore(root:String,copies:[CopyInfo],catalog:Catalog,base:ProjectBackup?) -> ProjectBackup? {
        guard !catalog.demo, catalog.photoLibrary, !copies.isEmpty,
              let fd = try? DirectoryIdentity(root).openCurrent() else { return base }
        defer { close(fd) }
        var origin = base?.payload
        var batches = [Batch]()
        if let table = origin {
            let ids = Set(table.projects.flatMap { $0.members+$0.excluded }).union(table.states?.keys.map { $0 } ?? [])
            batches.append(Batch(table:table,items:[:],ids:ids))
        }
        for (path,group) in Dictionary(grouping:copies,by:folder).sorted(by:{ $0.key < $1.key }) {
            guard let dir = try? parent(path,root:fd) else { continue }
            defer { close(dir) }
            guard let bytes = try? read(dir), let p = try? decode(bytes), !p.sample else { continue }
            if let origin {
                guard origin.workspace == p.workspace, origin.library == p.library, origin.main == p.main else { continue }
            } else if p.workspace == catalog.workspaceID {
                guard p.library == catalog.current.id else { continue }
            } else {
                guard p.main, catalog.isMainLibrary,
                      catalog.current.projectOrigin.map({ $0.workspace == p.workspace && $0.library == p.library }) ?? catalog.projects.isEmpty else { continue }
            }
            let sizes = Dictionary(group.map { ($0.id,$0.files[0].size) },uniquingKeysWith:{ a,_ in a })
            var matches = [String:Item]()
            for item in p.items {
                guard let part = item.files.first, sizes[part.sha256] == part.bytes else { continue }
                if item.active || matches[part.sha256] == nil { matches[part.sha256] = item }
            }
            guard !matches.isEmpty else { continue }
            let table = ProjectBackup.Payload(workspace:p.workspace,library:p.library,storage:p.library,
                revision:p.revision ?? 1,main:p.main,sample:false,projects:p.albums,updatedAt:p.updatedAt,
                states:matches.mapValues(\.state))
            guard (try? ProjectBackup(checked:table)) != nil else { continue }
            origin = origin ?? table
            batches.append(Batch(table:table,items:matches,ids:Set(matches.keys)))
        }
        guard let origin, batches.contains(where:{ !$0.items.isEmpty }) else { return base }
        // A newer complete membership list can intentionally be empty.
        // Root documents never supply personal edits, so resolve those separately.
        batches.sort { ($0.table.revision,$0.table.updatedAt ?? 0) > ($1.table.revision,$1.table.updatedAt ?? 0) }
        var records = [String:Item](), versions = [String:Int](), states = [String:Status]()
        var seen = Set<String>(), entries = [UUID:[ProjectBackup.Entry]](), order = [UUID]()
        for batch in batches {
            let fresh = batch.ids.subtracting(seen)
            seen.formUnion(fresh)
            for id in fresh {
                versions[id] = batch.table.revision
                states[id] = batch.table.states?[id] ?? .active
            }
            for (id,item) in batch.items where records[id] == nil { records[id] = item }
            for entry in batch.table.projects {
                let part = subset(entry,ids:fresh)
                if entries[entry.id] == nil { order.append(entry.id) }
                entries[entry.id,default:[]].append(part)
            }
        }
        let albums = order.compactMap { id -> ProjectBackup.Entry? in
            guard let parts = entries[id], let first = parts.first else { return nil }
            let members = Set(parts.flatMap(\.members))
            let excluded = Set(parts.flatMap(\.excluded))
            guard !members.isEmpty || !excluded.isEmpty else { return nil }
            return .init(id:id,name:first.name,keepLocal:first.keepLocal,separateFolder:first.separateFolder,
                         members:members.sorted(),archived:Set(parts.flatMap(\.archived)).sorted(),excluded:excluded.sorted())
        }
        let merged = ProjectBackup.Payload(workspace:origin.workspace,library:origin.library,storage:origin.storage,
            revision:batches[0].table.revision,main:origin.main,sample:false,projects:albums,
            updatedAt:batches[0].table.updatedAt,states:states)
        guard var backup = try? ProjectBackup(checked:merged) else { return base }
        backup.folderItems = records.filter { $0.value.active && states[$0.key] == .active }
        backup.versions = versions
        return backup
    }

    private static func subset(_ entry:ProjectBackup.Entry,ids:Set<String>) -> ProjectBackup.Entry {
        .init(id:entry.id,name:entry.name,keepLocal:entry.keepLocal,separateFolder:entry.separateFolder,
              members:entry.members.filter(ids.contains),archived:entry.archived.filter(ids.contains),
              excluded:entry.excluded.filter(ids.contains))
    }
}

extension Source {
    func applyingVisibility(_ backup:ProjectBackup?,prior:Source?) -> Source {
        guard let backup else { return self }
        var value = self
        let local = Set(prior?.catalogView.copies.map(\.id) ?? [])
        var hidden = backupHidden ?? [:]
        let found = Set(copies.map(\.id))
        hidden = hidden.filter { found.contains($0.key) }
        for (id,state) in backup.payload.states ?? [:] where found.contains(id) {
            if state == .active { hidden[id] = nil }
            else if !local.contains(id) { hidden[id] = state }
        }
        value.backupHidden = hidden.isEmpty ? nil : hidden
        return value
    }

    func maintainsFolders(in catalog:Catalog) -> Bool {
        guard inPlace != true, !isApplePhotos, inventory == nil, listingOnly != true, medium != .phone else { return false }
        if catalog.demo || isManagedOriginals || (backupMetadata == true && (backupFolder == true || medium == .network)) { return true }
        guard let device = catalog.device(deviceID), device.syncProjects == true, device.savedDigest != nil,
              DirectoryIdentity.contains(device.root,path) else { return false }
        return [.mac,.disk,.network].contains(device.medium)
    }

    func metadataMounted(in catalog:Catalog,mounts:PreviewMounts) -> Bool {
        if catalog.demo { return connected }
        if (catalog.device(deviceID)?.medium ?? medium) == .network {
            return mounts.entries.contains { !$0.local && $0.root.hasPrefix("/Volumes/") && DirectoryIdentity.contains($0.root,path) }
        }
        return mounts.localWorkDirectory(path)
    }
}

extension Catalog {
    // Keep offline work in the same snapshot as the edit that caused it.
    // Paths are relative to the original source ID, never to a mount name.
    mutating func queueFolders(from before:Catalog?,oldAssets:[Asset],newAssets:[Asset],tags:Set<String> = []) {
        guard photoLibrary else { return }
        let old = before?.current
        var library = current
        var queue = library.pendingFolders ?? [:]
        var ids = tags
        if let old, old.id == library.id {
            func cleared(_ prior:Set<String>?,_ from:Set<String>,_ to:Set<String>) -> Set<String>? {
                let set = (prior ?? []).union(from.subtracting(to)).subtracting(to).subtracting(library.suppressedIDs)
                return set.isEmpty ? nil : set
            }
            let oldDates = Set((old.yearOverrides ?? [:]).keys), dates = Set((library.yearOverrides ?? [:]).keys)
            library.clearedFavorites = cleared(old.clearedFavorites,old.favorites,library.favorites)
            library.clearedCategories = cleared(old.clearedCategories,Set((old.imageCategories ?? [:]).keys),Set((library.imageCategories ?? [:]).keys))
            library.clearedDates = cleared(old.clearedDates,oldDates,dates)
            let existing = Dictionary(uniqueKeysWithValues:oldAssets.map { ($0.id,$0) })
            let renamed = Set(projects.compactMap { p -> UUID? in
                let prior = old.mediaProjects?.first { $0.id == p.id }
                return prior?.name != p.name || prior?.keepLocal != p.keepLocal || prior?.separateFolder != p.separateFolder ? p.id : nil
            })
            for asset in newAssets {
                let id = asset.id
                guard let prior = existing[id] else { ids.insert(id); continue }
                if asset.favorite != prior.favorite || asset.deleted != prior.deleted ||
                    asset.archiveProject != prior.archiveProject || asset.projects.map(\.id) != prior.projects.map(\.id) ||
                    asset.projects.contains(where:{ renamed.contains($0.id) }) ||
                    old.imageCategories?[id] != library.imageCategories?[id] ||
                    old.captureEdits?[id] != library.captureEdits?[id] || old.yearOverrides?[id] != library.yearOverrides?[id] {
                    ids.insert(id)
                }
            }
            ids.formUnion(Set(existing.keys).subtracting(newAssets.map(\.id)))
            ids.formUnion(old.suppressedIDs.symmetricDifference(library.suppressedIDs))
            for p in (old.mediaProjects ?? []) + projects where !p.excluded.isEmpty {
                let prior = old.mediaProjects?.first { $0.id == p.id }?.excluded ?? []
                let next = projects.first { $0.id == p.id }?.excluded ?? []
                ids.formUnion(renamed.contains(p.id) ? p.excluded : prior.symmetricDifference(next))
            }
        }
        let valid = Set(sources.map(\.id))
        queue = queue.filter { valid.contains($0.key) }
        for source in sources where source.maintainsFolders(in:self) {
            let prior = old?.sources.first { $0.id == source.id }
            var paths = queue[source.id] ?? []
            if library.pendingFolders == nil || prior == nil || prior?.path != source.path ||
                (before.map { prior?.maintainsFolders(in:$0) != true } ?? true) {
                paths.formUnion(source.copies.map(FolderMetadata.folder))
            } else if let prior {
                let hidden = prior.withdrawnFiles.symmetricDifference(source.withdrawnFiles)
                let previous = Dictionary(grouping:prior.copies,by:\.primary)
                let present = Set(source.copies.map(\.primary))
                for c in prior.copies where !present.contains(c.primary) { paths.insert(FolderMetadata.folder(c)) }
                for c in source.copies {
                    let prev = previous[c.primary]?.first
                    if ids.contains(c.id) || prev?.files != c.files || prev?.day != c.day || prev?.captureClock != c.captureClock ||
                        prior.backupHidden?[c.id] != source.backupHidden?[c.id] ||
                        prior.excludesFile(c.primary) != source.excludesFile(c.primary) ||
                        c.files.contains(where:{ hidden.contains(ImportFile($0)) }) {
                        paths.insert(FolderMetadata.folder(c))
                    }
                }
            }
            if !paths.isEmpty { queue[source.id] = paths }
        }
        library.pendingFolders = queue
        libraries[activeIndex] = library
    }
}

extension Model {
    func scheduleFolderRefresh() {
        folderRefresh?.cancel()
        guard cat.photoLibrary else { return }
        if cat.current.pendingFolders == nil { cat.queueFolders(from:nil,oldAssets:[],newAssets:all) }
        guard cat.current.pendingFolders?.isEmpty == false else { return }
        let previous = folderRefresh
        folderRefresh = Task { [weak self] in
            await previous?.value
            repeat {
                do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
                guard let self else { return }
                if !self.busy && !self.importWorking && !self.backingUp { break }
            } while !Task.isCancelled
            guard let self, !Task.isCancelled else { return }
            let context = self.cat, root = self.store.root, photos = self.photoIndex.photos
            let folders = context.current.pendingFolders ?? [:]
            var bindings = [String:BackupGrant]()
            for source in context.sources where source.backupMetadata == true && folders[source.id] != nil {
                bindings[source.id] = self.grant(source)
            }
            let grants = bindings
            let work = Task.detached(priority:.utility) {
                var labels = photos
                if !context.demo && labels.isEmpty,
                   let bytes = try? Data(contentsOf:PhotoAnalyzer.indexURL(context,root:root)),
                   let saved = try? PropertyListDecoder().decode([String:PhotoAnalysis].self,from:bytes) {
                    labels = saved
                }
                let mounts = context.demo ? PreviewMounts(entries:[]) : PreviewMounts()
                let assets = FolderMetadata.index(context)
                var finished = [String:Set<String>]()
                var failed = false
                for source in context.sources {
                    guard !Task.isCancelled else { break }
                    guard let paths = folders[source.id], source.maintainsFolders(in:context),
                          source.metadataMounted(in:context,mounts:mounts) else { continue }
                    do {
                        _ = try FolderMetadata.sync(source,catalog:context,root:root,assets:assets,photos:labels,only:paths,grant:grants[source.id]) {
                            finished[source.id,default:[]].insert($0)
                        }
                    } catch { failed = true }
                }
                return (finished,failed)
            }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, self.cat.current.id == context.current.id,
                  self.cat.current.revision == context.current.revision else { return }
            if !result.0.isEmpty {
                var next = self.cat
                for (id,done) in result.0 {
                    let remaining = (next.current.pendingFolders?[id] ?? []).subtracting(done)
                    next.libraries[next.activeIndex].pendingFolders?[id] = remaining.isEmpty ? nil : remaining
                }
                do {
                    try self.store.checkpointFolders(next)
                    self.cat = next
                } catch { self.note("文件夹更新进度未保存，将在下次接入时重试。") }
            }
            if result.1 { self.note("部分文件夹的在册记录未更新，原片未改动。") }
        }
    }
}
