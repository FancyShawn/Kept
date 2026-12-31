import Foundation

@MainActor
func exerciseBatchUndo(_ root:URL) async throws {
    let base = root.appendingPathComponent("batch-undo")
    let store = try Storage(root:base.appendingPathComponent("db"))
    let fm = FileManager.default
    let suite = "BatchUndoTests-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let first = base.appendingPathComponent("first")
    let second = base.appendingPathComponent("second")
    let target = base.appendingPathComponent("work")
    let other = base.appendingPathComponent("other")
    for url in [first,second,target,other] { try fm.createDirectory(at:url,withIntermediateDirectories:true) }
    func photo(_ sample:Int,_ dir:URL,_ name:String) throws {
        try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/\(sample).jpg"),to:dir.appendingPathComponent(name))
    }
    try photo(0,target,"old.jpg")
    try photo(1,target,"existing.jpg")
    try photo(2,other,"replica.jpg")
    try photo(0,first,"renamed.jpg")
    try photo(1,first,"duplicate.jpg")
    try photo(2,first,"replica.jpg")
    try photo(3,first,"fresh.jpg")
    try Data("sidecar".utf8).write(to:first.appendingPathComponent("renamed.XMP"))
    try photo(4,second,"later.jpg")

    func source(_ dir:URL) -> Source {
        Source(name:dir.lastPathComponent,groupID:.local,path:dir.path,medium:.mac)
    }
    func scan(_ directory:Source) async throws -> Source {
        try await ScannerEngine.scan(directory,cache:store.cache) { _ in }
    }
    let work = try await scan(source(target))
    let backup = try await scan(source(other))
    try store.save(Catalog(demo:false,sources:[work,backup]))
    var model = try Model(store,sample:false,defaults:defaults)
    let project = MediaProject(name:"导入测试",separateFolder:true)
    let prior = MediaProject(name:"最初归属")
    try model.saveProject(prior,adding:[backup.copies[0].id])
    try model.saveProject(project)
    @MainActor func destination() -> Source { model.cat.sources.first { $0.id == work.id }! }
    @MainActor func ingest(_ dir:URL,_ expected:Set<String>) async throws -> UUID {
        let session = try await ImportSession.preview(input:source(dir),output:destination(),library:model.cat,cache:store.cache,project:dir == first ? project : nil) { _ in }
        if dir == first {
            precondition(session.plan.rows.contains { $0.kind == .duplicate && $0.incoming.primary == "duplicate.jpg" })
            precondition(session.plan.rows.contains { $0.kind == .fill })
        }
        let selected = Set(session.plan.rows.filter(\.allowed).map(\.id))
        let report = session.run(selected) { _ in }
        precondition(report.finished == selected && report.errors.isEmpty)
        precondition(report.files == expected.count && Set(report.written.map(\.file)) == expected)
        let scanned = try await scan(session.plan.destination)
        var next = model.cat
        let batch = try next.recordImport(plan:session.plan,report:report,destination:scanned)
        precondition(!batch.withdrawn && Set(batch.files.map(\.file)) == expected)
        try model.commit(next)
        return batch.id
    }
    let a = try await ingest(first,["old.XMP","人生相册/项目/导入测试/replica.jpg","人生相册/项目/导入测试/fresh.jpg"])
    let b = try await ingest(second,["人生相册/年度/时间待确认/later.jpg"])
    let freshID = try ScannerEngine.digest(target.appendingPathComponent("人生相册/项目/导入测试/fresh.jpg"))
    let laterID = try ScannerEngine.digest(target.appendingPathComponent("人生相册/年度/时间待确认/later.jpg"))
    let sharedID = backup.copies[0].id
    var edited = model.cat
    edited.favorites.formUnion([freshID,laterID])
    try model.commit(edited)
    func filesOnDisk() throws -> [String:Data] {
        var result = [String:Data]()
        for dir in [first,second,target,other] {
            for case let url as URL in fm.enumerator(at:dir,includingPropertiesForKeys:[.isRegularFileKey])! {
                guard try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { continue }
                result[url.path] = try Data(contentsOf:url)
            }
        }
        return result
    }
    let before = try filesOnDisk()
    let allIDs = Set(model.all.map(\.id))
    precondition(allIDs.count == 5 && a != b)
    precondition(model.all.first { $0.id == sharedID }?.locations.count == 2)
    let oldID = try ScannerEngine.digest(target.appendingPathComponent("old.jpg"))
    @MainActor func members() -> Set<String> {
        Set(model.all.filter { $0.belongs(to:project.id) }.map(\.id))
    }
    precondition(members() == [freshID,oldID,sharedID])
    precondition(model.all.first { $0.id == freshID }?.archiveProject == project.name)
    precondition(model.all.first { $0.id == oldID }?.archiveProject == nil)
    precondition(model.all.first { $0.id == sharedID }?.belongs(to:project.id) == true)
    @MainActor func checkFirstWithdrawn() {
        precondition(members().isEmpty)
        precondition(model.all.first { $0.id == sharedID }?.archiveProject == nil)
        precondition(model.all.first { $0.id == sharedID }?.belongs(to:prior.id) == true)
        let visible = destination().catalogView.copies
        precondition(Set(visible.flatMap(\.files).map(\.file)) == ["old.jpg","existing.jpg","人生相册/年度/时间待确认/later.jpg"])
        precondition(Set(model.all.map(\.id)) == allIDs.subtracting([freshID]))
        precondition(model.all.first { $0.id == sharedID }?.locations.map(\.source.id) == [backup.id])
        precondition(model.all.first { $0.id == laterID }?.favorite == true)
        precondition(model.cat.deleted.isEmpty && model.cat.favorites.contains(freshID))
        precondition(destination().batches?.first { $0.id == a }?.withdrawn == true)
        precondition(destination().batches?.first { $0.id == b }?.withdrawn == false)
    }
    try model.setBatch(a,withdrawn:true)
    checkFirstWithdrawn()
    var rescanned = model.cat
    rescanned.updateSource(try await scan(destination()))
    try model.commit(rescanned)
    model = try Model(store,sample:false,defaults:defaults)
    checkFirstWithdrawn()
    let afterUndo = try filesOnDisk()
    precondition(afterUndo == before)
    print("PASS · per-batch index undo preserves old photo, skipped duplicate, other batch, backup and bytes after rescan and reopen")

    // Simulate a later replacement and another path with the same content.
    // The exact old path/hash pair must not leak back via scan history.
    var candidate = destination()
    let hidden = candidate.copies.first { $0.id == freshID }!
    var replaced = hidden
    replaced.files[0].hash = laterID
    var anotherPath = hidden
    anotherPath.files[0].file = "elsewhere.jpg"
    candidate.copies = [replaced,anotherPath]
    candidate.previousCopies = [hidden]
    let projected = candidate.catalogView
    precondition(projected.copies.count == 2 && (projected.previousCopies ?? []).isEmpty)
    print("PASS · withdrawn files match by source, relative path and hash, including historical copies")

    try model.withdrawDirectory(work.id)
    model = try Model(store,sample:false,defaults:defaults)
    precondition(model.undoDirectory?.id == work.id && model.all.map(\.id) == [sharedID])
    try model.restoreDirectory()
    checkFirstWithdrawn()
    try model.setBatch(a,withdrawn:false)
    precondition(Set(model.all.map(\.id)) == allIDs)
    precondition(model.all.first { $0.id == freshID }?.favorite == true)
    precondition(model.all.first { $0.id == sharedID }?.locations.count == 2)
    precondition(destination().catalogView.copies.first { $0.primary == "old.jpg" }?.files.contains { $0.file == "old.XMP" } == true)
    try model.setBatch(b,withdrawn:true)
    precondition(Set(model.all.map(\.id)) == allIDs.subtracting([laterID]))
    try model.setBatch(b,withdrawn:false)
    precondition(members() == [freshID,oldID,sharedID])
    try model.assignProject(prior.id,to:[freshID,oldID])
    precondition(members() == [sharedID,oldID,freshID])
    try model.assignProject(prior.id,to:[oldID],removing:true)
    try model.assignProject(project.id,to:[oldID],removing:true)
    model = try Model(store,sample:false,defaults:defaults)
    precondition(model.all.first { $0.id == oldID }?.projects.isEmpty == true)
    precondition(model.all.first { $0.id == freshID }?.belongs(to:prior.id) == true)
    try model.deleteProject(project.id)
    precondition(model.all.first { $0.id == sharedID }?.archiveProject == nil)
    precondition(model.all.first { $0.id == sharedID }?.belongs(to:prior.id) == true)
    print("PASS · explicit import, undo, manual reassignment and annual-only survive restart with independent membership")
    precondition(destination().batches?.allSatisfy { $0.projectID == nil } == true)
    print("PASS · import project tracks actual writes including sidecar fills, excludes skipped files, survives undo and restore")
    let afterRestore = try filesOnDisk()
    precondition(afterRestore == before && Set(model.all.map(\.id)) == allIDs)
    print("PASS · directory undo survives restart and restores batch exclusions, component, favorite and replica independently")

    // Index-only fixture. The same operation can span two targets, and a
    // later migration can split a previously single-target operation again.
    var split = Catalog(demo:false)
    split.projects = [project]
    let mac = source(base.appendingPathComponent("split-mac"))
    let disk = source(base.appendingPathComponent("split-disk"))
    let card = source(base.appendingPathComponent("card"))
    let operation = UUID()
    func importedCopy(_ id:String,_ name:String) -> CopyInfo {
        CopyInfo(day:"2022-04-01",files:[Component(ext:"JPG",size:5,hash:id,file:name+".JPG")])
    }
    func record(_ copies:[CopyInfo],at target:Source,operation:UUID?) throws -> ImportBatch {
        var input = card
        input.copies = copies
        let plan = ImportPlan(input:input,destination:target,library:split,project:project)
        let ids = Set(plan.rows.map(\.id))
        let writes = plan.rows.flatMap { $0.writes.map { ImportFile($0.output) } }
        let report = ImportReport(finished:ids,written:writes,files:writes.count)
        return try split.recordImport(plan:plan,report:report,destination:plan.simulatedResult(ids),
                                      operationID:operation)
    }
    let one = try record([importedCopy(freshID,"one")],at:mac,operation:operation)
    let two = try record([importedCopy(sharedID,"two")],at:disk,operation:operation)
    var live = importedCopy(oldID,"live")
    let movie = String(repeating:"a",count:64)
    live.files.append(Component(ext:"MOV",size:10,hash:movie,file:"live.MOV"))
    let single = try record([live,importedCopy(laterID,"still")],at:split.sources[0],operation:nil)
    try model.commit(split)
    let entries = model.importHistory
    let combined = entries.first { $0.id == operation }!
    precondition(one.id != two.id && entries.count == 2 && combined.targets.count == 2)
    precondition(combined.completed == 2 && combined.fileCount == 2)
    try model.setBatch(two.id,withdrawn:true)
    precondition(Set(model.all.map(\.id)) == [oldID,laterID])
    try model.setBatch(operation,withdrawn:false)
    precondition(Set(model.all.map(\.id)) == [oldID,laterID,freshID,sharedID])
    print("PASS · one import on two targets appears once and can be undone by operation or member ID")

    var migrated = model.cat
    let moved = migrated.sources[0].copies.first { $0.id == oldID }!
    let additions = moved.files.map { Addition(part:$0,relative:"2022/迁移后."+$0.ext) }
    let move = ImportRow(incoming:moved,kind:.fresh,detail:"",writes:additions)
    migrated.sources[0].copies.removeAll { $0.id == oldID }
    var relocated = moved
    relocated.files = additions.map(\.output)
    migrated.sources[1].copies.append(relocated)
    migrated.transferHotBatches(from:mac.id,to:disk.id,rows:[move])
    try model.commit(migrated)
    model = try Model(store,sample:false,defaults:defaults)
    let history = model.importHistory.first { $0.id == single.id }!
    precondition(history.started == single.date && history.fileCount == 3 && history.completed == 2)
    precondition(history.targets.count == 2 && history.projectID == project.id && model.importHistory.count == 2)
    precondition(model.all.first { $0.id == oldID }?.belongs(to:project.id) == true)
    try model.setBatch(single.id,withdrawn:true)
    precondition(Set(model.all.map(\.id)) == [freshID,sharedID])
    try model.setBatch(single.id,withdrawn:false)
    precondition(model.all.first { $0.id == oldID }?.files.count == 2)
    precondition(model.all.first { $0.id == oldID }?.locations.first?.source.id == disk.id)
    let unchanged = try filesOnDisk()
    precondition(unchanged == before)
    print("PASS · migrated Live Photo preserves operation date, project, component counts and cross-volume undo after reopen")
}
