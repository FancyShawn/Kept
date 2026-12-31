import Foundation

struct MediaProject:Identifiable,Codable,Equatable {
    var id = UUID()
    var name:String
    var keepLocal = true
    var separateFolder:Bool?
    var storesOriginals:Bool { separateFolder ?? (archiveIDs?.isEmpty == false) }
    var exports:[ExportRecord]?
    var archiveIDs:Set<String>?
    // These are only explicit decisions. Directory and import membership is derived.
    var members = Set<String>()
    var excluded = Set<String>()
}

enum FolderRule:Codable,Hashable {
    case year, project(UUID), skip
}

extension Source {
    func directoryRule(_ path:String) -> FolderRule {
        guard let rules = folderRules, !rules.isEmpty else { return .year }
        var result = rules[""] ?? .year
        var current = ""
        for part in path.split(separator:"/") {
            if result == .skip { break }
            if !current.isEmpty { current += "/" }
            current += part
            if let next = rules[current] { result = next }
        }
        return result
    }
    func excludesDirectory(_ path:String) -> Bool { directoryRule(path) == .skip }
    func ruleForFile(_ file:String) -> FolderRule {
        guard folderRules != nil else { return .year }
        return directoryRule(file.lastIndex(of:"/").map { String(file[..<$0]) } ?? "")
    }
    func excludesFile(_ file:String) -> Bool { ruleForFile(file) == .skip }
    mutating func detachProject(_ id:UUID) {
        // Keep an explicit year-only exception so a parent's project doesn't take over.
        folderRules = folderRules?.mapValues { $0 == .project(id) ? .year : $0 }
        if var batches {
            for i in batches.indices where batches[i].projectID == id { batches[i].projectID = nil }
            self.batches = batches
        }
    }
}

extension AssetLibrary {
    mutating func setArchive(_ project:UUID?,for ids:Set<String>) {
        guard !ids.isEmpty, var list = mediaProjects else { return }
        for i in list.indices {
            if list[i].id == project {
                list[i].archiveIDs = (list[i].archiveIDs ?? []).union(ids)
            } else {
                list[i].archiveIDs?.subtract(ids)
            }
            if list[i].archiveIDs?.isEmpty == true { list[i].archiveIDs = nil }
        }
        if project == nil { annualArchiveIDs = (annualArchiveIDs ?? []).union(ids) }
        else { annualArchiveIDs?.subtract(ids) }
        mediaProjects = list
    }
    mutating func assign(_ ids:Set<String>,to project:UUID,removing:Bool = false) {
        guard !ids.isEmpty, let index = mediaProjects?.firstIndex(where:{ $0.id == project }) else { return }
        if removing {
            mediaProjects?[index].archiveIDs?.subtract(ids)
            mediaProjects?[index].members.subtract(ids)
            mediaProjects?[index].excluded.formUnion(ids)
        } else {
            mediaProjects?[index].excluded.subtract(ids)
            mediaProjects?[index].members.formUnion(ids)
        }
    }
}

struct ProjectIndex {
    let projects:[MediaProject]
    private var imported = [String:[ImportFile:Set<UUID>]]()
    init(_ catalog:Catalog) {
        projects = catalog.projects
        for source in catalog.sources {
            for batch in source.batches ?? [] where !batch.withdrawn {
                guard let id = batch.projectID else { continue }
                for file in batch.files { imported[source.id,default:[:]][file,default:[]].insert(id) }
            }
        }
    }
    func apply(to asset:inout Asset) {
        guard !projects.isEmpty else { return }
        var derived = Set<UUID>()
        for loc in asset.locations {
            if case .project(let id) = loc.source.ruleForFile(loc.copy.primary) { derived.insert(id) }
            guard let batches = imported[loc.source.id] else { continue }
            for part in loc.copy.files {
                if let ids = batches[ImportFile(part)] { derived.formUnion(ids) }
            }
        }
        let eligible = projects.filter {
            !$0.excluded.contains(asset.id) && ($0.members.contains(asset.id) || derived.contains($0.id))
        }
        let home = eligible.first { $0.archiveIDs?.contains(asset.id) == true }
        let folder = home ?? eligible.first { $0.separateFolder == true }
        for project in eligible {
            if project.separateFolder == true && project.id != folder?.id { continue }
            if project.id == home?.id { asset.archiveProject = project.name }
            asset.projects.append(.init(id:project.id,name:project.name,keepLocal:project.keepLocal))
        }
    }
}

