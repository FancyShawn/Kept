import Foundation
import SQLite3

@MainActor
func exerciseApplePhotos(_ temp:URL) async throws {
    let manager = FileManager.default
    let store = try Storage(root:temp.appendingPathComponent("apple-store"))
    let root = temp.appendingPathComponent("旅行.photoslibrary")
    let db = root.appendingPathComponent("database/Photos.sqlite")
    let uuid = "126CE8D0-8F2C-4C15-AD51-6828C1138438"
    let file = root.appendingPathComponent("originals/1/"+uuid+".jpeg")
    for url in [db,file] { try manager.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true) }
    try manager.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:file)
    var handle:OpaquePointer?
    precondition(sqlite3_open(db.path,&handle) == SQLITE_OK)
    defer { sqlite3_close(handle) }
    func sql(_ text:String) {
        precondition(sqlite3_exec(handle,text,nil,nil,nil) == SQLITE_OK)
    }
    sql("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE Z_METADATA (Z_VERSION INTEGER PRIMARY KEY,Z_UUID TEXT);
        INSERT INTO Z_METADATA VALUES (1,'16C81D1B-34A3-46FB-A1D1-CCA315D62736');
        CREATE TABLE ZASSET (Z_PK INTEGER PRIMARY KEY,ZUUID TEXT,ZFILENAME TEXT,ZDATECREATED REAL,ZFAVORITE INTEGER,
          ZKIND INTEGER,ZKINDSUBTYPE INTEGER,ZHIDDEN INTEGER,ZTRASHEDSTATE INTEGER,ZADDITIONALATTRIBUTES INTEGER);
        CREATE TABLE ZADDITIONALASSETATTRIBUTES (Z_PK INTEGER PRIMARY KEY,ZORIGINALFILENAME TEXT,ZTIMEZONEOFFSET INTEGER,ZORIGINALFILESIZE INTEGER);
        INSERT INTO ZASSET VALUES (1,'126CE8D0-8F2C-4C15-AD51-6828C1138438','126CE8D0-8F2C-4C15-AD51-6828C1138438.jpeg',0,1,0,0,0,0,1),
          (2,'42D64605-D1E4-44EB-A5B7-88591BA11FCA','cloud.mov',2000,0,1,0,0,0,2),
          (3,'hidden','hidden.jpg',0,1,0,0,1,0,3),(4,'trash','trash.jpg',0,1,0,0,0,1,4);
        INSERT INTO ZADDITIONALASSETATTRIBUTES VALUES (1,'IMG_1234.JPG',28800,123);
        CREATE TABLE ZGENERICALBUM (Z_PK INTEGER PRIMARY KEY,ZKIND INTEGER,ZTITLE TEXT,ZTRASHEDSTATE INTEGER);
        CREATE TABLE Z_32ASSETS (Z_32ALBUMS INTEGER,Z_4ASSETS INTEGER,PRIMARY KEY(Z_32ALBUMS,Z_4ASSETS));
        INSERT INTO ZGENERICALBUM VALUES (1,2,'江南',0);
        INSERT INTO Z_32ASSETS VALUES (1,1);
        """)
    let before = try Data(contentsOf:db)
    let wal = URL(fileURLWithPath:db.path+"-wal")
    let log = try Data(contentsOf:wal)
    let draft = try ApplePackage.draft(root,group:.local)
    let package = try ApplePackage(draft)
    let first = try await package.scan(draft,cache:store.cache) { _ in }
    let hash = try ScannerEngine.digest(file)
    precondition(first.copies.count == 2 && first.copies[0].id == hash && first.copies[0].files[0].name == "IMG_1234.JPG")
    precondition(first.copies[0].applePhoto?.local == true && first.copies[0].day == "2001-01-01")
    precondition(first.copies[1].applePhoto?.local == false && first.copies[1].files[0].ext == "MOV")
    precondition(LocalPreview.present(LocalPreview.poster(hash,in:store.cache)))
    precondition((try? Data(contentsOf:db)) == before && (try? Data(contentsOf:wal)) == log)
    // Copy only complete, visible originals. Preview, resume and write from
    // the package's physical UUID layout, but archive under the original name.
    do {
        let migration = try Storage(root:temp.resolvingSymlinksInPath().appendingPathComponent("migration-store"))
        try migration.prepareOriginals()
        let mac = Source(name:"Mac",groupID:.local,path:migration.originals.path,medium:.mac,managedLocation:.app)
        var catalog = Catalog(demo:false,sources:[mac,first])
        catalog.libraries[0].hotStorage = HotSettings(macID:mac.id,reserveBytes:0)
        let owner = try Model(migration,sample:false)
        try owner.commit(catalog)
        let preview = try await HotSession.preview(from:first,library:owner.cat,cache:migration.cache) { _ in }
        let rows = preview.plan.rows
        precondition(rows.count == 2 && rows[0].recommended && !rows[1].allowed)
        let relative = rows[0].writes[0].relative
        precondition(relative.hasSuffix("/IMG_1234.JPG") && relative.contains("2001") && !relative.contains(uuid))
        let output = migration.originals.appendingPathComponent(relative)
        precondition(!manager.fileExists(atPath:output.path))
        let ids:Set<UUID> = [rows[0].id]
        let saved = ImportResume(plan:preview.plan,selected:ids,catalog:owner.cat)
        try saved.save(in:migration.root)
        let restoredTask = try ImportResume.load(in:migration.root,catalog:owner.cat)!
        let again = try await HotSession.preview(from:restoredTask.source,library:owner.cat,cache:migration.cache) { _ in }
        precondition(saved.selection(in:again.plan) == [again.plan.rows[0].id])
        let plan = preview.distribute(ids,balance:true)
        precondition(plan.moveCount == 0)
        // Even an unchanged file must not be copied if the user hid the
        // asset between the preview and their confirmation.
        sql("UPDATE ZASSET SET ZHIDDEN=1 WHERE Z_PK=1")
        let stale = await HotExecution(session:again,distribution:again.distribute(saved.selection(in:again.plan),balance:true))
            .execute(model:owner) { _ in }
        precondition(stale.report.finished.isEmpty && stale.report.warning.contains("图库已变化"))
        sql("UPDATE ZASSET SET ZHIDDEN=0 WHERE Z_PK=1")
        precondition(!manager.fileExists(atPath:output.path))
        let stableLog = try Data(contentsOf:wal)
        let result = await HotExecution(session:preview,distribution:plan).execute(model:owner) { _ in }
        precondition(result.report.finished == ids, result.report.warning + String(describing:result.report.errors))
        precondition((try? ScannerEngine.digest(output)) == hash && (try? ScannerEngine.digest(file)) == hash)
        precondition((try? Data(contentsOf:db)) == before && (try? Data(contentsOf:wal)) == stableLog)
        let repeatPlan = try await HotSession.preview(from:first,library:owner.cat,cache:migration.cache) { _ in }
        precondition(repeatPlan.plan.rows[0].kind == .duplicate && !repeatPlan.plan.rows.contains(where:\.allowed))
        try owner.withdrawDirectory(first.id)
        let stored = try migration.load(false)!.assets()
        precondition(stored.count == 1 && stored[0].favorite && stored[0].day == "2001-01-01" && !stored[0].appleControlled)
        do {
            _ = try await HotSession.preview(from:saved.source,library:owner.cat,cache:migration.cache) { _ in }
            preconditionFailure("detached library must not become a folder input")
        } catch is CatalogError {}
    }
    print("PASS · Photos migration preview, checkpoint, hidden-after-preview guard, verified copy, deduplication and detach")
    var cat = Catalog(demo:false)
    try cat.mergeApplePhotos(first)
    precondition(!cat.acceptsImport(first) && !cat.hotCandidate(first,medium:.mac))
    let model = try Model(store,sample:false)
    try model.commit(cat)
    let item = model.all.first { $0.id == hash }!
    let preview = await LocalOriginal.resolve(item,in:cat,expanded:true)
    precondition(preview.still != nil)
    let cancelled = Task { try await package.scan(first,cache:store.cache) { _ in } }
    cancelled.cancel()
    do { _ = try await cancelled.value; preconditionFailure("cancelled") } catch is CancellationError {}
    model.search = "江南"
    precondition(model.visible.count == 1 && model.visible.first?.favorite == true)
    model.setFavorite(false,for:[hash])
    precondition(model.visible[0].favorite == false)
    model.setFavorite(true,for:[hash])
    var second = first
    second.id = UUID().uuidString
    second.path = "/Volumes/Seagate/照片.photoslibrary"
    second.medium = .disk
    second.diskUUID = "disk-A"
    do { try cat.mergeApplePhotos(second); preconditionFailure("duplicate library") } catch is CatalogError {}
    second.appleLibraryID = UUID().uuidString
    try cat.mergeApplePhotos(second)
    let disks = [MountedDisk(root:"/Volumes/NewName",uuid:"disk-A")]
    precondition(cat.photoSelection([],only:nil) == [first.id])
    precondition(cat.photoSelection(disks,only:nil).count == 2 && cat.photoSelection(disks,only:second.id) == [second.id])
    precondition(second.mountedPhotos(disks)?.path == "/Volumes/NewName/照片.photoslibrary")
    precondition(second.mountedPhotos([MountedDisk(root:"/Volumes/Seagate",uuid:"disk-B")]) == nil)
    precondition(cat.assets().count == 2 && cat.assets().first?.locations.count == 2)
    sql("UPDATE ZASSET SET ZFAVORITE=0 WHERE Z_PK=1; UPDATE ZGENERICALBUM SET ZTITLE='苏州' WHERE Z_PK=1")
    let update = try await package.scan(first,cache:store.cache) { _ in }
    precondition(update.copies[0].applePhoto?.albums == ["苏州"])
    var changed = Catalog(demo:false)
    try changed.mergeApplePhotos(update)
    precondition(!changed.assets().contains(where:\.favorite))
    var local = model.cat
    try local.mergeApplePhotos(update)
    try store.save(local)
    let saved = try store.load(false)!
    precondition(saved.assets().first { $0.id == hash }?.favorite == true)
    let placeholder = update.copies[1].id
    var downloaded = update
    let downloadedHash = String(repeating:"c",count:64)
    downloaded.copies[1].files[0].hash = downloadedHash
    local.favorites.insert(placeholder)
    local.libraries[0].yearOverrides = [placeholder:1998]
    try local.mergeApplePhotos(downloaded)
    precondition(local.favorites.contains(downloadedHash) && local.current.yearOverrides?[downloadedHash] == 1998)
    var wrong = update
    wrong.appleLibraryID = UUID().uuidString
    do { _ = try await package.scan(wrong,cache:store.cache) { _ in }; preconditionFailure("wrong library") } catch is CatalogError {}
    let offline = temp.appendingPathComponent("offline.photoslibrary")
    try manager.moveItem(at:root,to:offline)
    let unavailable = await LocalOriginal.resolve(item,in:cat,expanded:true)
    precondition(unavailable.still == nil && LocalPreview.present(LocalPreview.poster(hash,in:store.cache)))
    try manager.moveItem(at:offline,to:root)
    let restored = await LocalOriginal.resolve(item,in:cat,expanded:true)
    precondition(restored.still != nil)
    // This fixture is private to this test. No edits are made to a real Photos library.
    precondition(item.appleControlled)
    let hot = StorageGroup(tier:.hot,scope:.all,medium:.mac)
    precondition(!hot.applies(item,2026) && !item.expired(2026))
    precondition(BackupLayer.allCases.allSatisfy { $0.draft(.network).applies(item,2026) })
    model.go(.all)
    model.mark(item)
    precondition(model.cat.deleted.isEmpty)
    var withEdits = saved
    withEdits.projects = [MediaProject(name:"Photo trip",members:[hash])]
    withEdits.libraries[0].yearOverrides = [hash:2002]
    try model.commit(withEdits)
    let poster = LocalPreview.poster(hash,in:store.cache)
    sql("UPDATE ZASSET SET ZTRASHEDSTATE=1 WHERE Z_PK=1")
    let trashed = try await package.scan(update,cache:store.cache) { _ in }
    precondition(trashed.copies.count == 1 && trashed.appleTrash?.map(\.uuid) == [uuid])
    var inTrash = model.cat
    try inTrash.mergeApplePhotos(trashed)
    try model.commit(inTrash)
    model.go(.trash)
    precondition(model.trashCount == 1 && model.appleTrash[0].item.hash == hash && model.visible.isEmpty)
    precondition(model.cat.deleted.isEmpty && !LocalPreview.present(poster))
    model.reviewTrash([hash])
    precondition(model.trashPlan == nil && model.cat.current.suppressedIDs.isEmpty)
    let rescan = try await package.scan(trashed,cache:store.cache) { _ in }
    precondition(rescan.appleTrash?.count == 1 && !LocalPreview.present(poster))
    sql("UPDATE ZASSET SET ZTRASHEDSTATE=0 WHERE Z_PK=1")
    let back = try await package.scan(rescan,cache:store.cache) { _ in }
    var returned = model.cat
    try returned.mergeApplePhotos(back)
    try model.commit(returned)
    precondition(model.appleTrash.isEmpty && model.all.first { $0.id == hash }?.favorite == true)
    precondition(model.cat.projects[0].members == [hash] && LocalPreview.present(poster))
    sql("UPDATE ZASSET SET ZTRASHEDSTATE=1 WHERE Z_PK=1")
    var final = model.cat
    try final.mergeApplePhotos(trashed)
    try model.commit(final)
    sql("DELETE FROM ZASSET WHERE Z_PK=1")
    let empty = try await package.scan(trashed,cache:store.cache) { _ in }
    try final.mergeApplePhotos(empty)
    try model.commit(final)
    let persisted = try store.load(false)!
    precondition(model.appleTrash.isEmpty && model.trashCount == 0 && persisted.current.pendingCleanup == nil)
    precondition(!persisted.favorites.contains(hash) && persisted.projects[0].members.isEmpty)
    precondition(persisted.current.yearOverrides?[hash] == nil && persisted.current.suppressedIDs.isEmpty)
    precondition(!LocalPreview.present(poster) && manager.fileExists(atPath:file.path))
    print("PASS · Photos-only delete, restore, permanent removal, private trash scope and no deletion fingerprint")

    var multi = cat
    try multi.mergeApplePhotos(trashed)
    precondition(multi.assets().contains { $0.id == hash && $0.locations.count == 1 })
    var managedCopy = first.copies[0]
    managedCopy.applePhoto = nil
    let managed = Source(name:"Mac",groupID:.local,path:store.originals.path,copies:[managedCopy],medium:.mac,managedLocation:.app)
    var joint = Catalog(demo:false,sources:[managed,first])
    precondition(joint.assets().contains { $0.id == hash && hot.applies($0,2026) })
    try joint.mergeApplePhotos(trashed)
    precondition(joint.assets().contains { $0.id == hash && !$0.appleControlled && $0.deleted == nil })
    try joint.mergeApplePhotos(empty)
    precondition(joint.assets().contains { $0.id == hash && $0.locations.count == 1 })
    try joint.mergeApplePhotos(back)
    joint.deleted[hash] = Date()
    let removal = try TrashPlan([hash],in:joint)
    precondition(removal.targets.map(\.id) == [managed.id])
    var purged = try removal.result()
    precondition(purged.current.pendingCleanup?[hash]?.locations[first.id]?.apple == true)
    try purged.mergeApplePhotos(back)
    precondition(purged.current.pendingCleanup?[hash] != nil && !purged.assets().contains { $0.id == hash })
    var kept = purged
    kept.libraries[0].resolveCleanup(first.id,for:hash)
    try kept.mergeApplePhotos(back)
    precondition(kept.current.pendingCleanup == nil && kept.current.suppressedIDs == [hash])
    let keptRaw = String(decoding:try Snapshot(kept).catalog,as:UTF8.self)
    precondition(!keptRaw.contains("IMG_1234.JPG") && kept.appleSources[0].appleMatches?[uuid] == hash)
    sql("INSERT INTO ZASSET VALUES (1,'126CE8D0-8F2C-4C15-AD51-6828C1138438','126CE8D0-8F2C-4C15-AD51-6828C1138438.jpeg',0,1,0,0,0,0,1)")
    let downloadedFile = temp.appendingPathComponent("downloaded-local.jpg")
    try manager.moveItem(at:file,to:downloadedFile)
    let cloudOnly = try await package.scan(kept.appleSources[0],cache:store.cache,skipPreviews:kept.current.suppressedIDs) { _ in }
    try manager.moveItem(at:downloadedFile,to:file)
    try kept.mergeApplePhotos(cloudOnly)
    precondition(kept.appleSources[0].appleMatches?[uuid] == hash && !kept.assets().contains { $0.id == hash })
    precondition(kept.current.pendingCleanup == nil && !LocalPreview.present(poster))
    try purged.mergeApplePhotos(empty)
    precondition(purged.current.pendingCleanup == nil && purged.current.suppressedIDs == [hash] && purged.appleSources[0].appleMatches == nil)
    precondition(manager.fileExists(atPath:file.path))
    print("PASS · mixed Apple / managed ownership, independent libraries, retained external original and no resurrection")
    if let fixture = ProcessInfo.processInfo.environment["KEPT_PUBLIC_PHOTOS_TEST"] {
        let sample = temp.appendingPathComponent("Public.photoslibrary")
        try manager.createDirectory(at:sample.appendingPathComponent("database"),withIntermediateDirectories:true)
        try manager.copyItem(at:URL(fileURLWithPath:fixture),to:sample.appendingPathComponent("database/Photos.sqlite"))
        let source = try ApplePackage.draft(sample,group:.local)
        let result = try await ApplePackage(source).scan(source,cache:store.cache) { _ in }
        precondition(result.copies.count == 13 && result.copies.contains { $0.applePhoto?.favorite == true })
        precondition(result.copies.contains { $0.applePhoto?.albums.contains("Pumpkin Farm") == true })
        print("PASS · public Photos 15.4.1 sample")
    }
    print("PASS · read-only Apple Photos WAL, metadata, favorites, cached previews, selection, offline disks and identity")
}
