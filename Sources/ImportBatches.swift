import Foundation

// Scoped to one destination Source. A content hash alone could hide another
// copy; a pathname alone could hide a replacement that the user added later.
struct ImportFile:Hashable,Codable {
    let file:String
    let hash:String
    init(_ part:Component) { file = part.file; hash = part.hash }
}
struct ImportBatch:Identifiable,Codable {
    var id = UUID()
    var date = Date()
    let input:String
    var files:[ImportFile]
    var completed:Int
    let incomplete:Bool
    let indexed:Bool
    var withdrawn = false
    var projectID:UUID?
    // A logical import may publish files on several physical volumes.
    var operationID:UUID?
    var operation:UUID { operationID ?? id }
}

extension Source {
    // Preserve the physical scan for deduplication, re-scans and reversible
    // indexing. For repeated writes to the same path/version, newest owns it.
    var withdrawnFiles:Set<ImportFile> {
        guard let batches, batches.contains(where:\.withdrawn) else { return [] }
        var hidden = Set<ImportFile>()
        for batch in batches {
            if batch.withdrawn { hidden.formUnion(batch.files) }
            else { hidden.subtract(batch.files) }
        }
        return hidden
    }

    var catalogView:Source {
        let hidden = withdrawnFiles
        guard !hidden.isEmpty || backupHidden?.isEmpty == false || folderRules?.values.contains(.skip) == true else { return self }
        func visible(_ copy:CopyInfo) -> CopyInfo? {
            guard backupHidden?[copy.id] == nil, !excludesFile(copy.primary) else { return nil }
            var result = copy
            result.files.removeAll { excludesFile($0.file) || hidden.contains(ImportFile($0)) }
            guard let first = result.files.first, first.ext != "XMP" else { return nil }
            if first.file != copy.primary { result.uncertain = true }
            return result
        }
        var view = self
        view.copies = copies.compactMap(visible)
        view.previousCopies = previousCopies?.compactMap(visible)
        view.batches = nil
        return view
    }
}

extension Catalog {
    // Keep the successful subset even on cancellation or a failed follow-up
    // scan. A newly selected destination may also contain unrelated files.
    @discardableResult
    mutating func recordImport(plan:ImportPlan,report:ImportReport,destination:Source?,
                               projectID:UUID? = nil,operationID:UUID? = nil) throws -> ImportBatch {
        // Only take ownership of the files this operation actually put back.
        // The old operation stays withdrawn, including its unselected siblings.
        let restored = plan.rows.lazy.filter { report.finished.contains($0.id) }.flatMap { $0.restores.map(ImportFile.init) }
        let ownership = report.written + restored
        guard photoLibrary, !ownership.isEmpty, report.written.count == report.files,
              destination == nil || destination?.id == plan.destination.id else {
            throw CatalogError("无法匹配实际写入的文件与目标目录。")
        }
        let id = plan.destination.id
        if var destination = destination {
            // The normalized folder no longer carries the source's full date.
            let batch = (operationID ?? UUID()).uuidString
            let incoming = plan.rows.filter { report.finished.contains($0.id) && $0.anchor == nil }.map { row in
                var copy = row.incoming
                copy.captureFolder = batch+"/"+(copy.primary as NSString).deletingLastPathComponent
                return copy
            }
            destination.preserveCaptureContext(from:incoming)
            updateSource(destination)
        } else if !sources.contains(where:{$0.id == id}) {
            var stub = plan.destination
            stub.copies = []
            stub.previousCopies = nil
            stub.connected = false
            sources.append(stub)
        }
        guard let i = sources.firstIndex(where:{ $0.id == id }) else { throw CatalogError("找不到导入目标。") }
        if destination == nil { sources[i].connected = false }
        let batch = ImportBatch(input:plan.input.name,files:ownership,completed:report.finished.count,
                                incomplete:report.cancelled || !report.errors.isEmpty,indexed:destination != nil,
                                projectID:projectID ?? plan.selectedProject?.id,operationID:operationID)
        if sources[i].batches == nil { sources[i].batches = [] }
        sources[i].batches?.append(batch)
        let finished = plan.rows.filter { report.finished.contains($0.id) }
        // Restored items and sidecar fills keep the original's existing home.
        if let project = plan.selectedProject, project.storesOriginals {
            let written = Set(report.written)
            let added = finished.filter { row in
                row.anchor == nil && !row.writes.isEmpty && row.writes.allSatisfy {
                    written.contains(ImportFile($0.output))
                }
            }
            libraries[activeIndex].setArchive(project.id,for:Set(added.map { $0.incoming.id }))
        }
        if let backup = plan.projectBackup {
            let matches = Set(finished.map { $0.anchor?.id ?? $0.incoming.id })
            // A new project may have been created after preview. Do not
            // overwrite its choices or discard a completed import on conflict.
            if backup.payload.workspace == workspaceID || projects.isEmpty || current.projectOrigin != nil {
                try recoverProjects(backup,matching:matches)
            }
        }
        libraries[activeIndex].recordReimports(finished)
        if plan.input.isApplePhotos {
            let index = activeIndex
            let unstarred = current.unstarredApplePhotos ?? []
            if libraries[index].migratedPhotoDays == nil { libraries[index].migratedPhotoDays = [:] }
            for row in finished {
                let copy = row.incoming
                if copy.applePhoto?.favorite == true && !unstarred.contains(copy.id) {
                    libraries[index].favorites.insert(copy.id)
                }
                if Int(copy.day.prefix(4)) != nil {
                    libraries[index].migratedPhotoDays?[copy.id] = copy.day
                }
            }
        }
        rememberImport(from:plan.input,rows:plan.rows,completed:report.finished)
        return batch
    }

