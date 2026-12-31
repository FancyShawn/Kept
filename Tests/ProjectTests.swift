import Foundation

@MainActor
func exerciseProjects(_ temp:URL) async throws {
    let store = try Storage(root:temp.appendingPathComponent("project-tests"))
    let suite = "TestProjects-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let now = Calendar(identifier:.gregorian).component(.year,from:Date())
    let oldYear = now-5
    let a = CopyInfo(day:"\(oldYear)-06-02",files:[
        Component(ext:"HEIC",size:100,hash:"1",file:"旅行/a.HEIC"),
        Component(ext:"MOV",size:200,hash:"101",file:"旅行/a.MOV"),
        Component(ext:"XMP",size:10,hash:"201",file:"旅行/a.XMP")
    ])
    let b = CopyInfo(day:"\(oldYear)-06-01",files:[
        Component(ext:"JPG",size:50,hash:"2",file:"旅行/b.JPG")
    ])
    let local = Source(name:"工作目录",groupID:.local,copies:[a,b],medium:.mac)
    let archive = Source(name:"归档",groupID:.nas,copies:[a,b],medium:.network)
    let cloud = Source(name:"异地",groupID:.cloud,copies:[a,b],medium:.cloud)
    try store.save(Catalog(demo:true,sources:[local,archive,cloud]))
    var m = try Model(store,sample:true,defaults:defaults)
    @MainActor func asset(_ copy:CopyInfo) -> Asset { m.all.first { $0.id == copy.id }! }
    precondition(m.demo && m.cat.projects.isEmpty && m.all.count == 2)
    precondition(asset(a).releaseBytes(now) == 310 && asset(a).year == oldYear)

    var sharedDevice = asset(a)
    let same = UUID()
    for i in sharedDevice.locations.indices { sharedDevice.locations[i].source.deviceID = same }
    precondition(!sharedDevice.candidate(now))
    var insufficient = asset(a)
    insufficient.groups.removeAll { $0.tier == .disaster }
    precondition(!insufficient.candidate(now))
    print("PASS · a single archive or two groups on one device cannot qualify for release")
    var first = MediaProject(name:"旅行")
    var second = MediaProject(name:"投稿")
    // Simulate a snapshot written before membership was exclusive.
    var legacy = m.cat
    var oldFirst = first, oldSecond = second
    oldFirst.members = [a.id]
    oldSecond.members = [a.id,b.id]
    legacy.libraries[0].mediaProjects = [oldFirst,oldSecond]
    let restored = try JSONDecoder().decode(Catalog.self,from:JSONEncoder().encode(legacy))
    try restored.validate()
    precondition(restored.projects[0].members == [a.id] && restored.projects[1].members == [a.id,b.id])
    precondition(restored.assets().first { $0.id == a.id }?.belongs(to:first.id) == true)
    precondition(restored.assets().first { $0.id == b.id }?.belongs(to:second.id) == true)
    print("PASS · multiple memberships round-trip without dropping unrelated photos")
    try m.saveProject(first,adding:[a.id])
    precondition(asset(a).expired(now) && !asset(a).candidate(now) && asset(b).candidate(now))
    m.go(.favorites)
    m.search = "无匹配"
    m.year = now
    m.openProject(first.id)
    precondition(m.activeProject?.id == first.id && m.visible.map(\.id) == [a.id])
    first.name = "旅行精选"
    try m.saveProject(first)
    precondition(m.activeProject?.name == first.name && asset(a).retainedBy == first.name)
    precondition((try? m.saveProject(MediaProject(name:first.name),adding:[b.id])) == nil)
    precondition(m.cat.projects.count == 1 && asset(b).projects.isEmpty)
    m.go(.all)
    precondition(m.activeProject == nil && m.visible.count == 2)

    try m.saveProject(second,adding:[a.id])
    precondition(asset(a).belongs(to:second.id) && m.cat.projects[0].members.contains(a.id))
    m.openProject(first.id)
    precondition(m.visible.map(\.id) == [a.id])
    m.openProject(second.id)
    precondition(m.visible.map(\.id) == [a.id])
    m.go(.all)
    precondition(asset(a).retainedBy == first.name+"、"+second.name)
    var duplicate = second
    duplicate.name = "  \(first.name) "
    precondition((try? m.saveProject(duplicate)) == nil && asset(a).retainedBy == first.name+"、"+second.name)
    first.keepLocal = false
    try m.saveProject(first)
    precondition(asset(a).retainedBy == second.name && !asset(a).candidate(now))
    try m.assignProject(first.id,to:[a.id],removing:true)
    precondition(asset(a).retainedBy == second.name)
    try m.assignProject(second.id,to:[a.id],removing:true)
    precondition(asset(a).projects.isEmpty && asset(a).candidate(now))
    try m.assignProject(second.id,to:[a.id])
    second.keepLocal = false
    try m.saveProject(second)
    precondition(asset(a).belongs(to:second.id) && asset(a).candidate(now))
    print("PASS · project identity, batch transfer, annual visibility, overlapping membership and local retention")

    try m.setYear(now,for:a.id)
    precondition(asset(a).year == now && !asset(a).expired(now) && !asset(a).candidate(now))
    precondition(asset(a).locations.allSatisfy { $0.copy.day == a.day && $0.copy.primary == a.primary })
    m = try Model(store,sample:true,defaults:defaults)
    m.year = now
    precondition(m.visible.map(\.id) == [a.id] && asset(a).belongs(to:second.id))
    precondition((try? m.setYear(0,for:a.id)) == nil && asset(a).year == now)
    m.go(.all)
    try m.setYear(nil,for:a.id)
    precondition(asset(a).year == oldYear && asset(a).candidate(now))
    print("PASS · persistent and reversible year overrides preserve all original copies")

    // Both still have remote replicas. Only the working directory supplies this project.
    let assigned = MediaProject(name:"目录项目")
    try m.saveProject(assigned)
    var catalog = m.cat
    catalog.sources[0].folderRules = ["":.project(assigned.id)]
    try m.commit(catalog)
    precondition(asset(a).belongs(to:second.id) && asset(a).retainedBy == assigned.name && asset(b).retainedBy == assigned.name)
    try m.assignProject(assigned.id,to:[a.id],removing:true)
    precondition(asset(a).belongs(to:second.id))
    try m.assignProject(second.id,to:[a.id],removing:true)
    precondition(asset(a).projects.isEmpty && asset(a).candidate(now))
    precondition(asset(b).belongs(to:assigned.id) && !asset(b).candidate(now))
    precondition(m.disappearingAfterWithdrawal(local.id).isEmpty)
    try m.withdrawDirectory(local.id)
    precondition(asset(a).projects.isEmpty && asset(b).projects.isEmpty)
    m = try Model(store,sample:true,defaults:defaults)
    try m.restoreDirectory()
    m.openProject(assigned.id)
    precondition(m.visible.map(\.id) == [b.id] && asset(a).candidate(now))
    try m.assignProject(second.id,to:[a.id,b.id])
    precondition(m.visible.map(\.id) == [b.id] && m.all.allSatisfy { $0.belongs(to:second.id) && $0.year == oldYear })
    try m.assignProject(assigned.id,to:[b.id],removing:true)
    try m.assignProject(second.id,to:[b.id],removing:true)
    precondition(asset(a).belongs(to:second.id) && asset(b).projects.isEmpty)
    try m.assignProject(assigned.id,to:[a.id,b.id])
    precondition(m.visible.count == 2 && !asset(a).candidate(now))
    try m.deleteProject(assigned.id)
    precondition(m.activeProject == nil && m.cat.sources[0].folderRules?[""] == .year)
    precondition(asset(a).belongs(to:second.id) && asset(b).projects.isEmpty)

    // A withdrawn source must not resurrect a deleted project after a restart.
    catalog = m.cat
    catalog.sources[0].folderRules = ["":.project(second.id)]
    try m.commit(catalog)
    try m.withdrawDirectory(local.id)
    try m.deleteProject(second.id)
    m = try Model(store,sample:true,defaults:defaults)
    try m.restoreDirectory()
    precondition(m.cat.sources[0].folderRules?[""] == .year)
    precondition(asset(a).projects.isEmpty && asset(b).projects.isEmpty)
    precondition(m.cat.projects.map(\.id) == [first.id] && asset(a).releaseBytes(now) == 310)
    precondition(m.cat.sources[0].copies.map(\.primary) == [a.primary,b.primary])
    print("PASS · explicit exclusions override folder rules through withdrawal, restart and project deletion")
}
