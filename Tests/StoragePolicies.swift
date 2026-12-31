import Foundation

private func exerciseLocalDefaults(_ store:Storage) throws {
    let personal = Catalog(demo:false)
    guard personal.localStorageOnly, personal.devices.isEmpty,
          personal.libraries.allSatisfy({ $0.groups.map(\.id) == [.local] && $0.sources.isEmpty }) else {
        throw CatalogError("New libraries must start with local storage only")
    }
    precondition(personal.firstGroup.name == "日常存储")
    var legacy = personal
    legacy.groups[0].name = "原件"
    let reopened = try store.decode(store.snapshot(legacy))
    precondition(reopened.firstGroup.name == "原件" && reopened.storageTitle(reopened.firstGroup) == "日常存储")
    var old = personal
    old.groups += StorageGroup.legacyBackups(for:.photos)
    old.libraries[1].groups += StorageGroup.legacyBackups(for:.files)
    let upgraded = try store.decode(store.snapshot(old))
    guard upgraded.localStorageOnly, upgraded.libraries.allSatisfy({ $0.groups.map(\.id) == [.local] }) else {
        throw CatalogError("Unused legacy groups survived upgrade")
    }
    let manual = StorageGroup.backup(.cloud)
    let phone = StorageGroup.backup(.phone)
    let nas = StorageGroup.backup(.network)
    var review = personal
    review.sources.append(Source(name:"工作盘",groupID:.local,medium:.disk))
    review.groups += [manual,nas]
    guard !personal.hasBackupTarget, !review.hasBackupTarget else {
        throw CatalogError("Local disks and empty groups must not enable annual review")
    }
    review.sources.append(Source(name:"离线归档",groupID:nas.id,path:"/Volumes/Archive",connected:false,medium:.network))
    guard review.hasBackupTarget else { throw CatalogError("Offline NAS must keep annual review available") }
    var share = review.sources.last!
    let mounted = PreviewMounts(entries:[.init(root:"/",local:true),.init(root:"/Volumes/Archive",local:false)])
    let absent = PreviewMounts(entries:[.init(root:"/",local:true),.init(root:"/Volumes/Archive2",local:false)])
    share.path += "/照片"
    precondition(BackupConnection(share,demo:false,mounts:mounted) == .mounted)
    precondition(BackupConnection(share,demo:true,mounts:mounted) == .offline)
    share.connected = true
    precondition(BackupConnection(share,demo:false,mounts:absent) == .offline)
    precondition(BackupConnection(share,demo:false,mounts:PreviewMounts(entries:[])) == .unconfirmed)
    precondition(BackupConnection(share,demo:true,mounts:nil) == .simulatedOnline)
    share.path = "/Users/example/Cloud"
    precondition(BackupConnection(share,demo:false,mounts:absent) == .unconfirmed)
    share.path = ""
    precondition(BackupConnection(share,demo:false,mounts:mounted) == .unbound)
    share.inventory = Inventory(date:Date(),origin:"导入清单",files:[])
    precondition(BackupConnection(share,demo:false,mounts:absent) == .listing)
    share.inventory?.aliScope = AliInventory.Scope(account:"example",drive:.backup,folder:"photos")
    precondition(BackupConnection(share,demo:false,mounts:absent) == .unconfirmed)
    precondition(BackupConnection.summary([.mounted,.offline]) == .partialOffline(1,2))
    precondition(BackupConnection.summary([.unbound,.listing]) == .partialUnbound(1,2))
    precondition(BackupConnection.summary([.offline,.offline]) == .offline)
    print("PASS · backup mount evidence, unbound and listing-only locations, partial outages and demo isolation")
    review.sources.removeLast()
    guard !review.hasBackupTarget else { throw CatalogError("Last backup location was removed") }
    review.sources.append(Source(name:"清单云盘",groupID:manual.id,connected:false,medium:.cloud))
    guard review.hasBackupTarget else { throw CatalogError("Cloud review must not require a local mount") }
    print("PASS · annual review follows registered backup locations, including offline NAS and unmounted cloud")
    old.groups.append(manual)
    old.sources.append(Source(name:"已登记",groupID:.cloud,connected:false,medium:.cloud))
    old.libraries[0].lastWithdrawal = WithdrawnDirectory(workspace:old.workspaceID,library:old.current.id,index:0,
        source:Source(name:"共享目录",groupID:.nas,connected:false,medium:.network))
    let retained = try store.decode(store.snapshot(old))
    guard retained.group(.phone) == nil, retained.group(.nas) != nil, retained.group(.cloud) != nil,
          retained.group(manual.id) == manual, !retained.localStorageOnly,
          manual.id != .cloud, manual.tier == .disaster, nas.tier == .cold,
          phone.scope == .phone, !phone.requireXMP else {
        throw CatalogError("Manual groups, disconnected locations and undo must survive upgrade")
    }
    if let index = old.groups.firstIndex(where:{ $0.id == .phone }) { old.groups[index].requireXMP = true }
    let edited = try store.decode(store.snapshot(old))
    guard edited.groups == old.groups else { throw CatalogError("Customized legacy rules must survive upgrade") }
    print("PASS · Mac-only defaults, optional backups and legacy storage rule migration")
}

