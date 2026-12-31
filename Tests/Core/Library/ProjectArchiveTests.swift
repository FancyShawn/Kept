import Foundation

@MainActor
func exerciseProjectArchive(_ temp:URL) async throws {
    let root = temp.resolvingSymlinksInPath().appendingPathComponent("project-archive")
    let store = try Storage(root:root)
    try store.prepareOriginals()
    let home = store.originals
    func make(_ ext:String) throws -> Component {
        let name = "shot."+ext
        let bytes = Data(name.utf8)
        let file = home.appendingPathComponent(name)
        try bytes.write(to:file)
        return Component(ext:ext,size:Int64(bytes.count),hash:try ScannerEngine.digest(file),file:name)
    }
    let parts = try ["HEIC","MOV","XMP"].map(make)
    let copy = CopyInfo(day:"2026-05-20",files:parts)
    var local = Source(name:"Mac",groupID:.local,path:home.path,copies:[copy],medium:.mac,managedLocation:.app)
    local.batches = [ImportBatch(input:"sample",files:parts.map(ImportFile.init),completed:1,incomplete:false,indexed:true)]
    var catalog = Catalog(demo:false,sources:[local])
    let project = MediaProject(name:"日本旅行",members:[copy.id])
    let other = MediaProject(name:"投稿",members:[copy.id])
    catalog.projects = [project,other]
    try store.save(catalog)
    let archive = try ProjectArchive(catalog,assets:catalog.assets(),ids:[copy.id],project:project.id)
    precondition(archive.moves.count == 3 && archive.recorded.sources[0].copies[0].primary == copy.primary)
    let proposed = archive.recorded.assets().first!
    precondition(proposed.archiveProject == project.name && proposed.projects.count == 2)
    let dest = home.appendingPathComponent("人生相册/项目/日本旅行")
    try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
    let collision = dest.appendingPathComponent("shot.MOV")
    try Data("keep".utf8).write(to:collision)
    do {
        try await archive.execute(root:root) { _ in preconditionFailure() }
        preconditionFailure()
    } catch {}
    precondition((try? String(contentsOf:collision)) == "keep")
    precondition(!FileManager.default.fileExists(atPath:dest.appendingPathComponent("shot.HEIC").path))
    try FileManager.default.removeItem(at:collision)
    var reachedSave = false
    do {
        try await archive.execute(root:root) { _ in reachedSave = true; throw CatalogError("rollback") }
        preconditionFailure()
    } catch {}
    precondition(reachedSave)
    for part in parts { precondition((try? ScannerEngine.digest(home.appendingPathComponent(part.file))) == part.hash) }
    try await archive.execute(root:root) { try store.save($0) }
    let saved = try store.load(false)!
    let item = saved.assets().first!
    precondition(item.archiveProject == project.name && item.projects.count == 2)
    precondition(Set(saved.sources[0].batches![0].files) == Set(item.files.map(ImportFile.init)))
    for part in parts { precondition((try? ScannerEngine.digest(dest.appendingPathComponent(part.name))) == part.hash) }
    let changed = try ProjectArchive(saved,assets:[item],ids:[item.id],project:other.id)
    precondition(changed.recorded.assets().first?.archiveProject == other.name)
    let years = try ProjectArchive(saved,assets:[item],ids:[item.id],project:nil)
    try await years.execute(root:root) { try store.save($0) }
    let annual = try store.load(false)!.assets().first!
    precondition(annual.archiveProject == nil && annual.projects.count == 2)
    precondition(annual.files.allSatisfy { $0.file.hasPrefix("人生相册/年度/2026/05/") })
    local.connected = true
    local.path = ""
    local.managedLocation = nil
    local.batches = nil
    for i in parts.indices { local.copies[0].files[i].hash = String(i+1) }
    var demo = Catalog(demo:true,sources:[local])
    demo.projects = [MediaProject(id:project.id,name:project.name,members:["1"])]
    let example = try ProjectArchive(demo,assets:demo.assets(),ids:["1"],project:project.id)
    try await example.execute(root:root) { value in
        precondition(value.demo && value.sources[0].copies[0].primary == "人生相册/项目/日本旅行/shot.HEIC")
    }
    precondition(!FileManager.default.fileExists(atPath:collision.path))
    print("PASS · project and date filing, verified Live Photo move, rollback, batch links and demo isolation")
}
