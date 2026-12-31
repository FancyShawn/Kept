import Foundation

@MainActor
func exerciseSmartCleanup(_ temp:URL) throws {
    let store = try Storage(root:temp.appendingPathComponent("smart-cleanup"))
    let suite = "KeptCleanup-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let model = try Model(store,sample:true,defaults:defaults)
    model.go(.smart)
    precondition(!model.visible.contains { $0.kind == .video })
    model.smartPage = .cleanup
    model.setFavorite(true,for:["301"])

    // Fixed groups make the test independent of Vision and bundled preview files.
    var photos = PhotoIndex()
    photos.groups = [["32","300","301"],["34","308","311","4","33"]]
    photos.members = Set(photos.groups.joined())
    for group in photos.groups {
        for (rank,id) in group.enumerated() {
            photos.photos[id] = PhotoAnalysis(tags:[],fingerprint:0,tones:(0..<81).map { UInt8($0*2) },
                                                sharpness:80-rank,clipping:0,classified:true)
        }
    }
    model.photoIndex = photos
    model.insights.entries["33"] = MediaInsight(flags:["疑似重要文档"])
    model.insights.entries["501"] = MediaInsight(duration:360)
    let plan = model.cleanupPlan
    let all = plan.rows(.similar,filter:nil)
    let bursts = plan.rows(.similar,filter:"连拍")
    precondition(all.count == 2 && bursts.count == 1)
    let burst = bursts[0]
    precondition(burst.keeper == "32" && burst.candidates == ["300"])
    precondition(plan.protection["301"] == "已收藏" && plan.protection["4"] == "项目素材")
    precondition(plan.protection["311"] == "仅一份已核实" && plan.protection["33"] == "疑似重要文档")

    var selection = CleanupSelection()
    selection.recommend(all)
    precondition(selection.ids == ["300","308"] && selection.selected(bursts) == ["300"])
    model.trashCleanup(selection,topic:.similar,filter:"连拍")
    precondition(model.cat.deleted.isEmpty)
    selection.restrict(bursts)
    precondition(selection.ids == ["300"])
    selection.keep("300",in:burst)
    precondition(selection.keeper(burst) == "300" && selection.ids.isEmpty)
    selection.toggle(burst.items[0])
    precondition(selection.selected(bursts) == ["32"])
    selection.restrict(all)
    precondition(selection.ids == ["32"],"widening a filter must not expand a deletion")

    selection.recommend(all)
    model.setFavorite(true,for:["300"])
    selection.restrict(model.cleanupPlan.rows(.similar,filter:nil))
    precondition(selection.ids == ["308"])
    model.setFavorite(false,for:["300"])
    selection.restrict(model.cleanupPlan.rows(.similar,filter:nil))
    precondition(selection.ids == ["308"],"new recommendations require an explicit selection")

    // Both videos also appear as individual space suggestions. That route
    // must not bypass the minimum of one remaining item per comparison.
    let videos = plan.rows(.video,filter:nil)
    precondition(videos.count == 1 && videos[0].ids == ["1","501"] && videos[0].candidates.isEmpty)
    let space = plan.rows(.space,filter:nil)
    var movies = CleanupSelection()
    for item in videos[0].items { movies.toggle(item) }
    precondition(movies.selected(space) == videos[0].ids)
    precondition(!plan.preservesCopies(movies.ids) && plan.preservesCopies(["501"]))
    precondition(!plan.preservesCopies(burst.ids.union(["501"])))
    model.trashCleanup(movies,topic:.space,filter:nil)
    precondition(model.cat.deleted.isEmpty)

    model.setIgnored(burst.ids,topic:.similar,ignored:true)
    precondition(model.cleanupPlan.rows(.similar,filter:"连拍").isEmpty)
    precondition(model.cleanupPlan.ignored[.similar]?.first?.ids == burst.ids)
    model.setIgnored(["1"],topic:.space,ignored:true)
    precondition(model.cleanupPlan.rows(.video,filter:nil).first?.ids == videos[0].ids)
    let library = model.cat.current.id
    try model.openLibrary(false)
    precondition(!model.demo && model.cat.current.ignoredCleanup == nil)
    precondition(model.smartPage == .discover && model.photoIndex.groups.isEmpty)
    try model.openLibrary(true)
    precondition(model.cat.current.id == library && model.cat.current.ignoredCleanup?["similar"] == burst.ids)
    model.go(.smart)
    model.smartPage = .cleanup
    model.photoIndex = photos
    precondition(model.cleanupPlan.rows(.similar,filter:"连拍").isEmpty)
    model.setIgnored(burst.ids,topic:.similar,ignored:false)
    precondition(model.cleanupPlan.rows(.similar,filter:"连拍").first?.ids == burst.ids)

    // Preview deletion retains the ignore record until the demo purge.
    model.setIgnored(["400","402"],topic:.temporary,ignored:true)
    model.selected = "400"
    model.panel = .preview(["400","402"])
    model.confirmPreviewDeletion("400")
    model.go(.trash)
    precondition(model.visible.map(\.id) == ["400"])
    precondition(model.cat.current.ignoredCleanup?["temporary"] == ["400","402"])
    model.reviewTrash(["400"])
    guard let purge = model.trashPlan, purge.demo else { throw CatalogError("缺少演示清理计划") }
    model.confirmPurge(purge)
    try model.openLibrary(true)
    precondition(!model.all.contains { $0.id == "400" })
    let ignored = model.cat.current.ignoredCleanup
    precondition(ignored?["temporary"] == ["402"] && ignored?["space"] == ["1"] && ignored?["similar"] == nil)
    print("PASS · cleanup keepers, protections, stale filters, cross-topic safety, library isolation and purge")
}
