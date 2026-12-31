import Foundation

@MainActor
func exerciseTrashPurge(_ base:URL) async throws {
    let fm = FileManager.default
    let root = base.resolvingSymlinksInPath().appendingPathComponent("purge")
    let store = try Storage(root:root)
    try store.prepareOriginals()
    let folder = store.originals.appendingPathComponent("2026")
    try fm.createDirectory(at:folder,withIntermediateDirectories:false)
    func fixture(_ name:String,_ bytes:Data) throws -> Component {
        let url = folder.appendingPathComponent(name)
        try bytes.write(to:url)
        return Component(ext:url.pathExtension.uppercased(),size:Int64(bytes.count),hash:try ScannerEngine.digest(url),file:"2026/"+name)
    }
    let sample = try Data(contentsOf:URL(fileURLWithPath:"Resources/Samples/0.jpg"))
    let photo = try fixture("test.jpg",sample)
    let motion = try fixture("test.mov",Data("motion".utf8))
    let side = try fixture("test.xmp",Data("edited".utf8))
    let other = try fixture("other.png",Data("other".utf8))
    let files = [photo,motion,side]
    let paths = files.map { store.originals.appendingPathComponent($0.file) }
    let copy = CopyInfo(day:"2026-01-02",files:files)
    var mac = Source(name:"Mac",groupID:.local,path:store.originals.path,copies:[copy,CopyInfo(day:copy.day,files:[other])],
                     previousCopies:[copy],medium:.mac,managedLocation:.app)
    mac.batches = [ImportBatch(input:"card",files:files.map(ImportFile.init),completed:1,incomplete:false,indexed:true)]
    var value = Catalog(demo:false,sources:[mac])
    let id = photo.hash
    precondition((try? TrashPlan([id],in:value)) == nil)
    value.deleted[id] = Date()
    value.favorites.insert(id)
    value.projects = [MediaProject(name:"Test",members:[id])]
    let plan = try TrashPlan([id],in:value)
    precondition(plan.count == 3 && plan.favorites == 1 && plan.bytes == sample.count+12)
    let outside = root.appendingPathComponent("input.jpg")
    try sample.write(to:outside)
    let extra = Source(name:"只读目录",groupID:.local,path:base.path+"/input",copies:[copy],medium:.mac)
    var otherCatalog = Catalog(demo:false,sources:[extra])
    otherCatalog.deleted = value.deleted
    let safe = try TrashPlan([id],in:otherCatalog)
    precondition(safe.targets.isEmpty && safe.count == 0 && (try? safe.stage(in:root)) == nil)
    let readonly = try safe.result()
    precondition(readonly.sources[0].copies.count == 1 && readonly.assets().isEmpty)
    otherCatalog.sources.append(mac)
    let mixed = try TrashPlan([id],in:otherCatalog)
    let updated = try mixed.result()
    precondition(mixed.retained == [id] && updated.deleted[id] == nil && updated.sources[0].copies.count == 1)
    precondition(updated.assets().map(\.id) == [other.hash] && updated.current.pendingCleanup?[id] != nil)
    var cloud = Source(name:"云盘",groupID:.cloud,connected:false,medium:.cloud)
    cloud.inventory = Inventory(date:Date(),origin:"导入清单",files:[.init(path:"云相册/test.jpg",size:photo.size)])
    var nas = Source(name:"NAS",groupID:.nas,path:base.path+"/nas",connected:false,copies:[copy],medium:.network)
    var network = Catalog(demo:false,sources:[mac,nas,cloud])
    network.deleted = value.deleted
    let localOnly = try TrashPlan([id],in:network)
    precondition(localOnly.targets.map(\.id) == [mac.id])
    var after = try localOnly.result()
    let history = after.current.pendingCleanup![id]!
    precondition(history.locations[cloud.id]?.paths == ["云相册/test.jpg"] && history.locations[nas.id]?.paths.count == 3)
    precondition(after.sources[1].copies.count == 1 && after.assets().map(\.id) == [other.hash])
    precondition(history.locations[cloud.id]?.uncertain == true && history.locations[nas.id]?.uncertain == false)
    nas.scanned = Date().addingTimeInterval(10)
    nas.copies = []
    after.libraries[0].refreshPurgeLocations([nas])
    precondition(after.current.pendingCleanup?[id]?.locations[nas.id]?.missing == false)
    nas.connected = true
    after.libraries[0].refreshPurgeLocations([nas])
    precondition(after.current.pendingCleanup?[id]?.locations[nas.id]?.missing == true)
    after.libraries[0].resolveCleanup(nas.id,for:id)
    nas.copies = [copy]
    after.libraries[0].refreshPurgeLocations([nas])
    precondition(after.current.pendingCleanup?[id]?.locations[nas.id] == nil)
    print("PASS · backup evidence, offline safety, missing flags and permanent dismissal")
    var noHits = network
    noHits.sources[1].copies = []
    noHits.sources[2].inventory = nil
    let minimal = try TrashPlan([id],in:noHits).result()
    precondition(minimal.current.pendingCleanup == nil && minimal.current.suppressedIDs == [id,motion.hash])
    let raw = try Snapshot(minimal).catalog
    let text = String(decoding:raw,as:UTF8.self)
    precondition(!text.contains("test.jpg") && !text.contains("purgeHistory") && !text.contains("test.mov"))
    let packed = try JSONDecoder().decode(Data.self,from:JSONEncoder().encode(minimal.current.deletedHashes))
    precondition(packed.count == 64)
    let roundTrip = try JSONDecoder().decode(Catalog.self,from:raw)
    precondition(roundTrip.current.suppressedIDs == [id,motion.hash])
    let malformed = try JSONEncoder().encode(Data(count:33))
    precondition((try? JSONDecoder().decode(DeletionIndex.self,from:malformed)) == nil)
    var old = Catalog(demo:false)
    let oldRecord = PurgeRecord(name:"old.jpg",size:1,year:2024,motion:motion.hash,date:Date(),
        locations:[nas.id:.init(name:nas.name,paths:[]),cloud.id:.init(name:cloud.name,paths:["old.jpg"],checked:Date())])
    old.libraries[0].purgeHistory = [id:oldRecord,other.hash:PurgeRecord(name:"again.png",size:2,year:2025,motion:nil,date:Date(),reimported:Date())]
    try store.save(old)
    let defaults = UserDefaults(suiteName:"test-"+UUID().uuidString)!
    let cleanup = try Model(store,sample:false,defaults:defaults)
    let migrated = try store.load(false)!
    precondition(!migrated.migratedDeletions && migrated.current.purgeHistory == nil && migrated.current.pendingCleanup == nil)
    precondition(migrated.current.suppressedIDs == [id,motion.hash])
    precondition(cleanup.cat.current.suppressedIDs == migrated.current.suppressedIDs)
    print("PASS · packed SHA-256 only, no unrelated remote tasks, old records compacted, malformed index rejected")

    let pending = try localOnly.result()
    try cleanup.commit(pending)
    cleanup.go(.trash)
    let still = LocalPreview.poster(id,in:store.cache)
    let video = LocalPreview.movie(motion.hash,in:store.cache)
    precondition(localOnly.cleanPreviews(in:store.cache,after:pending) && !LocalPreview.present(still))
    try sample.write(to:still)
    try sample.write(to:video)
    precondition(localOnly.cleanPreviews(in:store.cache,after:pending))
    precondition(LocalPreview.present(still) && !LocalPreview.present(video))
    cleanup.resolveCleanup(nas.id,for:id)
    precondition(LocalPreview.present(still) && cleanup.cat.current.pendingCleanup?[id]?.locations.count == 1)
    cleanup.resolveCleanup(cloud.id,for:id)
    precondition(!LocalPreview.present(still) && cleanup.cat.current.pendingCleanup == nil)
    let compact = try store.load(false)!
    precondition(compact.current.suppressedIDs == [id,motion.hash] && compact.current.pendingCleanup == nil)
    print("PASS · only an existing poster survives open tasks, last confirmation removes it and preserves fingerprint")
    precondition((try? plan.stage(in:base)) == nil)
    try Data("change".utf8).write(to:paths[1])
    precondition((try? plan.stage(in:root)) == nil && paths.allSatisfy { fm.fileExists(atPath:$0.path) })
    try Data("motion".utf8).write(to:paths[1])
    try fm.removeItem(at:paths[0])
    try fm.createSymbolicLink(at:paths[0],withDestinationURL:outside)
    precondition((try? plan.stage(in:root)) == nil)
    try fm.removeItem(at:paths[0])
    try fm.linkItem(at:outside,to:paths[0])
    precondition((try? plan.stage(in:root)) == nil)
    try fm.removeItem(at:paths[0])
    try sample.write(to:paths[0])
    let staged = try plan.stage(in:root)
    precondition(paths.allSatisfy { !fm.fileExists(atPath:$0.path) })
    try staged.finish(delete:false)
    precondition(paths.allSatisfy { fm.fileExists(atPath:$0.path) })
    print("PASS · purge checks trash, ownership, digest, symlinks, hard links and rollback")

    try store.save(value)
    let m = try Model(store,sample:false,defaults:defaults)
    m.reviewTrash([id])
    precondition(m.trashPlan == nil)
    m.go(.trash)
    m.reviewTrash([id])
    let oldPlan = m.trashPlan!
    try m.commit(m.cat)
    m.confirmPurge(oldPlan)
    precondition(!m.busy && paths.allSatisfy { fm.fileExists(atPath:$0.path) })
    let preview = LocalPreview.poster(id,in:store.cache)
    try sample.write(to:preview)
    let clip = LocalPreview.movie(motion.hash,in:store.cache)
    try Data("movie".utf8).write(to:clip)
    let index = PhotoAnalyzer.indexURL(m.cat,root:root)
    let result = PhotoAnalysis(tags:["山"],fingerprint:0,tones:Array(repeating:0,count:81),sharpness:10,clipping:0,classified:true)
    try PropertyListEncoder().encode([id:result,other.hash:result]).write(to:index)
    m.reviewTrash([id])
    m.confirmPurge(m.trashPlan!)
    await m.job?.value
    let saved = try store.load(false)!
    precondition(!m.busy && m.visible.isEmpty && saved.assets().map(\.id) == [other.hash])
    precondition(saved.deleted.isEmpty && saved.favorites.isEmpty && saved.projects[0].members.isEmpty)
    precondition(saved.sources[0].batches?.isEmpty == true && !fm.fileExists(atPath:preview.path))
    precondition(!fm.fileExists(atPath:clip.path))
    let found = try PropertyListDecoder().decode([String:PhotoAnalysis].self,from:Data(contentsOf:index))
    precondition(Set(found.keys) == [other.hash] && saved.current.pendingCleanup == nil && saved.current.purgeHistory == nil)
    precondition(paths.allSatisfy { !fm.fileExists(atPath:$0.path) })
    precondition((try? Data(contentsOf:outside)) == sample && fm.fileExists(atPath:folder.appendingPathComponent("other.png").path))
    let leftovers = try fm.contentsOfDirectory(atPath:store.originals.path)
    precondition(leftovers == ["2026"])
    print("PASS · confirmed purge removes Live Photo, XMP and preview, keeps unrelated files and persists after reopen")

    let input = base.appendingPathComponent("renamed-card")
    try fm.createDirectory(at:input,withIntermediateDirectories:false)
    try sample.write(to:input.appendingPathComponent("renamed.jpg"))
    let source = Source(name:"card",groupID:.local,path:input.resolvingSymlinksInPath().path)
    let scanned = try await ScannerEngine.scan(source,cache:store.cache,skipPreviews:saved.current.suppressedPreviews) { _ in }
    precondition(!fm.fileExists(atPath:preview.path))
    let incoming = ImportPlan(input:scanned,destination:after.sources[0],library:after)
    precondition(incoming.rows[0].allowed && !incoming.rows[0].recommended && incoming.rows[0].previouslyDeleted)
    let session = try await ImportSession.preview(input:source,output:saved.sources[0],library:saved,cache:store.cache) { _ in }
    let row = session.plan.rows[0]
    precondition(row.allowed && !row.recommended && row.previouslyDeleted && row.incoming.id == id)
    precondition(ImportStage.stage(row,selected:[],report:nil) == .optional)
    let report = session.run([row.id]) { _ in }
    precondition(report.finished == [row.id])
    var again = saved
    let verified = try await ScannerEngine.scan(saved.sources[0],cache:store.cache) { _ in }
    try again.recordImport(plan:session.plan,report:report,destination:verified)
    precondition(!again.current.suppressedIDs.contains(id) && again.assets().contains { $0.id == id })
    precondition(fm.fileExists(atPath:preview.path))
    let duplicate = ImportPlan(input:scanned,destination:again.sources[0],library:again)
    precondition(duplicate.rows[0].kind == .duplicate && !duplicate.rows[0].allowed)
    print("PASS · renamed purge match skipped by default, explicit reimport regenerates preview and deduplication")

    var demo = Catalog.example(year:2026)
    demo.addDemoScenes(year:2026)
    demo.deleted["400"] = Date()
    demo.deleted["405"] = Date()
    try store.save(demo)
    let sampleModel = try Model(store,sample:true,defaults:defaults)
    sampleModel.go(.trash)
    sampleModel.reviewTrash(["400","405"])
    let demoPlan = sampleModel.trashPlan!
    precondition((try? demoPlan.stage(in:root)) == nil)
    sampleModel.confirmPurge(demoPlan)
    let reopened = try Model(store,sample:true,defaults:defaults)
    precondition(reopened.all.count == demo.assets().count - 2 && !reopened.all.contains { ["400","405"].contains($0.id) })
    print("PASS · demo purge is simulated and stays removed after reopening")
}
