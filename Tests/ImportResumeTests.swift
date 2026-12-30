import Foundation

func exerciseImportResume(_ root:URL) throws {
    let fm = FileManager.default
    let dir = root.appendingPathComponent("resume-"+UUID().uuidString,isDirectory:true)
    try fm.createDirectory(at:dir,withIntermediateDirectories:false)
    var catalog = Catalog(demo:false)
    catalog.favorites.insert("PRIVATE-CATALOG")
    var draft = MediaProject(name:"待完成的旅行",keepLocal:false)
    draft.members.insert("PRIVATE-PROJECT")
    let target = Source(name:"目标",groupID:.local,path:"/Volumes/Offline/Originals")
    let input = Source(name:"卡",groupID:.local,path:"/Volumes/KeptOffline/DCIM",
                       copies:[CopyInfo(day:"2026",files:[Component(ext:"JPG",size:100,hash:"PRIVATE-SOURCE",file:"private.jpg")])],
                       medium:.disk,diskUUID:"disk-id")
    let still = Component(ext:"HEIC",size:30,hash:"photo",file:"A/main.HEIC")
    let movie = Component(ext:"MOV",size:70,hash:"motion",file:"A/main.MOV")
    let sidecar = Component(ext:"XMP",size:1,hash:"notes",file:"A/main.XMP")
    let jpeg = Component(ext:"JPG",size:15,hash:"second",file:"B/main.JPG")
    let skipped = Component(ext:"PNG",size:15,hash:"SKIPPED",file:"B/skip.PNG")
    func row(_ files:[Component],kind:ImportClass = .fresh,anchor:[Component]? = nil) -> ImportRow {
        let available = kind != .removed && kind != .duplicate
        let output = files.filter { part in !(anchor ?? []).contains { $0.hash == part.hash } }
        return ImportRow(incoming:CopyInfo(day:"2026-01-01",files:files),kind:kind,detail:"",
                         anchor:anchor.map { CopyInfo(day:"2026-01-01",files:$0) },
                         writes:available ? output.map { Addition(part:$0,relative:$0.file) } : [])
    }
    func plan(_ rows:[ImportRow]) -> ImportPlan {
        ImportPlan(input:input,destination:target,rows:rows,project:draft)
    }
    let live = row([still,movie,sidecar]), photo = row([jpeg]), off = row([skipped])
    let original = plan([live,photo,off])
    let snapshot = ImportResume(plan:original,selected:[live.id,photo.id],catalog:catalog,targetID:target.id,
                                balance:false,draftProject:draft)
    try snapshot.save(in:dir)
    let files = try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)
    precondition(files.count == 1 && files[0].pathExtension == "json")
    let attributes = try fm.attributesOfItem(atPath:files[0].path)
    precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    let json = try String(contentsOf:files[0],encoding:.utf8)
    precondition(!json.contains("PRIVATE-") && !json.contains("SKIPPED"))
    guard let loaded = try ImportResume.load(in:dir,catalog:catalog) else { preconditionFailure("lost checkpoint") }
    precondition(loaded.id == snapshot.id && loaded.count == 2 && !loaded.balance && loaded.targetID == target.id)
    precondition(loaded.projectID == draft.id && loaded.draftProject?.name == draft.name && loaded.draftProject?.keepLocal == false)
    precondition(loaded.source.copies.isEmpty && loaded.source.diskUUID == "disk-id" && loaded.source.path == input.path)
    var other = catalog
    other.workspaceID = UUID()
    let wrongWorkspace = try ImportResume.load(in:dir,catalog:other)
    other = catalog
    other.activeIndex = 1
    let wrongLibrary = try ImportResume.load(in:dir,catalog:other)
    try ImportResume.clear(in:dir,catalog:other)
    precondition(wrongWorkspace == nil && wrongLibrary == nil)
    print("PASS · offline import checkpoint is private, minimal, workspace-scoped and restores disk, project and strategy")

    let again = row([still,sidecar,movie]), second = row([jpeg])
    let rechecked = plan([off,second,again])
    precondition(loaded.selection(in:rechecked) == [second.id,again.id])
    var changed = movie
    changed.hash = "replacement"
    var moved = jpeg
    moved.file = "C/main.JPG"
    let unsafe = plan([row([still,changed,sidecar]),row([still,movie]),row([moved]),row([jpeg],kind:.removed),
                       row([still,sidecar,movie],kind:.review),row([jpeg],kind:.replica),off])
    precondition(loaded.selection(in:unsafe).isEmpty && loaded.completedCount(in:unsafe) == 0)
    var wrongInput = input
    wrongInput.diskUUID = "wrong-disk"
    precondition(loaded.selection(in:ImportPlan(input:wrongInput,destination:target,rows:[photo],project:draft)).isEmpty)
    precondition(loaded.selection(in:ImportPlan(input:input,destination:target,rows:[photo],project:nil)).isEmpty)
    let partial = row([still,movie,sidecar],kind:.fill,anchor:[still])
    let duplicate = row([jpeg],kind:.duplicate,anchor:[jpeg])
    let restarted = plan([partial,duplicate])
    precondition(loaded.selection(in:restarted) == [partial.id] && loaded.completedCount(in:restarted) == 1)
    precondition(loaded.completedCount(in:plan([row([jpeg],kind:.duplicate)])) == 0)
    let remaining = loaded.removing(finished:[second.id],from:rechecked)
    precondition(remaining.id == loaded.id && remaining.count == 1)
    try remaining.save(in:dir)
    let recovered = try ImportResume.load(in:dir,catalog:catalog)
    precondition(recovered?.selection(in:rechecked) == [again.id])
    try remaining.removing(finished:[partial.id],from:restarted).save(in:dir)
    let cleared = try ImportResume.load(in:dir,catalog:catalog)
    precondition(cleared == nil)
    print("PASS · resumed selections match entire logical assets, exclude deselections, changes and duplicates, and retire completed rows")

    try snapshot.save(in:dir)
    let foreign = dir.appendingPathComponent("unrelated")
    try fm.moveItem(at:files[0],to:foreign)
    try fm.createSymbolicLink(at:files[0],withDestinationURL:foreign)
    do {
        _ = try ImportResume.load(in:dir,catalog:catalog)
        preconditionFailure("followed a substituted checkpoint")
    } catch is CatalogError {}
    try ImportResume.clear(in:dir,catalog:catalog)
    try ImportResume.clear(in:dir,catalog:catalog)
    let preserved = try String(contentsOf:foreign,encoding:.utf8)
    precondition(preserved == json || (preserved.contains("motion") && preserved.contains("photo")))
    print("PASS · clearing a substituted import checkpoint cannot remove an unrelated file")
}
