import Foundation

private func exerciseLocalDefaults(_ store:Storage) throws {
    let personal = Catalog(demo:false)
    guard personal.localStorageOnly, personal.devices.isEmpty,
          personal.libraries.allSatisfy({ $0.groups.map(\.id) == [.local] && $0.sources.isEmpty }) else {
        throw CatalogError("New libraries must start with local storage only")
    }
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
    var automatic = Catalog.example(year:2026)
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
