import Foundation

@MainActor
func exerciseHotPreview(_ root:URL) async throws {
    let fm = FileManager.default
    let base = root.appendingPathComponent("kept-setup")
    let src = base.appendingPathComponent("card")
    let store = try Storage(root:base.appendingPathComponent("library"))
    let mac = store.originals
    try fm.createDirectory(at:src,withIntermediateDirectories:true)
    let input = Source(name:"相机",groupID:.local,path:src.path)
    let image = src.appendingPathComponent("2026-10-01.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/5.jpg"),to:image)
    let suite = "KeptTest-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let empty = try Model(store,sample:false,defaults:defaults)
    precondition(empty.hotSetupRequired && empty.cat.hotSettings == nil)
    do {
        _ = try await HotSession.preview(from:input,library:empty.cat,cache:store.cache) { _ in }
        preconditionFailure("Preview bypassed first-run setup")
    } catch is CatalogError {}
    precondition(!fm.fileExists(atPath:mac.path))
    let linked = try Storage(root:base.appendingPathComponent("linked"))
    try fm.createSymbolicLink(at:linked.originals,withDestinationURL:src)
    let unsafe = try Model(linked,sample:false,defaults:defaults)
    do {
        try unsafe.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
        preconditionFailure("Symlink accepted as Mac originals")
    } catch is CatalogError {}
    precondition(unsafe.hotSetupRequired && fm.fileExists(atPath:image.path))

    var legacy = empty.cat
    let prior = Source(name:"旧目录",groupID:.local,path:src.path,medium:.mac)
    legacy.sources.append(prior)
    legacy.libraries[0].hotStorage = HotSettings(macID:prior.id)
    let upgraded = try Model(try Storage(root:base.appendingPathComponent("upgrade")),sample:false,defaults:defaults)
    try upgraded.commit(legacy)
    precondition(upgraded.hotSetupRequired && upgraded.usesPreviousMacLocation && upgraded.cat.hotSettings == nil)
    try upgraded.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
    precondition(upgraded.existingLocations.map(\.id) == [prior.id] && !upgraded.hotSetupRequired)
    precondition(upgraded.cat.hotSettings?.macID != prior.id && fm.fileExists(atPath:image.path))
    print("PASS · old location remains available for maintenance, symlinks and legacy hot targets rejected")
    try empty.saveManagedStorage(keeping:[],adding:[],recentMonths:12,reserveBytes:5_000_000,years:3)
    let output = empty.cat.sources[0]
    precondition(output.isAppOriginals(in:store.root) && empty.existingLocations.isEmpty)
    try empty.saveManagedStorage(keeping:[],adding:[],recentMonths:12,reserveBytes:5_000_000,years:3)
    precondition(empty.cat.sources.count == 1 && empty.cat.sources[0].id == output.id)
    precondition(empty.cat.hotGroup?.scope == .recent && empty.cat.hotGroup?.years == 3)
    let initialGroups = empty.cat.groups.map(\.id)
    try empty.saveManagedStorage(keeping:[],adding:[],recentMonths:12,reserveBytes:5_000_000,years:3,scope:.all)
    let m = try Model(store,sample:false,defaults:defaults)
    precondition(m.cat.hotGroup?.scope == .all && m.cat.hotGroup?.id == output.groupID)
    try m.saveManagedStorage(keeping:[],adding:[],recentMonths:12,reserveBytes:5_000_000,years:3)
    precondition(m.cat.hotGroup?.scope == .all && m.cat.groups.map(\.id) == initialGroups)
    try m.saveManagedStorage(keeping:[],adding:[],recentMonths:12,reserveBytes:5_000_000,years:5,scope:.recent)
    precondition(m.cat.hotGroup?.scope == .recent && m.cat.hotGroup?.years == 5)
    precondition(m.cat.groups.map(\.id) == initialGroups && m.cat.sources.map(\.id) == [output.id])
    print("PASS · full and recent hot-layer coverage survive reopening without creating extra groups")
    precondition(!m.hotSetupRequired && m.cat.hotSettings?.memberIDs == [output.id])
    precondition(m.cat.hotSettings?.recentMonths == 12 && m.cat.hotSettings?.reserveBytes == 5_000_000)
    var next = m.cat
    let offlineID = UUID().uuidString
    let path = "/Volumes/test-\(UUID().uuidString)/"+ManagedLocation.packageName
    let device = StorageDevice(name:"未接入的盘",medium:.disk,root:path,volumeID:offlineID,savedDigest:"test")
    let disk = Source(name:device.name,groupID:.local,path:path,connected:false,medium:.disk,
                      deviceID:device.id,diskUUID:offlineID,managedLocation:.package)
    next.devices.append(device)
    next.sources.append(disk)
    next.libraries[next.activeIndex].hotStorage?.diskIDs = [disk.id]
    try m.commit(next)
    try m.saveManagedStorage(keeping:[disk],adding:[],recentMonths:12,reserveBytes:5_000_000,years:3)
    precondition(m.cat.hotSettings?.diskIDs == [disk.id])
    let session = try await HotSession.preview(from:input,library:m.cat,cache:store.cache) { _ in }
    precondition(session.targets.count == 1 && session.skipped.count == 1 && session.targets.first?.id == output.id)
    var indexed = m.cat
    indexed.sources[indexed.sources.firstIndex(where:{ $0.id == disk.id })!].copies = session.plan.input.copies
    let conflict = try await HotSession.preview(from:input,library:indexed,cache:store.cache,only:output.id) { _ in }
    precondition(conflict.plan.rows.count == 1 && conflict.plan.rows[0].kind == .review)
    precondition(!conflict.plan.rows[0].allowed && conflict.choices.isEmpty)
    precondition(conflict.distribute([conflict.plan.rows[0].id],balance:true).incoming.isEmpty)
    print("PASS · offline managed originals cannot be copied to another hot-layer location")
    let selected = Set(session.plan.rows.filter(\.recommended).map(\.id))
    let allocation = session.distribute(selected,balance:true)
    precondition(selected.count == 1 && allocation.unplaced.isEmpty && allocation.moveCount == 0)
    let before = try fm.contentsOfDirectory(atPath:mac.path)
    precondition(before.isEmpty && m.all.isEmpty)
    let old = HotExecution(session:session,distribution:allocation)
    try m.commit(m.cat)
    let refused = await old.execute(model:m) { _ in }
    let unchanged = try fm.contentsOfDirectory(atPath:mac.path)
    precondition(refused.report.files == 0 && !refused.report.warning.isEmpty && unchanged.isEmpty)
    print("PASS · real Mac setup persists, offline disk ignored, readonly preview and stale confirmation refused")
    let scan = try await HotSession.preview(from:input,library:m.cat,cache:store.cache) { _ in }
    let incoming = Set(scan.plan.rows.map(\.id))
    let run = HotExecution(session:scan,distribution:scan.distribute(incoming,balance:false))
    let saved = await run.execute(model:m) { _ in }
    precondition(saved.report.finished == incoming && saved.report.warning.isEmpty,"\(saved.report)")
    precondition(m.all.count == 1 && fm.fileExists(atPath:image.path))
    precondition(LocalPreview.present(LocalPreview.poster(m.all[0].id,in:store.cache)))
    let repeatScan = try await HotSession.preview(from:input,library:m.cat,cache:store.cache) { _ in }
    precondition(repeatScan.plan.rows[0].kind == .duplicate && !repeatScan.plan.rows[0].allowed)
    let file = URL(fileURLWithPath:mac.path).appendingPathComponent(m.cat.sources[0].copies[0].primary)
    var replacement = try Data(contentsOf:file)
    replacement[replacement.count-1] ^= 1
    try replacement.write(to:file,options:.atomic)
    let revised = try await HotSession.preview(from:input,library:m.cat,cache:store.cache) { _ in }
    let digest = try ScannerEngine.digest(file)
    precondition(revised.targets[0].source.copies[0].id == digest && revised.plan.rows[0].kind != .duplicate)
    print("PASS · same-size Finder replacement invalidates the hot-volume fingerprint cache")
    print("PASS · real capacity preview, checked single-disk import, cached thumbnail and repeat deduplication")
}

