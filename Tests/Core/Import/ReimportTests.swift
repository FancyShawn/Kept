import Foundation

@MainActor
func exerciseReimport(_ root:URL) async throws {
    let fm = FileManager.default
    let suite = "Kept-Reimport-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let base = root.resolvingSymlinksInPath().appendingPathComponent(suite)
    let card = base.appendingPathComponent("Camera")
    try fm.createDirectory(at:card,withIntermediateDirectories:true)
    let store = try Storage(root:base.appendingPathComponent("library"))
    var model = try Model(store,sample:false,defaults:defaults)
    try model.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
    var flow = ImportFlow()

    func addPhoto(_ sample:Int,_ name:String) throws -> String {
        let url = card.appendingPathComponent(name+".jpg")
        try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/\(sample).jpg"),to:url)
        return try ScannerEngine.digest(url)
    }
    // Also check inode numbers so copying identical bytes over the same path fails.
    func originals() throws -> [String:String] {
        var files = [String:String]()
        for case let url as URL in fm.enumerator(at:store.originals,includingPropertiesForKeys:[.isRegularFileKey])! {
            guard try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { continue }
            let inode = try fm.attributesOfItem(atPath:url.path)[.systemFileNumber] as! NSNumber
            files[url.path] = try inode.stringValue + "/" + ScannerEngine.digest(url)
        }
        return files
    }
    @MainActor func wait() async throws {
        let limit = ContinuousClock.now.advanced(by:.seconds(30))
        while flow.busy {
            guard ContinuousClock.now < limit else { flow.cancel(); throw CatalogError("重新导入测试超时") }
            try await Task.sleep(for:.milliseconds(10))
        }
        precondition(!model.importWorking && flow.notice.isEmpty,flow.notice)
    }
    @MainActor func preview() async throws {
        flow.useSource(card,model:model)
        try await wait()
        precondition(flow.plan != nil && flow.report == nil)
    }
    @MainActor func run(_ count:Int,writes:Int) async throws -> UUID {
        let chosen = flow.selected
        precondition(chosen.count == count)
        flow.run(model)
        try await wait()
        guard let result = flow.report, let batch = flow.batchID else { preconditionFailure("Missing import batch") }
        precondition(result.errors.isEmpty && result.warning.isEmpty && !result.cancelled)
        precondition(result.finished == chosen && result.files == writes)
        if writes == 0 { precondition(result.bytes == 0) }
        return batch
    }

    let first = try addPhoto(5,"2026-10-01")
    let second = try addPhoto(25,"2026-10-02")
    try await preview()
    let originalBatch = try await run(2,writes:2)
    let physical = try originals()
    precondition(physical.count == 2 && Set(model.all.map(\.id)) == [first,second])
    try model.setBatch(originalBatch,withdrawn:true)
    model = try Model(store,sample:false,defaults:defaults)
    flow = ImportFlow()
    try await preview()
    precondition(model.all.isEmpty && flow.rows.count == 2)
    precondition(flow.rows.allSatisfy { $0.kind == .restore && $0.allowed && $0.recommended && $0.bytes == 0 })
    precondition(flow.sections.map(\.id) == [.suggested] && flow.allocation?.bytes == 0)
    precondition(flow.rows.allSatisfy { flow.allocation?.placement($0.id,balance:true)?.target.source.path == store.originals.path })
    let afterUndo = try originals()
    precondition(afterUndo == physical && flow.selected.count == 2)
    flow.toggle(flow.rows.first { $0.incoming.id == second }!)
    let restored = try await run(1,writes:0)
    precondition(model.all.map(\.id) == [first] && restored != originalBatch)
    try model.setBatch(restored,withdrawn:true)
    precondition(model.all.isEmpty)
    try model.setBatch(restored,withdrawn:false)
    precondition(model.all.map(\.id) == [first])
    let afterRestore = try originals()
    precondition(afterRestore == physical)
    print("PASS · reimport after withdrawal and restart restores only the chosen photo without rewriting either original")

    let third = try addPhoto(7,"2026-10-03")
    try await preview()
    precondition(flow.rows.count == 3)
    precondition(flow.rows.contains { $0.incoming.id == first && $0.kind == .duplicate && !$0.allowed })
    precondition(flow.rows.contains { $0.incoming.id == second && $0.kind == .restore && $0.bytes == 0 })
    precondition(flow.rows.contains { $0.incoming.id == third && $0.kind == .fresh })
    let mixed = try await run(2,writes:1)
    precondition(Set(model.all.map(\.id)) == [first,second,third])
    let afterMixed = try originals()
    precondition(afterMixed.count == 3 && physical.allSatisfy { afterMixed[$0.key] == $0.value })
    try model.setBatch(mixed,withdrawn:true)
    precondition(model.all.map(\.id) == [first])
    try model.setBatch(mixed,withdrawn:false)
    try await preview()
    precondition(flow.selected.isEmpty && flow.rows.count == 3 && flow.rows.allSatisfy { $0.kind == .duplicate })
    let finalFiles = try originals()
    precondition(finalFiles == afterMixed)
    print("PASS · a mixed import copies only new bytes and withdraws and restores just that selection")

    // A withdrawn supplement must not take ownership of its old photo.
    let sidecar = card.appendingPathComponent("2026-10-01.xmp")
    try Data("annotation".utf8).write(to:sidecar)
    try await preview()
    let supplement = try await run(1,writes:1)
    try model.setBatch(supplement,withdrawn:true)
    try await preview()
    let restoredInfo = flow.rows.first { $0.incoming.id == first }!
    precondition(restoredInfo.kind == .restore && restoredInfo.restores.map(\.ext) == ["XMP"])
    let annotationBatch = try await run(1,writes:0)
    try model.setBatch(annotationBatch,withdrawn:true)
    precondition(model.all.count == 3 && model.all.first { $0.id == first }?.files.count == 1)
    print("PASS · restoring a withdrawn sidecar does not take ownership of its original photo")

    let still = Component(ext:"HEIC",size:42,hash:"a",file:"live.HEIC",liveID:"pair")
    let movie = Component(ext:"MOV",size:80,hash:"b",file:"live.MOV",liveID:"pair")
    let info = Component(ext:"XMP",size:8,hash:"x",file:"live.XMP")
    let pair = CopyInfo(day:"2026-10-02",files:[still,movie,info])
    var local = Source(name:"Mac",groupID:.local,copies:[pair])
    local.batches = [ImportBatch(input:"card",files:pair.files.map(ImportFile.init),completed:1,
                                   incomplete:false,indexed:true,withdrawn:true)]
    var catalog = Catalog(demo:false,sources:[local])
    func inspect(_ copy:CopyInfo) -> ImportRow {
        let src = Source(name:"Card",groupID:.local,copies:[copy])
        return ImportPlan(input:src,destination:local,library:catalog).rows[0]
    }
    let live = inspect(pair)
    precondition(live.kind == .restore && live.restores.count == 3 && live.writes.isEmpty)
    var conflict = pair
    conflict.files[1].hash = "different"
    precondition(!inspect(conflict).allowed)
    catalog.deleted[still.hash] = Date()
    precondition(inspect(pair).kind == .removed && !inspect(pair).allowed)
    print("PASS · Live Photo restoration keeps the entire pair and sidecar, conflicts and deletions stay blocked")
}
