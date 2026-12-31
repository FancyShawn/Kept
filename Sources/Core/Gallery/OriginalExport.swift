import Foundation

struct ExportRequest:Identifiable {
    let id = UUID()
    let token:LibraryEditToken
    let items:[Asset]
    let project:UUID?
    let title:String
}

struct ExportRecord:Codable,Identifiable,Equatable {
    struct Entry:Codable,Equatable {
        let id:String
        let files:[ImportFile]
    }
    var id = UUID()
    var date = Date()
    var completed = [Entry]()
    var remaining = [String]()
}

struct ExportResult {
    var record = ExportRecord()
    var issues = [String]()
    var interrupted = false
}

struct OriginalExport {
    let catalog:Catalog
    let items:[Asset]
    let root:URL

    // The manifest contains only relative component paths and catalog metadata.
    // Exporting it must work without waking any of the source volumes.
    func writeManifest(_ name:String,to url:URL?) throws {
        struct Manifest:Encodable {
            struct Item:Encodable {
                let id:String
                let captured:String
                let files:[ImportFile]
            }
            let project:String
            let items:[Item]
        }
        let manifest = Manifest(project:name,items:items.map {
            Manifest.Item(id:$0.id,captured:$0.day,files:$0.files.map(ImportFile.init))
        })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        let data = try encoder.encode(manifest)
        guard !catalog.demo else { return }
        guard let url, url.pathExtension.lowercased() == "json" else { throw CatalogError("请选择 JSON 文件。") }
        try validateFolder(url.deletingLastPathComponent())
        try data.write(to:url,options:.withoutOverwriting)
    }

    private func validateFolder(_ folder:URL) throws {
        let path = folder.path
        guard PreviewMounts().localWorkDirectory(path), !ManagedLocation.insidePackage(path),
              !DeviceMetadata.isReservedPath(path), !DirectoryIdentity.contains(root.path,path),
              !catalog.allSources.contains(where:{ DirectoryIdentity.contains($0.path,path) })
        else { throw CatalogError("请选择图库、备份和应用数据目录以外的本地普通文件夹。") }
    }

    // A listing, preview, or partial locations combined cannot supply an original.
    func candidates(_ item:Asset) -> [Location] {
        guard item.deleted == nil, !item.conflict, item.sample == catalog.demo else { return [] }
        let required = Set(item.files.map(\.hash))
        return item.locations.filter { location in
            let source = location.source
            guard !item.releasedIDs.contains(source.id), source.inventory == nil,
                  location.copy.missingLivePart == nil, !location.copy.uncertain,
                  required == Set(location.copy.files.map(\.hash)) else { return false }
            if catalog.demo {
                return source.connected && (source.storesOriginals(inSample:true) || source.isApplePhotos || source.inPlace == true)
            }
            return LocalOriginal.priority(location,in:catalog) != nil &&
                (!source.isApplePhotos || location.copy.applePhoto?.local == true)
        }.sorted { (LocalOriginal.priority($0,in:catalog) ?? 0) < (LocalOriginal.priority($1,in:catalog) ?? 0) }
    }

    func unavailable(_ item:Asset) -> String {
        if item.conflict { return "组件或版本有冲突，请先核对" }
        let names = Set(item.locations.map { $0.source.displayName }).sorted().joined(separator:"、")
        return "请接入原盘或取回完整原件 · "+names
    }

