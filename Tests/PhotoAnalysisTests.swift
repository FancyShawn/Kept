import Foundation

@MainActor
func exercisePhotoIndex(_ temp:URL) async throws {
    func photo(_ hash:UInt64,_ sharpness:Int,_ clip:Int = 0) -> PhotoAnalysis {
        PhotoAnalysis(tags:["海滩","天空"],fingerprint:hash,tones:(0..<81).map { UInt8($0*2) },
                      sharpness:sharpness,clipping:clip,classified:true)
    }
    let a = String(repeating:"a",count:64)
    let b = String(repeating:"b",count:64)
    let c = String(repeating:"c",count:64)
    let d = String(repeating:"d",count:64)
    var index = PhotoIndex()
    index.photos = [a:photo(0,41),b:photo(0x0001_0003_0003_0003,30),c:photo(0xffff_ffff_ffff_ffff,52),
                    d:photo(0,47,20)]
    try index.group()
    precondition(index.groups == [[a,b,d]] && !index.members.contains(c))
    let plain = PhotoAnalysis(tags:[],fingerprint:0,tones:Array(repeating:0,count:81),sharpness:0,clipping:100,classified:true)
    precondition(!plain.resembles(plain))
    let root = temp.appendingPathComponent("smart")
    let store = try Storage(root:root)
    let defaults = UserDefaults(suiteName:"KeptSmart-"+UUID().uuidString)!
    let model = try Model(store,sample:false,defaults:defaults)
    var source = Source(name:"离线硬盘",groupID:.local,path:root.appendingPathComponent("never-mounted").path,connected:false)
    for id in [a,b,c,d] {
        source.copies.append(CopyInfo(day:id == a ? "2025-06-01" : "2024-06-01",
            files:[Component(ext:id == c ? "MOV" : "JPG",size:100,hash:id,file:"IMG_"+id.prefix(1)+".jpg")]))
    }
    var catalog = Catalog(demo:false,sources:[source])
    model.apply(catalog)
    precondition(model.photoIDs.count == 3 && !model.photoIDs.contains(c))
    let file = root.appendingPathComponent("PhotoIndex-v2-personal-"+catalog.current.id.uuidString+".plist")
    try PropertyListEncoder().encode(index.photos).write(to:file)
    await model.analyzePhotos()
    precondition(model.photoIndex.groups == [[a,b,d]])
    model.search = "2025 海滩"
    precondition(model.visible.map(\.id) == [a])
    model.showTag("天空")
    precondition(model.visible.count == 3 && model.search == "#天空")
    model.search = "IMG_c"
    precondition(model.visible.map(\.id) == [c])
    model.go(.smart)
    model.toggleStar(model.visible.first { $0.id == a }!)
    precondition(model.cat.favorites.contains(a))
    catalog.deleted[b] = Date()
    model.apply(catalog)
    precondition(model.photoIndex.groups == [[a,d]] && model.photoIndex.photos[b] == nil)
    model.apply(Catalog.example(year:2026))
    precondition(model.photoIndex.photos.isEmpty && model.photoIndex.groups.isEmpty)
    try Data("broken cache".utf8).write(to:file)
    model.apply(catalog)
    await model.analyzePhotos()
    precondition(model.photoIndex.missing == 2 && model.photoIndex.photos.isEmpty)
    print("PASS · similarity bands, exposure ranking, offline index, tag + date, favorites, trash, library isolation and cache failure")

    var previous = Catalog.example(year:2026)
    previous.deleted["2"] = Date()
    previous.favorites.insert("3")
    let initial = previous.workspaceID
    let members = previous.projects.map(\.members)
    try store.save(previous)
    try model.openLibrary(true)
    precondition(model.all.count == 108 && model.cat.workspaceID == initial)
    precondition(model.cat.favorites == previous.favorites && model.cat.deleted == previous.deleted)
    precondition(model.cat.projects.map(\.members) == members)
    let count = model.cat.sources.map { $0.copies.count }
    try model.openLibrary(true)
    precondition(model.cat.sources.map { $0.copies.count } == count)
    var personal = Catalog(demo:false,sources:[source])
    precondition(!personal.addDemoScenes(year:2026) && personal.assets().count == 4)
    var full = Catalog.example(year:2026)
    precondition(full.addDemoScenes(year:2026))
    let plan = ImportPlan.sample(full,year:2026)!
    let selected = Set(plan.rows.filter(\.recommended).map(\.id))
    precondition(selected.count == 4)
    full.sources[0] = plan.simulatedResult(selected)
    precondition(full.assets().count == 110 && !full.addDemoScenes(year:2027))
    print("PASS · 108 demo items, migration preserves edits, repeated opening, import exercise and personal library isolation")
    precondition(ImageHint.name("DCIM/Screenshots/IMG_9452.png") == .screenshotName)
    precondition(ImageHint.name("Screen Shot 2026-02-01.png") == .screenshotName)
    precondition(ImageHint.name("微信截图_20250201.jpg") == .screenshotName)
    precondition(ImageHint.name("表情包/a.gif") == .stickerName)
    precondition(ImageHint.name("sticker-029.WEBP") == .stickerName)
    precondition(ImageHint.name("memento.jpg") == nil && ImageHint.name("mmexport246892.jpg") == nil)
    model.go(.screenshots)
    precondition(Set(model.visible.map(\.id)) == ["400","402"])
    let screen = model.visible.first { $0.id == "400" }!
    model.toggleStar(screen)
    model.hideFavorites = true
    precondition(model.visible.map(\.id) == ["402"])
    model.setCategory(.sticker,for:["400","402"])
    precondition(model.visible.map(\.id) == ["402"])
    model.setCategory(.sticker,for:["402"])
    precondition(model.visible.isEmpty)
    try model.openLibrary(true)
    model.search = "#表情包"
    precondition(Set(model.visible.map(\.id)) == ["402","405","406"])
    model.setCategory(.ordinary,for:["402","405"])
    precondition(model.visible.map(\.id) == ["406"])
    model.go(.all)
    model.setCategory(nil,for:["402","405"])
    model.search = "截图 2026"
    precondition(Set(model.visible.map(\.id)) == ["400","402"])
    model.selected = "402"
    model.panel = .preview(nil)
    model.confirmPreviewDeletion("402")
    precondition(!model.visible.contains { $0.id == "402" })
    model.go(.trash)
    precondition(model.visible.contains { $0.id == "402" })
    model.mark(["402"],restoring:true)
    model.go(.screenshots)
    precondition(model.visible.contains { $0.id == "402" } && model.cat.favorites.contains("400"))
    print("PASS · category hints, correction persistence, protected selection, search, trash and restore")
}
