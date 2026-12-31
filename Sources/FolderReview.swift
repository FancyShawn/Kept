import Foundation

// Keep thumbnails from an unconfirmed scan private to that scan. The only
// directory removed here is the random, newly created staging directory.
final class StagedPreviews {
    let root:URL
    init(cache:URL) throws {
        root = cache.appendingPathComponent(".scan-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    }
    deinit { try? FileManager.default.removeItem(at:root) }

    func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:[.fileSizeKey],options:.skipsHiddenFiles)
            .filter { ["jpg","mp4"].contains($0.pathExtension) }
    }
    func publish(to cache:URL) throws {
        for file in try files() {
            let target = cache.appendingPathComponent(file.lastPathComponent)
            if !LocalPreview.present(target) { try FileManager.default.moveItem(at:file,to:target) }
        }
    }
}

struct FolderReview {
    let source:Source
    let editing:Bool
    let backup:ProjectBackup?
    let projects:[MediaProject]
    let workspace:UUID
    let library:UUID
    let revision:Int
    let stage:StagedPreviews?
    let identity:DirectoryIdentity?
    let added:Int
    let matched:Int
    let hidden:Int
    let regrouped:Int
    let duplicates:Int
    let issues:Int
    let dates:Int
    let years:[Int]
    let previewBytes:Int64
    let total:Int