    func run(to folder:URL?,monthly:Bool,progress:@escaping @Sendable (Int)->Void) throws -> ExportResult {
        var result = ExportResult()
        var target = Source(name:"导出目录",groupID:catalog.hotGroup?.id ?? .local,medium:.mac)
        var output:DirectoryIdentity?
        var previews:StagedPreviews?
        var used = Set<String>()
        var loaded = Set<String>()
        var free:Int64?
        if !catalog.demo {
            guard let folder else { throw CatalogError("请选择导出目录。") }
            let path = folder.path
            try validateFolder(folder)
            target.path = path
            target.medium = try LocalImport.medium(at:path)
            try LocalImport.validate(target,library:catalog)
            free = StorageCapacity(folder)?.free
            output = try DirectoryIdentity(path)
            previews = try StagedPreviews(cache:root.appendingPathComponent("Previews"))
        }
        var seen = Set<String>()
        for (index,item) in items.enumerated() where seen.insert(item.id).inserted {
            if Task.isCancelled { result.interrupted = true; break }
            progress(index+1)
            do {
                let candidates = candidates(item)
                let location = try candidates.first { loc in
                    if catalog.demo { return true }
                    try Task.checkCancellation()
                    let mounts = PreviewMounts()
                    return loc.copy.files.allSatisfy { LocalOriginal.file($0,at:loc,catalog:catalog,mounts:mounts) != nil }
                }
                guard let location else { throw CatalogError(unavailable(item)) }
                if let free, free < item.bytes { throw CatalogError("目标空间不足") }
                let copy = location.copy
                let base = (copy.files[0].name as NSString).deletingPathExtension
                let prefix = monthly ? UploadLayout.join(item.year > 0 ? String(item.year) : ArchiveRule.undated,
                    ArchiveRule.month(item.day,year:item.year)) : ""
                if let output, loaded.insert(prefix).inserted {
                    let fd = try output.openCurrent()
                    defer { close(fd) }
                    let (dir,_) = try ImportSession.openParent(UploadLayout.join(prefix,"file"),root:fd,createOn:output.device)
                    defer { close(dir) }
                    for name in try FileManager.default.contentsOfDirectory(atPath:UploadLayout.join(output.path,prefix)) {
                        used.insert(UploadLayout.join(prefix,(name as NSString).deletingPathExtension).lowercased())
                    }
                }
                let original = UploadLayout.join(prefix,base)
                var stem = original
                var number = 1
                while !used.insert(stem.lowercased()).inserted {
                    number += 1
                    stem = original+" (\(number))"
                }
                let writes = copy.files.map { Addition(part:$0,relative:stem+"."+($0.name as NSString).pathExtension) }
                guard Set(writes.map { $0.relative.lowercased() }).count == writes.count else {
                    throw CatalogError("组件重名，请核对原件。")
                }
                if !catalog.demo {
                    guard let output, let previews else { throw CatalogError("无法确认目标目录。") }
                    let row = ImportRow(incoming:copy,kind:.fresh,detail:"导出",writes:writes)
                    let plan = ImportPlan(input:location.source,destination:target,rows:[row],project:nil)
                    let writer = ImportSession(input:try DirectoryIdentity(location.source.path),output:output,
                                               plan:plan,previews:previews,context:catalog)
                    let report = writer.runRows([row]) { _ in }
                    if report.cancelled { throw CancellationError() }
                    guard report.finished.contains(row.id) else {
                        throw CatalogError(report.errors[row.id] ?? "未完成，请核对目标文件夹。")
                    }
                }
                if let available = free { free = available - item.bytes }
                result.record.completed.append(.init(id:item.id,files:writes.map { ImportFile($0.output) }))
            } catch is CancellationError {
                result.interrupted = true
                break
            } catch { result.issues.append(item.name+" · "+error.localizedDescription) }
        }
        let done = Set(result.record.completed.map(\.id))
        result.record.remaining = items.map(\.id).filter { !done.contains($0) }
        return result
    }
}

extension Model {
    func openExport(_ ids:Set<String>,project:UUID? = nil) {
        guard !busy, !importWorking, cat.photoLibrary else { return }
        let title = cat.projects.first { $0.id == project }?.name ?? "所选素材"
        let items = all.filter { item in
            item.deleted == nil && (project.map { item.belongs(to:$0) } ?? ids.contains(item.id))
        }
        guard !items.isEmpty else { return }
        exportRequest = ExportRequest(token:LibraryEditToken(cat),items:items,project:project,title:title)
    }

    func saveExport(_ report:ExportRecord,for request:ExportRequest) throws {
        guard request.token == LibraryEditToken(cat), let project = request.project,
              let i = cat.projects.firstIndex(where:{ $0.id == project }), !report.completed.isEmpty else { return }
        var next = cat
        let previous = next.projects[i].exports ?? []
        next.projects[i].exports = [report] + previous.prefix(19)
        try commit(next)
    }
}