func exerciseMacModels() {
    for (name,expected) in [("Mac mini (2024)",MacModel.mini), ("Macmini8,1",.mini),
                            ("Mac Studio (2025)",.studio), ("iMac (24-inch, 2023)",.iMac),
                            ("iMacPro1,1",.iMacPro), ("MacPro7,1",.pro),
                            ("MacBook Pro (14-inch, Nov 2023)",.bookPro), ("MacBookAir10,1",.air),
                            ("MacBook10,1",.book), ("Mac15,6",.unknown), ("",.unknown)] {
        precondition(MacModel.family(name) == expected)
    }
    precondition(MacModel.mini.symbol == "macmini" && MacModel.studio.symbol == "macstudio")
    precondition(MacModel.unknown.rawValue == "这台 Mac")
    var source = Source(name:"Mac 本机",groupID:.local,medium:.mac,managedLocation:.app)
    precondition(source.displayName == MacModel.current.rawValue && source.name == "Mac 本机")
    precondition(source.symbol == MacModel.current.symbol)
    source.name = "工作照片"
    precondition(source.displayName == "工作照片")
    let disk = Source(name:"Mac 本机",groupID:.local,path:"/Volumes/Travel/My.photoslibrary",medium:.disk)
    precondition(disk.displayName == disk.name && disk.photoDeviceName == "Travel")
    print("PASS · local Mac model, desktop and laptop symbols, fallback and unchanged storage names")
}
