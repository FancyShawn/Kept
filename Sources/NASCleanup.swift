import AppKit
import Darwin

// One confirmed operation is confined to one pending location. An inventory,
// a historical copy or a matching filename never grants deletion authority.
struct NASCleanup {
    let hash:String
    let source:Source
    let files:[Component]
    private let catalog:Catalog

    init(_ hash:String,sourceID:String,in cat:Catalog) throws {
        let failure = CatalogError("请在存储管理中对该 SMB 目录执行「完整校验」，再核对待清理文件。")
        guard cat.isMainLibrary, cat.current.suppressedIDs.contains(hash),
              let location = cat.current.pendingCleanup?[hash]?.locations[sourceID],
              !location.apple, !location.missing, !location.uncertain, !location.paths.isEmpty,
              let source = cat.sources.first(where:{ $0.id == sourceID }),
              source.medium == .network, !source.isManagedOriginals, source.verifiedIndex,
              cat.demo ? (source.connected && source.path.isEmpty) : source.path.hasPrefix("/"), !source.path.contains("\0"),
              cat.demo || source.path.dropFirst().components(separatedBy:"/").allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw failure }
        if !cat.demo { try DeviceMetadata.checkPath(source.path) }
        let copies = source.copies.filter { $0.id == hash }
        let parts = copies.flatMap(\.files)
        let paths = Set(parts.map { $0.file.lowercased() })
        guard !copies.contains(where:\.uncertain), paths.count == parts.count,
              parts.map(\.file).sorted() == location.paths.sorted(),
              !source.copies.contains(where:{ copy in
                  copy.id != hash && copy.files.contains { paths.contains($0.file.lowercased()) }
              }) else { throw failure }
        for part in parts {
            let path = part.file
            guard part.ext == (path as NSString).pathExtension.uppercased(),
                  Inventory.supported(path), part.ext == "XMP" || cat.current.suppressedIDs.contains(part.hash),
                  cat.demo || part.scanStamp != nil || part.videoStamp != nil,
                  !path.contains("\0"), !DeviceMetadata.isReservedPath(path),
                  path.components(separatedBy:"/").allSatisfy({
                      !$0.isEmpty && !$0.hasPrefix(".") &&
                      !ScannerEngine.forbidden.contains(($0 as NSString).pathExtension.lowercased()) &&
                      ($0 as NSString).pathExtension.lowercased() != ManagedLocation.packageExtension
                  }) else { throw failure }
        }
        self.hash = hash
        self.source = source
        files = parts
        catalog = cat
    }

    func matches(_ value:Catalog) -> Bool {
        guard value.demo == catalog.demo, value.workspaceID == catalog.workspaceID, value.current.id == catalog.current.id,
              value.current.revision == catalog.current.revision,
              let other = try? Self(hash,sourceID:source.id,in:value) else { return false }
        return other.source.path == source.path && other.files == files
    }

    func result() throws -> Catalog {
        var next = catalog
        guard let i = next.sources.firstIndex(where:{ $0.id == source.id }) else { throw CatalogError("NAS 位置已移除。") }
        next.sources[i].copies.removeAll { $0.id == hash }
        next.sources[i].previousCopies?.removeAll { $0.id == hash }
        next.libraries[next.activeIndex].resolveCleanup(source.id,for:hash)
        try next.validate()
        return next
    }

    // Check the open directory itself. A disconnected share can leave an
    // ordinary local directory at exactly the same mount path.
    struct Destination:Equatable {
        fileprivate let root:DirectoryIdentity
        let share:String
    }

    func openShare() throws -> (FileHandle,Destination) {
        guard !catalog.demo else { throw CatalogError("演示库不能访问 SMB 共享。") }
        let fd = open(source.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        let failure = CatalogError("请挂载「\(source.name)」的原 SMB 共享，并确认有写入权限。")
        guard fd >= 0 else { throw failure }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        var fs = statfs()
        func text<T>(_ field:T) -> String {
            withUnsafeBytes(of:field) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
        }
        guard fstatfs(fd,&fs) == 0, text(fs.f_fstypename) == "smbfs",
              fs.f_flags & UInt32(MNT_LOCAL | MNT_RDONLY) == 0,
              DirectoryIdentity.contains(text(fs.f_mntonname),source.path) else { throw failure }
        let remote = text(fs.f_mntfromname).drop(while:{ $0 == "/" })
        guard let slash = remote.firstIndex(of:"/"),
              let server = remote[..<slash].split(separator:"@").last else { throw failure }
        let root = try DirectoryIdentity(source.path)
        var dir = stat()
        guard fstat(fd,&dir) == 0, dir.st_dev == root.device, dir.st_ino == root.inode else { throw failure }
        try DeviceMetadata.requireIdentity(for:source.path,catalog:catalog)
        return (handle,Destination(root:root,share:"smb://"+server+remote[slash...]))
    }

    struct Checked {
        fileprivate let destination:Destination
        fileprivate let files:[Component]
        fileprivate let stamps:[MigrationStamp]
    }

    func verify(at approved:Destination? = nil) throws -> Checked {
        let (handle,destination) = try openShare()
        defer { try? handle.close() }
        if let approved, approved != destination {
            throw CatalogError("NAS 目录已变化，请重新校验。")
        }
        let stamps = try files.map { part -> MigrationStamp in
            try Task.checkCancellation()
            let (parent,name) = try ImportSession.openParent(part.file,root:handle.fileDescriptor)
            defer { close(parent) }
            let failure = CatalogError("「\(name)」已变化或无法读取，请重新完整校验 NAS。")
            let fd = openat(parent,name,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw failure }
            let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            defer { try? file.close() }
            var info = stat()
            guard fstat(fd,&info) == 0, info.st_dev == destination.root.device, info.st_nlink == 1,
                  info.st_size == part.size, LocalOriginal.stamp(info) == (part.scanStamp ?? part.videoStamp) else { throw failure }
            let stamp = try MigrationStamp(info)
            try ImportSession.verifyContents(file,expected:part)
            guard try MigrationStamp(fd) == stamp, try MigrationStamp(parent,name) == stamp else { throw failure }
            return stamp
        }
        return Checked(destination:destination,files:files,stamps:stamps)
    }

    // SMB may not implement exclusive rename. Recheck all names after the
    // dialog, then unlink only the verified regular files via their parent FDs.
    func delete(_ checked:Checked) throws {
        let (handle,destination) = try openShare()
        defer { try? handle.close() }
        guard destination == checked.destination, files == checked.files else {
            throw CatalogError("NAS 挂载位置已变化，请重新核对。")
        }
        func visit(_ index:Int,remove:Bool) throws {
            let (parent,name) = try ImportSession.openParent(files[index].file,root:handle.fileDescriptor)
            defer { close(parent) }
            guard try MigrationStamp(parent,name) == checked.stamps[index] else {
                throw CatalogError("「\(name)」已变化，请重新校验。")
            }
            if remove && unlinkat(parent,name,0) != 0 {
                throw CatalogError("无法删除「\(name)」，请检查 SMB 连接和删除权限。")
            }
        }
        for i in files.indices { try visit(i,remove:false) }
        for i in files.indices {
            do { try visit(i,remove:true) }
            catch { throw CatalogError("已删除 \(i) 个文件，提醒已保留。请重新核对 NAS。\n"+error.localizedDescription) }
        }
    }
}

