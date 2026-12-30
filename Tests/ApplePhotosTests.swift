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
    try manager.copyItem(at:URL(fileURLWithPath:"Samples/1.jpg"),to:file)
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