func exercisePolicies(_ store:Storage) throws {
    try exerciseLocalDefaults(store)
    var cat = Catalog.example(year:2026)
    precondition(cat.visibleBackups.map(\.id) == [.cloud,.nas])
    precondition(!cat.sources.contains { $0.medium == .phone })
    // Recreate an older saved catalog to exercise backward compatibility.
    let legacy = StorageGroup.legacyBackups(for:.photos).first { $0.scope == .phone }!
    var oldCopies = cat.sources[0].copies.filter { ["0","3"].contains($0.id) }
    for index in oldCopies.indices { oldCopies[index].files.removeAll { $0.ext == "XMP" } }
    cat.groups.insert(legacy,at:1)
    cat.sources.insert(Source(name:"手机备份",groupID:legacy.id,copies:oldCopies,medium:.phone),at:3)
    cat.rememberPhone()
    cat = try store.decode(store.snapshot(cat))
    precondition(!cat.shareableBackups.contains(legacy))
    let prior = cat
    func item(_ id:String) -> Asset { cat.assets().first { $0.id == id }! }
    let window = cat.groups.firstIndex { $0.id == .local }!
    let phone = cat.groups.first { $0.id == .phone }!
    precondition(cat.groups.count == 4 && cat.sources.count == 5)
    precondition(cat.sources.filter { $0.groupID == .local }.count == 2)
    let overview = cat.assets()
    for group in cat.groups {
        let report = GroupCoverage(group,assets:overview,year:2026)
        let eligible = overview.filter { group.applies($0,2026) }
        precondition(report.total == eligible.count)
        precondition(report.complete == eligible.filter { $0.status(group.id) == .full }.count)
        precondition(report.absent == eligible.filter { $0.status(group.id) == .absent }.count)
        precondition(report.unknown == eligible.filter { $0.status(group.id) == .unknown }.count)
        precondition(report.missing == eligible.filter { [.absent,.partial].contains($0.status(group.id)) }.count)
        for gap in [BackupGap.missing,.unknown] {
            let filtered = overview.filter { BackupGap($0,in:group,year:2026) == gap }
            precondition(filtered.count == (gap == .missing ? report.missing : report.unknown))
        }
    }
    let local = cat.groups[window]
    let counts = GroupCoverage(local,assets:overview,year:2026)
    precondition(counts.unknown == 0 && counts.complete == 18 && counts.missing == 0 && counts.total == 18)
    var removed = item("2")
    removed.deleted = Date()
    precondition(GroupCoverage(phone,assets:[removed],year:2026).total == 0)
    precondition(BackupGap(removed,in:phone,year:2026) == nil)
    precondition(GroupCoverage(StorageGroup(scope:.optional),assets:overview,year:2026).total == 0)
    print("PASS · storage overview, separate gap filters, excluded trash and optional groups")
    let diskOnly = cat.sources[1].copies.first { $0.id != "0" }!.id
    precondition(item(diskOnly).status(.local) == .full)
    cat.sources[1].connected = true
    precondition(item(diskOnly).status(.local) == .full)
    precondition(!item("24").expired(2026) && item("24").expired(2027))
    cat.groups[window].years = 2
    precondition(item("24").expired(2026) && !item("12").expired(2026))
    precondition(item("24").candidate(2026))
    cat.groups[window].years = 4
    precondition(!item("24").candidate(2026))
    cat.groups[window].years = 2
    cat.sources[4].connected = false
    precondition(item("24").status(.cloud) == .full)
    precondition(!item("24").candidate(2026))
    cat.sources[4].connected = true
    print("PASS · group union, offline coverage, configurable calendar periods, archive release gate")

    precondition(item("24").origin == "无人机" && !phone.applies(item("24"),2026))
    precondition(item("3").origin == "无人机" && phone.applies(item("3"),2026))
    precondition(phone.applies(item("2"),2026) && item("2").status(phone.id) == .absent)
    cat.originInfo["24"]?.viaPhone = true
    precondition(item("24").gaps(2026).contains { $0.id == .phone })
    precondition(item("0").status(.phone) == .full)
    cat.groups[1].requireXMP = true
    precondition(item("0").status(.phone) == .partial)
    cat.groups[1].requireXMP = false
    cat.sources[3].copies.removeAll { $0.id == "3" }
    precondition(item("3").inPhone && item("3").status(.phone) == .absent)
    print("PASS · phone capture vs drone routing, optional sidecars, persistent phone membership")

    // Imports have no camera or phone prompts. A loose directory must not
    // inherit the phone policy simply because that group is listed first.
    var automatic = prior
    let plan = ImportPlan.sample(automatic,year:2026)!
    let picked = Set(plan.rows.filter(\.recommended).map(\.id))
    var loose = plan.input
    loose.groupID = .phone
    let history = automatic.phoneHistory, hints = automatic.originInfo
    automatic.rememberImport(from:loose,rows:plan.rows,completed:picked)
    precondition(automatic.phoneHistory == history && automatic.originInfo == hints)
    let storedPhone = automatic.sources.first { $0.groupID == .phone }!
    let fresh = plan.rows.filter { $0.kind == .fresh }
    automatic.rememberImport(from:storedPhone,rows:plan.rows,completed:[fresh[0].id])
    precondition(automatic.phoneHistory == history.union([fresh[0].incoming.id]))
    precondition(automatic.originInfo == hints)
    var detected = Source(name:"相机卡",groupID:.local)
    detected.copies = [fresh[0].incoming,fresh[1].incoming]
    detected.copies[0].detectedOrigin = "手机"
    let scanned = Catalog(demo:true,sources:[detected])
    precondition(scanned.assets().filter(\.inPhone).map(\.id) == [fresh[0].incoming.id])
    print("PASS · automatic phone scope only uses detected metadata or registered phone membership, with no batch tags")

    let custom = StorageGroup(name:"异地盘",tier:.disaster,scope:.tagged,origins:"无人机、相机",medium:.disk)
    cat.groups.append(custom)
    precondition(item("24").gaps(2026).contains { $0.id == custom.id })
    precondition(!item("0").gaps(2026).contains { $0.id == custom.id })
    cat.sources[1].groupID = custom.id
    cat.groups[window].name = "工作区"
    precondition(item(diskOnly).status(.local) == .absent && item(diskOnly).status(custom.id) == .full)
    let restored = try store.decode(store.snapshot(cat))
    precondition(restored.groups == cat.groups && restored.sources[1].groupID == custom.id && restored.originInfo == cat.originInfo)
    var invalid = cat
    invalid.groups.removeLast()
    precondition((try? invalid.validate()) == nil)
    invalid = cat
    invalid.groups[window].years = 0
    precondition((try? invalid.validate()) == nil)
    print("PASS · custom groups, tags, reassignment, snapshot round-trip, invalid settings")

    var encoded = try JSONSerialization.jsonObject(with:JSONEncoder().encode(cat)) as! [String:Any]
    precondition(encoded["format"] as? String == "kept-catalog-1")
    for marker:Any? in [1,2,3,"kept-catalog-2",nil] {
        encoded["format"] = marker
        let data = try JSONSerialization.data(withJSONObject:encoded)
        precondition((try? JSONDecoder().decode(Catalog.self,from:data)) == nil)
    }
    print("PASS · catalog rejects numeric, unknown and missing format markers")
}

