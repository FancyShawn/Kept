import Foundation
import SQLite3
import CryptoKit

@MainActor
func exerciseWorkspace(_ root:URL) async throws {
    let fm = FileManager.default
    let temp = root.appendingPathComponent("libraries")
    let support = temp.appendingPathComponent("Application Support")
    let storage = try Storage(root:Storage.applicationRoot(in:support))
    precondition(storage.root.path == support.appendingPathComponent("Kept").path)
    let base = temp.appendingPathComponent("Shared Media")
    let album = base.appendingPathComponent("人生相册")
    let folder = base.appendingPathComponent("个人档案")
    for directory in [album,folder] { try fm.createDirectory(at:directory,withIntermediateDirectories:true) }
    let photo = album.appendingPathComponent("x.JPG")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:photo)
    try Data("notes".utf8).write(to:folder.appendingPathComponent("notes.pdf"))
    try Data("test".utf8).write(to:folder.appendingPathComponent(".private"))
    let local = try await ScannerEngine.scan(Source(name:"Mac",groupID:.local,path:album.path,medium:.mac),cache:storage.cache) { _ in }
    var cloud = Source(name:"云盘",groupID:.cloud,connected:false,medium:.cloud)
    cloud.annualChecks = [2025:ManualRun(fingerprint:"old",transferred:Date())]
    var original = Catalog(demo:false,sources:[local,cloud])
    original.favorites = [local.copies[0].id]
    original.deleted = ["deleted-file":Date(timeIntervalSinceReferenceDate:100)]
    // A correctly checksummed, unmarked snapshot must not become a Kept
    // snapshot simply because someone renamed the file or copied the database.
    let data = try JSONEncoder().encode(original)
    let raw = try PropertyListSerialization.data(fromPropertyList:["catalog":data,"checksum":Data(SHA256.hash(data:data)),"saved":Date()],format:.binary,options:0)
    let foreignStore = try Storage(root:support.appendingPathComponent("OtherApp"))
    var db:OpaquePointer?
    precondition(sqlite3_open_v2(foreignStore.root.appendingPathComponent("catalog.sqlite").path,&db,SQLITE_OPEN_READWRITE,nil) == SQLITE_OK)
    var stmt:OpaquePointer?
    precondition(sqlite3_prepare_v2(db,"INSERT INTO media_catalog (library_id,snapshot_data) VALUES (?,?)",-1,&stmt,nil) == SQLITE_OK)
    sqlite3_bind_int(stmt,1,2)
    raw.withUnsafeBytes { bytes in
        precondition(sqlite3_bind_blob64(stmt,2,bytes.baseAddress,UInt64(bytes.count),nil) == SQLITE_OK)
        precondition(sqlite3_step(stmt) == SQLITE_DONE)
        sqlite3_finalize(stmt)
    }
    sqlite3_close(db)
    let fresh = try storage.load(false)
    precondition(fresh == nil && storage.list(false).isEmpty)
    do {
        _ = try foreignStore.load(false)
        preconditionFailure("Unmarked SQLite snapshot accepted")
    } catch is CatalogError {}
    precondition(foreignStore.list(false).isEmpty)
    let renamed = temp.appendingPathComponent("renamed.kept")
    try raw.write(to:renamed)
    precondition((try? storage.readBackup(at:renamed)) == nil)
    precondition((try? Storage.copyVerified(renamed,to:storage.backups)) == nil)
    let kept = try storage.snapshot(original)
    let foreignFile = storage.backups.appendingPathComponent("personal-1.other")
    try kept.write(to:foreignFile)
    precondition((try? storage.readBackup(at:foreignFile)) == nil && storage.list(false).isEmpty)
    var envelope = try PropertyListSerialization.propertyList(from:kept,format:nil) as! [String:Any]
    precondition(envelope["format"] as? String == "kept-snapshot-1")
    envelope["format"] = "kept-snapshot-99"
    let unknown = try PropertyListSerialization.data(fromPropertyList:envelope,format:.binary,options:0)
    precondition((try? storage.decode(unknown)) == nil)
    try storage.save(original)
    let saved = storage.list(false)
    precondition(saved.count == 1 && saved[0].pathExtension == "kept")
    let roundTrip = try storage.readBackup(at:saved[0])
    precondition(roundTrip.workspaceID == original.workspaceID)
    print("PASS · Kept root isolation, extension filtering, unmarked database and renamed or unknown snapshot rejection")
    let suite = "WorkspaceTests-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let model = try Model(storage,sample:false,defaults:defaults)
    let ids = model.cat.libraries.map(\.id)
    precondition(model.cat.libraries.map(\.name) == ["人生相册","个人档案","其他备份"])
    precondition(model.cat.current.id == ids[0] && model.cat.deleted["deleted-file"] != nil && model.all.count == 1 && model.all[0].favorite)
    precondition(model.cat.devices.isEmpty && model.cat.sources[1].annualChecks?[2025]?.transferred != nil)
    let after = try storage.load(false)!
    precondition(after.libraries.map(\.id) == ids && after.workspaceID == model.cat.workspaceID)
    precondition(ids == original.libraries.map(\.id))
    print("PASS · Kept SQLite reopen preserves workspace IDs, favorites, tombstones and annual checks")

    let originalAlbum = model.cat
    var preview = originalAlbum
    preview.libraries[0].name = "家庭相册"
    let secondary = Source(name:"副相册",groupID:.local,copies:local.copies)
    preview.libraries.append(AssetLibrary("人生相册",kind:.photos,sources:[secondary]))
    model.apply(preview)
    model.managing = true
    model.switchLibrary(preview.libraries.last!.id)
    precondition(!model.cat.isMainLibrary && model.all.isEmpty && !model.managing)
    precondition(model.cat.assets().count == 1 && model.cat.mainLibrary.id == ids[0])
    model.switchLibrary(ids[0])
    precondition(model.cat.isMainLibrary && model.all.count == 1)
    model.apply(originalAlbum)
    print("PASS · only the main album is browsable, independent of library name and type")

    model.switchLibrary(ids[1])
    precondition(!model.cat.photoLibrary && model.cat.sources.isEmpty && model.cat.deleted.isEmpty && model.all.isEmpty)
    let archive = Source(name:"档案",groupID:.local,path:folder.path,connected:false,medium:.mac)
    var value = model.cat
    value.sources = [archive]
    try model.commit(value)
    model.inventory(archive,request:.folder)
    await model.job?.value
    let docs = model.cat.sources[0].inventory!
    precondition(docs.files.map(\.path) == ["notes.pdf"] && docs.ordinaryFiles == true)
    precondition((try? model.validateDirectory(Source(name:"冲突",groupID:.local,path:album.path))) == nil)
    model.switchLibrary(ids[0])
    precondition(model.all.count == 1 && model.all[0].favorite && model.cat.sources.count == 2)
    let denied = Source(name:"冲突",groupID:.local,path:folder.path,medium:.mac)
    precondition((try? LocalImport.validate(denied,library:model.cat)) == nil)
    value = model.cat
    value.libraries.append(AssetLibrary("第二相册",kind:.photos))
    try value.selectLibrary(value.libraries.last!.id)
    precondition(value.assets().isEmpty && value.favorites.isEmpty && value.deleted.isEmpty)
    value.groups[0].years = 10
    try value.selectLibrary(ids[0])
    precondition(value.groups[0].years == 3)
    print("PASS · library isolation, ordinary folder inventory, independent policies and overlapping import prevention")

    var device = StorageDevice(name:"共享盘",medium:.mac,root:base.path)
    try value.configure(device,locations:[local.id,archive.id])
    let listing = try Inventory.jsonData(Data(#"[{"Path":".kept/storage.json","Size":800},{"Path":"notes.pdf","Size":5}]"#.utf8),ordinary:true)
    precondition(listing.files.map(\.path) == ["notes.pdf"])
    let metadataURL = base.appendingPathComponent(".kept/storage.json")
    try model.commit(value,bump:false)
    precondition(!fm.fileExists(atPath:metadataURL.path))
    device = try DeviceMetadata.write(device.id,catalog:value)
    value.devices[0] = device
    let firstData = try Data(contentsOf:metadataURL)
    let doc = try DeviceDocument.decode(firstData)
    precondition(doc.format == "kept-storage-1")
    var incompatible = try JSONSerialization.jsonObject(with:firstData) as! [String:Any]
    incompatible.removeValue(forKey:"format")
    incompatible["schemaVersion"] = 1
    let unmarked = try JSONSerialization.data(withJSONObject:incompatible)
    precondition((try? DeviceDocument.decode(unmarked)) == nil)
    try unmarked.write(to:metadataURL)
    precondition((try? DeviceMetadata.write(device.id,catalog:value)) == nil)
    let unchanged = try Data(contentsOf:metadataURL)
    precondition(unchanged == unmarked)
    try firstData.write(to:metadataURL)
    print("PASS · unmarked medium metadata rejected without overwriting it")
    precondition(doc.libraries.count == 2 && doc.libraries[0].locations[0].files[0].sha256 == local.copies[0].id)
    precondition(doc.libraries[1].locations[0].files.first?.path == "notes.pdf")
    precondition(doc.libraries[0].locations[0].directory == "人生相册" && doc.storageId == device.id)
    precondition(!String(decoding:firstData,as:UTF8.self).contains(base.path))
    precondition(!fm.fileExists(atPath:folder.appendingPathComponent(".kept").path))
    precondition(!fm.fileExists(atPath:album.appendingPathComponent(".kept").path))
    value.deleted[local.copies[0].id] = Date()
    try model.commit(value)
    let latest = try Data(contentsOf:metadataURL)
    precondition(latest == firstData)
    device = try DeviceMetadata.write(device.id,catalog:model.cat)
    value = model.cat
    value.devices[0] = device
    try DeviceMetadata.requireIdentity(for:album.path,catalog:value)
    try DeviceMetadata.requireIdentity(for:folder.path,catalog:value)
    let updated = try Data(contentsOf:metadataURL)
    let second = try DeviceDocument.decode(updated)
    precondition(second.revision == 2 && second.libraries[0].locations[0].files[0].markedDeleted == true)
    let recovered = try storage.decode(storage.snapshot(value))
    precondition(recovered.devices[0].savedDigest == device.savedDigest && recovered.links(device.id).count == 2)
    print("PASS · two libraries share one root record, relative paths, explicit refresh, deletion marks and snapshot restore")

    var other = value
    other.workspaceID = UUID()
    precondition((try? DeviceMetadata.write(device.id,catalog:other)) == nil)
    let duplicate = StorageDevice(name:"另一块盘",medium:.disk,root:album.path)
    precondition((try? other.configure(duplicate,locations:[])) == nil)
    let phone = Source(name:"手机",groupID:.phone,path:temp.appendingPathComponent("backup").path,medium:.phone)
    other.sources.append(phone)
    precondition((try? other.configure(StorageDevice(name:"手机备份",medium:.network,root:phone.path),locations:[phone.id])) == nil)
    precondition((try? DeviceMetadata.checkPath("/a/Foo.photoslibrary/Originals")) == nil)
    try firstData.write(to:metadataURL)
    precondition((try? DeviceMetadata.requireIdentity(for:album.path,catalog:value)) == nil)
    try DeviceMetadata.requireIdentity(for:storage.root.path,catalog:value)
    print("PASS · manual reads reject stale device identity without probing unrelated roots")
    precondition((try? DeviceMetadata.write(device.id,catalog:value)) == nil)
    let preserved = try Data(contentsOf:metadataURL)
    precondition(preserved == firstData)
    try updated.write(to:metadataURL)
    let moved = temp.appendingPathComponent("Moved")
    try fm.moveItem(at:base,to:moved)
    precondition((try? DeviceMetadata.write(device.id,catalog:value)) == nil && !fm.fileExists(atPath:base.path))
    try value.relocate(device.id,to:moved.path)
    precondition(value.links(device.id).allSatisfy { $0.1.path.hasPrefix(moved.path+"/") && !$0.1.connected })
    let trap = temp.appendingPathComponent("trap")
    try fm.createDirectory(at:trap,withIntermediateDirectories:true)
    try fm.createSymbolicLink(at:trap.appendingPathComponent(".kept"),withDestinationURL:moved.appendingPathComponent(".kept"))
    var unsafe = Catalog(demo:false)
    let alias = StorageDevice(name:"别名",medium:.disk,root:trap.path)
    try unsafe.configure(alias,locations:[])
    precondition((try? DeviceMetadata.write(alias.id,catalog:unsafe)) == nil)
    let untouched = try Data(contentsOf:moved.appendingPathComponent(".kept/storage.json"))
    precondition(untouched == updated)
    print("PASS · wrong workspace, duplicate root, protected folders, stale version, offline removal, relocation and symlinks")
}
