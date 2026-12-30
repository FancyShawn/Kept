import Foundation

@MainActor
func exerciseAutomaticImport(_ root:URL) async throws {
    let fm = FileManager.default
    let location = root.appendingPathComponent("automatic-"+UUID().uuidString)
    try fm.createDirectory(at:location,withIntermediateDirectories:true)
    let base = location.resolvingSymlinksInPath()
    let store = try Storage(root:base.appendingPathComponent("library"))
    let suite = "KeptAutomaticImport-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let model = try Model(store,sample:false,defaults:defaults)
    try model.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
    let card = base.appendingPathComponent("Camera")
    let alternate = base.appendingPathComponent("Export")
    let cloud = base.appendingPathComponent("CloudFixture")
    for folder in [card,alternate,cloud] {
        try fm.createDirectory(at:folder,withIntermediateDirectories:false)
    }
    let first = card.appendingPathComponent("2026-10-01.jpg")
    let second = alternate.appendingPathComponent("2026-11-22.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Samples/5.jpg"),to:first)
    try fm.copyItem(at:URL(fileURLWithPath:"Samples/25.jpg"),to:second)
    let original = try Data(contentsOf:second)
    let firstHash = try ScannerEngine.digest(first)
    let secondHash = try ScannerEngine.digest(second)
    precondition(firstHash != secondHash)

    // Tagging changes ctime without changing the photo. A single stable
    // second read is allowed only if it still matches the original bytes.
    let probe = base.appendingPathComponent("tag-test.jpg")
    try original.write(to:probe)
    let handle = try FileHandle(forReadingFrom:probe)
    let before = try MigrationStamp(handle.fileDescriptor)
    try await Task.sleep(nanoseconds:5_000_000)
    try fm.setAttributes([.posixPermissions:0o400],ofItemAtPath:probe.path)
    let tagged = try MigrationStamp(handle.fileDescriptor)
    var rechecks = 0
    let accepted = try before.verifiedRead(ending:tagged) {
        rechecks += 1
        let current = try ScannerEngine.digest(probe)
        precondition(current == secondHash)
        return try MigrationStamp(handle.fileDescriptor)
    }
    precondition(accepted && rechecks == 1)
    precondition(!before.verifiedRead(ending:tagged) { before })
    let other = try FileHandle(forReadingFrom:first)
    let replacement = try MigrationStamp(other.fileDescriptor)
    precondition(!before.verifiedRead(ending:replacement) { preconditionFailure("Replaced file") })
    try handle.close()
    try other.close()
    print("PASS · metadata-only changes require stable byte verification and replacements fail closed")

    // The cloud fixture is an ordinary, isolated directory. Its registration
    // alone should be sufficient to prevent an automatic read.
    var library = model.cat
    library.sources.append(Source(name:"已登记云盘",groupID:.cloud,path:cloud.path,connected:false,medium:.cloud))
    try model.commit(library)
    let flow = ImportFlow()
    @MainActor func waitUntilIdle() async throws {
        let limit = ProcessInfo.processInfo.systemUptime + 30
        while flow.busy {
            guard ProcessInfo.processInfo.systemUptime < limit else {
                flow.cancel()
                throw CatalogError("导入测试超时，最后状态为"+flow.progress)
            }
            try await Task.sleep(nanoseconds:10_000_000)
        }
        precondition(!model.importWorking)
    }
    @MainActor func expectNoWrite() throws {
        let files = try fm.contentsOfDirectory(atPath:store.originals.path)
        precondition(files.isEmpty && model.all.isEmpty && model.importHistory.isEmpty)
    }
    @MainActor func expectReady(_ hash:String) {
        guard let plan = flow.plan, plan.rows.count == 1, let row = plan.rows.first else {
            preconditionFailure("Missing single-file import preview: "+flow.notice)
        }
        precondition(row.incoming.id == hash && row.kind == .fresh && row.recommended)
        precondition(flow.selected == [row.id] && flow.report == nil && flow.proposal == nil)
    }

    flow.useSource(card,model:model)
    precondition(flow.busy && !flow.needsAccessConfirmation)
    try await waitUntilIdle()
    expectReady(firstHash)
    try expectNoWrite()
    let oldSelection = flow.selected

    flow.useSource(alternate,model:model)
    precondition(flow.busy && flow.plan == nil && flow.selected.isEmpty)
    flow.cancel()
    try await waitUntilIdle()
    precondition(flow.plan == nil && flow.report == nil)
    try expectNoWrite()
    flow.analyze(model)
    try await waitUntilIdle()
    expectReady(secondHash)
    precondition(flow.selected.isDisjoint(with:oldSelection))
    try expectNoWrite()
    print("PASS · selecting a local folder starts read-only analysis, changing it discards stale choices, cancellation allows retry")

    guard let mac = model.cat.sources.first(where:{ $0.isAppOriginals(in:store.root) }) else {
        preconditionFailure("Missing managed target")
    }
    flow.chooseTarget(mac,model:model)
    precondition(flow.busy && flow.plan == nil)
    try await waitUntilIdle()
    expectReady(secondHash)
    precondition(flow.allocation?.needsReview == false && flow.allocation?.destinations.contains(mac.name) == true)

    // Changing the library after a preview must prevent a one-click write.
    try model.commit(model.cat)
    flow.run(model)
    try await waitUntilIdle()
    precondition(!flow.notice.isEmpty && flow.report == nil && flow.proposal == nil)
    try expectNoWrite()
    try model.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:Int64.max/2,years:3)
    flow.chooseTarget(nil,model:model)
    try await waitUntilIdle()
    expectReady(secondHash)
    precondition(flow.allocation?.needsReview == true)
    flow.run(model)
    guard let blocked = flow.proposal else { preconditionFailure("Missing capacity review") }
    precondition(blocked.smart.moveCount == 0 && blocked.smart.unplaced.count == 1)
    flow.execute(blocked,balance:true,model:model)
    precondition(!flow.busy && flow.report == nil)
    try expectNoWrite()
    flow.proposal = nil
    try model.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
    flow.chooseTarget(nil,model:model)
    try await waitUntilIdle()
    expectReady(secondHash)
    print("PASS · changing targets refreshes the preview, stale plans and insufficient space prevent automatic writes")

    let chosen = flow.selected
    flow.run(model)
    try await waitUntilIdle()
    precondition(flow.proposal == nil && flow.report?.finished.count == 1 && flow.report?.finished == chosen)
    precondition(flow.report?.files == 1 && flow.report?.errors.isEmpty == true && flow.moved == 0)
    precondition(model.all.map(\.id) == [secondHash] && model.importHistory.count == 1)
    let retained = try Data(contentsOf:second)
    precondition(retained == original && fm.fileExists(atPath:first.path))
    let target = model.cat.sources.first { $0.isAppOriginals(in:store.root) }!
    let copy = try Data(contentsOf:store.originals.appendingPathComponent(target.copies[0].primary))
    precondition(copy == original)
    flow.useSource(alternate,model:model)
    try await waitUntilIdle()
    precondition(flow.rows.count == 1 && flow.rows[0].kind == .duplicate && !flow.rows[0].allowed)
    precondition(flow.selected.isEmpty && flow.report == nil && model.importHistory.count == 1)
    print("PASS · ordinary import runs without an extra proposal, keeps the source and prevents reimport")

    for folder in [store.root,store.originals] {
        flow.useSource(folder,model:model)
        precondition(!flow.busy && flow.plan == nil && flow.selected.isEmpty && !flow.notice.isEmpty)
    }
    let child = cloud.appendingPathComponent("2026")
    try fm.createDirectory(at:child,withIntermediateDirectories:false)
    try fm.copyItem(at:first,to:child.appendingPathComponent(first.lastPathComponent))
    flow.useSource(child,model:model)
    precondition(flow.needsAccessConfirmation && !flow.busy && flow.plan == nil)
    flow.analyze(model,allowRemote:true)
    try await waitUntilIdle()
    expectReady(firstHash)
    flow.chooseTarget(mac,model:model)
    precondition(flow.needsAccessConfirmation && !flow.busy && flow.plan == nil)
    flow.useSource(URL(fileURLWithPath:"/Volumes/Kept-Test-"+UUID().uuidString,isDirectory:true),model:model)
    precondition(flow.needsAccessConfirmation && !flow.busy && flow.plan == nil)
    flow.useSource(cloud,model:model)
    precondition(flow.needsAccessConfirmation && !flow.busy && !model.importWorking)
    precondition(flow.plan == nil && flow.report == nil && flow.selected.isEmpty)
    precondition(model.importHistory.count == 1)
    print("PASS · app data and originals are rejected as inputs, registered cloud access waits for user confirmation")
}
