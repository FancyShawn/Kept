import Foundation

@MainActor
func exerciseProjectBackup(_ temp:URL) async throws {
    let fm = FileManager.default
    let root = temp.resolvingSymlinksInPath().appendingPathComponent("album-links")
    let disk = root.appendingPathComponent("backup",isDirectory:true)
    let store = try Storage(root:root.appendingPathComponent("app"))
    try fm.createDirectory(at:disk,withIntermediateDirectories:true)
    let first = disk.appendingPathComponent("old.jpg")
    let second = disk.appendingPathComponent("other.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:first)
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/2.jpg"),to:second)
    var source = try await ScannerEngine.scan(Source(name:"备份",groupID:.local,path:disk.path,medium:.mac),cache:store.cache) { _ in }
    let hash = try ScannerEngine.digest(first)
    let other = try ScannerEngine.digest(second)
    let album = MediaProject(name:"日本旅行",keepLocal:false,separateFolder:true,archiveIDs:[hash],members:[hash])
    let favorite = MediaProject(name:"精选",separateFolder:false,excluded:[other])
    let extra = MediaProject(name:"其他盘私有",members:[String(repeating:"a",count:64)])
    source.folderRules = ["":.project(favorite.id)]
    var cat = Catalog(demo:false,sources:[source])
    cat.projects = [album,favorite,extra]
    var device = StorageDevice(name:"照片备份",medium:.mac,root:disk.path)
    try cat.configure(device,locations:[source.id])
    device = try DeviceMetadata.write(device.id,catalog:cat)
    cat.devices[0] = device
    let data = try DeviceMetadata.read(root:disk.path)!
    let file = disk.appendingPathComponent(DeviceMetadata.relativePath)
    let text = String(decoding:data,as:UTF8.self)
    precondition(!text.contains(extra.name) && !text.contains(root.path) && !text.contains("exports"))
    let doc = try DeviceDocument.decode(data)
    let links = doc.libraries[0].projectBackup!
    precondition(links.payload.projects.count == 2 && links.payload.projects[1].excluded == [other])
    let tampered = Data(text.replacingOccurrences(of:"日本旅行",with:"日本游").utf8)
    precondition((try? DeviceDocument.decode(tampered)) == nil)
    var legacy = try JSONSerialization.jsonObject(with:data) as! [String:Any]
    var libraries = legacy["libraries"] as! [[String:Any]]
    libraries[0]["projectBackup"] = nil
    legacy["libraries"] = libraries
    let old = try DeviceDocument.decode(JSONSerialization.data(withJSONObject:legacy))
    precondition(old.libraries[0].projectBackup == nil)
    var blank = Catalog(demo:false)
    let byFile = try DeviceMetadata.projectRestore(at:file,in:blank)
    try blank.recoverProjects(byFile)
    let repeated = try blank.recoverProjects(links)
    precondition(repeated == 0 && blank.projects.count == 2 && blank.sources.isEmpty && blank.devices.isEmpty)
    precondition((try? blank.recoverProjects(links)) == 0)
    var sample = Catalog(demo:true)
    precondition((try? sample.recoverProjects(links)) == nil)
    var mismatch = Catalog(demo:false)
    mismatch.projects = [MediaProject(name:"另一个图库")]
    precondition(doc.projectBackup(for:mismatch,allowReplacement:true) == nil)
    let target = root.appendingPathComponent("new")
    try fm.createDirectory(at:target,withIntermediateDirectories:true)
    let destination = Source(name:"工作",groupID:.local,path:target.path,medium:.mac)
    try fm.moveItem(at:first,to:disk.appendingPathComponent("renamed.jpg"))
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/3.jpg"),to:first)
    var fresh = Catalog(demo:false,sources:[destination])
    let input = Source(name:"重建图库",groupID:.local,path:disk.path,medium:.mac)
    let session = try await ImportSession.preview(input:input,output:destination,library:fresh,cache:store.cache) { _ in }
    let row = session.plan.rows.first { $0.incoming.id == hash }!
    precondition(row.writes.first?.relative == "人生相册/项目/日本旅行/renamed.jpg")
    precondition(fresh.projects.isEmpty && session.plan.rows.first { $0.incoming.primary == "old.jpg" }?.writes[0].relative.contains("/年度/") == true)
    let report = session.run([row.id]) { _ in }
    let scanned = try await ScannerEngine.scan(destination,cache:store.cache) { _ in }
    try fresh.recordImport(plan:session.plan,report:report,destination:scanned)
    try store.save(fresh)
    let saved = try store.load(false)!
    let item = saved.assets().first!
    precondition(item.id == hash && item.projects.count == 2 && item.archiveProject == album.name && item.retainedBy == favorite.name)
    precondition(saved.projects[1].excluded.isEmpty && saved.projects[0].id == album.id)
    fresh.libraries[0].assign([hash],to:favorite.id,removing:true)
    fresh.libraries[0].setArchive(nil,for:[hash])
    try fresh.recoverProjects(links)
    precondition(fresh.assets()[0].projects.count == 1 && fresh.assets()[0].archiveProject == nil)
    let suite = "test-restore-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let model = try Model(store,sample:false,defaults:defaults)
    let more = MediaProject(name:"另一个目录",separateFolder:true)
    precondition((try? model.saveProject(more,adding:[hash])) == nil)
    try model.deleteProject(favorite.id)
    var edited = model.cat
    try edited.recoverProjects(links)
    precondition(!edited.projects.contains { $0.id == favorite.id })
    var changed = cat
    changed.projects[1].name = "新精选"
    let updated = try DeviceMetadata.refreshProjects(device,in:changed)!
    changed.devices[0] = updated
    let newDoc = try DeviceDocument.decode(DeviceMetadata.read(root:disk.path)!)
    precondition(newDoc.libraries[0].projectBackup?.payload.projects[1].name == "新精选")
    precondition((try? DeviceMetadata.refreshProjects(updated,in:changed)) == nil)
    let freshStore = try Storage(root:root.appendingPathComponent("replacement"))
    let replacement = try Model(freshStore,sample:false,defaults:defaults)
    replacement.recoverProjectBackup(disk)
    await replacement.job?.value
    precondition(replacement.cat.projects.count == 2 && replacement.cat.sources.isEmpty)
    var recovered = replacement.cat
    recovered.sources = [scanned]
    try replacement.commit(recovered)
    precondition(replacement.all[0].projects.count == 2 && replacement.all[0].archiveProject == album.name)
    try replacement.openLibrary(true,rememberSelection:false)
    precondition(replacement.cat.projects.allSatisfy { $0.id != album.id })
    try replacement.openLibrary(false,rememberSelection:false)
    precondition(replacement.all[0].projects.count == 2)
    changed.devices[0] = updated
    try model.commit(changed,bump:false)
    var renamed = changed.projects[1]
    renamed.name = "自动同步"
    try model.saveProject(renamed)
    await model.projectRefresh?.value
    let automatic = try DeviceDocument.decode(DeviceMetadata.read(root:disk.path)!)
    precondition(automatic.libraries[0].projectBackup?.payload.projects[1].name == renamed.name)
    try DeviceMetadata.requireIdentity(for:disk.path,catalog:model.cat)
    let demoCopy = CopyInfo(day:"2025",files:[Component(ext:"JPG",size:4,hash:"1",file:"demo.jpg")])
    var demo = Catalog(demo:true,sources:[Source(name:"模拟盘",groupID:.local,copies:[demoCopy],medium:.mac)])
    demo.addSampleDevices()
    demo.projects = [MediaProject(name:"模拟",members:["1"])]
    let simulated = try DeviceMetadata.simulateWrite(demo.devices[0].id,catalog:demo)
    let demoDoc = try DeviceDocument.decode(simulated.simulatedMetadata!)
    demo.devices[0] = simulated
    demo.projects = []
    try store.save(demo)
    try model.openLibrary(true,rememberSelection:false)
    model.recoverProjectBackup(root)
    await model.job?.value
    precondition(model.demo && model.cat.projects.count == 1)
    try demo.recoverProjects(demoDoc.projectBackup(for:demo,allowReplacement:false)!)
    precondition(demo.assets()[0].projects.count == 1)
    print("PASS · album metadata round-trip, rename, collision, scoped restore, exclusions, tampering and simulated media")
}
