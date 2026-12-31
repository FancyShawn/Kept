import Foundation

@MainActor
func exerciseManagedLibrary(_ root:URL) async throws {
    #if KEPT_TESTING
    let fm = FileManager.default
    let temp = root.appendingPathComponent("managed-"+UUID().uuidString)
    try fm.createDirectory(at:temp,withIntermediateDirectories:true)
    let base = temp.resolvingSymlinksInPath()
    func directory(_ name:String) throws -> URL {
        let url = base.appendingPathComponent(name)
        try fm.createDirectory(at:url,withIntermediateDirectories:false)
        return url
    }
    let packageName = ManagedLocation.packageName
    precondition(packageName == "default.keptlib")
    let plist = try Data(contentsOf:URL(fileURLWithPath:"Resources/Info.plist"))
    let info = try PropertyListSerialization.propertyList(from:plist,format:nil) as! [String:Any]
    let exports = info["UTExportedTypeDeclarations"] as! [[String:Any]]
    let library = exports.first { ($0["UTTypeTagSpecification"] as? [String:[String]])?["public.filename-extension"] == [ManagedLocation.packageExtension] }
    let types = info["CFBundleDocumentTypes"] as! [[String:Any]]
    precondition((library?["UTTypeConformsTo"] as? [String])?.contains("com.apple.package") == true)
    let id = library!["UTTypeIdentifier"] as! String
    precondition(types.contains { ($0["LSItemContentTypes"] as? [String])?.contains(id) == true && $0["LSTypeIsPackage"] as? Bool == true })
    precondition(ManagedLocation.insidePackage("/Volumes/HD/DEFAULT.KEPTLIB/2026"))
    precondition(!ManagedLocation.insidePackage("/Volumes/HD/default.keptlib-exports/2026"))
    print("PASS · Finder package registration and managed location checks agree on default.keptlib")
    let initial = Catalog(demo:false,sources:[])
    let snapshot = try PropertyListEncoder().encode(Snapshot(initial))
    let disk = try directory("HD1")
    let uuid = UUID().uuidString
    let package = disk.appendingPathComponent(packageName)
    let metadata = package.appendingPathComponent(DeviceMetadata.relativePath)
    let outside = disk.appendingPathComponent("outside.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:outside)
    let outsideBytes = try Data(contentsOf:outside)
    let mounted = try ManagedVolume(simulatedRoot:disk,uuid:uuid)
    precondition(!fm.fileExists(atPath:package.path))
    var catalog = initial
    let source = try mounted.attach(to:&catalog,group:.local)
    guard let device = catalog.device(source.deviceID) else { preconditionFailure("Missing package device") }
    precondition(source.managedLocation == .package && source.path == package.path)
    precondition(device.root == source.path && device.volumeID == uuid && source.medium == .disk)
    let original = try Data(contentsOf:metadata)
    let doc = try DeviceDocument.decode(original)
    precondition(doc.storageId == device.id && doc.workspaceId == initial.workspaceID && doc.volumeId == uuid)
    let inside = package.appendingPathComponent("inside.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/2.jpg"),to:inside)
    let insideBytes = try Data(contentsOf:inside)
    let again = try mounted.attach(to:&catalog,group:.local)
    precondition(again.id == source.id && again.deviceID == device.id && catalog.devices.count == 1 && catalog.sources.count == 1)
    var restored = try Snapshot.decode(snapshot)
    let attached = try mounted.attach(to:&restored,group:.local)
    precondition(attached.id == source.id && attached.deviceID == device.id && restored.devices.count == 1)
    let reread = try Data(contentsOf:metadata)
    precondition(reread == original)
    print("PASS · managed disk creates one package and reuses its identity even after restoring a pre-registration snapshot")

    // The importing user may select a folder containing a Kept package.
    // Neither the originals nor the package identity may become new inputs.
    let cache = try directory("preview-cache")
    let parent = Source(name:"外层来源",groupID:.local,path:disk.path)
    let scan = try await ScannerEngine.scan(parent,cache:cache,forImport:true) { _ in }
    precondition(scan.copies.flatMap(\.files).map(\.file) == ["outside.jpg"])
    let listing = try Inventory.folder(parent,ordinary:true) { _ in }
    precondition(listing.files.map(\.path) == ["outside.jpg"])
    var managed = source
    managed.diskUUID = nil // A test directory on the local volume has no external mount.
    let contents = try await ScannerEngine.scan(managed,cache:cache,forImport:true) { _ in }
    precondition(contents.copies.flatMap(\.files).map(\.file) == ["inside.jpg"])
    print("PASS · outside scans skip the package and only the bound root sees the original")

    func reject(_ url:URL,_ volumeID:String,_ context:Catalog) {
        var trial = context
        do {
            let test = try ManagedVolume(simulatedRoot:url,uuid:volumeID)
            _ = try test.attach(to:&trial,group:.local)
            preconditionFailure("Unexpectedly accepted a foreign, ambiguous or unsafe package at "+url.lastPathComponent)
        } catch {
            precondition(trial.devices.map(\.id) == context.devices.map(\.id))
            precondition(trial.sources.map(\.id) == context.sources.map(\.id))
        }
    }
    reject(disk,UUID().uuidString,initial)
    reject(disk,uuid,Catalog(demo:false,sources:[]))
    let anonymous = try directory("No volume ID")
    reject(anonymous,"",initial)
    precondition(!fm.fileExists(atPath:anonymous.appendingPathComponent(packageName).path))
    let occupied = try directory("Name collision")
    let collision = occupied.appendingPathComponent(packageName)
    let sentinel = Data("user data".utf8)
    try sentinel.write(to:collision)
    reject(occupied,uuid,initial)
    let retainedFile = try Data(contentsOf:collision)
    precondition(retainedFile == sentinel)
    let unmarked = try directory("No identity")
    let ordinary = unmarked.appendingPathComponent(packageName)
    try fm.createDirectory(at:ordinary,withIntermediateDirectories:false)
    let note = ordinary.appendingPathComponent("notes.txt")
    try sentinel.write(to:note)
    reject(unmarked,uuid,initial)
    let retainedNote = try Data(contentsOf:note)
    let entries = try fm.contentsOfDirectory(atPath:ordinary.path)
    precondition(retainedNote == sentinel && entries == ["notes.txt"])
    let linked = try directory("Alias")
    let alias = linked.appendingPathComponent(packageName)
    try fm.createSymbolicLink(at:alias,withDestinationURL:package)
    reject(linked,uuid,initial)
    let linkTarget = try fm.destinationOfSymbolicLink(atPath:alias.path)
    precondition(linkTarget == package.path)
    let spoofed = try directory("Linked identity")
    let fakePackage = spoofed.appendingPathComponent(packageName)
    try fm.createDirectory(at:fakePackage,withIntermediateDirectories:false)
    try fm.createSymbolicLink(at:fakePackage.appendingPathComponent(DeviceMetadata.directory),
                              withDestinationURL:package.appendingPathComponent(DeviceMetadata.directory))
    reject(spoofed,uuid,initial)
    let missing = try directory("Missing package")
    reject(missing,uuid,catalog)
    precondition(!fm.fileExists(atPath:missing.appendingPathComponent(packageName).path))
    let finalMetadata = try Data(contentsOf:metadata)
    let finalOutside = try Data(contentsOf:outside)
    let finalInside = try Data(contentsOf:inside)
    precondition(finalMetadata == original && finalOutside == outsideBytes && finalInside == insideBytes)
    print("PASS · wrong disk, other workspace, same-name file, unmarked directory and package symlink leave all bytes intact")
    let renamed = base.appendingPathComponent("HD-renamed")
    try fm.moveItem(at:disk,to:renamed)
    let moved = try ManagedVolume(simulatedRoot:renamed,uuid:uuid).attach(to:&catalog,group:.local)
    precondition(moved.id == source.id && moved.deviceID == source.deviceID && moved.path == renamed.appendingPathComponent(packageName).path)
    precondition(catalog.device(moved.deviceID)?.root == moved.path && catalog.sources.count == 1)
    let movedMarker = renamed.appendingPathComponent(packageName).appendingPathComponent(DeviceMetadata.relativePath)
    try Data("changed".utf8).write(to:movedMarker)
    reject(renamed,uuid,catalog)
    let preserved = try Data(contentsOf:movedMarker)
    precondition(preserved == Data("changed".utf8))
    print("PASS · renamed volume reconnects by matching package and volume IDs, altered marker blocks reuse")
    #endif
}