extension Asset {
    mutating func resolveDate(manual:Int?,migrated:String? = nil) {
        let copies = locations.map(\.copy)
        let known = copies.filter { Int($0.day.prefix(4)) != nil }
        func rank(_ c:CopyInfo) -> Int {
            guard let tag = c.dateEvidence else { return 0 }
            if tag.contains("EXIF") || tag.contains("QuickTime") { return 3 }
            return tag.hasPrefix("文件名") ? 2 : 1
        }
        if let best = known.max(by:{ rank($0) < rank($1) }) ?? copies.first {
            day = best.day
            dateEvidence = best.dateEvidence ?? (sample ? "演示日期" : "旧索引，重扫可更新日期依据")
        }
        if let migrated {
            day = migrated
            dateEvidence = "Apple 照片"
            if manual == nil { return }
        }
        if let manual {
            if Int(day.prefix(4)) != manual { day = String(manual) }
            dateEvidence = "手动确认年份"
        } else {
            if Set(known.map { $0.day.prefix(4) }).count > 1 {
                dateEvidence = "副本年份不同，待核对"
            }
            dateDisputed = dateEvidence?.contains("待核对") == true || known.contains { $0.dateEvidence?.contains("待核对") == true }
            if dateDisputed && dateEvidence?.contains("待核对") != true { dateEvidence = "有副本日期待核对" }
        }
    }
}

extension Catalog {
    mutating func setAlbumHome(_ album:MediaProject,ids:Set<String>) throws {
        guard !projects.contains(where:{ $0.id != album.id && $0.archiveIDs?.isDisjoint(with:ids) == false }) else {
            throw CatalogError("原片已经归入其他相册。请先移出原来的相册，或选择不单独存放原片的相册。")
        }
        libraries[activeIndex].setArchive(album.id,for:ids)
    }
    var projects:[MediaProject] {
        get { current.mediaProjects ?? [] }
        set {
            libraries[activeIndex].mediaProjects = newValue
        }
    }
    mutating func seedSampleProjects() {
        guard demo && photoLibrary else { return }
        projects = [MediaProject(name:"家庭纪录片",members:["2","13","0"]),
                    MediaProject(name:"山海纪行",keepLocal:false,members:["4","6","18"])]
    }
    func validateProjects() throws {
        guard current.captureEdits?.allSatisfy({ id,value in
            value.valid && current.yearOverrides?[id] == Int(value.day.prefix(4))
        }) != false else { throw CatalogError("图库中的拍摄日期记录无效。") }
        let ids = Set(projects.map(\.id))
        guard (photoLibrary || (projects.isEmpty && current.yearOverrides == nil)),
              ids.count == projects.count, Set(projects.map { $0.name.lowercased() }).count == projects.count,
              projects.allSatisfy({ Self.validateName($0.name) && $0.members.isDisjoint(with:$0.excluded) })
        else { throw CatalogError("相册名需唯一，长度为 1 到 80 字，不能含斜线。") }
        guard current.yearOverrides?.values.allSatisfy({ (1900...2200).contains($0) }) != false
        else { throw CatalogError("年份应在 1900 到 2200 之间。") }
        var archived = Set<String>()
        for project in projects {
            if project.storesOriginals && !ArchiveRule.validProject(project.name) { throw CatalogError("此名称无法用于原片文件夹。") }
            guard let ids = project.archiveIDs, !ids.isEmpty else { continue }
            guard ArchiveRule.validProject(project.name), ids.isDisjoint(with:archived),
                  ids.isDisjoint(with:project.excluded) else { throw CatalogError("请核对相册归档目录和素材归属。") }
            archived.formUnion(ids)
        }
        for source in sources {
            for (path,rule) in source.folderRules ?? [:] {
                guard photoLibrary, path.isEmpty || !path.split(separator:"/",omittingEmptySubsequences:false).contains(where:{ $0.isEmpty || $0 == "." || $0 == ".." }),
                      !path.isEmpty || rule != .skip else { throw CatalogError("无效的子目录规则。") }
                if case .project(let id) = rule, !ids.contains(id) { throw CatalogError("目录关联的相册不存在。") }
            }
            guard (source.batches ?? []).compactMap(\.projectID).allSatisfy(ids.contains) else {
                throw CatalogError("导入批次关联的相册不存在。")
            }
        }
    }
}

