import Foundation

func exerciseManualSync(_ root:URL) throws {
    let fm = FileManager.default
    let store = try Storage(root:root.appendingPathComponent("annual"))
    let recovery = root.appendingPathComponent("downloaded")
    let original = root.appendingPathComponent("originals")
    try fm.createDirectory(at:recovery.appendingPathComponent("04"),withIntermediateDirectories:true)
    try fm.createDirectory(at:original,withIntermediateDirectories:true)
    let year = 2025
    var parts = [Component]()
    for (index,ext) in ["HEIC","MOV","XMP"].enumerated() {
        let path = "04/a."+ext
        let file = recovery.appendingPathComponent(path)
        try Data([UInt8(index),2,3]).write(to:file)
        parts.append(Component(ext:ext,size:3,hash:try ScannerEngine.digest(file),file:"2025/"+path))
    }
    let copy = CopyInfo(day:"2025-04-01",files:parts)
    let other = Component(ext:"JPG",size:3,hash:String(repeating:"d",count:64),file:"2024/b.JPG")
    let local = Source(name:"Mac",groupID:.local,path:original.path,copies:[copy,.init(day:"2024",files:[other])],medium:.mac)
    var target = Source(name:"年度云盘",groupID:.cloud,connected:false,medium:.cloud)
    var catalog = Catalog(demo:false,sources:[local,target])
    let group = catalog.group(.cloud)!
    func plan() -> ManualPlan { ManualPlan(source:target,group:group,year:year,now:2026,all:catalog.assets()) }
    func apply(_ action:ManualPlan.Action) throws {
        let run = try plan().updating(action)
        target.annualChecks = [year:run]
        catalog.sources[1] = target
    }
    precondition(plan().files.count == 3 && plan().bytes == 9 && plan().step == 1)
    let direct = try plan().updating(.receipt(Inventory(date:Date(),origin:"新清单",files:plan().files.map { .init(path:$0.path,size:$0.size) })))
    precondition(direct.currentReceipt?.files.count == 3 && direct.transferred == nil)
    try apply(.prepare)
    precondition(target.latestManual == year && !target.hasCheckRecord)
    precondition(plan().step == 2 && plan().rows.allSatisfy { $0.state == .pending })
    try apply(.transfer)
    try apply(.totals(3,9))
    precondition(!target.hasCheckRecord)
    precondition(plan().step == 3 && !plan().aligned && catalog.assets()[0].status(.cloud) == .unknown)
    try store.save(catalog)
    catalog = try store.load(false)!
    target = catalog.sources[1]
    precondition(plan().run?.totals?.count == 3 && plan().status.contains("待复核"))
    try apply(.totals(3,8))
    precondition(plan().status.contains("不符"))
    print("PASS · calendar-year plan, manual steps, saved counts, byte mismatch and resume without coverage credit")

    let entries = plan().files.map { Inventory.Entry(path:$0.path,size:$0.size) }
    let partial = entries.filter { !$0.path.hasSuffix(".MOV") } + [Inventory.Entry(path:"extra.jpg",size:3)]
    try apply(.receipt(Inventory(date:Date(),origin:"test",files:partial)))
    precondition(plan().issues == 2 && plan().rows.contains { $0.state == .extra } && plan().rows.contains { $0.state == .missing && $0.path.hasSuffix(".MOV") })
    precondition(!plan().aligned && catalog.assets()[0].status(.cloud) == .unknown)
    precondition(String(decoding:plan().report(),as:UTF8.self).contains("extra.jpg"))
    try apply(.transfer)
    precondition(plan().step == 3 && plan().matchedAssets.isEmpty)
    let complete = Inventory(date:Date(),origin:"test",files:entries)
    try apply(.receipt(complete))
    precondition(target.hasCheckRecord)
    precondition(plan().aligned && plan().status == "清单匹配")
    let all = catalog.assets()
    precondition(all[0].status(.cloud) == .listed && all[1].status(.cloud) == .unknown && !all[0].candidate(2026))
    try apply(.transfer)
    precondition((try? plan().updating(.receipt(complete))) == nil)
    precondition(!target.hasCheckRecord)
    precondition(catalog.assets()[0].status(.cloud) == .unknown)
    print("PASS · missing MOV, remote-only file, annual listing credit, no release and invalidation after retry")

    let json = root.appendingPathComponent("annual.json")
    let sample = #"{"format":"kept-annual-1","year":2025,"createdAt":"2024-01-01T12:01:01.000Z","files":[{"Path":"旅行/a.HEIC","Size":3}]}"#
    try Data(sample.utf8).write(to:json)
    let imported = try ManualEvidence.json(json,year:2025,after:nil)
    precondition(imported.files.first?.path == "旅行/a.HEIC")
    precondition((try? ManualEvidence.json(json,year:2024,after:nil)) == nil)
    precondition((try? ManualEvidence.json(json,year:2025,after:Date())) == nil)
    try Data(sample.replacingOccurrences(of:"kept-annual-1",with:"other-annual-1").utf8).write(to:json)
    precondition((try? ManualEvidence.json(json,year:2025,after:nil)) == nil)
    print("PASS · offline tool JSON import, wrong format, wrong year and stale evidence rejection")

    let read = try ManualEvidence.recovered(recovery,library:catalog) { _ in }
    try apply(.receipt(read))
    precondition(plan().aligned && plan().status == "回读内容相符" && catalog.assets()[0].status(.cloud) == .listed)
    let mov = recovery.appendingPathComponent("04/a.MOV")
    try Data([9,9,9]).write(to:mov)
    let changed = try ManualEvidence.recovered(recovery,library:catalog) { _ in }
    try apply(.receipt(changed))
    precondition(!plan().aligned && plan().issues == 1 && plan().rows.contains { $0.state == .conflict })
    precondition((try? ManualEvidence.recovered(original,library:catalog) { _ in }) == nil)
    precondition((try? plan().updating(.receipt(Inventory(date:Date(),origin:"empty",files:[])))) == nil)
    print("PASS · independent folder readback, equal-size corruption, source overlap and empty evidence rejection")

    catalog.deleted[copy.id] = Date()
    precondition(plan().stale && plan().files.isEmpty && plan().removed.count == 3)
    try apply(.prepare)
    try apply(.receipt(Inventory(date:Date(),origin:"test",files:entries)))
    precondition(plan().rows.allSatisfy { $0.state == .deleted } && fm.fileExists(atPath:mov.path))
    catalog.deleted.removeAll()
    precondition(plan().stale && catalog.assets()[0].status(.cloud) == .unknown)
    try apply(.prepare)
    try apply(.receipt(Inventory(date:Date(),origin:"test",files:entries)))
    target.inventory = Inventory(date:Date(),origin:"newer",files:[.init(path:"none.jpg",size:4)])
    catalog.sources[1] = target
    precondition(plan().superseded && catalog.assets()[0].status(.cloud) == .unknown)
    print("PASS · deletion review without file writes, restoration, outdated plans and newer whole-source inventory")
    try exerciseUploadDestinations(store)
}

