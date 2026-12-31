import Foundation

@MainActor
func exerciseInsights(_ temp:URL) async throws {
    let fm = FileManager.default
    let root = temp.appendingPathComponent("insights").resolvingSymlinksInPath()
    let store = try Storage(root:root)
    let model = try Model(store,sample:true,defaults:UserDefaults(suiteName:UUID().uuidString)!)
    let demo = model.cat
    let selected = model.all.filter { ["400","401","0","90"].contains($0.id) }
    var index = try await MediaReader.read(selected,catalog:demo,previews:URL(fileURLWithPath:"Resources/Samples")) { _ in }
    precondition(index.entries.count == 4 && index.entries.values.allSatisfy(\.previewOnly))
    let chars = index.entries.values.reduce(0) { $0+$1.text.count }
    print("Vision OCR · \(chars) characters · \(index.versions.count) visual groups")
    index.entries["400"] = MediaInsight(text:"取件码 已到站",camera:"MyCamera",flags:["取件取餐"])
    model.insights = index
    model.go(.all)
    model.search = "取件码 MyCamera"
    precondition(model.visible.map(\.id) == ["400"])
    model.search = "#取件码"
    precondition(model.visible.isEmpty)
    precondition(MediaInsight.textFlags("订单编号 取件码",qr:true) == ["二维码","取件取餐","订单物流"])
    precondition(MediaInsight.textFlags("付款成功 电子发票",qr:true) == ["疑似重要文档"])
    var images = model.all.filter { ["32","33","34","35","36","37"].contains($0.id) }
    precondition(images.count == 6)
    for i in images.indices {
        images[i].day = i < 3 ? "2023-02-01" : "2023-02-02"
        index.entries[images[i].id] = MediaInsight(camera:"MyCamera",point:CapturePoint(lat:i < 3 ? 27:29,lon:116),hour:10)
    }
    let found = SmartCollections(items:images,photos:PhotoIndex(),index:index,page:.discover) { _ in .ordinary }
    precondition(found.rows.filter { $0.section == "拍摄事件" }.count == 2)
    precondition(found.rows.contains { $0.section == "旅行线索" && $0.items.count == 6 })
    let event = found.rows.first { $0.section == "拍摄事件" }!
    model.showCollection(event)
    precondition(model.visible.count == 3)
    model.go(.all)
    precondition(model.smartScope == nil)
    let frames = (0...4).map { i in
        PhotoAnalysis(tags:[],fingerprint:UInt64(i),tones:(0...80).map { UInt8($0*2) },sharpness:22,clipping:1,classified:true)
    }
    let video = MediaInsight(duration:50,frames:frames)
    precondition(video.similarVideo(video) && !video.similarVideo(MediaInsight(duration:60,frames:frames)))
    var photo = PhotoIndex()
    images[0].favorite = false
    images[0].projects = []
    photo.photos[images[0].id] = PhotoAnalysis(tags:[],fingerprint:0,tones:Array(repeating:0,count:81),sharpness:0,clipping:100,classified:true)
    let choices = SmartCollections(items:images,photos:photo,index:index,page:.cleanup) { _ in .ordinary }
    precondition(choices.rows.contains { $0.title == "接近全黑或全白" && $0.items.count == 1 })
    photo.photos[images[1].id] = PhotoAnalysis(tags:["星空"],fingerprint:1,tones:Array(repeating:12,count:81),sharpness:0,clipping:100,classified:true)
    images[0].favorite = true
    images[1].favorite = false
    images[1].projects = []
    let protected = SmartCollections(items:images,photos:photo,index:index,page:.cleanup) { _ in .ordinary }
    precondition(!protected.rows.contains { $0.section == "画面质量" })
    var hidden = demo
    hidden.deleted["400"] = Date()
    model.apply(hidden)
    precondition(model.insights.entries["400"] == nil)
    model.apply(Catalog(demo:false))
    precondition(!model.insights.finished && model.insights.entries.isEmpty)
    print("PASS · OCR search, document exclusions, privacy, trips, events, quality, frame matching and library isolation")

    try store.prepareOriginals()
    let file = store.originals.appendingPathComponent("local.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/0.jpg"),to:file)
    let data = try Data(contentsOf:file)
    let part = Component(ext:"JPG",size:Int64(data.count),hash:try ScannerEngine.digest(file),file:"local.jpg")
    let copy = CopyInfo(day:"2026-01-01",files:[part])
    let batch = ImportBatch(input:"test",files:[ImportFile(part)],completed:1,incomplete:false,indexed:true)
    let source = Source(name:"Mac",groupID:.local,path:store.originals.path,copies:[copy],medium:.mac,batches:[batch,batch],managedLocation:.app)
    let local = Catalog(demo:false,sources:[source])
    precondition(StorageInsights.growth([source]) == part.size/3)
    let good = try OriginalAudit.run(local,root:root,offset:0)
    precondition(good.checked == 1 && good.issues.isEmpty)
    var changed = data
    changed[0] ^= 1
    try changed.write(to:file)
    let problem = try OriginalAudit.run(local,root:root,offset:nil)
    precondition(problem.issues.count == 1 && problem.checked == 1)
    precondition((try? Data(contentsOf:file)) == changed)
    precondition(StorageSafety(items:local.assets(),audit:problem).risks == [.review])
    try fm.removeItem(at:file)
    let absent = try OriginalAudit.run(local,root:root,offset:nil,previous:problem)
    precondition(StorageSafety(items:local.assets(),audit:absent).risks == [.missing])
    var withBackup = local
    let secondary = BackupLayer.backup.draft(.network)
    withBackup.groups.append(secondary)
    withBackup.sources.append(Source(name:"归档",groupID:secondary.id,path:"/Volumes/Test/Archive",connected:false,copies:[copy],medium:.network))
    let assets = withBackup.assets()
    precondition(StorageSafety(items:assets).protected == 1)
    let remaining = StorageSafety(items:assets,audit:absent)
    precondition(remaining.risks == [.backup] && remaining.findings.count == 1)
    precondition(StorageInsights(withBackup,items:assets,safety:remaining).categories.first?.items.count == 1)
    try data.write(to:file)
    let repaired = try OriginalAudit.run(local,root:root,offset:nil,previous:absent)
    precondition(repaired.issues.isEmpty && StorageSafety(items:local.assets(),audit:repaired).risks == [.local])
    print("PASS · read-only original checks catch equal-size corruption, monthly estimate deduplicates retries")
}
