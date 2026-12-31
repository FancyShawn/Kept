import Foundation
import Darwin

struct HotResult {
    var report = ImportReport()
    var operationID:UUID?
    var moved = 0
    var movedBytes:Int64 = 0
    mutating func warn(_ text:String) {
        if !text.isEmpty { report.warning += (report.warning.isEmpty ? "" : "\n") + text }
    }
}

// The model remains the single writer of the library. Never overwrite edits
// made between a scan, a confirmation and a later checkpoint.
extension Model {
    func checkHotContext(_ expected:Catalog) throws {
        guard demo == expected.demo, cat.workspaceID == expected.workspaceID, cat.current.id == expected.current.id,
              cat.current.revision == expected.current.revision, cat.storagePreferences == expected.storagePreferences,
              cat.sources.map(\.path) == expected.sources.map(\.path) else {
            throw CatalogError("图库或存储设置已变化，请重新检查。")
        }
    }

    func saveHotCheckpoint(_ updated:Catalog) throws -> Catalog {
        try checkHotContext(updated)
        try commit(updated)
        previewRevision += 1
        return cat
    }
}

struct HotExecution {
    let session:HotSession
    let distribution:HotDistribution
    #if KEPT_TESTING
    var simulatedVolumes = false
    #endif
    typealias Progress = @Sendable (String)->Void

    private func checkSpace(_ target:HotTarget,writing:Int64,releasing:Int64 = 0) throws {
        try HotTarget.check(target.source,in:session.catalog)
        let actual = try HotTarget.space(target.directory)
        guard writing == 0 || actual.free + releasing - target.volume.reserve >= writing else {
            throw CatalogError("「"+target.source.displayName+"」实际剩余空间不足，已停止。请接入其他硬盘或调整预留后重新检查。")
        }
    }

    // Check for late collisions without following a new link in an ancestor
    // (it might point to a sleeping share). Never create folders in preflight.
    private func ensureVacant(_ write:Addition,in root:Int32,on device:dev_t) throws {
        let path = write.relative.components(separatedBy:"/")
        let conflict = CatalogError("目标路径已变化，未迁移，请重新扫描。")
        guard let name = path.last, path.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw conflict }
        var fd = dup(root)
        guard fd >= 0 else { throw conflict }
        defer { close(fd) }
        var info = stat()
        for part in path.dropLast() {
            let next = openat(fd,part,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            if next < 0 && errno == ENOENT { return }
            guard next >= 0 else { throw conflict }
            close(fd)
            fd = next
            guard fstat(fd,&info) == 0, info.st_dev == device else { throw conflict }
        }
        guard fstatat(fd,name,&info,AT_SYMLINK_NOFOLLOW) != 0 && errno == ENOENT else { throw conflict }
    }

    private func preflight(progress:Progress) throws {
        guard distribution.unplaced.isEmpty else { throw CatalogError("仍有素材无法分配，未执行任何迁移或写入。") }
        if let input = session.input {
            close(try input.openCurrent())
            try session.plan.input.requireDisk()
            if session.plan.input.isApplePhotos {
                progress("正在复核 Apple 照片中的所选原件…")
                let package = try ApplePackage(session.plan.input)
                let selected = distribution.incoming.values.flatMap { $0.map(\.incoming) }
                _ = try package.migrationSource(session.plan.input,selection:selected)
            }
            try DeviceMetadata.requireIdentity(for:input.path,catalog:session.catalog)
        }
        for target in session.targets {
            let added = HotDistribution.bytes(distribution.incoming[target.id] ?? [])
            let moved = HotDistribution.bytes(distribution.moves[target.id] ?? [])
            let released = target.id == session.settings.macID ? distribution.moveBytes : 0
            if added > 0 || moved > 0 || released > 0 {
                try checkSpace(target,writing:added+moved,releasing:released)
            }
            // Do not make room for missing or changed source files.
            if distribution.moveCount > 0, let input = session.input,
               let rows = distribution.incoming[target.id] {
                let reader = try writer(from:session.plan.input,identity:input,to:target,rows:rows)
                let src = try input.openCurrent()
                defer { close(src) }
                let dst = try target.directory.openCurrent()
                defer { close(dst) }
                for (index,row) in rows.enumerated() {
                    if index % 10 == 0 { progress("迁移前复核来源 \(index+1) / \(rows.count)") }
                    for part in row.incoming.files { try reader.verify(reader.inputReader(part,copy:row.incoming,root:src),expected:part) }
                    for part in row.anchor?.files ?? [] { try reader.verify(reader.reader(part,root:dst),expected:part) }
                    for write in row.writes { try ensureVacant(write,in:dst,on:target.directory.device) }
                }
            }
        }
    }

