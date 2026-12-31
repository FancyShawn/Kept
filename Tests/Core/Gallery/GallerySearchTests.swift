import Foundation

@MainActor
func exerciseGallerySearch(_ temp:URL) throws {
    let suite = "test-gallery-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let store = try Storage(root:temp.appendingPathComponent("gallery-search"))
    let m = try Model(store,sample:true,defaults:defaults)
    let revision = m.cat.current.revision
    let demo = m.all
    var favorite = demo.first { $0.stem == "IMG_8515" }!
    let saved = GalleryEvidence(favorite,year:m.current)
    precondition(saved.markers.map(\.id) == favorite.groups.map(\.id))
    let colors = StorageMarkTint.palette(favorite.groups)
    precondition(colors[.local] == .mint && colors[.cloud] == .violet && colors[.nas] == .blue)
    precondition(saved.markers.allSatisfy { $0.tint == colors[$0.id] })
    let secondNAS = StorageGroup(name:"另一台 NAS",medium:.network)
    let expanded = StorageMarkTint.palette(favorite.groups+[secondNAS])
    precondition(Set(expanded.values).count == expanded.count && expanded[secondNAS.id] != colors[.nas])
    precondition(colors.allSatisfy { expanded[$0.key] == $0.value })
    precondition(saved.markers.contains { $0.coverage == .full } && saved.warning == nil)
    let older = GalleryEvidence(favorite,year:m.current+10)
    precondition(older.markers.map(\.tint) == saved.markers.map(\.tint))
    precondition(older.markers.first { $0.id == .local }?.coverage == .full)
    let extra = StorageGroup(name:"第二份")
    favorite.groups.append(extra)
    let extraColor = GalleryEvidence(favorite,year:m.current).markers.last?.tint
    func lastMark() -> Coverage? { GalleryEvidence(favorite,year:m.current).markers.last?.coverage }
    precondition(lastMark() == .absent)
    favorite.unchecked.insert(extra.id)
    precondition(lastMark() == .unknown)
    favorite.inventoryHits[extra.id] = InventoryHit(name:"清单",path:favorite.name,at:Date())
    precondition(lastMark() == .listed)
    precondition(GalleryEvidence(favorite,year:m.current).markers.last?.tint == extraColor)
    favorite.deleted = Date()
    precondition(GalleryEvidence(favorite,year:m.current).markers.isEmpty)
    var live = demo.first { $0.stem == "IMG_8464" && $0.kind == .live }!
    precondition(GalleryEvidence(live,year:m.current).warning == "缺实况视频")
    let archive = live.groups.firstIndex { $0.id == .nas }!
    precondition(GalleryEvidence(live,year:m.current).markers[archive].coverage == .partial)
    live.groups[archive].scope = .optional
    precondition(GalleryEvidence(live,year:m.current).markers[archive].coverage == nil)
    precondition(GalleryEvidence(live,year:m.current).warning == nil,"do not flag a gap in an optional archive")
    live.locations = []
    precondition(GalleryEvidence(live,year:m.current).warning == "历史记录")
    print("PASS · stable gallery storage markers, retained copies, missing components, lists, scope and trash")
    var photos = PhotoIndex()
    photos.groups = [["32","300","301"],["73","317"]]
    photos.members = Set(photos.groups.joined())
    for id in photos.members {
        photos.photos[id] = PhotoAnalysis(tags:["海滩"],fingerprint:0,tones:(0..<81).map { UInt8($0*2) },
                                          sharpness:35,clipping:1,classified:true)
    }
    m.photoIndex = photos
    let folded = m.galleryResults
    precondition(folded.items.count == demo.count-3 && folded.count == demo.count)
    precondition(folded.bytes == demo.reduce(0) { $0+$1.bytes })
    precondition(!m.visible.contains { $0.id == "301" })
    m.setFavorite(true,for:["32","301"])
    precondition(m.cat.current.revision == revision,"do not apply a stale multi-selection to a hidden item")
    m.toggleStack(folded.stacks["32"]!,cover:"32")
    let ids = m.visible.map(\.id)
    let start = ids.firstIndex(of:"32")!
    precondition(Array(ids[start...start+2]) == ["32","300","301"])
    m.toggleStack(m.galleryResults.stacks["32"]!,cover:"32")
    m.toggleStacks()
    precondition(m.visible.count == demo.count)
    let reopened = try Model(store,sample:true,defaults:defaults)
    precondition(!reopened.foldSimilar)
    m.toggleStacks()
    m.search = "#海滩"
    precondition(Set(m.visible.map(\.id)) == photos.members)
    m.search = "今年的连拍"
    precondition(Set(m.visible.map(\.id)) == ["32","300","301"])
    m.search = "未收藏的截图"
    precondition(!m.visible.isEmpty && m.visible.allSatisfy { m.category($0) == .screenshot && !$0.favorite })
    m.search = "收藏的视频"
    precondition(m.visible.count == 1 && m.visible[0].id == "13")
    m.search = "去年冬天的咖啡"
    precondition(!m.visible.isEmpty && m.visible.allSatisfy { $0.place.contains("咖啡") })
    m.search = "已备份的大文件"
    precondition(!m.visible.isEmpty && m.visible.allSatisfy { !$0.onlyKnownCopy && $0.bytes >= 100_000_000 })
    m.search = "没有备份的视频"
    precondition(m.visible.allSatisfy { $0.onlyKnownCopy && $0.kind == .video })
    var beach = demo.first { $0.id == "32" }!
    let now = Calendar.current.date(from:DateComponents(year:2026,month:12,day:31))!
    func hits(_ phrase:String) -> Bool {
        GalleryQuery(phrase,now:now).matches(beach,photos:photos,info:nil) { _ in .ordinary }
    }
    beach.day = "2025-07-04"
    precondition(hits("去年夏天的海边") && hits("2025年7月 海边") && !hits("今年夏天的海边"))
    precondition(!hits("去年冬天的海边") && !hits("去年夏天的大象"))
    beach.day = "2026-12-30"
    precondition(hits("最近2天") && !hits("近1天") && hits("今年冬天"))
    precondition(hits("昨天") && hits("本月的照片") && !hits("今天") && !hits("上个月"))
    let mixed = GalleryResults([beach]+demo.filter { ["300","301"].contains($0.id) && $0.day != beach.day },groups:photos.groups)
    precondition(mixed.stacks.isEmpty,"never hide a photo on another day")
    let sample = URL(fileURLWithPath:"Resources/Samples/317.jpg")
    let before = try Data(contentsOf:sample)
    let picture = PictureQuery.decode(data:before,name:"转存")!
    precondition(PictureQuery.decode(data:Data("not an image".utf8),name:"test") == nil)
    photos.photos["317"] = picture.analysis
    photos.photos["73"] = PictureQuery.decode(file:URL(fileURLWithPath:"Resources/Samples/73.jpg"),name:"原图")!.analysis
    m.photoIndex = photos
    m.showPicture(picture)
    precondition(m.visible.map(\.id) == ["73","317"] && m.search.isEmpty)
    m.go(.trash)
    precondition(m.pictureQuery == nil && m.visible.isEmpty && m.cat.current.revision == revision)
    let after = try Data(contentsOf:sample)
    precondition(after == before)
    try m.openLibrary(false)
    precondition(m.pictureQuery == nil && m.expandedStacks.isEmpty && m.visible.isEmpty)
    print("PASS · stack order, safe selection, preference isolation, Chinese date and backup queries, compressed image ranking")
}
