import Foundation

enum ImportClass:Hashable {
    case fresh, fill, restore, duplicate, replica, review, removed
}
struct Addition {
    let part: Component
    let relative: String
    var output: Component {
        var value = part
        value.file = relative
        return value
    }
}
struct ImportRow: Identifiable {
    var id = UUID()
    let incoming: CopyInfo
    let kind: ImportClass
    let detail: String
    var anchor: CopyInfo?
    var writes: [Addition] = []
    var restores: [Component] = []
    var previouslyDeleted = false
    var bytes: Int64 { writes.reduce(0) { $0 + $1.part.size } }
    var recommended: Bool { !previouslyDeleted && (kind == .fresh || kind == .fill || kind == .restore) }
    var allowed: Bool { !writes.isEmpty || (kind == .restore && !restores.isEmpty) }
    var extensions: String { writes.map(\.part.ext).joined(separator:" + ") }
}

struct ImportPlan {
    let input: Source
    let destination: Source
    let rows: [ImportRow]
    let selectedProject:MediaProject?
    let projectBackup:ProjectBackup?

    // The rows here have already been classified against each actual destination.
    init(input:Source,destination:Source,rows:[ImportRow],project:MediaProject?,projectBackup:ProjectBackup? = nil) {
        self.projectBackup = projectBackup
        self.input = input
        self.destination = destination
        self.rows = rows
        selectedProject = project
    }

    init(input: Source, destination: Source, library: Catalog,project:MediaProject? = nil,projectBackup:ProjectBackup? = nil) {
        self.projectBackup = projectBackup
        self.input = input
        self.destination = destination
        selectedProject = project
        var preview = library
        if let projectBackup {
            _ = try? preview.recoverProjects(projectBackup,matching:Set(input.copies.map(\.id)))
        }
        var planner = Planner(target:destination,library:preview,project:project)
        let skipped = (destination.folderRules ?? [:]).compactMap { $0.value == .skip ? $0.key.lowercased()+"/" : nil }
        let purged = library.current.suppressedIDs
        self.rows = planner.build(input.copies).map { original in
            if let state = projectBackup?.payload.states?[original.incoming.id], state != .active {
                let reason = state == .deleted ? "已删除" : state == .withdrawn ? "已撤回" : "已排除"
                return ImportRow(incoming:original.incoming,kind:.removed,detail:"备份记录显示此原片"+reason)
            }
            var row = original
            if row.allowed {
                row.previouslyDeleted = row.incoming.files.contains { purged.contains($0.hash) }
            }
            guard !skipped.isEmpty, row.writes.contains(where:{ write in
                let relative = write.relative.lowercased()
                return skipped.contains { relative.hasPrefix($0) || write.part.file.lowercased().hasPrefix($0) }
            }) else { return row }
            return ImportRow(incoming:row.incoming,kind:.review,detail:"目标子目录已排除，请调整目录归属或选择另一位置。")
        }
    }

    func simulatedResult(_ ids: Set<UUID>) -> Source {
        var result = destination
        for row in rows where ids.contains(row.id) && !row.writes.isEmpty {
            let files = row.writes.map(\.output)
            if let anchor = row.anchor, let index = result.copies.firstIndex(where:{ $0.primary == anchor.primary }) {
                result.copies[index].files += files
            } else {
                result.copies.append(CopyInfo(day:row.incoming.day,place:row.incoming.place,files:files))
            }
        }
        return result
    }

    static func sample(_ library: Catalog, year: Int,project:MediaProject? = nil) -> ImportPlan? {
        guard let target = library.importLocations.first else { return nil }
        return ImportPlan(input:sampleSource(library,year:year),destination:target,library:library,project:project)
    }

    static func sampleSource(_ library:Catalog,year:Int) -> Source {
        let originals = Catalog.example(year:year).assets()
        var src = Source(name:"Apple 照片导出",groupID:library.hotGroup?.id ?? .local)
        for n in [30,31] {
            let file = Component(ext:"HEIC",size:4_310_200,hash:String(n),file:"\(year)/旅行/IMG_\(9000+n).HEIC")
            src.copies.append(CopyInfo(day:"\(year)-11-02",place:"旅行",files:[file]))
        }
        for index in [4,9,0,1,5,7,8] {
            let item = originals[index]
            var parts = item.files
            if index == 7, let mov = parts.firstIndex(where:{$0.ext == "MOV"}) {
                parts[mov].hash = "999"
            }
            if [1,8].contains(index) {
                parts.append(Component(ext:"XMP",size:3210,hash:String(200+index),file:parts[0].stem+".XMP"))
            }
            if index == 1 { parts[0].file = "旅行/湖边的船.JPG" }
            src.copies.append(CopyInfo(day:item.day,place:item.place,files:parts))
        }
        let purged = library.current.suppressedIDs.subtracting(src.copies.map(\.id))
        if !purged.isEmpty {
            var examples = Catalog.example(year:year)
            examples.addDemoScenes(year:year)
            for item in examples.assets() where purged.contains(item.id) {
                src.copies.append(CopyInfo(day:item.day,place:item.place,files:item.files))
            }
        }
        return src
    }
}

