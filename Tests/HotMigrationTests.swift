import Foundation

func exerciseHotMigration(_ root:URL) async throws {
    let fm = FileManager.default
    let sandbox = root.appendingPathComponent("migration-"+UUID().uuidString)
    try fm.createDirectory(at:sandbox,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:sandbox) }
    let previews = try StagedPreviews(cache:sandbox)
    let pieces = ["活动/原件.JPG","实况/视频.MOV","活动/原件.XMP"]
    func fixture() throws -> (ImportSession,ImportRow,URL,URL) {
        let base = sandbox.appendingPathComponent(UUID().uuidString)
        let source = base.appendingPathComponent("from")
        let destination = base.appendingPathComponent("to")
        try fm.createDirectory(at:destination,withIntermediateDirectories:true)
        var files = [Component]()
        for path in pieces {
            let url = source.appendingPathComponent(path)
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            let data = Data(path.utf8)
            try data.write(to:url)
            files.append(Component(ext:url.pathExtension,size:Int64(data.count),hash:try ScannerEngine.digest(url),file:path))
        }
        let incoming = CopyInfo(day:"2022-03-02",files:files)
        let from = Source(name:"Mac",groupID:.local,path:source.path,copies:[incoming],medium:.mac)
        let to = Source(name:"移动硬盘",groupID:.local,path:destination.path,medium:.disk)
        let context = Catalog(demo:false,sources:[from,to])
        let plan = ImportPlan(input:from,destination:to,library:context)
        let session = try ImportSession(input:DirectoryIdentity(from.path),output:DirectoryIdentity(to.path),plan:plan,
                                        previews:previews,context:context)
        let row = plan.rows[0]
        precondition(row.writes.count == pieces.count)
        let report = session.runRows([row]) { _ in }
        precondition(report.finished == [row.id] && report.files == pieces.count && report.errors.isEmpty,"\(report)")
        return (session,row,source,destination)
    }
    func checkOriginals(_ source:URL) {
        for path in pieces { precondition((try? Data(contentsOf:source.appendingPathComponent(path))) == Data(path.utf8)) }
    }
    let (session,row,source,destination) = try fixture()
    let real = HotMigration(session:session,row:row)
    precondition((try? real.release()) == nil)
    checkOriginals(source)
    print("PASS · hot migration rejects a same-volume destination and retains the entire Live Photo group")
    #if KEPT_TESTING
    // This initializer is absent from production builds. Every test path is
    // inside the disposable test sandbox.
    let migration = HotMigration(session:session,row:row,simulatedVolumes:true)
    try migration.verify()
    checkOriginals(source)
    let cancelled = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        try migration.release()
    }
    do { try await cancelled.value; preconditionFailure("Cancelled migration removed sources") }
    catch is CancellationError {}
    checkOriginals(source)
    try migration.release()
    for write in row.writes {
        precondition(!fm.fileExists(atPath:source.appendingPathComponent(write.part.file).path))
        let data = try Data(contentsOf:destination.appendingPathComponent(write.relative))
        precondition(data == Data(write.part.file.utf8))
    }
    precondition((try? migration.release()) == nil)
    print("PASS · complete Live Photo migration, pre-commit cancellation, destination readback and single-use release")
    for scenario in 0...5 {
        let (session,row,source,destination) = try fixture()
        let move = HotMigration(session:session,row:row,simulatedVolumes:true)
        try move.verify()
        let original = source.appendingPathComponent(pieces[2])
        let copied = destination.appendingPathComponent(row.writes[2].relative)
        let path = sandbox.appendingPathComponent(UUID().uuidString)
        switch scenario {
        case 0: try Data(pieces[2].utf8).write(to:original,options:.atomic)
        case 1: try Data(repeating:99,count:pieces[2].utf8.count).write(to:copied)
        case 2: try fm.linkItem(at:original,to:path)
        case 3:
            try fm.moveItem(at:copied,to:path)
            try fm.createSymbolicLink(at:copied,withDestinationURL:path)
        case 4:
            try fm.moveItem(at:destination,to:path)
            try fm.createDirectory(at:destination,withIntermediateDirectories:false)
        default:
            try fm.moveItem(at:original.deletingLastPathComponent(),to:path)
            try fm.createSymbolicLink(at:original.deletingLastPathComponent(),withDestinationURL:path)
        }
        precondition((try? move.release()) == nil)
        checkOriginals(source)
    }
    print("PASS · migration retains every source after byte changes, same-content replacement, hard links, symlinks and replaced roots")
    #endif
}