    private func writer(from source:Source,identity:DirectoryIdentity,to target:HotTarget,
                        rows:[ImportRow],project:MediaProject? = nil) throws -> ImportSession {
        let plan = ImportPlan(input:source,destination:target.source,rows:rows,project:project,
                              projectBackup:source.id == session.plan.input.id ? session.plan.projectBackup : nil)
        return ImportSession(input:identity,output:try target.directory,plan:plan,previews:session.previews,context:session.catalog)
    }

    private func migration(_ writer:ImportSession,_ row:ImportRow) -> HotMigration {
        #if KEPT_TESTING
        return HotMigration(session:writer,row:row,simulatedVolumes:simulatedVolumes)
        #else
        return HotMigration(session:writer,row:row)
        #endif
    }

    // Stage all outputs before touching any original. A failed index write
    // intentionally leaves an extra copy, never an untracked sole original.
    private func migrate(_ model:Model,value:inout Catalog,result:inout HotResult,
                         progress:@escaping Progress) async throws {
        guard distribution.moveCount > 0 else { return }
        guard let mac = session.mac else { throw CatalogError("Mac 原件库不可用。") }
        var verified = [(String,ImportSession,[ImportRow])]()
        for target in session.targets {
            guard let rows = distribution.moves[target.id], !rows.isEmpty else { continue }
            try Task.checkCancellation()
            let writer = try writer(from:mac.source,identity:mac.directory,to:target,rows:rows)
            let report = writer.runRows(rows) { progress("迁移到 "+target.source.displayName+" · "+$0) }
            if report.cancelled { throw CancellationError() }
            guard report.finished.count == rows.count else {
                throw CatalogError(report.errors.values.first ?? "迁移复制未完成。")
            }
            guard var next = value.sources.first(where:{ $0.id == target.id }) else {
                throw CatalogError("原件位置已变化。")
            }
            let written = Set(rows.flatMap { $0.writes.map { $0.relative.lowercased() } })
            next.copies.removeAll { $0.files.contains { written.contains($0.file.lowercased()) } }
            next.inventory = nil
            next.connected = true
            for (index,row) in rows.enumerated() {
                progress("校验迁移副本 \(index+1) / \(rows.count) · "+target.source.displayName)
                try migration(writer,row).verify()
                var copy = row.incoming
                copy.files = row.writes.map { write in
                    var file = write.output
                    file.videoStamp = nil
                    file.scanStamp = nil
                    return file
                }
                next.copies.append(copy)
            }
            let visible = Set(next.catalogView.copies.flatMap { $0.files.map(ImportFile.init) })
            guard rows.allSatisfy({ row in row.writes.allSatisfy { visible.contains(ImportFile($0.output)) } }) else {
                throw CatalogError("新副本未能加入图库，已保留原件。")
            }
            value.updateSource(next)
            verified.append((target.id,writer,rows))
        }
        try Task.checkCancellation()
        guard let m = value.sources.firstIndex(where:{ $0.id == mac.id }) else { throw CatalogError("找不到 Mac 记录。") }
        // Until the release pass is committed, do not label the Mac available.
        value.sources[m].connected = false
        value = try await model.saveHotCheckpoint(value)
        var failure:Error?
        var removed = Set<ImportFile>()
        for (target,writer,rows) in verified {
            var released = [ImportRow]()
            for row in rows {
                do {
                    progress("释放已校验的 Mac 原件 \(result.moved+1) / \(distribution.moveCount)")
                    try migration(writer,row).release()
                    released.append(row)
                    removed.formUnion(row.incoming.files.map(ImportFile.init))
                    result.moved += 1
                    result.movedBytes += row.bytes
                } catch { failure = error; break }
            }
            if !released.isEmpty { value.transferHotBatches(from:mac.id,to:target,rows:released) }
            if failure != nil { break }
        }
        if !removed.isEmpty {
            value.sources[m].copies.removeAll { removed.contains(ImportFile($0.files[0])) }
            value.sources[m].previousCopies?.removeAll { removed.contains(ImportFile($0.files[0])) }
            value = try await model.saveHotCheckpoint(value)
        }
        if let failure { throw failure }
    }