private struct Planner {
    let archive:ArchiveRule
    let selectedProject:MediaProject?
    let target:Source
    let archived:[String:String]
    let dates:[String:CaptureStamp]
    let years:[String:Int]
    let primary: [String:[CopyInfo]]
    let paths: [String:[CopyInfo]]
    let paired: [String:[CopyInfo]]
    let present: Set<String>
    let known: Set<String>
    let deleted: Set<String>
    let hidden: Set<ImportFile>
    var occupied: Set<String>

    init(target:Source, library:Catalog,project:MediaProject?) {
        archive = library.archiveRule(target)
        self.target = target
        hidden = target.withdrawnFiles
        selectedProject = project
        var placements = [String:String]()
        for project in library.projects {
            for id in project.archiveIDs ?? [] { placements[id] = project.name }
        }
        archived = placements
        dates = library.current.captureEdits ?? [:]
        years = library.current.yearOverrides ?? [:]
        primary = Dictionary(grouping:target.copies,by:\.id)
        paths = Dictionary(grouping:target.copies) { $0.files[0].stem.lowercased() }
        paired = Dictionary(grouping:target.copies.filter { $0.files[0].liveID != nil }) { $0.files[0].liveID! }
        let files = target.copies.flatMap(\.files)
        occupied = Set(files.map { $0.stem.lowercased() })
        present = Set(files.map(\.hash))
        let others = library.sources.filter { $0.id != target.id }.flatMap { $0.catalogView.copies }
        known = Set(others.map(\.id))
        deleted = Set(library.deleted.keys)
    }

    mutating func build(_ input: [CopyInfo]) -> [ImportRow] {
        // Collect complementary exports before deciding which duplicate to keep.
        var groups = [String:[CopyInfo]]()
        var order = [String]()
        for copy in input {
            let key = copy.files[0].ext == "XMP" ? "xmp:"+copy.primary : copy.id
            if groups[key] == nil { order.append(key) }
            groups[key,default:[]].append(copy)
        }
        var rows = [ImportRow]()
        for key in order {
            var group = groups[key]!
            if group.count > 1, group[0].applePhoto != nil {
                // Keep a complete Live Photo from one UUID. Never splice the
                // motion component of another Photos asset into a still.
                group.sort { ($0.applePhoto?.local == true ? $0.files.count : 0) >
                             ($1.applePhoto?.local == true ? $1.files.count : 0) }
            }
            var best = group[0]
            var conflict = false
            for extra in group.dropFirst() {
                best.uncertain = best.uncertain || extra.uncertain
                for part in extra.files.dropFirst() {
                    if let existing = best.files.first(where: { $0.ext == part.ext }) {
                        if existing.hash != part.hash { conflict = true }
                    } else if best.applePhoto == nil { best.files.append(part) }
                    else { conflict = true }
                }
            }
            // A deletion applies to every export of this original, even if a
            // second copy has different sidecars or another filename.
            if deleted.contains(best.id) {
                rows += group.map { ImportRow(incoming:$0,kind:.removed,detail:"保留全局删除标记") }
                continue
            }
            let first = conflict ? ImportRow(incoming:best,kind:.review,detail:"本批次含不同版本的同类组件") : classify(best)
            rows.append(first)
            for extra in group.dropFirst() {
                if first.kind == .removed {
                    rows.append(ImportRow(incoming:extra,kind:.removed,detail:first.detail,anchor:first.anchor))
                } else {
                    rows.append(ImportRow(incoming:extra,kind:conflict ? .review : .duplicate,
                        detail:conflict ? "同一主文件的组件内容冲突" : "批内重复 · 已归入 "+best.files[0].name))
                }
            }
        }
        // Never allow two independently selectable rows to write to the same resource.
        let owners = Dictionary(grouping:rows.flatMap { row in
            (row.writes.map(\.relative) + row.restores.map(\.file)).map { ($0.lowercased(),row.id) }
        },by:{ $0.0 })
        let contested = Set(owners.values.filter { $0.count > 1 }.flatMap { $0.map { $0.1 } })
        return rows.map { contested.contains($0.id) ? ImportRow(incoming:$0.incoming,kind:.review,detail:"多项指向同一目标，请分批核对") : $0 }
    }