@MainActor
func exerciseSampleStorage(_ temp:URL) async throws {
    let store = try Storage(root:temp.appendingPathComponent("sample-storage"))
    let suite = "kept.sample-storage."+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let original = Catalog.example(year:2026)
    try store.save(original)
    let m = try Model(store,sample:true,defaults:defaults)
    let existing = m.cat.sources.map(\.id)
    precondition(m.cat.current.hotStorage == nil && m.cat.hotSettings == nil)
    precondition(m.cat.storagePreferences?.memberIDs == Array(existing.prefix(2)))
    precondition(m.settingsPages.contains(.storage) && m.cat.visibleBackups.count == 2)
    let disk = m.cat.sources[1]
    m.toggleSampleConnection(disk)
    try m.saveManagedStorage(keeping:[disk],adding:[],recentMonths:12,reserveBytes:0,years:5,scope:.recent)
    try m.openLibrary(true)
    precondition(m.cat.sources.map(\.id) == existing && m.cat.sources[1].connected != disk.connected)
    precondition(m.cat.storagePreferences?.recentMonths == 12 && m.cat.hotGroup?.years == 5)
    precondition(m.cat.hotSettings == nil && !m.cat.sources.contains(where:\.isManagedOriginals))
    var backup = StorageGroup.backup(.network)
    backup.name = "模拟位置"
    let source = Source(name:backup.name,groupID:backup.id,medium:.network)
    let library = m.cat.current.id
    var unsupported = backup
    unsupported.scope = .phone
    do {
        try await m.addBackup(source,group:unsupported,joining:false,library:library,request:nil)
        preconditionFailure("New backups must not use the retired phone scope")
    } catch is CatalogError {}
    precondition(m.cat.group(unsupported.id) == nil)
    do {
        try await m.addBackup(source,group:backup,joining:false,library:library,request:.folder)
        preconditionFailure("Demo must not process real requests")
    } catch is CatalogError {}
    try await m.addBackup(source,group:backup,joining:false,library:library,request:nil)
    precondition(m.cat.visibleBackups.last == backup && m.cat.sources.last?.path == "")
    m.recheck(source) { _ in preconditionFailure("Demo must not choose real evidence") }
    precondition(m.job == nil && m.demo && m.status.contains("演示数据"))
    try m.withdrawBackup(backup.id,expected:[source.id],library:library,revision:m.cat.current.revision)
    precondition(!m.cat.activeStorageGroups.contains(backup))
    try m.restoreDirectory()
    precondition(m.cat.visibleBackups.contains(backup))
    let nas = m.cat.sources.first { $0.medium == .network && !$0.copies.isEmpty }!
    let yearly = ManualPlan(source:nas,group:m.cat.group(nas.groupID)!,year:2026,now:2026,all:m.all)
    let receipt = try yearly.sampleReceipt(from:nas,in:m.cat,recovered:false)
    precondition(!receipt.files.isEmpty && receipt.files.allSatisfy { $0.sha256 == nil })
    var trash = m.cat
    trash.deleted["32"] = Date()
    let pending = try TrashPlan(["32"],in:trash).result()
    let cleanup = try NASCleanup("32",sourceID:nas.id,in:pending)
    precondition((try? cleanup.openShare()) == nil)
    let cleaned = try cleanup.result()
    precondition(cleaned.current.pendingCleanup?["32"]?.locations[nas.id] == nil)
    let listed = try SampleCheck.listing(relative:true).read(nas,in:m.cat)
    precondition(!listed.verifiedIndex && listed.inventory?.listingLibrary == m.cat.current.name)
    let verified = try SampleCheck.contents.read(listed,in:m.cat)
    precondition(verified.verifiedIndex && verified.copies.count == nas.copies.count)
    let device = m.cat.devices[0]
    let written = try DeviceMetadata.simulateWrite(device.id,catalog:m.cat)
    precondition(written.lastRevision == 1 && written.savedDigest != nil && written.root.isEmpty)
    precondition((try? DeviceMetadata.write(device.id,catalog:m.cat)) == nil)
    let audit = try OriginalAudit.run(m.cat,root:store.root,offset:nil)
    precondition(audit.checked > 0 && audit.skipped == 0 && audit.issues.isEmpty)
    let rotation = try OriginalAudit.run(m.cat,root:store.root,offset:0)
    precondition(rotation.checked == 20 && rotation.sample)
    m.scan(source)
    precondition(m.demo && !m.busy)
    let flow = ImportFlow()
    flow.sample(m)
    precondition(flow.allocation?.session.targets.count == 2 && flow.selected.count == 4)
    flow.chooseTarget(disk,model:m)
    precondition(flow.allocation?.session.targets.map(\.id) == [disk.id])
    m.toggleSampleConnection(disk)
    flow.run(m)
    precondition(flow.report == nil && !flow.notice.isEmpty)
    flow.chooseTarget(nil,model:m)
    precondition(flow.allocation?.session.targets.count == 1 && flow.skipped.count == 1)
    let before = m.all.count
    flow.run(m)
    precondition(flow.report?.finished.count == 4 && m.all.count == before+2 && flow.batchID != nil)
    let inspected = try OriginalAudit.run(m.cat,root:store.root,offset:nil)
    precondition(inspected.skipped > 0)
    m.toggleSampleConnection(disk)
    try m.saveManagedStorage(keeping:[],adding:[],recentMonths:12,reserveBytes:0,years:5)
    precondition(m.cat.storagePreferences?.diskIDs == [] && m.cat.sources.contains(where:{ $0.id == disk.id }))
    try m.saveManagedStorage(keeping:[],adding:m.availableHotDisks,recentMonths:12,reserveBytes:0,years:5)
    let preview = try await HotSession.preview(from:nil,library:m.cat,cache:store.cache) { _ in }
    precondition(preview.optimizing && preview.targets.count == 2 && preview.targets.allSatisfy { $0.identity == nil })
    m.chooseBackupDestination()
    precondition(m.backupDestination != nil && m.mirror == nil && defaults.string(forKey:"externalSnapshots") == nil)
    let demoTitle = m.cat.backupTitle(.nas)
    try m.renameBackup(.nas,to:"家庭归档",token:LibraryEditToken(m.cat))
    let personal = try store.load(false)
    precondition(personal == nil)
    print("PASS · same allocator, manual destination, stale and offline mounts, audit rotation, no personal writes")
    try m.openLibrary(false)
    precondition(m.hotSetupRequired && m.cat.storagePreferences == nil && m.cat.sources.isEmpty)
    precondition(!m.cat.groups.contains { $0.customBackupName != nil })
    precondition(m.backupDestination == nil)
    try m.openLibrary(true)
    precondition(m.cat.storageTitle(m.cat.group(.nas)!) == "家庭归档")
    try m.renameBackup(.nas,to:demoTitle,token:LibraryEditToken(m.cat))
    precondition(m.cat.group(.nas)?.customBackupName == nil)
    precondition(m.backupDestination != nil && m.cat.storagePreferences?.recentMonths == 12 && m.cat.hotSettings == nil)
    m.switchLibrary(m.cat.libraries[1].id)
    precondition(m.cat.storagePreferences == nil && !m.settingsPages.contains(.storage))
    print("PASS · existing demo storage, isolated preferences, simulated backup and undo, library switching")
}

