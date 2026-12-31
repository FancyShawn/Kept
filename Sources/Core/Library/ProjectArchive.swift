import AppKit
import Darwin

// A placement request never authorizes touching an external folder or a backup.
struct ProjectArchive {
    struct Move {
        let source:Source
        let old:Component
        let new:Component
    }
    let original:Catalog
    let recorded:Catalog
    let organized:Catalog
    let moves:[Move]
    let title:String
    let count:Int
    let blocked:Bool

    init(_ catalog:Catalog,assets:[Asset],ids:Set<String>,project:UUID?) throws {
        let selected = assets.filter { ids.contains($0.id) && $0.deleted == nil }
        let target = catalog.projects.first { $0.id == project }
        guard catalog.photoLibrary, !ids.isEmpty, selected.count == ids.count,
              target?.id == project, selected.allSatisfy({ item in project.map { item.belongs(to:$0) } ?? true }) else {
            throw CatalogError("请先将所选素材加入同一相册。")
        }
        original = catalog
        title = target.map { "项目/"+$0.name } ?? "年度（按拍摄年月）"
        count = ids.count
        var next = catalog
        next.libraries[next.activeIndex].setArchive(project,for:ids)
        try next.validate()
        recorded = next
        var changes = [Move]()
        var unsafe = false
        let items = Dictionary(uniqueKeysWithValues:selected.map { ($0.id,$0) })
        for index in catalog.sources.indices {
            var source = catalog.sources[index]
            guard source.storesOriginals(inSample:catalog.demo), !source.remote else { continue }
            let rule = catalog.archiveRule(source)
            let hidden = source.withdrawnFiles
            var occupied = Set(source.copies.flatMap { $0.files.map { $0.stem.lowercased() } })
            var replacements = [ImportFile:Component]()
            for i in source.copies.indices {
                let copy = source.copies[i]
                guard let asset = items[copy.id], !asset.releasedIDs.contains(source.id),
                      asset.locations.contains(where:{ $0.source.id == source.id && $0.copy.primary == copy.primary }),
                      !hidden.contains(ImportFile(copy.files[0])) else { continue }
                guard let prefix = rule.relativeDirectory(asset.year,project:target?.name) else {
                    throw CatalogError("无法确定归档目录，请核对图库名称和相册名称。")
                }
                let folder = UploadLayout.join(prefix,target == nil ? ArchiveRule.month(asset.day,year:asset.year) : "")
                if copy.files.allSatisfy({ ($0.file as NSString).deletingLastPathComponent == folder }) { continue }
                guard !asset.conflict, !copy.uncertain, copy.missingLivePart == nil,
                      copy.files.allSatisfy({ !hidden.contains(ImportFile($0)) && $0.stem == copy.files[0].stem &&
                          source.ruleForFile($0.file) == .year }),
                      source.directoryRule(folder) == .year else {
                    unsafe = true
                    continue
                }
                let base = UploadLayout.join(folder,(copy.files[0].name as NSString).deletingPathExtension)
                var stem = base, n = 1
                while !occupied.insert(stem.lowercased()).inserted { n += 1; stem = base+" (\(n))" }
                for k in copy.files.indices {
                    let part = copy.files[k]
                    var updated = part
                    updated.file = stem+"."+(part.file as NSString).pathExtension
                    updated.scanStamp = nil
                    updated.videoStamp = nil
                    changes.append(Move(source:catalog.sources[index],old:part,new:updated))
                    replacements[ImportFile(part)] = updated
                    source.copies[i].files[k] = updated
                }
            }
            guard !replacements.isEmpty else { continue }
            source.batches = source.batches?.map { batch in
                var value = batch
                value.files = batch.files.map { file in replacements[file].map(ImportFile.init) ?? file }
                return value
            }
            source.previousCopies = source.previousCopies?.map { copy in
                var value = copy
                value.files = copy.files.map { replacements[ImportFile($0)] ?? $0 }
                return value
            }
            next.sources[index] = source
        }
        try next.validate()
        organized = next
        blocked = unsafe
        moves = unsafe ? [] : changes
    }