    static func prepare(_ draft:Source,projects:[MediaProject],catalog:Catalog,existing:[Asset],cache:URL,makePreviews:Bool = true,
                        progress:@escaping @Sendable (String)->Void) async throws -> Self {
        guard !draft.isManagedOriginals else { throw CatalogError("托管原件请在图库中直接调整归属。") }
        var next = catalog
        var source = draft
        var stage:StagedPreviews?
        var identity:DirectoryIdentity?
        var backup:ProjectBackup?
        let editing = draft.inPlace != true && catalog.sources.contains { $0.id == draft.id }
        if !projects.isEmpty { next.projects += projects }
        if editing {
            guard let i = next.sources.firstIndex(where:{ $0.id == draft.id && !$0.isManagedOriginals && $0.path == draft.path && $0.inventory == nil }) else {
                throw CatalogError("目录位置已变化，请重新打开。")
            }
            next.sources[i].folderRules = draft.folderRules
            source = next.sources[i]
        } else if catalog.demo {
            guard draft.inPlace == true else { throw CatalogError("请选择模拟目录。") }
            source.copies = catalog.sources.first(where:{ $0.storesOriginals(inSample:true) })?.copies.prefix(6).map { original in
                var copy = original
                copy.files = copy.files.map { file in
                    var part = file
                    part.file = String(copy.day.prefix(4))+"/"+file.name
                    return part
                }
                return copy
            } ?? []
            source.copies += ImportPlan.sampleSource(catalog,year:Calendar.current.component(.year,from:Date())).copies.prefix(2)
            source.copies.removeAll { draft.excludesFile($0.primary) }
            next.updateSource(source)
        } else {
            if draft.inPlace == true {
                guard PreviewMounts().localWorkDirectory(draft.path) else { throw CatalogError("请选择已连接的本地目录。") }
                try draft.requireDisk()
            }
            try DeviceMetadata.requireIdentity(for:draft.path,catalog:catalog)
            let origin = try DirectoryIdentity(draft.path)
            identity = origin
            let temp = try StagedPreviews(cache:cache)
            stage = temp
            source = try await ScannerEngine.scan(draft,cache:temp.root,reuseCache:cache,reuseLocalIndex:draft.inPlace == true,localInputOnly:draft.inPlace == true,skipPreviews:catalog.current.suppressedPreviews,makePreviews:makePreviews,progress:progress)
            close(try origin.openCurrent())
            guard source.path == draft.path else { throw CatalogError("目录路径已变化，请重新选择。") }
            backup = DeviceMetadata.projectsForImport(at:source.path,catalog:next,copies:source.copies)
            source = source.applyingVisibility(backup,prior:catalog.sources.first { $0.id == source.id })
            next.updateSource(source)
            if let backup { try next.recoverProjects(backup,matching:Set(source.catalogView.copies.map(\.id))) }
        }
        try Task.checkCancellation()
        try next.validate()
        progress("正在核对重复项和目录归属…")
        let previous = Dictionary(uniqueKeysWithValues:existing.map { ($0.id,Set($0.projects.map(\.id))) })
        let copies = source.catalogView.copies
        let ids = Set(copies.map(\.id))
        let assets = next.assets()
        let affected = assets.filter { ids.contains($0.id) }
        let allIDs = Set(assets.map(\.id))
        let oldIDs = Set(previous.keys)
        var bytes:Int64 = 0
        for file in try stage?.files() ?? [] {
            try Task.checkCancellation()
            if !LocalPreview.present(cache.appendingPathComponent(file.lastPathComponent)) {
                bytes += Int64(try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
            }
        }
        return Self(source:source,editing:editing,backup:backup,projects:projects,workspace:catalog.workspaceID,library:catalog.current.id,
                    revision:catalog.current.revision,stage:stage,identity:identity,
                    added:allIDs.subtracting(oldIDs).count,matched:ids.intersection(oldIDs).count,
                    hidden:oldIDs.subtracting(allIDs).count,
                    regrouped:assets.filter { oldIDs.contains($0.id) && previous[$0.id] != Set($0.projects.map(\.id)) }.count,
                    duplicates:copies.count-ids.count,
                    issues:affected.filter { $0.conflict || $0.locations.contains { $0.copy.missingLivePart != nil } }.count,
                    dates:affected.filter { $0.year == 0 || $0.dateDisputed }.count,
                    years:Set(affected.map(\.year)).sorted(by:>),previewBytes:bytes,total:ids.count)
    }
}

extension Model {
    func referenceDraft(_ url:URL?) throws -> Source {
        guard !busy, !importWorking, let group = cat.hotGroup else { throw CatalogError("请先完成存储设置。") }
        if demo {
            return cat.sources.first { $0.inPlace == true } ?? Source(name:"旅行原片",groupID:group.id,medium:.folder,inPlace:true)
        }
        guard let url, url.isFileURL, PreviewMounts().localWorkDirectory(url.path) else { throw CatalogError("请选择 Mac 或已连接移动硬盘的普通文件夹。") }
        let root = url.resolvingSymlinksInPath().standardizedFileURL
        var source = Source(name:root.lastPathComponent,groupID:group.id,path:root.path,medium:.mac,inPlace:true)
        source.captureDisk()
        if let volume = MountedDisk.root(of:root.path), volume == root.path || source.diskUUID == nil {
            throw CatalogError("请选择身份明确的移动硬盘中的子目录。")
        }
        try validateDirectory(source)
        try source.requireDisk()
        return source
    }
    func confirmFolder(_ review:FolderReview) throws {
        let source = review.source
        guard !busy, !importWorking, !source.isManagedOriginals, cat.photoLibrary, cat.workspaceID == review.workspace,
              cat.current.id == review.library, cat.current.revision == review.revision,
              cat.group(source.groupID) != nil else { throw CatalogError("相册已变化，请返回重新预览。") }
        var next = cat
        if !review.projects.isEmpty { next.projects += review.projects }
        if review.editing {
            guard let i = next.sources.firstIndex(where:{ $0.id == source.id && !$0.isManagedOriginals && $0.path == source.path }) else {
                throw CatalogError("找不到原目录，请重新打开。")
            }
            next.sources[i].folderRules = source.folderRules
        } else {
            if demo {
                guard source.inPlace == true, source.path.isEmpty else { throw CatalogError("模拟目录已变化。") }
                next.updateSource(source)
            } else {
                try validateDirectory(source)
                try source.requireDisk()
                guard let identity = review.identity else { throw CatalogError("缺少目录身份，请重新选择。") }
                try DeviceMetadata.requireIdentity(for:source.path,catalog:cat)
                close(try identity.openCurrent())
                next.updateSource(source)
            }
        }
        if let backup = review.backup { try next.recoverProjects(backup,matching:Set(source.catalogView.copies.map(\.id))) }
        try commit(next)
        if source.inPlace == true { scheduleBackups(\.onIndex); track(.reference,.imports,items:review.total) }
        previewRevision += 1
        if !review.editing { go(.all) }
        proposed = nil
        panel = nil
        if let temp = review.stage {
            let cache = store.cache
            Task {
                do {
                    try await Task.detached { try temp.publish(to:cache) }.value
                    previewRevision += 1
                } catch { note("部分预览未保存，可在离线预览中补齐。") }
            }
        }
        note(review.editing ? "已更新目录归属，原文件未改动" : "已记录 \(review.total) 项，可在「存储管理」核对。")
    }
}
