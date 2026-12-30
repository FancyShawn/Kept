import Foundation

func exercisePolicies(_ store:Storage) throws {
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
