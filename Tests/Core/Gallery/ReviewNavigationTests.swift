import Foundation

@MainActor
func exerciseReviewNavigation(_ temp:URL) async throws {
    let suite = "KeptReviewTests-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let model = try Model(Storage(root:temp.appendingPathComponent("review")),sample:true,defaults:defaults)
    let demo = model.cat
    let incomplete = model.all.filter { $0.kind == .live && $0.status(.nas) == .partial }
    precondition(incomplete.count == 3 && model.reviewItems.isEmpty)
    for item in incomplete {
        let copy = item.locations.first { $0.source.groupID == .nas }!
        precondition(item.missingComponent(at:copy) == "MOV")
        let detail = item.backupDetail(in:demo.group(.nas)!,gap:.missing)
        precondition(detail.name.hasSuffix(".MOV") && detail.status == "缺 MOV")
        precondition(BackupGap(item,in:demo.group(.nas)!,year:model.current) == .missing)
    }
    model.recheck(demo.sources.first { $0.groupID == .nas }!) { _ in preconditionFailure("Demo requested real evidence") }
    let recorded = try model.store.load(true)
    let checked = recorded?.sources.first { $0.groupID == .nas }
    precondition(model.demo && model.job == nil && recorded?.current.revision == demo.current.revision + 1)
    precondition(checked?.lastCheck == model.cat.sources.first(where:{ $0.groupID == .nas })?.lastCheck)
    precondition(checked?.copies.map(\.id) == demo.sources.first(where:{ $0.groupID == .nas })?.copies.map(\.id))
    let personal = try model.store.load(false)
    precondition(personal == nil)
    for group in demo.groups where group.medium == .network || group.medium == .cloud {
        let counts = GroupCoverage(group,assets:model.all,year:model.current)
        model.go(.needs)
        model.groupFilter = (group.id,.missing)
        precondition(model.visible.count == counts.missing && counts.missing > 0)
        precondition(model.visible.allSatisfy { BackupGap($0,in:group,year:model.current) == .missing })
    }
    model.go(.smart)
    var video = CopyInfo(day:"2025-10-02",files:[Component(ext:"MP4",size:10,hash:"4",file:"2024.mp4")])
    video.dateEvidence = "拍摄日期与文件名不同，待核对"
    let mac = Source(name:"Mac",groupID:.local,copies:[video],medium:.mac)
    let nas = Source(name:"NAS",groupID:.nas,connected:false,medium:.network)
    var videoLibrary = Catalog(demo:true,sources:[mac,nas])
    model.apply(videoLibrary)
    precondition(model.visible.isEmpty && model.reviewItems.map(\.id) == [video.id])
    let coverage = GroupCoverage(videoLibrary.group(.nas)!,assets:model.all,year:model.current)
    precondition(coverage.missing == 0 && coverage.unknown == 1)
    model.go(.issues)
    model.search = "no-match"
    model.apply(videoLibrary)
    precondition(model.section == .issues && model.visible.isEmpty)
    model.go(.issues)
    precondition(model.visible.first?.kind == .video)
    try model.setYear(2025,for:video.id)
    precondition(model.reviewItems.isEmpty && model.section == .smart)
    videoLibrary.deleted[video.id] = Date()
    model.apply(videoLibrary)
    precondition(model.reviewItems.isEmpty)
    print("PASS · missing NAS MOVs are backup gaps only, video date conflicts remain reviewable")

    // A real sidecar keeps the filesystem check independent of Live Photo metadata fixtures.
    let fm = FileManager.default
    let from = temp.appendingPathComponent("review-local")
    let to = temp.appendingPathComponent("review-nas")
    for folder in [from,to] { try fm.createDirectory(at:folder,withIntermediateDirectories:true) }
    let image = from.appendingPathComponent("2026-05-04.jpg")
    let sidecar = from.appendingPathComponent("2026-05-04.xmp")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/0.jpg"),to:image)
    try Data("test metadata".utf8).write(to:sidecar)
    try fm.copyItem(at:image,to:to.appendingPathComponent("2026-05-04.jpg"))
    let local = try await ScannerEngine.scan(Source(name:"Mac",groupID:.local,path:from.path,medium:.mac),
                                             cache:model.store.cache) { _ in }
    let target = Source(name:"NAS",groupID:.nas,path:to.path,medium:.network)
    model.apply(Catalog(demo:false,sources:[local,target]))
    model.managing = true
    model.scan(target)
    await model.job?.value
    precondition(model.all.count == 1 && model.all[0].status(.nas) == .partial)
    precondition(model.reviewItems.isEmpty)
    let prior = model.cat.sources[1]
    try fm.moveItem(at:to,to:temp.appendingPathComponent("review-offline"))
    let failed = try? await ScannerEngine.scan(prior,cache:model.store.cache) { _ in }
    precondition(failed == nil && model.all[0].status(.nas) == .partial)
    try fm.moveItem(at:temp.appendingPathComponent("review-offline"),to:to)
    try fm.copyItem(at:sidecar,to:to.appendingPathComponent("2026-05-04.xmp"))
    precondition(model.all[0].status(.nas) == .partial)
    var listed = model.cat
    listed.sources[1].inventory = try Inventory.folder(prior) { _ in }
    precondition(listed.sources[1].recheckMode(in:listed) == .directory)
    var cloud = prior
    cloud.medium = .cloud
    precondition(cloud.recheckMode(in:listed) == .chooseEvidence)
    cloud.path = ""
    precondition(cloud.recheckMode(in:listed) == .chooseEvidence)
    let match = listed.assets()[0]
    precondition(match.status(.nas) == .listed && match.needsBackup(model.current))
    model.recheck(target) { _ in preconditionFailure("Verified NAS should repeat its last scan") }
    await model.job?.value
    precondition(model.all[0].status(.nas) == .full && !model.all[0].needsBackup(model.current))
    print("PASS · a manual sidecar copy requires successful content verification, not a listing")
}