private func exerciseUploadDestinations(_ store:Storage) throws {
    func file(_ path:String,_ key:Character) -> Component {
        Component(ext:(path as NSString).pathExtension.uppercased(),size:30,hash:String(repeating:String(key),count:64),file:path)
    }
    func photo(_ path:String,_ key:Character) -> CopyInfo { CopyInfo(day:"2022-08-09",files:[file(path,key)]) }
    let live = CopyInfo(day:"2022-08-09",files:[file("2022/上海/002.HEIC","b"),file("2022/上海/002.MOV","c")])
    let mac = Source(name:"Mac",groupID:.local,path:"/Pictures/A",copies:[photo("2022/杭州/001.jpg","a"),live],medium:.mac)
    let disk = Source(name:"B",groupID:.local,path:"/Volumes/B/2022",copies:[photo("副本/01.jpg","a"),photo("北京/003.jpg","d")],medium:.disk)
    var nas = Source(name:"NAS",groupID:.nas,path:"/Volumes/家庭",copies:[photo("其他/已改名.jpg","a")],medium:.network)
    var cloud = Source(name:"云盘",groupID:.cloud,connected:false,medium:.cloud)
    let listed = [Inventory.Entry(path:"旧照片/假期/001.JPG",size:30),.init(path:"人生相册/年度/2022/08/002.HEIC",size:30),.init(path:"2021/old.jpg",size:20)]
    cloud.inventory = Inventory(date:Date(),origin:"云端",files:listed)
    func catalog() -> Catalog { Catalog(demo:false,sources:[mac,disk,nas,cloud]) }
    func check(_ location:Source) -> ManualPlan {
        let value = catalog()
        return ManualPlan(source:location,group:value.group(location.groupID)!,year:2022,now:2026,all:value.assets())
    }
    let plan = check(cloud)
    precondition(plan.assets == 3 && plan.files.count == 4 && plan.issues == 2 && plan.uploadBytes == 60)
    precondition(Set(plan.uploads.map(\.path)) == ["/人生相册/年度/2022/08/002.MOV","/人生相册/年度/2022/08/003.jpg"])
    precondition(plan.misplaced.count == 1 && plan.misplaced[0].placement == "库目录外")
    precondition(plan.matchedAssets[mac.copies[0].id] == "旧照片/假期/001.JPG")
    let report = String(decoding:plan.report(),as:UTF8.self)
    precondition(report.contains("/Pictures/A/2022/上海/002.MOV  →  /人生相册/年度/2022/08/002.MOV"))
    precondition(report.contains("现存 /旧照片/假期/001.JPG") && report.contains("建议目录 /人生相册/年度/2022"))
    precondition(report.contains("/Volumes/B/2022/北京/003.jpg  →  /人生相册/年度/2022/08/003.jpg"))
    let remote = check(nas)
    precondition(remote.uploads.count == 3 && remote.uploads.allSatisfy { $0.path.hasPrefix("/Volumes/家庭/人生相册/年度/2022/08/") })
    precondition(remote.misplaced.count == 1 && remote.misplaced.first?.state == .digest)
    precondition(remote.batches.values.map(\.count).sorted() == [1,2])
    precondition(plan.batches.values.allSatisfy { $0.count == 1 })
    precondition(remote.rows.contains { $0.state == .digest && $0.path.hasSuffix("其他/已改名.jpg") })
    try store.save(catalog())
    let loaded = try store.load(false)!
    precondition(loaded.archiveRule(loaded.sources[2]).template.folder == "人生相册/年度/{年份}/{月份}")
    precondition(loaded.archiveRule(loaded.sources[3]).template == loaded.archiveRule(loaded.sources[2]).template)
    print("PASS · standard library/year, independent subfolders, renamed digest, legacy path credit and incremental report")

    cloud.annualChecks = [2022:try plan.updating(.prepare)]
    cloud.annualChecks = [2022:try check(cloud).updating(.transfer)]
    precondition(check(cloud).uploads.isEmpty && check(cloud).rows.allSatisfy { $0.state == .pending })
    let moved = plan.files.map { Inventory.Entry(path:"移动后/"+($0.original as NSString).lastPathComponent,size:$0.size) }
    cloud.annualChecks = [2022:try check(cloud).updating(.receipt(Inventory(date:Date(),origin:"年度",files:moved)))]
    precondition(check(cloud).aligned && check(cloud).uploads.isEmpty)
    let hit = catalog().assets().first { $0.id == live.id }?.inventoryHits[.cloud]
    precondition(hit?.path == "人生相册/年度/2022/移动后/002.HEIC")
    cloud.name += "改名"
    precondition(check(cloud).stale && !check(cloud).aligned && check(nas).directory == remote.directory)
    cloud.annualChecks = nil
    cloud.inventory = Inventory(date:Date(),origin:"歧义",files:listed + [.init(path:"多份/001.JPG",size:30),.init(path:"分散/002.MOV",size:30),.init(path:"003.jpg",size:31)])
    precondition(check(cloud).uploads.isEmpty && check(cloud).matchedAssets.isEmpty && check(cloud).blocked == 4)
    precondition((try? UploadLayout(folder:"../bad").validate()) == nil)
    print("PASS · no stale matches after transfer, actual receipt path, location edits, duplicate names, split components and conflicts")

    var second = disk
    second.copies.append(photo("其他/001.jpg","e"))
    cloud.inventory = Inventory(date:Date(),origin:"其他年份",files:[.init(path:"2021/z.jpg",size:10)])
    let collision = Catalog(demo:false,sources:[mac,second,cloud])
    let flat = ManualPlan(source:cloud,group:collision.group(.cloud)!,year:2022,now:2026,all:collision.assets())
    precondition(flat.blocked == 2 && !flat.uploads.contains { $0.path.hasSuffix("001.jpg") })
    cloud.inventory = nil
    let unknown = check(cloud)
    precondition(unknown.uploads.isEmpty && unknown.batches.isEmpty && unknown.rows.allSatisfy { $0.state == .pending })
    precondition(String(decoding:unknown.report(),as:UTF8.self).contains("补传数量待核实"))
    cloud.inventory = Inventory(date:Date(),origin:"阿里云盘",files:listed,aliScope:.init(account:"demo",drive:.standard,folder:"人生相册/年度/2022"))
    precondition(check(cloud).directory == "/人生相册/年度/2022")
    print("PASS · same-month destination collision, unknown target, no files staged and no doubled year in cloud scope")

    cloud.inventory = Inventory(date:Date(),origin:"跨年",files:[
        .init(path:"人生相册/年度/2023/错放/001.jpg",size:30),.init(path:"人生相册/年度/2021/002.HEIC",size:30),
        .init(path:"人生相册/旅行/003.jpg",size:30),.init(path:"未知.jpg",size:10)])
    let wrong = check(cloud)
    precondition(wrong.uploads.isEmpty && wrong.misplaced.count == 3 && wrong.matchedAssets.count == 2)
    precondition(wrong.rows.contains { $0.state == .review && $0.path.hasSuffix("002.MOV") })
    let audit = DirectoryAudit(source:cloud,rule:catalog().archiveRule(cloud),assets:catalog().assets())
    precondition(audit.checked == 3 && audit.unknown == 1 && audit.findings.filter { $0.reason == "年份错放" }.count == 2)
    precondition(audit.findings.allSatisfy { $0.suggested == "/人生相册/年度/2022/08" && $0.listed })
    let custom = ArchiveRule(nas,library:"摄影作品")
    precondition(custom.directory(2022) == "/Volumes/家庭/摄影作品/年度/2022")
    precondition(ArchiveRule.month("2022",year:2022) == "月份待确认")
    precondition(custom.issue(at:"/Volumes/家庭/摄影作品/年度/2022/08/a.jpg",year:2022,month:"08") == nil)
    precondition(custom.issue(at:"/Volumes/家庭/摄影作品/年度/2022/2022/a.jpg",year:2022,month:"08") == "重复层级")
    nas.path = "/Volumes/家庭/摄影作品/年度/2022"
    let scoped = ArchiveRule(nas,library:"摄影作品",deviceRoot:"/Volumes/家庭")
    precondition(scoped.relativeDirectory(2022) == "" && scoped.relativeDirectory(2023) == nil)
    let dated = ImportPlan(input:mac,destination:Source(name:"工作",groupID:.local,path:"/Work"),library:catalog())
    precondition(dated.rows.flatMap(\.writes).map(\.relative).sorted() == ["人生相册/年度/2022/08/001.jpg","人生相册/年度/2022/08/002.HEIC","人生相册/年度/2022/08/002.MOV"])
    let diskScope = ArchiveRule(disk,library:"人生相册")
    precondition(diskScope.relativeDirectory(2022) == nil && diskScope.directory(2022) == "/Volumes/B/人生相册/年度/2022")
    cloud.inventory = Inventory(date:Date(),origin:"JSON",files:[.init(path:"年度/2022/08/003.jpg",size:30)],listingLibrary:"人生相册")
    precondition(check(cloud).misplaced.isEmpty && check(cloud).directory == "/人生相册/年度/2022")
    var old = nas
    old.copies = [photo("错放/独有.jpg","f"),photo("错放/重复.jpg","f")]
    let single = Catalog(demo:false,sources:[old])
    let only = DirectoryAudit(source:old,rule:single.archiveRule(old),assets:single.assets())
    precondition(only.checked == 2 && only.findings.allSatisfy { $0.reason.contains("重复") })
    print("PASS · wrong year, missing year, split-risk repair, custom library, device scope and local import layout")

    var local = mac
    let winter = CopyInfo(day:"2023-01-02",files:[file("2023/西湖/004.jpg","5")])
    local.copies.append(winter)
    let trip = MediaProject(name:"江南",keepLocal:false,members:[mac.copies[0].id,live.id,winter.id])
    let family = MediaProject(name:"家庭",members:[live.id])
    func mixed(_ entries:[Inventory.Entry],_ year:Int = 2022,archive:Bool = false) -> (ManualPlan,DirectoryAudit) {
        var target = cloud
        target.inventory = Inventory(date:Date(),origin:"相册",files:entries)
        var library = Catalog(demo:false,sources:[local,disk,target])
        library.projects = [trip,family]
        if archive { library.libraries[0].setArchive(family.id,for:[live.id]) }
        let assets = library.assets()
        return (ManualPlan(source:target,group:library.group(.cloud)!,year:year,now:2026,all:assets),
                DirectoryAudit(source:target,rule:library.archiveRule(target),assets:assets))
    }
    let (pending,_) = mixed([.init(path:"无关.jpg",size:20)])
    precondition(pending.assets == 3 && !pending.needsWholePosition && pending.directory == "/人生相册/年度/2022")
    precondition(Set(pending.uploads.map(\.path)) == ["/人生相册/年度/2022/08/001.jpg",
        "/人生相册/年度/2022/08/002.HEIC","/人生相册/年度/2022/08/002.MOV","/人生相册/年度/2022/08/003.jpg"])
    let (mixedPlan,mixedAudit) = mixed([.init(path:"人生相册/项目/家庭/002.HEIC",size:30)],archive:true)
    precondition(mixedPlan.needsWholePosition && mixedPlan.relativeFolder == nil && mixedAudit.findings.isEmpty)
    precondition(Set(mixedPlan.uploads.map(\.path)) == ["/人生相册/年度/2022/08/001.jpg",
        "/人生相册/项目/家庭/002.MOV","/人生相册/年度/2022/08/003.jpg"])
    precondition((try? mixedPlan.updating(.receipt(Inventory(date:Date(),origin:"年度",files:listed)))) == nil)
    let (misfiled,misplaced) = mixed([.init(path:"人生相册/年度/2022/08/002.HEIC",size:30)],archive:true)
    precondition(misfiled.misplaced.count == 1 && misplaced.findings.first?.suggested == "/人生相册/项目/家庭")
    precondition(!misfiled.uploads.contains { $0.path.hasSuffix("002.MOV") })
    let (next,_) = mixed([.init(path:"无关.jpg",size:20)],2023)
    precondition(next.uploads.map(\.path) == ["/人生相册/年度/2023/01/004.jpg"])
    let (checked,dirs) = mixed([.init(path:"人生相册/年度/2022/001.jpg",size:30),
        .init(path:"人生相册/项目/家庭/002.HEIC",size:30),.init(path:"人生相册/项目/家庭/002.MOV",size:30),
        .init(path:"人生相册/项目/江南/003.jpg",size:30)])
    precondition(checked.uploads.isEmpty && checked.matchedAssets.count == 3 && checked.misplaced.count == 4)
    precondition(Set(dirs.findings.map(\.reason)) == ["月份目录不符","缺少年度层"])
    precondition(Set(dirs.findings.compactMap(\.suggested)) == ["/人生相册/年度/2022/08"])
    let (partial,legacy) = mixed([.init(path:"人生相册/项目/家庭/002.HEIC",size:30),
        .init(path:"人生相册/项目/其他/001.jpg",size:30),.init(path:"人生相册/2022/003.jpg",size:30)])
    precondition(partial.uploads.isEmpty && partial.rows.contains { $0.state == .review && $0.path.hasSuffix("002.MOV") })
    precondition(Set(legacy.findings.map(\.reason)) == ["缺少年度层"])
    local.copies[2].files[0].file = "2023/杭州/001.jpg"
    let (overlap,_) = mixed([.init(path:"无关.jpg",size:20)])
    precondition(overlap.rows.contains { $0.path == "/人生相册/年度/2022/08/001.jpg" && $0.state == .missing })
    precondition(overlap.uploads.contains { $0.path.hasSuffix("001.jpg") })
    print("PASS · one layout across years, multiple memberships, misplaced originals and Live Photo repair")
}
