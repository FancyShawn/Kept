import Foundation

struct MediaProject:Identifiable,Codable,Equatable {
    var id = UUID()
    var name:String
    var keepLocal = true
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
    // Older snapshots could have several explicit memberships. Resolve them
    // once in catalog order, keeping the original snapshots unchanged.
    mutating func normalizeProjects() {
        guard var list = mediaProjects, !list.isEmpty else { return }
        var claimed = Set<String>()
        for i in list.indices {
            list[i].members.subtract(claimed)
            claimed.formUnion(list[i].members)
        }
        mediaProjects = list
        if projectEdits == nil && !claimed.isEmpty {
            let latest = sources.flatMap { $0.batches ?? [] }.map(\.date).max() ?? .distantPast
            projectEdits = Dictionary(uniqueKeysWithValues:claimed.map { ($0,latest) })
        }
    }

    mutating func assign(_ ids:Set<String>,to project:UUID?) {
        guard !ids.isEmpty else { return }
        var list = mediaProjects ?? []
        for i in list.indices {
            list[i].excluded.subtract(ids)
            if list[i].id == project { list[i].members.formUnion(ids) }
            else { list[i].members.subtract(ids) }
        }
        mediaProjects = list
        let now = Date()
        if projectEdits == nil { projectEdits = [:] }
        for id in ids { projectEdits?[id] = now }
    }
}

struct ProjectIndex {
    let projects:[MediaProject]
    private let edits:[String:Date]
    private var imported = [String:[ImportFile:(id:UUID,date:Date)]]()
    init(_ catalog:Catalog) {
        projects = catalog.projects
        edits = catalog.current.projectEdits ?? [:]
        for source in catalog.sources {
            for batch in source.batches ?? [] where !batch.withdrawn {
                guard let id = batch.projectID else { continue }
                for file in batch.files {
                    if let existing = imported[source.id]?[file], existing.date > batch.date { continue }
                    imported[source.id,default:[:]][file] = (id,batch.date)
                }
            }
        }
    }
    func apply(to asset:inout Asset) {
        guard !projects.isEmpty else { return }
        var folders = Set<UUID>()
        var latest:(id:UUID,date:Date)?
        for loc in asset.locations {
            if case .project(let id) = loc.source.ruleForFile(loc.copy.primary) { folders.insert(id) }
            if let batches = imported[loc.source.id] {
                for part in loc.copy.files {
                    guard let batch = batches[ImportFile(part)] else { continue }
                    if let latest, latest.date >= batch.date { continue }
                    latest = batch
                }
            }
        }
        // One choice for the whole asset, including all replicas and sidecars.
        // Withdrawing a batch automatically restores the prior manual choice.
        let manual = projects.first { $0.members.contains(asset.id) }
        let chosen:MediaProject?
        if let latest, latest.date > (edits[asset.id] ?? .distantPast),
           let batch = projects.first(where:{ $0.id == latest.id && !$0.excluded.contains(asset.id) }) {
            chosen = batch
        } else if edits[asset.id] != nil || manual != nil {
            chosen = manual
        } else {
            chosen = projects.first { folders.contains($0.id) && !$0.excluded.contains(asset.id) }
        }
        asset.project = chosen.map { Asset.Project(id:$0.id,name:$0.name,keepLocal:$0.keepLocal) }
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
    var projects:[MediaProject] {
        get { current.mediaProjects ?? [] }
        set {
            libraries[activeIndex].mediaProjects = newValue
            libraries[activeIndex].normalizeProjects()
        }
    }
    mutating func seedSampleProjects() {
        guard demo && photoLibrary else { return }
        projects = [MediaProject(name:"家庭纪录片",members:["2","13","0"]),
                    MediaProject(name:"山海纪行",keepLocal:false,members:["4","6","18"])]
    }
    func validateProjects() throws {
        let ids = Set(projects.map(\.id))
        guard (photoLibrary || (projects.isEmpty && current.yearOverrides == nil && current.projectEdits == nil)),
              ids.count == projects.count, Set(projects.map { $0.name.lowercased() }).count == projects.count,
              projects.allSatisfy({ Self.validateName($0.name) && $0.members.isDisjoint(with:$0.excluded) })
        else { throw CatalogError("项目名需唯一，长度为 1 到 80 字，不能含斜线。") }
        guard current.yearOverrides?.values.allSatisfy({ (1900...2200).contains($0) }) != false
        else { throw CatalogError("年份应在 1900 到 2200 之间。") }
        for source in sources {
            for (path,rule) in source.folderRules ?? [:] {
                guard photoLibrary, path.isEmpty || !path.split(separator:"/",omittingEmptySubsequences:false).contains(where:{ $0.isEmpty || $0 == "." || $0 == ".." }),
                      !path.isEmpty || rule != .skip else { throw CatalogError("无效的子目录规则。") }
                if case .project(let id) = rule, !ids.contains(id) { throw CatalogError("目录关联的项目不存在。") }
            }
            guard (source.batches ?? []).compactMap(\.projectID).allSatisfy(ids.contains) else {
                throw CatalogError("导入批次关联的项目不存在。")
            }
        }
    }
}

extension Model {
    var activeProject:MediaProject? { cat.projects.first { $0.id == projectID } }
    func openProject(_ id:UUID) {
        guard cat.projects.contains(where:{ $0.id == id }) else { return }
        go(.all)
        projectID = id
    }
    private func requireEditablePhotoLibrary() throws {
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
        if let i = projects.firstIndex(where:{ $0.id == edit.id }) { projects[i] = edit }
        else { projects.append(edit) }
        next.projects = projects
        next.libraries[next.activeIndex].assign(ids,to:edit.id)
        try commit(next)
    }
    func deleteProject(_ id:UUID) throws {
        try requireEditablePhotoLibrary()
        var next = cat
        let affected = Set(all.filter { $0.project?.id == id }.map(\.id))
        next.libraries[next.activeIndex].assign(affected,to:nil)
        next.projects.removeAll { $0.id == id }
        for i in next.sources.indices { next.sources[i].detachProject(id) }
        next.libraries[next.activeIndex].lastWithdrawal?.source.detachProject(id)
        let wasActive = projectID == id
        try commit(next)
        if wasActive { go(.all) }
    }
    func assignProject(_ project:UUID?,to ids:Set<String>) throws {
        try requireEditablePhotoLibrary()
        guard project == nil || cat.projects.contains(where:{ $0.id == project }), !ids.isEmpty,
              ids.isSubset(of:Set(all.filter { $0.deleted == nil }.map(\.id))) else {
            throw CatalogError("找不到当前项目或素材。")
        }
        var next = cat
        next.libraries[next.activeIndex].assign(ids,to:project)
        try commit(next)
    }
    func setYear(_ year:Int?,for id:String) throws {
        try requireEditablePhotoLibrary()
        guard all.contains(where:{ $0.id == id }) else { throw CatalogError("找不到当前素材。") }
        var next = cat
        var changes = cat.current.yearOverrides ?? [:]
        changes[id] = year
        next.libraries[next.activeIndex].yearOverrides = changes.isEmpty ? nil : changes
        try commit(next)
    }
}