    mutating func classify(_ c:CopyInfo) -> ImportRow {
        let main = c.files[0]
        let stem = main.stem.lowercased()
        let media = c.files.filter { $0.ext != "XMP" }
        func stop(_ message:String, _ kind:ImportClass = .review, _ anchor:CopyInfo? = nil) -> ImportRow {
            ImportRow(incoming:c,kind:kind,detail:message,anchor:anchor)
        }
        if c.files.contains(where:{ deleted.contains($0.hash) }) { return stop("保留全局删除标记",.removed) }
        if let photo = c.applePhoto {
            guard photo.local else { return stop("缺少完整原件，请在 Apple 照片中下载原件并重新同步。") }
            let ext = photo.originalExtension.uppercased()
            guard ScannerEngine.images.contains(ext) || ScannerEngine.movies.contains(ext),
                  c.files.allSatisfy({ part in
                      let suffix = (part.name as NSString).pathExtension.uppercased()
                      return !part.name.hasPrefix(".") && !part.name.contains("\0") &&
                          (suffix == part.ext || (["JPG","JPEG"].contains(suffix) && ["JPG","JPEG"].contains(part.ext)))
                  }) else { return stop("原件格式或文件名不受支持，已跳过。") }
        }
        if c.files.contains(where:{ $0.size == 0 }) { return stop("存在空文件，暂不导入") }
        let hasMovie = media.contains { $0.ext == "MOV" }
        let sameNamePair = main.still && hasMovie
        let identifiers = Set(media.compactMap(\.liveID))
        if identifiers.count > 1 { return stop("照片与 MOV 的实况标识冲突") }
        if c.uncertain && !sameNamePair { return stop("有多个同名文件，无法确定组件关系") }

        let existing = main.ext == "XMP" ? [] : (primary[c.id] ?? [])
        // A physical match may be absent from the catalog after an undo.
        // Use the target paths (the export can have been renamed), and only
        // claim components present in this input and hidden by a prior import.
        func hiddenParts(_ copy:CopyInfo) -> [Component] {
            copy.files.filter { file in
                hidden.contains(ImportFile(file)) && c.files.contains { $0.hash == file.hash }
            }
        }
        func matching(_ copy:CopyInfo) -> ImportRow {
            let parts = hiddenParts(copy)
            guard !parts.isEmpty else { return stop("目标已包含全部文件",.duplicate,copy) }
            guard !deleted.contains(copy.id) else { return stop("该目标已标记删除",.removed,copy) }
            if selectedProject?.excluded.contains(copy.id) == true {
                return stop("已手动移出该相册，请先核对相册归属",.review,copy)
            }
            guard !target.excludesFile(copy.primary), !parts.contains(where:{ target.excludesFile($0.file) }),
                  !hidden.contains(ImportFile(copy.files[0])) || parts.contains(where:{ $0.file == copy.primary }) else {
                return stop("主文件已排除或撤回，请核对原导入记录。",.review,copy)
            }
            return ImportRow(incoming:c,kind:.restore,detail:"曾撤回，恢复到图库即可，无需再次复制。",anchor:copy,restores:parts)
        }
        let matches = existing.filter { copy in
            c.files.allSatisfy { part in copy.files.contains { $0.hash == part.hash } }
        }
        if let visible = matches.first(where:{ hiddenParts($0).isEmpty }) { return matching(visible) }
        if matches.count == 1 { return matching(matches[0]) }
        if main.ext == "MOV" && c.files.count == 1 && present.contains(c.id) {
            return stop("MOV 已在目标中",.duplicate)
        }
        if existing.count > 1 { return stop("目标有多个相同主文件，无法选择补齐位置") }
        let year = years[c.id] ?? Int(c.day.prefix(4)).flatMap { (1900...2200).contains($0) ? $0 : nil } ?? 0
        if selectedProject?.excluded.contains(c.id) == true {
            return stop("已手动移出该相册，请先核对相册归属")
        }
        let selectedHome = selectedProject.flatMap { $0.storesOriginals ? $0.name : nil }
        if let home = archived[c.id], let selectedHome, home != selectedHome {
            return stop("原片已归入「"+home+"」，请先核对存放位置。")
        }
        let project = selectedHome ?? archived[c.id]
        let folder = archive.relativeDirectory(year,project:project)
        let suffix = project == nil ? ArchiveRule.suffix(main,day:dates[c.id]?.day ?? c.day,year:year) : main.name
        let intended = UploadLayout.join(folder ?? "",(suffix as NSString).deletingPathExtension)
        var anchor = existing.first
        var nearby = paths[stem] ?? []
        if folder != nil, intended.lowercased() != stem {
            nearby += paths[intended.lowercased()] ?? []
        }
        var manual = c.uncertain
        if anchor == nil, main.still, let movie = c.files.first(where: { $0.ext == "MOV" }),
           let matches = primary[movie.hash] {
            guard matches.count == 1, matches[0].files[0].ext == "MOV" else {
                return stop("该 MOV 对应多个目标，无法确定补齐位置")
            }
            anchor = matches[0]
        }
        if anchor == nil, let id = main.liveID, let matches = paired[id] {
            guard matches.count == 1 else { return stop("多个目标具有相同实况标识") }
            let match = matches[0].files[0]
            guard (match.still && main.ext == "MOV") || (main.still && match.ext == "MOV") else {
                return stop("同一实况存在不同版本，请核对",.review,matches[0])
            }
            anchor = matches[0]
        }
        if anchor == nil, nearby.count == 1 {
            let other = nearby[0].files[0]
            if (main.still && other.ext == "MOV") || (main.ext == "MOV" && other.still)
                || main.ext == "XMP" || other.ext == "XMP" {
                anchor = nearby[0]
                manual = true
            }
        }
        if let target = anchor {
            if deleted.contains(target.id) { return stop("该目标已标记删除",.removed,target) }
            let targetFiles = target.files
            let allIDs = identifiers.union(targetFiles.compactMap(\.liveID))
            if allIDs.count > 1 { return stop("与目标的实况标识冲突",.review,target) }
            if target.uncertain && !targetFiles.contains(where:{ $0.ext == "MOV" }) {
                return stop("目标有多个同名文件，无法确定组件关系",.review,target)
            }
            if target.uncertain { manual = true }
            let base = targetFiles[0].stem
            var additions = [Addition]()
            for part in c.files {
                if targetFiles.contains(where:{ $0.hash == part.hash }) { continue }
                if targetFiles.contains(where:{ $0.ext == part.ext || ($0.still && part.still) }) {
                    return stop("已有不同的 \(part.ext) 版本，禁止覆盖",.review,target)
                }
                additions.append(Addition(part:part,relative:base+"."+(part.file as NSString).pathExtension))
            }
            if additions.isEmpty { return matching(target) }
            let restore = hiddenParts(target)
            if hidden.contains(ImportFile(target.files[0])) && !restore.contains(where:{ $0.file == target.primary }) {
                return stop("主文件已撤回，请一并选择主文件。",.review,target)
            }
            if self.target.excludesFile(target.primary) || restore.contains(where:{ self.target.excludesFile($0.file) }) {
                return stop("目标子目录已排除。",.review,target)
            }
            let message = manual ? "仅有文件名或配对信息不齐，请逐项确认" : "保留原件，沿用目标文件名"
            return ImportRow(incoming:c,kind:manual ? .review : .fill,detail:message,anchor:target,writes:additions,restores:restore)
        }
        if main.ext == "XMP" { return stop("未找到可关联的主文件") }
        if main.ext == "MOV" && main.liveID != nil { return stop("实况视频缺少可配对的静态照片") }
        if main.still && main.liveID != nil && !sameNamePair { manual = true }
        guard folder != nil else {
            return stop("标准目录不在目标内或名称不适用于文件夹，请核对目标根目录和名称。")
        }
        let checkDate = year > 0 && years[c.id] == nil && c.dateEvidence?.contains("待核对") == true
        let reviewReason = checkDate ? (manual ? "请核对拍摄年份及实况照片配对" : "拍摄日期有疑问，请核对归档年份") : "配对信息不齐，请逐项确认"
        manual = manual || checkDate
        var base = intended
        var counter = 1
        while occupied.contains(base.lowercased()) {
            counter += 1
            base = intended+" (\(counter))"
        }
        occupied.insert(base.lowercased())
        let additions = c.files.map {
            Addition(part:$0,relative:base+"."+($0.file as NSString).pathExtension)
        }
        let knownElsewhere = c.applePhoto == nil && known.contains(c.id)
        let kind:ImportClass = manual ? .review : (knownElsewhere ? .replica : .fresh)
        let message = manual ? reviewReason : (knownElsewhere ? "可选择为目标增加副本" :
            (counter > 1 ? "同名不同内容，已另取文件名" : (project.map { "归入相册「"+$0+"」" } ?? "归入年度相册")))
        return ImportRow(incoming:c,kind:kind,detail:message,writes:additions)
    }
}
