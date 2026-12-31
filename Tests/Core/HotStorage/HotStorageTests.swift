import Foundation

@MainActor
func exerciseHotStorage(_ root:URL) async throws {
    #if KEPT_TESTING
    enum Case { case balanced, incomingOnly, replacedDisk, changedSource, removedIncoming }
    let fm = FileManager.default
    let suite = "KeptHotStorage-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }

    for scenario in [Case.balanced,.incomingOnly,.replacedDisk,.changedSource,.removedIncoming] {
        let base = root.appendingPathComponent("balance-"+UUID().uuidString)
        let work = base.appendingPathComponent("Mac")
        let disk = base.appendingPathComponent("HD1")
        let card = base.appendingPathComponent("HD2")
        for dir in [work,disk,card] { try fm.createDirectory(at:dir,withIntermediateDirectories:true) }
        let old = work.appendingPathComponent("2022-02-22.jpg")
        let xmp = work.appendingPathComponent("2022-02-22.xmp")
        let fresh = card.appendingPathComponent("2026-11-22.jpg")
        // Moving the old photo must free enough space for the incoming one.
        let samples = try [9, 25].map { try Data(contentsOf:URL(fileURLWithPath:"Resources/Samples/\($0).jpg")) }
            .sorted { $0.count > $1.count }
        let original = samples[0], recent = samples[1]
        try original.write(to:old)
        try Data("sidecar".utf8).write(to:xmp)
        try recent.write(to:fresh)
        try fm.setAttributes([.posixPermissions:0o444],ofItemAtPath:fresh.path)
        try fm.setAttributes([.posixPermissions:0o555],ofItemAtPath:card.path)
        defer { try? fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:card.path) }

        let store = try Storage(root:base.appendingPathComponent("database"))
        let staged = try StagedPreviews(cache:store.cache)
        func scan(_ directory:URL,_ medium:Medium) async throws -> Source {
            let source = Source(name:directory.lastPathComponent,groupID:.local,path:directory.path,medium:medium)
            return try await ScannerEngine.scan(source,cache:staged.root,forImport:true) { _ in }
        }
        var mac = try await scan(work,.mac)
        let hd1 = try await scan(disk,.disk)
        let hd2 = try await scan(card,.disk)
        let oldCopy = mac.copies[0], newCopy = hd2.copies[0]
        precondition(oldCopy.files.count == 2 && oldCopy.day == "2022-02-22" && newCopy.day == "2026-11-22")
        precondition(LocalPreview.present(LocalPreview.poster(newCopy.id,in:staged.root)))
        let prior = ImportBatch(input:"原先的导入",files:oldCopy.files.map(ImportFile.init),completed:1,incomplete:false,indexed:true)
        mac.batches = [prior]
        var catalog = Catalog(demo:false,sources:[mac,hd1])
        catalog.favorites.insert(oldCopy.id)
        // Simulate the user's 5% free Mac and 70% free HD1 on a single
        // temporary volume. The actual reads, writes and DB commits are real.
        let unit = Int64(recent.count)/4
        let settings = HotSettings(macID:mac.id,diskIDs:[hd1.id],recentMonths:6,reserveBytes:unit)
        catalog.libraries[0].hotStorage = settings
        try store.save(catalog)
        let model = try Model(store,sample:false,defaults:defaults)
        let targets = try [HotTarget(source:mac,identity:DirectoryIdentity(work.path),
                                     volume:.init(id:mac.id,total:unit*20,free:unit,reserve:unit)),
                           HotTarget(source:hd1,identity:DirectoryIdentity(disk.path),
                                     volume:.init(id:hd1.id,total:unit*20,free:unit*14,reserve:unit))]
        let session = try HotSession(catalog:model.cat,settings:settings,input:DirectoryIdentity(card.path),source:hd2,
                                     targets:targets,previews:staged,skipped:[],recentSince:"2026-06-01",project:nil)
        let ids = Set(session.plan.rows.filter(\.recommended).map(\.id))
        let balance = scenario != .incomingOnly
        let proposal = HotProposal(session:session,ids:ids)
        precondition(proposal.needsReview && proposal.smart.moveCount == 1 && proposal.direct?.moveCount == 0)
        let smart = proposal.placement(ids.first!,balance:true)
        let direct = proposal.placement(ids.first!,balance:false)
        precondition(smart?.target.id == mac.id && smart?.index == 0)
        precondition(direct?.target.id == hd1.id && direct?.index == 1)
        precondition(proposal.movedYears(proposal.smart.moves[hd1.id] ?? []) == "2022 年 · ")
        precondition(smart?.row.writes.first?.relative == proposal.smart.incoming[mac.id]?.first?.writes.first?.relative)
        precondition(proposal.placement(UUID(),balance:true) == nil)
        let plan = proposal.plan(balance)
        let target = balance ? mac : hd1
        precondition(ids.count == 1 && plan.unplaced.isEmpty && plan.moveCount == (balance ? 1 : 0))
        precondition(plan.incoming[target.id]?.first?.incoming.id == newCopy.id)
        if balance { precondition(plan.moves[hd1.id]?.first?.incoming.id == oldCopy.id) }
        let incoming = URL(fileURLWithPath:target.path).appendingPathComponent(plan.incoming[target.id]![0].writes[0].relative)

        if scenario == .replacedDisk {
            try fm.moveItem(at:disk,to:base.appendingPathComponent("disconnected"))
            try fm.createDirectory(at:disk,withIntermediateDirectories:false)
        } else if scenario == .changedSource {
            try Data("changed".utf8).write(to:xmp)
        }
        let execution = HotExecution(session:session,distribution:plan,simulatedVolumes:true)
        if scenario == .removedIncoming {
            try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:card.path)
            try fm.moveItem(at:fresh,to:card.appendingPathComponent("renamed.jpg"))
            let refused = await execution.execute(model:model) { _ in }
            let files = try fm.contentsOfDirectory(atPath:disk.path)
            precondition(!refused.report.warning.isEmpty && refused.moved == 0 && files.isEmpty)
            precondition((try? Data(contentsOf:old)) == original && fm.fileExists(atPath:xmp.path))
            print("PASS · missing incoming file stops before the first migration copy")
            continue
        }
        let result = await execution.execute(model:model) { _ in }
        let inputBytes = try Data(contentsOf:fresh)
        let sourceListing = try fm.contentsOfDirectory(atPath:card.path)
        precondition(inputBytes == recent && sourceListing == [fresh.lastPathComponent])
        if scenario == .replacedDisk || scenario == .changedSource {
            precondition(!result.report.warning.isEmpty && result.report.files == 0 && result.moved == 0)
            precondition((try? Data(contentsOf:old)) == original && !fm.fileExists(atPath:incoming.path))
            precondition((try? Data(contentsOf:xmp)) == Data((scenario == .changedSource ? "changed" : "sidecar").utf8))
            let contents = try fm.contentsOfDirectory(atPath:disk.path)
            precondition(contents.isEmpty || scenario == .changedSource)
            precondition(model.importHistory.count == 1 && model.all.count == 1)
            continue
        }
        precondition(result.report.warning.isEmpty && result.report.errors.isEmpty && result.report.finished == ids,"\(result.report)")
        precondition(result.report.files == 1 && result.moved == (balance ? 1 : 0))
        precondition((try? Data(contentsOf:incoming)) == recent && model.all.count == 2)
        if balance {
            precondition(!fm.fileExists(atPath:old.path) && !fm.fileExists(atPath:xmp.path))
            for write in plan.moves[hd1.id]![0].writes {
                let saved = try Data(contentsOf:disk.appendingPathComponent(write.relative))
                precondition(saved == (write.part.ext == "XMP" ? Data("sidecar".utf8) : original))
            }
        } else {
            precondition((try? Data(contentsOf:old)) == original && (try? Data(contentsOf:xmp)) == Data("sidecar".utf8))
        }
        let reopened = try Model(Storage(root:store.root),sample:false,defaults:defaults)
        precondition(reopened.importHistory.count == 2)
        precondition(reopened.all.first { $0.id == newCopy.id }?.locations.first?.source.id == target.id)
        let resident = reopened.all.first { $0.id == oldCopy.id }!
        precondition(resident.favorite && resident.locations.count == 1 && resident.locations[0].source.id == (balance ? hd1.id : mac.id))
        let operation = result.operationID!
        try reopened.setBatch(operation,withdrawn:true)
        precondition(reopened.all.map(\.id) == [oldCopy.id] && fm.fileExists(atPath:incoming.path))
        try reopened.setBatch(operation,withdrawn:false)
        try reopened.setBatch(prior.id,withdrawn:true)
        precondition(reopened.all.map(\.id) == [newCopy.id])
        try reopened.setBatch(prior.id,withdrawn:false)
        precondition(reopened.all.count == 2)
        print(balance ? "PASS · migrated 2022 JPEG/XMP to HD1 before importing 2026 from read-only HD2 to Mac, reopen and separate undo" :
                        "PASS · incoming-only import leaves 2022 on Mac, routes 2026 to HD1 and keeps HD2 unchanged")
    }
    print("PASS · changed original or substituted disk stops the confirmed migration before release or new import")
    #endif
}
