import Foundation

@MainActor
func exerciseExports(_ temp:URL) async throws {
    let fm = FileManager.default
    let root = temp.appendingPathComponent("export-case")
    let store = try Storage(root:root.appendingPathComponent("app"))
    let output = root.appendingPathComponent("out")
    let input = store.originals
    try store.prepareOriginals()
    try fm.createDirectory(at:output,withIntermediateDirectories:true)
    func part(_ name:String,_ bytes:String) throws -> Component {
        let file = input.appendingPathComponent(name)
        try Data(bytes.utf8).write(to:file)
        return Component(ext:file.pathExtension.uppercased(),size:Int64(bytes.utf8.count),hash:try ScannerEngine.digest(file),file:name)
    }
    let parts = try [part("one.HEIC","photo"),part("one.MOV","film"),part("one.XMP","tags")]
    let copy = CopyInfo(day:"2024-01-01",files:parts)
    let second = CopyInfo(day:"2023",files:[try part("two.jpg","offline")])
    let source = Source(name:"Mac",groupID:.local,path:input.path,copies:[copy,second],medium:.mac,managedLocation:.app)
    let cat = Catalog(demo:false,sources:[source])
    try store.save(cat)
    try fm.removeItem(at:input.appendingPathComponent("two.jpg"))
    let suite = "KeptExport-"+UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let model = try Model(store,sample:false,defaults:prefs)
    for demo in [false,true] {
        try model.openLibrary(demo,rememberSelection:false)
        precondition(model.exportRequest == nil)
        let selected = demo ? Array(model.all.filter { !$0.conflict && $0.locations.contains { $0.source.medium == .mac } }.prefix(2)) : model.all
        let ids = Set(selected.map(\.id))
        precondition(ids.count == 2)
        let project = MediaProject(name:"跨年精选")
        try model.saveProject(project,adding:ids)
        try model.saveProject(MediaProject(name:"投稿"),adding:ids)
        model.openProject(project.id)
        model.search = "过滤全部"
        model.openExport([],project:project.id)
        let request = model.exportRequest!
        precondition(request.items.count == 2 && request.items.allSatisfy { $0.projects.count >= 2 })
        let job = OriginalExport(catalog:model.cat,items:request.items,root:store.root)
        let existing = output.appendingPathComponent("one.XMP")
        if !demo { try Data("keep".utf8).write(to:existing) }
        let before = try fm.contentsOfDirectory(atPath:output.path)
        let manifest = output.appendingPathComponent("project.json")
        try job.writeManifest(project.name,to:manifest)
        if !demo {
            let listing = try String(contentsOf:manifest)
            precondition(listing.contains(parts[1].hash) && !listing.contains(root.path))
            precondition((try? job.writeManifest(project.name,to:manifest)) == nil)
        }
        let report = try job.run(to:output,monthly:false) { _ in }
        if demo {
            let files = try fm.contentsOfDirectory(atPath:output.path)
            precondition(report.record.completed.count == 2 && before == files)
        } else {
            precondition(report.record.remaining == [second.id] && report.record.completed.count == 1)
            for part in parts {
                let path = output.appendingPathComponent("one (2)."+part.ext)
                precondition((try? ScannerEngine.digest(path)) == part.hash)
            }
            precondition((try? String(contentsOf:existing)) == "keep")
            precondition((try? job.run(to:input,monthly:false) { _ in }) == nil)
            let monthly = try job.run(to:output,monthly:true) { _ in }
            precondition(monthly.record.completed[0].files[0].file == "2024/01/one.HEIC")
            try Data("junk".utf8).write(to:input.appendingPathComponent("one.MOV"))
            let changed = try job.run(to:output,monthly:false) { _ in }
            precondition(changed.record.completed.isEmpty && !fm.fileExists(atPath:output.appendingPathComponent("one (3).HEIC").path))
        }
        try model.saveExport(report.record,for:request)
        var stripped = model.cat.current
        stripped.forgetMetadata(ids)
        precondition(stripped.mediaProjects?.first { $0.id == project.id }?.exports?.isEmpty == true)
        let saved = try store.load(demo)!
        precondition(saved.projects.first { $0.id == project.id }?.exports?.first == report.record)
    }
    print("PASS · project exports, isolation, filtering, no overwrite, verified components, partial success and corrupted MOV")
}
