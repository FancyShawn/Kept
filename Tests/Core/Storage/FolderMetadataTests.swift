import Foundation

@MainActor
func exerciseFolderMetadata(_ temp:URL) async throws {
    let fm = FileManager.default
    let root = temp.resolvingSymlinksInPath().appendingPathComponent("leaf-test")
    let store = try Storage(root:root)
    try store.prepareOriginals()
    let leaf = store.originals.appendingPathComponent("年度/2025/07")
    try fm.createDirectory(at:leaf,withIntermediateDirectories:true)
    let first = leaf.appendingPathComponent("a.jpg")
    let second = leaf.appendingPathComponent("b.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:first)
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/2.jpg"),to:second)
    let id = try ScannerEngine.digest(first), other = try ScannerEngine.digest(second)
    var source = try await ScannerEngine.scan(Source(name:"Mac",groupID:.local,path:store.originals.path,medium:.mac,managedLocation:.app),cache:store.cache) { _ in }
    let hidden = source.copies.first { $0.id == other }!
    source.batches = [ImportBatch(input:"sample",files:hidden.files.map(ImportFile.init),completed:1,incomplete:false,indexed:true,withdrawn:true)]
    var cat = Catalog(demo:false,sources:[source])
    let album = MediaProject(name:"海边",separateFolder:true,archiveIDs:[id],members:[id])
    cat.projects = [album,MediaProject(name:"精选",members:[id]),MediaProject(name:"不相关")]
    try store.save(cat)
    let suite = "leaf-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let model = try Model(store,sample:false,defaults:defaults)
    cat.favorites.insert(id)
    try model.commit(cat)
    cat = model.cat
    cat.libraries[0].imageCategories = [id:.ordinary]
    cat.libraries[0].captureEdits = [id:CaptureStamp(day:"2025-07-03")]
    cat.libraries[0].yearOverrides = [id:2025]
    try model.commit(cat)
    await model.folderRefresh?.value
    let file = leaf.appendingPathComponent(FolderMetadata.filename)
    let bytes = try Data(contentsOf:file)
    let record = try FolderMetadata.decode(bytes)
    precondition(record.format == "kept-folder-2" && record.revision == model.cat.current.revision && record.updatedAt != nil)
    precondition(record.items.first { !$0.active }?.state == .withdrawn)
    precondition(record.items.count == 2 && record.items.filter(\.active).count == 1 && record.albums.count == 2)
    precondition(!String(decoding:bytes,as:UTF8.self).contains(root.path))
    func sync() throws -> Int {
        try FolderMetadata.sync(source,catalog:model.cat,root:root,assets:FolderMetadata.index(model.cat))
    }
    let repeated = try sync()
    precondition(repeated == 0)
    let backup = root.appendingPathComponent("standalone")
    try fm.copyItem(at:leaf,to:backup)
    try fm.moveItem(at:backup.appendingPathComponent("a.jpg"),to:backup.appendingPathComponent("renamed.jpg"))
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/3.jpg"),to:backup.appendingPathComponent("a.jpg"))
    let scanned = try await ScannerEngine.scan(Source(name:"备份",groupID:.local,path:backup.path,medium:.mac),cache:store.cache) { _ in }
    var blank = Catalog(demo:false)
    let links = DeviceMetadata.projectsForImport(at:backup.path,catalog:blank,copies:scanned.copies)!
    let target = Source(name:"目标",groupID:.local,path:root.appendingPathComponent("target").path,medium:.mac)
    let plan = ImportPlan(input:scanned,destination:target,library:blank,projectBackup:links)
    let withdrawn = plan.rows.first { $0.incoming.id == other }!
    precondition(!withdrawn.allowed && !withdrawn.recommended && withdrawn.kind == .removed)
    let reviewed = try await FolderReview.prepare(Source(name:"独立备份",groupID:.local,path:backup.path,medium:.mac),
        projects:[],catalog:blank,existing:[],cache:store.cache) { _ in }
    precondition(reviewed.total == 2 && reviewed.backup?.folderItems[id]?.favorite == true)
    let indexed = scanned.applyingVisibility(links,prior:nil)
    precondition(!indexed.catalogView.copies.contains { $0.id == other })
    var existing = Catalog(demo:false,sources:[scanned])
    let chosen = try DeviceMetadata.projectRestore(at:backup,in:existing)
    try existing.recoverProjects(chosen)
    precondition(existing.favorites == [id] && existing.projects.count == 2)
    let direct = try DeviceMetadata.projectRestore(at:backup.appendingPathComponent(FolderMetadata.filename),in:existing)
    let noChange = try existing.recoverProjects(direct)
    precondition(noChange == 0)
    var local = existing
    local.favorites = []
    local.libraries[0].imageCategories = nil
    local.libraries[0].captureEdits = nil
    local.libraries[0].yearOverrides = nil
    local.libraries[0].assign([id],to:album.id,removing:true)
    local.queueFolders(from:existing,oldAssets:existing.assets(),newAssets:local.assets())
    try local.recoverProjects(chosen)
    precondition(local.favorites.isEmpty && local.current.imageCategories == nil && local.current.captureEdits == nil)
    precondition(local.projects.first { $0.id == album.id }!.excluded.contains(id))
    var newer = model.cat
    newer.libraries[0].revision += 1
    newer.projects = [MediaProject(name:"最新相册",members:[id])]
    let device = UUID()
    newer.sources[0].deviceID = device
    func merged(_ value:Catalog) throws -> ProjectBackup {
        let base = try ProjectBackup(catalog:value,device:device,assets:value.assets())
        return FolderMetadata.restore(root:backup.path,copies:scanned.copies,catalog:blank,base:base)!
    }
    let current = try merged(newer)
    precondition(current.payload.projects.map(\.name) == ["最新相册"] && current.folderItems[id]?.favorite == true)
    newer.projects = []
    let removed = try merged(newer)
    precondition(removed.payload.projects.isEmpty)
    newer.libraries[0].revision = 1
    let older = try merged(newer)
    precondition(older.payload.projects.count == 2)
    newer.libraries[0].revision = model.cat.current.revision + 1
    newer.deleted[id] = Date()
    let deleted = try merged(newer)
    let skipped = ImportPlan(input:scanned,destination:target,library:blank,projectBackup:deleted)
    precondition(skipped.rows.first { $0.incoming.id == id }?.allowed == false && deleted.inactive[id] == .deleted)
    blank.sources = [scanned]
    try blank.recoverProjects(links,matching:Set(scanned.copies.map(\.id)))
    precondition(blank.favorites == [id] && blank.current.captureEdits?[id]?.day == "2025-07-03")
    precondition(blank.current.imageCategories?[id] == .ordinary && blank.projects.count == 2)
    precondition(blank.assets().first { $0.id == id }?.archiveProject == album.name)
    precondition(blank.assets().filter { !$0.projects.isEmpty }.map(\.id) == [id])
    let again = DeviceMetadata.projectsForImport(at:backup.path,catalog:blank,copies:scanned.copies)
    precondition(again != nil)
    let repeatCount = try blank.recoverProjects(again!)
    precondition(repeatCount == 0)
    var update = model.cat
    update.favorites.remove(id)
    update.projects[0].name = "山海"
    try model.commit(update)
    await model.folderRefresh?.value
    precondition(model.cat.current.pendingFolders?.isEmpty == true)
    let latest = try FolderMetadata.decode(Data(contentsOf:file))
    precondition(latest.albums.first?.name == "山海" && !latest.items.contains(where:\.favorite))
    let altered = Data(String(decoding:bytes,as:UTF8.self).replacingOccurrences(of:"海边",with:"别处").utf8)
    try altered.write(to:backup.appendingPathComponent(FolderMetadata.filename))
    precondition(DeviceMetadata.projectsForImport(at:backup.path,catalog:Catalog(demo:false),copies:scanned.copies) == nil)
    try altered.write(to:file)
    precondition((try? sync()) == nil && (try? Data(contentsOf:file)) == altered)
    let bad = Data("foreign".utf8)
    try bad.write(to:file)
    precondition((try? sync()) == nil && (try? Data(contentsOf:file)) == bad)
    try fm.removeItem(at:file)
    try fm.createSymbolicLink(at:file,withDestinationURL:first)
    precondition((try? sync()) == nil && (try? ScannerEngine.digest(first)) == id)
    let sample = Catalog(demo:true)
    let simulated = try FolderMetadata.sync(source,catalog:sample,root:root,assets:[:])
    precondition(simulated == 0 && (try? ScannerEngine.digest(first)) == id)
    try await exerciseFolderQueue(root)
    print("PASS · folder metadata, coalesced edits, portable restore, withdrawn copies, isolation and conflicts")
}

@MainActor
private func exerciseFolderQueue(_ root:URL) async throws {
    let fm = FileManager.default
    let store = try Storage(root:root.appendingPathComponent("queued"))
    try store.prepareOriginals()
    for n in 1...2 {
        let dir = store.originals.appendingPathComponent("y\(n)")
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/\(n).jpg"),to:dir.appendingPathComponent("a.jpg"))
    }
    let s = try await ScannerEngine.scan(Source(name:"Mac",groupID:.local,path:store.originals.path,medium:.mac,managedLocation:.app),cache:store.cache) { _ in }
    var cat = Catalog(demo:false,sources:[s])
    cat.libraries[0].pendingFolders = [:]
    let id = s.copies.first { $0.primary.hasPrefix("y1/") }!.id
    try store.save(cat)
    let model = try Model(store,sample:false,rememberSelection:false)
    cat.favorites.insert(id)
    try model.commit(cat)
    model.folderRefresh?.cancel()
    let saved = try store.load(false)!
    precondition(saved.current.pendingFolders?[s.id] == ["y1"])
    let resumed = try Model(store,sample:false,rememberSelection:false)
    await resumed.folderRefresh?.value
    let after = try store.load(false)!
    precondition(after.current.pendingFolders?.isEmpty == true)
    let paths = [1,2].map { store.originals.appendingPathComponent("y\($0)/.kept.json").path }
    precondition(fm.fileExists(atPath:paths[0]) && !fm.fileExists(atPath:paths[1]))
    var remote = s
    remote.medium = .network
    remote.managedLocation = nil
    remote.connected = false
    remote.path = "/Volumes/fixture-share/photos"
    let device = StorageDevice(name:"NAS",medium:.network,root:remote.path,savedDigest:"fixture",syncProjects:true)
    remote.deviceID = device.id
    cat.devices = [device]
    precondition(remote.maintainsFolders(in:cat))
    precondition(!remote.metadataMounted(in:cat,mounts:PreviewMounts(entries:[])))
    precondition(remote.metadataMounted(in:cat,mounts:PreviewMounts(entries:[.init(root:"/Volumes/fixture-share",local:false)])))
    // Disconnect a registered fixture while an edit is committed. A folder
    // recreated under the old name must not receive the pending record.
    let mirror = root.appendingPathComponent("mirror")
    let offline = root.appendingPathComponent("offline")
    let app = try Storage(root:root.appendingPathComponent("mirror-app"))
    try fm.createDirectory(at:mirror,withIntermediateDirectories:true)
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:mirror.appendingPathComponent("a.jpg"))
    let copy = try await ScannerEngine.scan(Source(name:"备份",groupID:.local,path:mirror.path,medium:.mac),cache:app.cache) { _ in }
    var original = Catalog(demo:false,sources:[copy])
    let medium = StorageDevice(name:"可移除备份",medium:.mac,root:mirror.path)
    try original.configure(medium,locations:[copy.id])
    original.devices[0] = try DeviceMetadata.write(medium.id,catalog:original)
    original.libraries[0].pendingFolders = [:]
    try app.save(original)
    try fm.moveItem(at:mirror,to:offline)
    let retry = try Model(app,sample:false,rememberSelection:false)
    var changed = retry.cat
    changed.favorites.insert(id)
    try retry.commit(changed)
    await retry.folderRefresh?.value
    precondition(retry.cat.current.pendingFolders?[copy.id] == [""])
    try fm.createDirectory(at:mirror,withIntermediateDirectories:true)
    try fm.copyItem(at:offline.appendingPathComponent("a.jpg"),to:mirror.appendingPathComponent("a.jpg"))
    retry.scheduleFolderRefresh()
    await retry.folderRefresh?.value
    let metadata = mirror.appendingPathComponent(FolderMetadata.filename)
    precondition(!fm.fileExists(atPath:metadata.path) && retry.cat.current.pendingFolders?[copy.id] == [""])
    try fm.removeItem(at:mirror)
    try fm.moveItem(at:offline,to:mirror)
    retry.scheduleFolderRefresh()
    await retry.folderRefresh?.value
    let restored = try FolderMetadata.decode(Data(contentsOf:metadata))
    precondition(restored.items.first?.favorite == true && retry.cat.current.pendingFolders?.isEmpty == true)
    print("PASS · one dirty folder, persistent retry after restart and mounted NAS eligibility")
}