extension Model {
    func reviewNASCleanup(_ hash:String,sourceID:String) {
        guard !busy, !importWorking, section == .trash, panel == nil, trashPlan == nil else { return }
        perform {
            let plan = try NASCleanup(hash,sourceID:sourceID,in:cat)
            if demo {
                guard confirmNASCleanup(plan,share:"模拟 NAS · 只更新演示记录"), plan.matches(cat) else { return }
                try commit(plan.result())
                note("已模拟删除 NAS 副本")
                return
            }
            purging = true
            progress = "正在检查 SMB 共享…"
            job = Task.detached(priority:.userInitiated) { [self] in
                do {
                    let next = try plan.result()
                    let destination = try plan.openShare().1
                    try await MainActor.run {
                        try Task.checkCancellation()
                        guard section == .trash, plan.matches(cat), confirmNASCleanup(plan,share:destination.share) else {
                            throw CancellationError()
                        }
                        progress = "正在校验 NAS 副本…"
                    }
                    let checked = try plan.verify(at:destination)
                    try await MainActor.run {
                        try Task.checkCancellation()
                        guard section == .trash, plan.matches(cat), let saved = try store.load(false), plan.matches(saved) else {
                            throw CatalogError("图库已变化，未删除 NAS 文件。")
                        }
                        job = nil
                        progress = "正在删除 NAS 副本…"
                    }
                    try plan.delete(checked)
                    try await MainActor.run {
                        defer { purging = false; progress = "" }
                        guard plan.matches(cat), let saved = try store.load(false), plan.matches(saved) else {
                            throw CatalogError("NAS 文件已删除，图库已变化，请重新校验。")
                        }
                        do { try commit(next) }
                        catch { throw CatalogError("NAS 文件已删除，提醒未能更新。请重新核对。\n"+error.localizedDescription) }
                        note("已删除「\(plan.source.name)」上的 \(plan.files.count) 个文件")
                    }
                } catch {
                    await MainActor.run {
                        purging = false
                        progress = ""
                        job = nil
                        if error is CancellationError { note("已取消，NAS 副本已保留") }
                        else { perform { throw error } }
                    }
                }
            }
        }
    }

    private func confirmNASCleanup(_ plan:NASCleanup,share:String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = (demo ? "模拟" : "")+"删除「\(plan.source.name)」上的 \(plan.files.count) 个文件？"
        let paths = plan.files.map(\.file).joined(separator:"\n")
        alert.informativeText = "将逐个核对文件内容后删除。这可能是最后一份副本，无法通过在册或 Mac 废纸篓恢复。\n\n\(share)\n\(plan.source.path)\n\n\(paths)"
        alert.addButton(withTitle:"取消").keyEquivalent = "\r"
        let remove = alert.addButton(withTitle:"删除 NAS 副本")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        return alert.runModal() == .alertSecondButtonReturn
    }
}