extension Model {
    var activeProject:MediaProject? { cat.projects.first { $0.id == projectID } }
    func openProject(_ id:UUID) {
        guard cat.projects.contains(where:{ $0.id == id }) else { return }
        go(.all)
        track(.project,.sidebar)
        projectID = id
    }
    func requireEditablePhotoLibrary() throws {
        guard cat.photoLibrary, !busy, !importWorking else { throw CatalogError("请在相册空闲时操作。") }
    }
    func saveProject(_ project:MediaProject,adding ids:Set<String> = []) throws {
        try requireEditablePhotoLibrary()
        guard ids.isEmpty || ids.isSubset(of:Set(all.filter { $0.deleted == nil }.map(\.id))) else {
            throw CatalogError("部分素材已不在当前相册。")
        }
        var next = cat
        var projects = next.projects
        var edit = projects.first { $0.id == project.id } ?? project
        edit.name = project.name.trimmingCharacters(in:.whitespacesAndNewlines)
        edit.keepLocal = project.keepLocal
        let enabled = project.separateFolder == true && edit.separateFolder != true
        edit.separateFolder = project.separateFolder
        if let i = projects.firstIndex(where:{ $0.id == edit.id }) { projects[i] = edit }
        else { projects.append(edit) }
        next.projects = projects
        next.libraries[next.activeIndex].assign(ids,to:edit.id)
        let filed = enabled ? ids.union(all.filter { $0.belongs(to:edit.id) }.map(\.id)) : ids
        if edit.separateFolder == true && !filed.isEmpty { try next.setAlbumHome(edit,ids:filed) }
        try commit(next)
        track(.edit,.gallery,items:ids.count)
    }
    func deleteProject(_ id:UUID) throws {
        try requireEditablePhotoLibrary()
        var next = cat
        next.projects.removeAll { $0.id == id }
        next.libraries[next.activeIndex].removedProjectIDs = (cat.current.removedProjectIDs ?? []).union([id])
        for i in next.sources.indices { next.sources[i].detachProject(id) }
        next.libraries[next.activeIndex].lastWithdrawal?.updateSources { $0.detachProject(id) }
        let wasActive = projectID == id
        try commit(next)
        track(.edit,.gallery)
        if wasActive { go(.all) }
    }
    func assignProject(_ project:UUID,to ids:Set<String>,removing:Bool = false) throws {
        try requireEditablePhotoLibrary()
        guard cat.projects.contains(where:{ $0.id == project }), !ids.isEmpty,
              ids.isSubset(of:Set(all.filter { $0.deleted == nil }.map(\.id))) else {
            throw CatalogError("找不到当前相册或素材。")
        }
        var next = cat
        next.libraries[next.activeIndex].assign(ids,to:project,removing:removing)
        if !removing, let album = next.projects.first(where:{ $0.id == project }), album.separateFolder == true {
            try next.setAlbumHome(album,ids:ids)
        }
        try commit(next)
        track(.assign,.gallery,items:ids.count)
    }
    func setYear(_ year:Int?,for id:String) throws {
        try requireEditablePhotoLibrary()
        guard all.contains(where:{ $0.id == id }) else { throw CatalogError("找不到当前素材。") }
        var next = cat
        var changes = cat.current.yearOverrides ?? [:]
        next.libraries[next.activeIndex].captureEdits?[id] = nil
        next.libraries[next.activeIndex].lastCaptureEdit?[id] = nil
        changes[id] = year
        next.libraries[next.activeIndex].yearOverrides = changes.isEmpty ? nil : changes
        try commit(next)
    }
}
