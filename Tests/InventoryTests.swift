import Foundation

func exerciseInventory(_ root:URL, _ store:Storage) async throws {
    var library = Catalog.example(year:2026)
    let cloud = library.groups.first { $0.id == .cloud }!
    let nas = library.groups.first { $0.id == .nas }!
    let initial = GroupCoverage(nas,assets:library.assets(),year:2026)
    library.sources[2].connected = false
    let offline = GroupCoverage(nas,assets:library.assets(),year:2026)
    precondition(offline.complete == initial.complete && offline.missing == initial.missing && offline.verifiedPercent == initial.verifiedPercent)
    library.sources.removeAll { $0.groupID == .cloud }
    let notConnected = GroupCoverage(cloud,assets:library.assets(),year:2026)
    precondition(notConnected.verifiedPercent == nil && notConnected.missing == 0 && notConnected.unknown == notConnected.total)
    var remote = Source(name:"阿里云盘",groupID:.cloud,connected:false,medium:.cloud)
    library.sources.append(remote)
    let asset = library.assets()[0]
    precondition(asset.status(.cloud) == .unknown && asset.files.count == 3)
    let files = asset.files.map { Inventory.Entry(path:$0.file,size:$0.size) }
    func check(_ rows:[Inventory.Entry]) -> Asset {
        remote.inventory = Inventory(date:Date(),origin:"快照",files:rows)
        library.sources[library.sources.count-1] = remote
        return library.assets()[0]
    }
    precondition(check(Array(files.prefix(2))).status(.cloud) == .unknown)
    precondition(check(files + [.init(path:"extra/"+files[0].path,size:files[0].size)]).status(.cloud) == .unknown)
    precondition(check([files[0],files[1],.init(path:"different/"+files[2].path,size:files[2].size)]).status(.cloud) == .unknown)
    let hit = check(files)
    precondition(hit.status(.cloud) == .listed && !hit.candidate(2026) && hit.locations.count == asset.locations.count)
    var ambiguous = library
    var duplicate = asset.locations[0].copy
    duplicate.files[0].hash = "898898"
    ambiguous.sources[0].copies.append(duplicate)
    precondition(ambiguous.assets().first { $0.id == asset.id }!.status(.cloud) == .unknown)
    let report = GroupCoverage(cloud,assets:library.assets(),year:2026)
    precondition(report.listed == 1 && report.complete == 0 && report.verifiedPercent == nil)
    let restored = try store.decode(store.snapshot(library))
    precondition(restored.assets()[0].status(.cloud) == .listed)
    print("PASS · offline snapshot, unbound and absent groups, component and ambiguous listing matches, backup round trip")

    let directory = root.appendingPathComponent("directory list")
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    try Data([1,2,3]).write(to:directory.appendingPathComponent("A.mov"))
    try Data([9]).write(to:directory.appendingPathComponent("A.heic"))
    try FileManager.default.createSymbolicLink(at:directory.appendingPathComponent("bad.jpg"),withDestinationURL:root.appendingPathComponent("never-read"))
    let folder = try Inventory.folder(Source(name:"NAS",groupID:.nas,path:directory.path)) { _ in }
    try folder.validate()
    precondition(folder.files.count == 2 && folder.files.reduce(0) { $0 + $1.size } == 4)
    let url = root.appendingPathComponent("list.json")
    try Data(#"[{"Path":"2026/A.HEIC","Size":25},{"Path":"2026","Size":-1,"IsDir":true}]"#.utf8).write(to:url)
    let imported = try Inventory.json(url)
    try imported.validate()
    precondition(imported.files.count == 1 && imported.files[0].size == 25)
    try Data(#"[{"Path":"../outside.JPG","Size":5}]"#.utf8).write(to:url)
    precondition((try? Inventory.json(url).validate()) == nil)
    print("PASS · metadata-only folder walk, symlink exclusion and JSON validation")

    precondition((try? AliInventory.normalized("/图片/.KePt/资料")) == nil)
    var calls = [String]()
    let list = try await AliInventory.collect(root:"/图片",origin:"test",progress:{ _ in }) { parent, marker in
        calls.append(parent+marker)
        switch parent+marker {
        case "root": return .init(items:[.init(name:"无关",type:"folder",file_id:"unused",size:nil)],next_marker:"next")
        case "rootnext": return .init(items:[.init(name:"图片",type:"folder",file_id:"album",size:nil)],next_marker:nil)
        case "album": return .init(items:[.init(name:"2026",type:"folder",file_id:"sub",size:nil),
                                         .init(name:".kept",type:"folder",file_id:"reserved",size:nil)],next_marker:nil)
        case "sub": return .init(items:[.init(name:"A.heic",type:"file",file_id:"pic",size:1)],next_marker:"next")
        case "subnext": return .init(items:[.init(name:"A.mov",type:"file",file_id:"mov",size:3)],next_marker:"")
        default: preconditionFailure("Accessed unrelated folder")
        }
    }
    try list.validate()
    precondition(list.files.map(\.path) == ["2026/A.heic","2026/A.mov"] && calls.count == 5)
    do {
        _ = try await AliInventory.collect(root:"",origin:"test",progress:{ _ in }) { _,_ in
            .init(items:[],next_marker:"loop")
        }
        preconditionFailure("Repeated marker accepted")
    } catch is CatalogError {}
    print("PASS · Ali drive listing fixture, folder selection, nested pagination and interrupted listing protection")
}
