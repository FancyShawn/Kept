import Foundation

@MainActor
func exerciseOnDemand(_ root:URL) async throws {
    let fm = FileManager.default
    let base = root.appendingPathComponent("on-demand",isDirectory:true)
    let store = try Storage(root:base.appendingPathComponent("local"))
    let disk = base.appendingPathComponent("external",isDirectory:true)
    let share = disk.appendingPathComponent("photos",isDirectory:true)
    let mirror = disk.appendingPathComponent("backups",isDirectory:true)
    let parked = base.appendingPathComponent("ejected",isDirectory:true)
    for folder in [share,mirror] { try fm.createDirectory(at:folder,withIntermediateDirectories:true) }
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/0.jpg"),to:share.appendingPathComponent("original.jpg"))

    let suite = "KeptTests-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    // Remembering an external destination must not trigger an automatic backup.
    defaults.set(mirror.path,forKey:"externalSnapshots")
    let source = Source(name:"NAS",groupID:.nas,path:share.path,connected:true,medium:.network)
    let verified = try await ScannerEngine.scan(source,cache:store.cache) { _ in }
    let local = Source(name:"work",groupID:.local,path:base.appendingPathComponent("work").path,connected:true,medium:.mac)
    try store.save(Catalog(demo:false,sources:[verified,local]))
    let model = try Model(store,sample:false,defaults:defaults)
    precondition(model.mirror == mirror.path && !model.backingUp)
    precondition(model.cat.sources.allSatisfy { !$0.connected })
    precondition(model.cat.importLocations.map(\.id) == [local.id])
    precondition(model.cat.sources[0].accessLabel(demo:false) == "按需访问")
    precondition(model.all.first?.status(.nas) == .full)
    model.go(.all,source:verified.id)
    model.search = "original"
    precondition(model.visible.count == 1)
    model.toggleStar(model.chosen!)
    model.managing = true
    model.expandedGroups.insert(.nas)
    try model.validateDirectory(verified)
    model.volumeRemoved(disk.path)
    try model.openLibrary(true)
    try model.openLibrary(false)
    precondition(model.all[0].favorite && model.all[0].status(.nas) == .full)
    precondition(!model.backingUp && model.lastBackup == nil)
    func savedFiles() throws -> [String] { try fm.contentsOfDirectory(atPath:mirror.path) }
    var copies = try savedFiles()
    precondition(copies.isEmpty && store.list(false).count >= 2)
    print("PASS · cold start, browsing, editing, switching libraries and stored external destination stay local")

    func waitForJob(_ pending:()->Bool) async throws {
        for _ in 0..<500 {
            if !pending() { return }
            try await Task.sleep(for:.milliseconds(10))
        }
        preconditionFailure("Timed out waiting for manual request")
    }
    model.scan(verified)
    try await waitForJob { model.busy }
    precondition(model.cat.sources[0].connected && !model.cat.sources[1].connected)
    model.volumeRemoved(disk.path)
    precondition(!model.cat.sources[0].connected && model.all[0].status(.nas) == .full)
    model.inventory(model.cat.sources[0],request:.folder)
    try await waitForJob { model.busy }
    precondition(model.cat.sources[0].inventory?.files.count == 1)
    copies = try savedFiles()
    precondition(copies.isEmpty)
    print("PASS · explicit scan and inventory do not start a backup, ejection retains historical coverage")

    model.backupNow()
    try await waitForJob { model.backingUp }
    copies = try savedFiles()
    precondition(!model.backupFailed && copies.count == 1 && copies.first == model.lastBackupFile)
    let snapshot = try store.decode(Data(contentsOf:mirror.appendingPathComponent(copies[0])))
    precondition(snapshot.favorites == model.cat.favorites)
    try fm.moveItem(at:disk,to:parked)
    model.toggleStar(model.all[0])
    model.backupNow()
    try await waitForJob { model.backingUp }
    precondition(model.backupFailed && !fm.fileExists(atPath:disk.path))
    try fm.moveItem(at:parked,to:disk)
    let reopened = try Model(store,sample:false,defaults:defaults)
    precondition(reopened.lastBackupFile == copies.first && reopened.backupSummary.contains("有新变更"))
    try reopened.commit(reopened.cat)
    let after = try savedFiles()
    precondition(after == copies && !reopened.backingUp)
    reopened.backupNow()
    try await waitForJob { reopened.backingUp }
    copies = try savedFiles()
    precondition(copies.count == 2 && !reopened.backupFailed && reopened.backupSummary.contains("已校验"))
    reopened.forgetBackupDestination()
    let kept = try savedFiles()
    precondition(kept.count == 2 && reopened.mirror == nil)
    print("PASS · one-shot verified mirror, no implicit retry on reconnect or restart, explicit retry and forget")

    let alias = base.appendingPathComponent("unrelated-link")
    try fm.createSymbolicLink(at:alias,withDestinationURL:share)
    precondition(!DirectoryIdentity.overlaps(alias.path,share.path))
    precondition(DirectoryIdentity.overlaps("/Volumes/NAS/2024","/volumes/nas/a/../2024/photos"))
    precondition(!DirectoryIdentity.overlaps("/Volumes/NAS","/Volumes/NAS-1"))
    precondition(DirectoryIdentity.overlaps("/private/tmp/nas","/tmp/nas/2026"))
    let library = Catalog(demo:false,sources:[verified])
    let indirect = Source(name:"overlap",groupID:.local,path:alias.path,medium:.mac)
    precondition((try? LocalImport.validate(indirect,library:library)) == nil)
    print("PASS · no symlink resolution for recorded paths, selected target aliases still rejected")
}