    // Keep all renames on the same volume. An exclusive rename never overwrites
    // an unindexed file. Reverse completed moves if a later move or commit fails.
    private struct Applied {
        let root:DirectoryIdentity
        let move:Move
        let stamp:MigrationStamp
        func rename(reverse:Bool) throws {
            let fd = try root.openCurrent()
            defer { close(fd) }
            let input = reverse ? move.new : move.old
            let output = reverse ? move.old : move.new
            let (from,name) = try ImportSession.openParent(input.file,root:fd)
            defer { close(from) }
            let (to,dest) = try ImportSession.openParent(output.file,root:fd,createOn:root.device)
            defer { close(to) }
            let current = try MigrationStamp(from,name)
            guard (reverse ? stamp.sameFile(as:current) : stamp == current),
                  renameatx_np(from,name,to,dest,UInt32(RENAME_EXCL)) == 0 else {
                throw CatalogError("文件有变化、目标已存在或卷不支持安全移动 · "+input.name)
            }
        }
        func verify() throws {
            let fd = try root.openCurrent()
            defer { close(fd) }
            let (dir,name) = try ImportSession.openParent(move.new.file,root:fd)
            defer { close(dir) }
            guard try stamp.sameFile(as:MigrationStamp(dir,name)) else { throw CatalogError("归档后文件身份发生变化。") }
        }
    }

    private func prepare(_ move:Move,root:DirectoryIdentity) throws -> Applied {
        let fd = try root.openCurrent()
        defer { close(fd) }
        let (dir,name) = try ImportSession.openParent(move.old.file,root:fd)
        defer { close(dir) }
        let file = openat(dir,name,O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard file >= 0 else { throw CatalogError("无法读取原件 · "+name) }
        let handle = FileHandle(fileDescriptor:file,closeOnDealloc:true)
        defer { try? handle.close() }
        let stamp = try MigrationStamp(file)
        guard stamp.device == root.device, stamp.links == 1, stamp.size == move.old.size else {
            throw CatalogError("请核对文件所在磁盘、大小和链接 · "+name)
        }
        try ImportSession.verifyContents(handle,expected:move.old)
        return Applied(root:root,move:move,stamp:stamp)
    }

    func execute(root:URL,save:@MainActor (Catalog) throws -> Void) async throws {
        guard !blocked else { throw CatalogError("请先核对文件配对和目录规则。") }
        if original.demo {
            guard moves.allSatisfy({ $0.source.connected }) else { throw CatalogError("请先接入模拟存储。") }
            try await save(organized)
            return
        }
        var roots = [String:DirectoryIdentity]()
        var prepared = [Applied]()
        for move in moves {
            let source = move.source
            if roots[source.id] == nil {
                guard source.isAppOriginals(in:root) || source.managedLocation == .package else {
                    throw CatalogError("只能整理在册管理的原件。")
                }
                try HotTarget.check(source,in:original)
                roots[source.id] = try DirectoryIdentity(source.path)
            }
            guard let directory = roots[source.id] else { throw CatalogError("原片位置已变化。") }
            prepared.append(try prepare(move,root:directory))
        }
        var completed = [Applied]()
        do {
            for item in prepared {
                try Task.checkCancellation()
                try item.rename(reverse:false)
                completed.append(item)
                try item.verify()
            }
            try await save(organized)
        } catch {
            var unresolved = [String]()
            for item in completed.reversed() {
                do { try item.rename(reverse:true) } catch { unresolved.append(item.move.new.file) }
            }
            if !unresolved.isEmpty { throw CatalogError("未能完全撤销，请重新扫描并核对 "+unresolved.joined(separator:"、")) }
            throw error
        }
    }
}

extension Model {
    func offerArchive(_ ids:Set<String>,project:UUID?) {
        perform {
            try requireEditablePhotoLibrary()
            let plan = try ProjectArchive(cat,assets:all,ids:ids,project:project)
            let alert = NSAlert()
            alert.messageText = "将 \(plan.count) 项归档到「\(plan.title)」？"
            alert.informativeText = "只记录会更新归档位置和备份建议，文件留在原处。"
            if plan.blocked { alert.informativeText += "\n部分文件的配对或目录规则需要核对，暂不能移动。" }
            alert.addButton(withTitle:"只记录")
            if !plan.moves.isEmpty {
                let detail = demo ? "模拟整理" : "整理"
                alert.informativeText += "\n也可以同时"+detail+" \(plan.moves.count) 个受管文件。不会移动外部来源和备份。"
                alert.addButton(withTitle:detail+"原片")
            }
            alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
            let response = alert.runModal()
            try requireEditablePhotoLibrary()
            try checkHotContext(plan.original)
            if response == .alertFirstButtonReturn {
                try commit(plan.recorded)
                note("已记录归档位置，原片未移动")
            } else if response == .alertSecondButtonReturn && !plan.moves.isEmpty {
                progress = "正在核对并整理原片…"
                Task {
                    defer { progress = "" }
                    do {
                        try await plan.execute(root:store.root) { updated in
                            _ = try self.saveHotCheckpoint(updated)
                        }
                        note("已整理 \(plan.count) 项")
                    } catch { perform { throw error } }
                }
            }
        }
    }
}