    // Apply the allocator's actual rows to a copy of the demo index atomically.
    // No import journal, external source paths or real migration writers.
    @MainActor func simulate(model:Model,draft:MediaProject? = nil) throws -> HotResult {
        var value = session.catalog
        guard value.demo, model.demo, distribution.unplaced.isEmpty else { throw CatalogError("请重新检查分配方案。") }
        try model.checkHotContext(value)
        try Task.checkCancellation()
        var result = HotResult()
        let operation = UUID()
        let project = session.plan.selectedProject
        if let draft, draft.id == project?.id, !value.projects.contains(where:{ $0.id == draft.id }) {
            value.projects.append(draft)
        }
        for target in session.targets {
            guard let index = value.sources.firstIndex(where:{ $0.id == target.id && $0.connected }),
                  target.identity == nil else { throw CatalogError("模拟挂载已变化，请重新检查。") }
            if let moves = distribution.moves[target.id], let mac = session.mac {
                let transfer = ImportPlan(input:mac.source,destination:value.sources[index],rows:moves,project:nil)
                value.sources[index] = transfer.simulatedResult(Set(moves.map(\.id)))
                let removed = Set(moves.map { $0.incoming.id })
                guard let local = value.sources.firstIndex(where:{ $0.id == mac.id }) else { throw CatalogError("找不到 Mac 记录。") }
                value.sources[local].copies.removeAll { removed.contains($0.id) }
                result.moved += moves.count
                result.movedBytes += HotDistribution.bytes(moves)
            }
            guard let rows = distribution.incoming[target.id], !rows.isEmpty else { continue }
            let plan = ImportPlan(input:session.plan.input,destination:value.sources[index],rows:rows,project:project,projectBackup:session.plan.projectBackup)
            let writes = rows.flatMap { $0.writes.map { ImportFile($0.output) } }
            let report = ImportReport(finished:Set(rows.map(\.id)),written:writes,files:writes.count,bytes:HotDistribution.bytes(rows))
            try value.recordImport(plan:plan,report:report,destination:plan.simulatedResult(report.finished),
                                   projectID:project?.id,operationID:operation)
            result.operationID = operation
            result.report.finished.formUnion(report.finished)
            result.report.written += writes
            result.report.files += report.files
            result.report.bytes += report.bytes
        }
        if result.moved > 0 || result.operationID != nil { _ = try model.saveHotCheckpoint(value) }
        return result
    }

    func execute(model:Model,draft:MediaProject? = nil,
                 progress:@escaping Progress) async -> HotResult {
        var result = HotResult()
        var value = session.catalog
        let operation = UUID()
        let cache = await model.store.cache
        do {
            if value.demo { return try await simulate(model:model,draft:draft) }
            try await model.checkHotContext(value)
            try Task.checkCancellation()
            try preflight(progress:progress)
            try await migrate(model,value:&value,result:&result,progress:progress)
            if let input = session.input {
                for target in session.targets {
                    guard let rows = distribution.incoming[target.id], !rows.isEmpty else { continue }
                    try Task.checkCancellation()
                    try await model.checkHotContext(value)
                    // APFS snapshots and other processes can affect actual
                    // available capacity. Never rely solely on predicted savings.
                    try checkSpace(target,writing:HotDistribution.bytes(rows))
                    let writer = try writer(from:session.plan.input,identity:input,to:target,rows:rows,project:session.plan.selectedProject)
                    let report = writer.runRows(rows,recheckMetadata:true) { progress(target.source.displayName+" · "+$0) }
                    result.report.cancelled = report.cancelled
                    result.report.files += report.files
                    result.report.bytes += report.bytes
                    result.report.written += report.written
                    result.report.finished.formUnion(report.finished)
                    result.report.errors.merge(report.errors) { a,_ in a }
                    result.warn(report.warning)
                    if report.files > 0 || !report.finished.isEmpty {
                        progress("正在核对 "+target.source.displayName+" 的导入记录…")
                        var indexed:Source?
                        do {
                            // Finish indexing the successful subset even on cancellation.
                            indexed = try await Task.detached(priority:.utility) {
                                close(try target.directory.openCurrent())
                                try HotTarget.check(target.source,in:session.catalog)
                                let scanned = try await ScannerEngine.scan(target.source,cache:cache,reuseLocalIndex:true) { _ in }
                                close(try target.directory.openCurrent())
                                return scanned
                            }.value
                        } catch {
                            result.warn("已写入「"+target.source.displayName+"」，请重新扫描该目录。"+error.localizedDescription)
                        }
                        if let draft, draft.id == session.plan.selectedProject?.id, !value.projects.contains(where:{ $0.id == draft.id }) {
                            value.projects.append(draft)
                        }
                        try value.recordImport(plan:writer.plan,report:report,destination:indexed,
                                               projectID:session.plan.selectedProject?.id,operationID:operation)
                        value = try await model.saveHotCheckpoint(value)
                        result.operationID = operation
                    }
                    if report.cancelled { break }
                }
            }
        } catch {
            if error is CancellationError { result.report.cancelled = true }
            else { result.warn(error.localizedDescription) }
            if distribution.moveCount > result.moved {
                result.warn("未完成的迁移未继续释放原件。请核对两端目录中已复制的文件。")
            }
            if result.report.files > 0 { result.warn("部分文件已写入，请重新核对导入记录。") }
        }
        return result
    }
}
