import Foundation

@MainActor func exerciseInPlace(_ root:URL) async throws {
    let fm = FileManager.default
    let store = try Storage(root:root.appendingPathComponent("in-place-db"))
    let model = try Model(store,sample:false,rememberSelection:false)
    try model.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
    let directory = root.appendingPathComponent("travel").resolvingSymlinksInPath()
    let folder = directory.appendingPathComponent("day-one")
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    let original = folder.appendingPathComponent("original.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:original)
    let bytes = try Data(contentsOf:original)
    let draft = try model.referenceDraft(directory)
    func inspect(_ source:Source) async throws -> FolderReview {
        try await FolderReview.prepare(source,projects:[],catalog:model.cat,existing:model.all,
                                       cache:store.cache,makePreviews:false) { _ in }
    }
    let first = try await inspect(draft)
    precondition(first.total == 1 && first.previewBytes == 0 && model.all.isEmpty)
    try model.confirmFolder(first)
    let saved = first.source
    precondition(!saved.isManagedOriginals && !model.cat.acceptsImport(saved) && !saved.maintainsFolders(in:model.cat))
    let moved = directory.appendingPathComponent("moved.jpg")
    try fm.moveItem(at:original,to:moved)
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/2.jpg"),to:original)
    let second = try await inspect(saved)
    precondition(second.added == 1 && second.matched == 1)
    try model.confirmFolder(second)
    model.go(.all,source:draft.id)
    model.sourceFolder = "day-one"
    precondition(model.visible.count == 1)
    try model.withdrawDirectory(saved.id)
    let preserved = try Data(contentsOf:moved)
    precondition(preserved == bytes && fm.fileExists(atPath:original.path))
    print("PASS · read-only enrollment, incremental reindex, directory filter, detach")
}

@MainActor
func exerciseFolderReview(_ root:URL) async throws {
    let base = root.appendingPathComponent("enrollment")
    let store = try Storage(root:base.appendingPathComponent("db"))
    let suite = "ReviewTests-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let fm = FileManager.default
    let photos = base.appendingPathComponent("photos")
    let album = MediaProject(name:"整组")
    let nested = MediaProject(name:"投稿")
    let names = ["投稿/2020/one.jpg","投稿/2020/repeated.jpg","投稿/其他/two.jpg","投稿/临时/再下一级/three.jpg","投稿/临时保留/four.jpg","未分类.jpg"]
    for (i,path) in names.enumerated() {
        let dst = photos.appendingPathComponent(path)
        try fm.createDirectory(at:dst.deletingLastPathComponent(),withIntermediateDirectories:true)
        try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/\(i == 1 ? 0 : i).jpg"),to:dst)
    }
    let source = Source(name:"相机",groupID:.local,path:photos.path,medium:.mac,
                        folderRules:["":.project(album.id),"投稿":.project(nested.id),"投稿/其他":.year,
                                     "投稿/临时":.skip,"投稿/临时/再下一级":.project(album.id)])
    var model = try Model(store,sample:false,defaults:defaults)
    @MainActor func preview(_ draft:Source) async throws -> FolderReview {
        try await FolderReview.prepare(draft,projects:model.cat.projects.isEmpty ? [album,nested] : [],
                                       catalog:model.cat,existing:model.all,cache:store.cache) { _ in }
    }
    var stage:URL!
    do {
        let review = try await preview(source)
        stage = review.stage?.root
        precondition(review.total == 4 && review.added == 4 && review.duplicates == 1 && review.previewBytes > 0)
        precondition(model.cat.projects.isEmpty && model.all.isEmpty && fm.fileExists(atPath:stage.path))
        precondition(review.source.copies.count == 5 && !review.source.copies.contains { $0.primary == names[3] })
    }
    let empty = try store.load(false)!
    precondition(!fm.fileExists(atPath:stage.path) && empty.projects.isEmpty && empty.sources.isEmpty)
    print("PASS · cancelling a folder preview discards temporary thumbnails, rules and new projects")
    let planned = try await preview(source)
    let temporarilyMoved = base.appendingPathComponent("moved")
    try fm.moveItem(at:photos,to:temporarilyMoved)
    try fm.createDirectory(at:photos,withIntermediateDirectories:true)
    precondition((try? model.confirmFolder(planned)) == nil && model.all.isEmpty && model.cat.projects.isEmpty)
    try fm.removeItem(at:photos)
    try fm.moveItem(at:temporarilyMoved,to:photos)
    try model.confirmFolder(planned)
    print("PASS · root replacement between preview and confirmation cannot register stale media")
    let nestedHash = try ScannerEngine.digest(photos.appendingPathComponent(names[0]))
    let unassigned = try ScannerEngine.digest(photos.appendingPathComponent(names[2]))
    let keep = try ScannerEngine.digest(photos.appendingPathComponent(names[4]))
    let unknown = try ScannerEngine.digest(photos.appendingPathComponent(names[5]))
    model.openProject(nested.id)
    precondition(Set(model.visible.map(\.id)) == [nestedHash,keep])
    precondition(model.all.first { $0.id == unassigned }?.projects.isEmpty == true)
    precondition(model.all.first { $0.id == nestedHash }?.year == 2020)
    model.go(.all)
    model.year = -1
    precondition(model.visible.contains { $0.id == unknown && $0.year == 0 && $0.retainedBy == album.name })
    for _ in 0..<80 where !LocalPreview.present(LocalPreview.poster(nestedHash,in:store.cache)) {
        try await Task.sleep(for:.milliseconds(25))
    }
    precondition(LocalPreview.present(LocalPreview.poster(nestedHash,in:store.cache)))
    let output = model.cat.sources[0]
    let again = try await ScannerEngine.scan(output,cache:store.cache,forImport:true) { _ in }
    precondition(!again.copies.contains { $0.primary == names[3] })
    let blocked = Component(ext:"JPG",size:123,hash:"another",file:names[3])
    let incoming = Source(name:"SD",groupID:.local,copies:[CopyInfo(day:"2026",files:[blocked])])
    let plan = ImportPlan(input:incoming,destination:again,library:model.cat)
    precondition(!plan.rows[0].allowed && plan.rows[0].kind == .review)
    var caseCheck = again
    caseCheck.folderRules = ["Private":.skip]
    var renamed = incoming
    renamed.copies[0].files[0].file = "private/tagged.jpg"
    let aliasPlan = ImportPlan(input:renamed,destination:caseCheck,library:model.cat)
    precondition(!aliasPlan.rows[0].allowed)
    print("PASS · nested project and year-only rules, unknown dates, prefix boundaries and excluded import paths")

    precondition(model.disappearingAfterWithdrawal(source.id).count == 4)
    try model.assignProject(nested.id,to:[nestedHash,keep],removing:true)
    model = try Model(store,sample:false,defaults:defaults)
    let moved = base.appendingPathComponent("offline")
    try fm.moveItem(at:photos,to:moved)
    var change = model.cat.sources[0]
    change.folderRules?["投稿/2020"] = .skip
    let diff = try await preview(change)
    precondition(diff.editing && diff.stage == nil && diff.hidden == 1 && model.all.count == 4)
    try model.confirmFolder(diff)
    precondition(model.all.count == 3 && !model.all.contains { $0.id == nestedHash })
    let show = try await preview(output)
    precondition(show.added == 1 && show.previewBytes == 0)
    try model.confirmFolder(show)
    model.openProject(nested.id)
    precondition(model.visible.isEmpty && model.all.count == 4)
    precondition((try? model.confirmFolder(diff)) == nil)
    try fm.moveItem(at:moved,to:photos)
    var updated = model.cat
    updated.updateSource(try await ScannerEngine.scan(model.cat.sources[0],cache:store.cache) { _ in })
    try model.commit(updated)
    precondition(model.visible.isEmpty && model.all.count == 4)
    for file in names { precondition(fm.fileExists(atPath:photos.appendingPathComponent(file).path)) }
    let imported = base.appendingPathComponent("card")
    try fm.createDirectory(at:imported,withIntermediateDirectories:true)
    let image = imported.appendingPathComponent("new.jpg")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/8.jpg"),to:image)
    let hash = try ScannerEngine.digest(image)
    var staging:URL!
    do {
        let card = Source(name:"Card",groupID:.local,path:imported.path,medium:.mac)
        let session = try await ImportSession.preview(input:card,output:output,library:model.cat,cache:store.cache){ _ in }
        staging = session.previews.root
        precondition(LocalPreview.present(LocalPreview.poster(hash,in:staging)))
    }
    precondition(!fm.fileExists(atPath:staging.path) && !LocalPreview.present(LocalPreview.poster(hash,in:store.cache)))
    print("PASS · cancelled import keeps temporary images out of the permanent preview cache")
    print("PASS · offline rule edits, stale review rejection, batch removal, rescan and original preservation")
}