    // Called only for released files. A new disk location is not a new import.
    // Keep the original project, date and logical operation, even if only one
    // component of a later Live Photo belonged to this particular batch.
    mutating func transferHotBatches(from:String,to:String,rows:[ImportRow]) {
        guard from != to, !rows.isEmpty,
              let i = sources.firstIndex(where:{ $0.id == from }),
              let j = sources.firstIndex(where:{ $0.id == to }),
              let batches = sources[i].batches, !batches.isEmpty else { return }
        var moved = [ImportFile:(file:ImportFile,row:UUID)]()
        for row in rows {
            for write in row.writes {
                moved[ImportFile(write.part)] = (ImportFile(write.output),row.id)
            }
        }
        var retained = [ImportBatch](), transferred = [ImportBatch]()
        // If a path and digest have been imported repeatedly, only their
        // newest owner can refer to the version that was just moved.
        for var batch in batches.reversed() {
            if moved.isEmpty { retained.append(batch); continue }
            var remaining = [ImportFile](), output = [ImportFile](), ids = Set<UUID>()
            for file in batch.files {
                if let replacement = moved.removeValue(forKey:file), !batch.withdrawn {
                    output.append(replacement.file)
                    ids.insert(replacement.row)
                } else { remaining.append(file) }
            }
            if output.isEmpty { retained.append(batch); continue }
            var piece = batch
            piece.files = output
            if !remaining.isEmpty {
                piece.operationID = batch.operation
                piece.id = UUID()
                piece.completed = min(ids.count,batch.completed)
                batch.files = remaining
                batch.completed -= piece.completed
                retained.append(batch)
            }
            transferred.append(piece)
        }
        guard !transferred.isEmpty else { return }
        sources[i].batches = retained.isEmpty ? nil : Array(retained.reversed())
        sources[j].batches = (sources[j].batches ?? []) + transferred.reversed()
    }
}

struct BatchEntry:Identifiable {
    let id:UUID
    let input:String
    let projectID:UUID?
    var started:Date
    var targets = [String]()
    var fileCount = 0
    var completed = 0
    var indexed = true
    var incomplete = false
    var withdrawn = true
    var date:String { started.formatted(date:.numeric,time:.standard) }
    var target:String { targets.joined(separator:"\n") }
    var summary:String {
        targets.count > 1 ? "\(targets.count) 个位置 · "+targets.joined(separator:"、") : target
    }

    mutating func include(_ batch:ImportBatch,target:String) {
        if !targets.contains(target) { targets.append(target) }
        started = min(started,batch.date)
        fileCount += batch.files.count
        completed += batch.completed
        indexed = indexed && batch.indexed
        incomplete = incomplete || batch.incomplete
        withdrawn = withdrawn && batch.withdrawn
    }
}

extension Model {
    var importHistory:[BatchEntry] {
        var entries = [UUID:BatchEntry]()
        for source in cat.sources {
            let target = source.isManagedOriginals || source.path.isEmpty ? source.name : source.path
            for batch in source.batches ?? [] {
                let key = batch.operation
                entries[key,default:BatchEntry(id:key,input:batch.input,projectID:batch.projectID,started:batch.date)]
                    .include(batch,target:target)
            }
        }
        return entries.values.sorted { $0.started > $1.started }
    }

    func setBatch(_ id:UUID,withdrawn:Bool) throws {
        guard !busy, !importWorking, cat.photoLibrary,
              let match = cat.sources.lazy.compactMap({ $0.batches?.first(where:{ $0.operation == id || $0.id == id }) }).first else {
            throw CatalogError("导入记录已变化或目录正在使用，请稍后重试。")
        }
        var next = cat
        func update(_ source:inout Source) {
            guard var batches = source.batches else { return }
            var changed = false
            for j in batches.indices where batches[j].operation == match.operation {
                batches[j].withdrawn = withdrawn
                changed = true
            }
            if changed {
                source.batches = batches
                if !demo { source.connected = false }
            }
        }
        for i in next.sources.indices { update(&next.sources[i]) }
        // Restoring a previously withdrawn directory must not undo the
        // user's newer choice about the whole operation.
        if var pending = next.current.lastWithdrawal {
            pending.updateSources(update)
            next.libraries[next.activeIndex].lastWithdrawal = pending
        }
        try commit(next)
        previewRevision += 1
    }
}