@MainActor
func exerciseBackupLayers(_ temp:URL) throws {
    let store = try Storage(root:temp.appendingPathComponent("layers"))
    let suite = "kept.layers."+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let copy = CopyInfo(day:"2022-04-22",files:[Component(ext:"JPG",size:1,hash:String(repeating:"a",count:64),file:"1.JPG")])
    let mac = Source(name:"Mac",groupID:.local,path:store.originals.path,copies:[copy],medium:.mac,managedLocation:.app)
    var catalog = Catalog(demo:false,sources:[mac])
    catalog.libraries[0].hotStorage = HotSettings(macID:mac.id)
    catalog.groups[0].scope = .all
    let backup = BackupLayer.backup.draft(.network)
    let cold = BackupLayer.cold.draft(.cloud)
    precondition(backup.tier == .disaster && cold.tier == .cold && backup.id != BackupLayer.backup.draft(.network).id)
    precondition([backup,cold].allSatisfy { $0.scope == .all && $0.requireXMP })
    catalog.groups += [backup,cold]
    try store.save(catalog)
    let m = try Model(store,sample:false,defaults:defaults)
    precondition(m.cat.localStorageOnly && !m.cat.hasBackupTarget && m.cat.activeStorageGroups.count == 1)
    precondition(!m.all[0].needsBackup(2026) && !m.all[0].expired(2026))
    precondition(GroupCoverage(backup,assets:m.all,year:2026).total == 0 && BackupGap(m.all[0],in:cold,year:2026) == nil)
    let nas = Source(name:"NAS",groupID:backup.id,path:"/Volumes/Alpha/Album",connected:false,medium:.network)
    var protection = m.cat
    var archive = nas
    archive.copies = [copy]
    protection.sources.append(archive)
    precondition(protection.assets()[0].copyProtection == .independent)
    var scope = protection.groups[0]
    scope.scope = .recent
    scope.years = 3
    protection.groups[0] = scope
    let olderAssets = protection.assets()
    precondition(!scope.applies(olderAssets[0],2026) && scope.applies(olderAssets[0],2024))
    precondition(EarlierOriginals(olderAssets,group:scope,year:2026).onMac == 1)
    precondition(EarlierOriginals(olderAssets,group:scope,year:2024).items.isEmpty)
    var original = olderAssets[0]
    let recorded = RecordedOriginalYears(olderAssets,group:scope.id)
    precondition(recorded.years == [original.year],"rollover changes policy, never the recorded years")
    for i in original.locations.indices { original.locations[i].source.connected = false }
    original.day = "2026-01-01"
    let separate = RecordedOriginalYears(olderAssets+[original],group:scope.id)
    precondition(separate.label == "2 个年份" && separate.fullLabel.contains("2026"))
    original.dateDisputed = true
    precondition(RecordedOriginalYears([original],group:scope.id).undated == 1)
    original.dateDisputed = false
    original.releasedIDs = Set(original.locations.map { $0.source.id })
    precondition(RecordedOriginalYears([original],group:scope.id).years.isEmpty)
    print("PASS · original years include offline and older records without inventing missing years")
    precondition(StorageSafety(items:olderAssets).protected == 1)
    precondition(StorageSafety(items:protection.assets().map { item in
        var a = item; a.deleted = Date(); return a
    }).total == 0)
    var backupOnly = olderAssets[0]
    backupOnly.locations.removeAll { !$0.source.remote }
    precondition(StorageSafety(items:[backupOnly]).risks == [.backup])
    var localOnly = olderAssets[0]
    localOnly.locations.removeAll { $0.source.remote }
    precondition(StorageSafety(items:[localOnly]).risks == [.local])
    var lost = olderAssets[0]
    lost.locations = []
    precondition(StorageSafety(items:[lost]).risks == [.missing])
    var shared = olderAssets[0]
    shared.locations[1].source.path = "/Users/test/Simulated NAS"
    precondition(StorageSafety(items:[shared]).risks == [.review])
    shared.locations[0].source.medium = .cloud
    shared.locations[0].source.groupID = archive.groupID
    shared.locations[0].source.path = "/Volumes/Second/Files"
    precondition(StorageSafety(items:[shared]).risks == [.review])
    shared.locations[0].source.groupID = cold.id
    shared.locations[1].source.path = "/Volumes/Alpha/Album"
    shared.locations[0].device = StorageDevice(name:"A",medium:.disk,volumeID:"VOLUME")
    shared.locations[1].device = StorageDevice(name:"B",medium:.disk,volumeID:"volume")
    precondition(StorageSafety(items:[shared]).risks == [.review])
    print("PASS · whole-library safety includes older years, allows offline evidence and rejects duplicate storage")
    // The latest Mac scan found a different photo. Only the NAS still has 1.JPG.
    protection.sources[0].copies[0].files[0].hash = String(repeating:"c",count:64)
    func statusOfFirst() -> CopyProtection? {
        protection.assets().first { $0.id == copy.id }?.copyProtection
    }
    precondition(statusOfFirst() == .single)
    precondition(protection.visibleBackups.map(\.id) == [backup.id])
    var listing = Source(name:"网盘",groupID:cold.id,medium:.cloud)
    listing.inventory = Inventory(date:Date(),origin:"JSON",files:[.init(path:"1.JPG",size:1)])
    protection.sources.append(listing)
    precondition(statusOfFirst() == .oneVerified)
    protection.sources.removeLast()
    var alias = archive
    alias.id = UUID().uuidString
    alias.path = "/Volumes/Alpha/Second"
    protection.sources.append(alias)
    precondition(statusOfFirst() == .shared)
    print("PASS · daily storage and backup retain their roles when the NAS holds the only verified copy")
    var value = m.cat
    value.sources.append(nas)
    try m.commit(value)
    precondition(m.cat.backupLayer(backup) == .backup && m.cat.backupLayer(cold) == .cold)
    precondition(m.cat.hasBackupTarget && m.all[0].gaps(2026) == [backup])
    try m.withdrawDirectory(nas.id)
    precondition(m.cat.backupGroup(.backup) == backup && m.cat.localStorageOnly && !m.all[0].needsBackup(2026))
    try m.restoreDirectory()
    precondition(m.all[0].gaps(2026) == [backup])
    let cloud = Source(name:"Archive",groupID:cold.id,path:"/Volumes/Beta/Archive",connected:false,medium:.cloud)
    value = m.cat
    value.sources.append(cloud)
    try m.commit(value)
    precondition(m.all[0].gaps(2026) == [backup,cold])
    var duplicate = value
    duplicate.sources[2].path = "/Volumes/alpha/Other"
    precondition((try? m.commit(duplicate)) == nil)
    duplicate = value
    duplicate.sources[1].diskUUID = "DiskA"
    duplicate.sources[2].diskUUID = "diska"
    precondition((try? m.commit(duplicate)) == nil)
    duplicate = value
    let disk = StorageDevice(name:"单盘",medium:.disk)
    precondition((try? duplicate.configure(disk,locations:[nas.id,cloud.id])) == nil)
    // A second location can share the work for one backup. Reusing an
    // existing account, mount or volume cannot create additional locations.
    let extra = Source(name:"第二个云盘",groupID:cold.id,path:"/Volumes/Gamma/Album",connected:false,medium:.cloud)
    value.groups[2].tier = .disaster
    value.sources.append(extra)
    try m.commit(value)
    precondition(m.cat.backupGroups.map(\.id) == [backup.id,cold.id] && m.all[0].gaps(2026).count == 2)
    let members:Set<String> = [cloud.id,extra.id]
    let before = m.cat.sources.map(\.id)
    let revision = m.cat.current.revision
    let library = m.cat.current.id
    precondition((try? m.withdrawBackup(cold.id,expected:[cloud.id],library:library,revision:revision)) == nil)
    precondition((try? m.withdrawBackup(cold.id,expected:members,library:library,revision:revision-1)) == nil)
    precondition((try? m.withdrawBackup(.local,expected:[mac.id],library:library,revision:revision)) == nil)
    precondition(m.cat.sources.map(\.id) == before)
    try m.withdrawBackup(cold.id,expected:members,library:library,revision:revision)
    precondition(m.cat.sources.map(\.id) == [mac.id,nas.id])
    precondition(m.cat.visibleBackups.map(\.id) == [backup.id])
    let roundTrip = try store.decode(store.snapshot(m.cat))
    precondition(roundTrip.current.lastWithdrawal?.members.count == 2)
    m.apply(roundTrip)
    try m.restoreDirectory()
    precondition(m.cat.sources.map(\.id) == before && m.undoDirectory == nil)
    var repeated = m.cat
    repeated.sources[2].name = "阿里云盘"
    repeated.sources[3].name = "阿里云盘"
    precondition(repeated.backupTitle(cold.id) == "阿里云盘（2 个位置）")
    precondition(repeated.backupLocationName(repeated.sources[2]) != repeated.backupLocationName(repeated.sources[3]))
    print("PASS · whole backup withdrawal guards membership, restores both locations, preserves originals and disambiguates names")

    let token = LibraryEditToken(m.cat)
    let generated = m.cat.backupTitle(cold.id)
    let originalNames = m.cat.sources.map(\.name)
    for bad in ["   ","A/B",String(repeating:"名",count:81),m.cat.backupTitle(backup.id)] {
        precondition((try? m.renameBackup(cold.id,to:bad,token:token)) == nil)
    }
    precondition((try? m.renameBackup(.local,to:"无效",token:token)) == nil)
    try m.renameBackup(cold.id,to:"  家庭影像  ",token:token)
    precondition((try? m.renameBackup(cold.id,to:"过期操作",token:token)) == nil)
    try m.openLibrary(false)
    precondition(m.cat.backupTitle(cold.id) == "家庭影像" && m.cat.storageTitle(m.cat.group(cold.id)!) == "家庭影像")
    precondition(m.cat.sources.map(\.name) == originalNames && m.cat.sources.map(\.id) == before)
    try m.withdrawDirectory(extra.id)
    precondition(m.cat.backupTitle(cold.id) == "家庭影像")
    try m.restoreDirectory()
    try m.renameBackup(cold.id,to:generated,token:LibraryEditToken(m.cat))
    precondition(m.cat.group(cold.id)?.customBackupName == nil && m.cat.backupTitle(cold.id) == generated)
    print("PASS · backup rename persists across reopen and membership changes, reset restores automatic naming")

    duplicate = value
    duplicate.sources[3].path = "/Volumes/Beta/Other"
    precondition((try? m.commit(duplicate)) == nil)
    var sameLogin = value
    let account = AliInventory.Scope(account:"same-account",drive:.backup,folder:"photos")
    for index in [2,3] {
        sameLogin.sources[index].inventory = Inventory(date:Date(),origin:"test",files:[.init(path:"1.JPG",size:1)],aliScope:account)
    }
    precondition((try? m.commit(sameLogin)) == nil)
    try m.withdrawDirectory(extra.id)
    precondition(m.cat.backupGroups.count == 2)
    try m.restoreDirectory()
    precondition(m.cat.sources.count == 4)
    try m.withdrawDirectory(nas.id)
    precondition(m.all[0].gaps(2026).map(\.id) == [cold.id])
    var replaced = m.cat
    replaced.sources.append(Source(name:"NAS",groupID:backup.id,path:"/Volumes/Alpha/Other",medium:.network))
    try m.commit(replaced)
    precondition((try? m.restoreDirectory()) == nil && m.undoDirectory?.id == nas.id)
    // Old overlapping locations may still be opened, renamed and reduced.
    let old = try store.decode(store.snapshot(duplicate))
    precondition(old.sources.count == 4 && old.groups == duplicate.groups)
    var changed = old
    changed.sources[3].name = "Existing"
    try changed.validateBackupChanges(from:old)
    changed.sources.removeLast()
    try changed.validateBackupChanges(from:old)
    print("PASS · parallel backup locations, duplicate account and volume rejection, undo and legacy rules")
    value.groups[1].scope = .recent
    precondition(!value.assets()[0].expired(2026))
    value.groups[1].scope = .all
    value.groups[0].scope = .recent
    let second = CopyInfo(day:"2022-04-23",files:[Component(ext:"JPG",size:2,hash:String(repeating:"b",count:64),file:"2.JPG")])
    for index in value.sources.indices {
        value.sources[index].connected = true
        value.sources[index].copies = index < 2 ? [copy,second] : (index == 2 ? [copy] : [second])
    }
    let combined = value.groups[2]
    let report = GroupCoverage(combined,assets:value.assets(),year:2026)
    precondition(report.complete == 2 && report.total == 2)
    precondition(value.assets().allSatisfy { $0.candidate(2026) })
    var oneBackup = value
    oneBackup.sources[1].groupID = combined.id
    precondition(oneBackup.backupGroups.count == 1 && oneBackup.assets().allSatisfy { !$0.candidate(2026) })
    precondition(GroupCoverage(combined,assets:oneBackup.assets(),year:2026).complete == 2)
    // Shared media anywhere in two backup sets disqualifies the pair, even
    // for items whose individual locations appear to be independent.
    var unsafe = value
    unsafe.sources[3].path = "/Volumes/Alpha/Old"
    precondition(unsafe.assets().allSatisfy { !$0.candidate(2026) })
    unsafe = value
    unsafe.sources[1].medium = .cloud
    precondition(unsafe.assets().allSatisfy { !$0.candidate(2026) })
    var listings = value
    for index in [2,3] {
        let part = listings.sources[index].copies[0].files[0]
        listings.sources[index].inventory = Inventory(date:Date(),origin:"JSON",files:[.init(path:part.file,size:part.size)])
        listings.sources[index].copies = []
    }
    let listed = GroupCoverage(combined,assets:listings.assets(),year:2026)
    precondition(listed.listed == 2 && listed.complete == 0 && listings.assets().allSatisfy { !$0.candidate(2026) })
    // A photo and its two sidecars cannot be assembled across two locations.
    var split = value
    let mov = Component(ext:"MOV",size:10,hash:String(repeating:"c",count:64),file:"1.MOV")
    let edit = Component(ext:"XMP",size:20,hash:String(repeating:"d",count:64),file:"1.XMP")
    split.sources[0].copies[0].files += [mov,edit]
    split.sources[1].copies[0].files += [mov,edit]
    split.sources[2].copies[0].files.append(mov)
    split.sources[3].copies.append(CopyInfo(day:copy.day,files:copy.files+[edit]))
    let partial = split.assets().first { $0.id == copy.id }!
    precondition(partial.status(combined.id) == .partial && !partial.candidate(2026))
    print("PASS · one NAS and two clouds form two full backups only after per-item verification, never by listing or split components")
}
