import Foundation
import CryptoKit
import Darwin

struct DirectoryIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
    let path: String

    init(_ path:String) throws {
        self.path = path
        let fd = Darwin.open(path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw CatalogError("无法访问目录，请重新选择。") }
        defer { close(fd) }
        var attrs = stat()
        guard fstat(fd,&attrs) == 0 else { throw CatalogError("无法读取目录信息。") }
        device = attrs.st_dev
        inode = attrs.st_ino
    }
    func openCurrent() throws -> Int32 {
        let fd = Darwin.open(path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        var attrs = stat()
        guard fd >= 0, fstat(fd,&attrs) == 0, attrs.st_dev == device, attrs.st_ino == inode else {
            if fd >= 0 { close(fd) }
            throw CatalogError("目录已离线或被替换，请重新检查。")
        }
        return fd
    }
    // Picker paths are resolved at selection. Comparing stored directory names
    // must never resolve symlinks or construct file URLs on unrelated volumes.
    private static func components(_ path:String) -> [String] {
        var parts = [String]()
        for part in path.lowercased().split(separator:"/") {
            if part == "." { continue }
            if part == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(String(part))
        }
        if parts.count > 1, parts[0] == "private", ["tmp","var","etc"].contains(parts[1]) {
            parts.removeFirst()
        }
        return parts
    }
    static func contains(_ root:String,_ path:String) -> Bool {
        !root.isEmpty && !path.isEmpty && components(path).starts(with:components(root))
    }
    static func overlaps(_ first:String,_ second:String) -> Bool {
        let a = components(first), b = components(second)
        return a.starts(with:b) || b.starts(with:a)
    }
}
// Import creates files. Read-only indexing and backup checks remain available for all groups.
extension Catalog {
    var importGroups:[StorageGroup] {
        groups.filter { $0.medium == .mac || $0.medium == .disk || $0.medium == .folder }
    }

    func acceptsImport(_ source:Source) -> Bool {
        guard source.backupFolder != true, source.inPlace != true, !source.isApplePhotos, let group = importGroups.first(where:{ $0.id == source.groupID }) else { return false }
        let type = source.medium ?? group.medium
        return type == .mac || type == .disk
    }

    var importLocations:[Source] {
        sources.filter { acceptsImport($0) && (demo ? $0.connected : !$0.path.isEmpty) }
    }
}

enum LocalImport {
    static let requirement = "请检查 Mac 原件库或已添加的移动硬盘是否可写。"

    static func medium(at path:String) throws -> Medium {
        let url = URL(fileURLWithPath:path).resolvingSymlinksInPath().standardizedFileURL
        let parts = url.pathComponents.map { $0.lowercased() }
        guard !path.isEmpty, url.path != "/", !parts.contains(DeviceMetadata.directory),
              !parts.contains(where:{ ["photoslibrary","photolibrary","aplibrary"].contains(($0 as NSString).pathExtension) }),
              !url.path.lowercased().contains("/library/cloudstorage/"),
              !url.path.lowercased().contains("/library/mobile documents/"),
              !["cloudstorage","mobile documents"].contains(parts.last ?? "") else {
            throw CatalogError(requirement)
        }
        let values = try url.resourceValues(forKeys:[.volumeIsLocalKey,.volumeIsInternalKey,.volumeIsRemovableKey,.volumeIsEjectableKey,.isUbiquitousItemKey,.isDirectoryKey,.isWritableKey])
        guard values.isDirectory == true, values.isWritable == true, values.volumeIsLocal == true,
              values.isUbiquitousItem != true else { throw CatalogError(requirement) }
        var fs = statfs()
        guard statfs(url.path,&fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0 else { throw CatalogError(requirement) }
        let type = withUnsafePointer(to:&fs.f_fstypename) {
            $0.withMemoryRebound(to:CChar.self,capacity:16) { String(cString:$0) }
        }
        guard !type.localizedCaseInsensitiveContains("fuse"), type != "webdav" else { throw CatalogError(requirement) }
        // Some removable volumes omit the "internal" flag. Require both
        // removable and ejectable in that case, never infer from a name.
        let removable = values.volumeIsInternal == nil && values.volumeIsRemovable == true &&
            values.volumeIsEjectable == true && MountedDisk.root(of:url.path) != nil
        return values.volumeIsInternal == false || removable ? .disk : .mac
    }

    static func validate(_ target:Source,library:Catalog) throws {
        guard library.photoLibrary, !DeviceMetadata.isReservedPath(target.path), library.acceptsImport(target) else { throw CatalogError(requirement) }
        let resolved = URL(fileURLWithPath:target.path,isDirectory:true).resolvingSymlinksInPath().path
        for known in library.allSources where !known.path.isEmpty {
            if known.id == target.id {
                guard known.path == target.path, library.acceptsImport(known) else { throw CatalogError(requirement) }
            } else if DirectoryIdentity.overlaps(known.path,resolved) || DirectoryIdentity.overlaps(known.path,target.path) {
                throw CatalogError("原件库与已有位置重叠，请在「存储管理」核对后重试。")
            }
        }
        _ = try medium(at:target.path)
    }
}

struct ImportReport {
    var finished = Set<UUID>()
    var written = [ImportFile]()
    var files = 0
    var bytes: Int64 = 0
    var errors = [UUID:String]()
    var cancelled = false
    var warning = ""
}
struct ImportSession {
    let input:DirectoryIdentity
    let output:DirectoryIdentity
    let plan:ImportPlan
    let previews:StagedPreviews
    let context:Catalog
    // Only the session which actually published a file may later release its
    // source. Copies of this value share the same in-memory receipts.
    let receipts = MigrationReceipts()

    static func preview(input:Source,output:Source,library:Catalog,cache:URL,project:MediaProject? = nil,
                        progress:@escaping @Sendable (String)->Void) async throws -> ImportSession {
        guard !library.demo, !DirectoryIdentity.overlaps(input.path,output.path) else {
            throw CatalogError("来源与目标必须是互不包含的两个独立目录。")
        }
        try input.requireDisk()
        try output.requireDisk()
        try library.checkDisk(at:output.path)
        try LocalImport.validate(output,library:library)
        let resolvedInput = URL(fileURLWithPath:input.path,isDirectory:true).resolvingSymlinksInPath().path
        let resolvedOutput = URL(fileURLWithPath:output.path,isDirectory:true).resolvingSymlinksInPath().path
        guard !DeviceMetadata.isReservedPath(resolvedInput) else {
            throw CatalogError("请选择 Kept 管理目录以外的导入来源。")
        }
        guard !DirectoryIdentity.overlaps(resolvedInput,resolvedOutput) else {
            throw CatalogError("来源与目标必须是互不包含的两个独立目录。")
        }
        try DeviceMetadata.requireIdentity(for:resolvedInput,catalog:library)
        try DeviceMetadata.requireIdentity(for:resolvedOutput,catalog:library)
        let from = try DirectoryIdentity(input.path)
        let to = try DirectoryIdentity(output.path)
        guard from.device != to.device || from.inode != to.inode else { throw CatalogError("来源与目标为同一目录。") }
        let previews = try StagedPreviews(cache:cache)
        let src = try await ScannerEngine.scan(input,cache:previews.root,forImport:true,reuseCache:cache) { progress("来源 · "+$0) }
        guard !src.copies.isEmpty else { throw CatalogError("来源里没有可识别的素材。") }
        progress("正在核对目标目录…")
        let dst = try await ScannerEngine.scan(output,cache:previews.root,forImport:true,reuseCache:cache) { progress("目标 · "+$0) }
        let plan = ImportPlan(input:src,destination:dst,library:library,project:project,
                              projectBackup:DeviceMetadata.projectsForImport(at:from.path,catalog:library,copies:src.catalogView.copies))
        try Task.checkCancellation()
        return ImportSession(input:from,output:to,plan:plan,previews:previews,context:library)
    }

    func selecting(_ project:MediaProject?) -> ImportSession {
        let updated = ImportPlan(input:plan.input,destination:plan.destination,library:context,project:project,projectBackup:plan.projectBackup)
        return ImportSession(input:input,output:output,plan:updated,previews:previews,context:context)
    }

    func run(_ selection:Set<UUID>, progress:@escaping @Sendable (String)->Void) -> ImportReport {
        let rows = plan.rows.filter { $0.allowed && selection.contains($0.id) }
        return runRows(rows,progress:progress)
    }

    func runRows(_ rows:[ImportRow],recheckMetadata:Bool = false, progress:@escaping @Sendable (String)->Void) -> ImportReport {
        var report = ImportReport()
        do {
            guard !context.demo, plan.destination.path == output.path,
                  !DirectoryIdentity.overlaps(input.path,output.path) else {
                throw CatalogError("导入位置已变化，请重新检查。")
            }
            try plan.input.requireDisk()
            try plan.destination.requireDisk()
            try LocalImport.validate(plan.destination,library:context)
            try DeviceMetadata.requireIdentity(for:input.path,catalog:context)
            try DeviceMetadata.requireIdentity(for:output.path,catalog:context)
        } catch {
            for row in rows { report.errors[row.id] = error.localizedDescription }
            report.warning = error.localizedDescription
            return report
        }
        let hidden = plan.destination.withdrawnFiles
        for (n,row) in rows.enumerated() {
            if Task.isCancelled { report.cancelled = true; break }
            guard row.allowed, !row.incoming.files.isEmpty else {
                report.errors[row.id] = "没有可安全写入的文件。"
                continue
            }
            let action = row.kind == .restore ? "正在恢复" : "正在写入"
            progress("\(action) \(n+1) / \(rows.count) · \(row.incoming.files[0].name)")
            do {
                if !row.restores.isEmpty {
                    guard let anchor = row.anchor, !plan.destination.excludesFile(anchor.primary),
                          row.restores.allSatisfy({ part in
                              anchor.files.contains(part) && hidden.contains(ImportFile(part)) &&
                              !plan.destination.excludesFile(part.file) && context.deleted[part.hash] == nil
                          }) else { throw CatalogError("撤回记录已变化，请重新检查。") }
                }
                if row.kind == .restore {
                    guard let anchor = row.anchor, !row.restores.isEmpty, row.writes.isEmpty else {
                        throw CatalogError("无法确定要恢复的原件。")
                    }
                    let folder = try output.openCurrent()
                    defer { close(folder) }
                    for part in anchor.files { try verify(reader(part,root:folder),expected:part) }
                    try Task.checkCancellation()
                } else {
                    try install(row,report:&report,recheckMetadata:recheckMetadata)
                }
                report.finished.insert(row.id)
            } catch is CancellationError {
                report.cancelled = true
                break
            } catch {
                report.errors[row.id] = error.localizedDescription
            }
        }
        return report
    }

    // Walk one directory descriptor at a time. Never follow a substituted symlink.
    func parent(_ path:String,root:Int32,create:Bool = false) throws -> (Int32,String) {
        try Self.openParent(path,root:root,createOn:create ? output.device : nil)
    }
    static func openParent(_ path:String,root:Int32,createOn device:dev_t? = nil) throws -> (Int32,String) {
        let parts = path.components(separatedBy:"/")
        guard let name = parts.last, !DeviceMetadata.isReservedPath(path),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else {
            throw CatalogError("无效相对路径")
        }
        var fd = dup(root)
        guard fd >= 0 else { throw CatalogError("无法读取路径") }
        for part in parts.dropLast() {
            if device != nil && mkdirat(fd,part,0o755) != 0 && errno != EEXIST {
                close(fd); throw CatalogError("无法创建目标文件夹 "+part)
            }
            let next = openat(fd,part,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            close(fd)
            guard next >= 0 else { throw CatalogError("目录已变化或为符号链接 "+part) }
            if let device {
                // A case-insensitive volume may resolve "private" to an excluded
                // "Private" directory. Never publish under a different spelling.
                var buffer = [CChar](repeating:0,count:Int(MAXPATHLEN))
                guard fcntl(next,F_GETPATH,&buffer) == 0,
                      (String(cString:buffer) as NSString).lastPathComponent == part else {
                    close(next)
                    throw CatalogError("目标目录名称或大小写与预览不同，请核对 "+part)
                }
                var attrs = stat()
                guard fstat(next,&attrs) == 0, attrs.st_dev == device else {
                    close(next)
                    throw CatalogError("目标子目录跨越了其他磁盘，已停止写入。")
                }
            }
            fd = next
        }
        return (fd,name)
    }
    func inputReader(_ part:Component,copy:CopyInfo,root:Int32) throws -> FileHandle {
        guard plan.input.isApplePhotos else { return try reader(part,root:root) }
        let changed = CatalogError("Apple 照片原件已变化，请重新同步。")
        guard let photo = copy.applePhoto, photo.local, let path = photo.relativePath(part,in:copy) else { throw changed }
        var file = part
        file.file = path
        let handle = try reader(file,root:root)
        var info = stat()
        guard fstat(handle.fileDescriptor,&info) == 0, info.st_dev == input.device,
              info.st_flags & UInt32(SF_DATALESS) == 0, LocalOriginal.stamp(info) == part.scanStamp else { throw changed }
        return handle
    }

    func reader(_ part: Component,root:Int32) throws -> FileHandle {
        let (dir,name) = try parent(part.file,root:root)
        defer { close(dir) }
        let fd = openat(dir,name,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        var attrs = stat()
        guard fd >= 0, fstat(fd,&attrs) == 0, (attrs.st_mode & S_IFMT) == S_IFREG,
              attrs.st_size == part.size else {
            if fd >= 0 { close(fd) }
            throw CatalogError("文件离线或内容变化 · "+name)
        }
        return FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
    func verify(_ file:FileHandle, expected:Component, copyingTo:FileHandle? = nil) throws {
        try Self.verifyContents(file,expected:expected,copyingTo:copyingTo)
    }
    static func verifyContents(_ file:FileHandle,expected:Component,copyingTo:FileHandle? = nil,
                               onChunk:()->Void = {}) throws {
        var hash = SHA256()
        while true {
            try Task.checkCancellation()
            guard let chunk = try file.read(upToCount:1_048_576), !chunk.isEmpty else { break }
            hash.update(data:chunk)
            try copyingTo?.write(contentsOf:chunk)
            onChunk()
        }
        guard hash.finalize().map({String(format:"%02x",$0)}).joined() == expected.hash else {
            throw CatalogError("内容校验失败 · "+expected.name)
        }
    }
    static func setHidden(_ hidden:Bool,fd:Int32) throws {
        var info = stat()
        let flag = UInt32(UF_HIDDEN)
        guard fstat(fd,&info) == 0,
              fchflags(fd,hidden ? info.st_flags | flag : info.st_flags & ~flag) == 0,
              fstat(fd,&info) == 0, (info.st_flags & flag != 0) == hidden else {
            throw CatalogError("硬盘无法安全暂存原件，已停止写入。")
        }
    }

    private func install(_ row:ImportRow,report:inout ImportReport,recheckMetadata:Bool) throws {
        let src = try input.openCurrent()
        defer { close(src) }
        let dst = try output.openCurrent()
        defer { close(dst) }
        let (directory,_) = try parent(row.writes[0].relative,root:dst,create:true)
        defer { close(directory) }
        let direct = try ManagedLocation.needsExclusiveCreate(directory)
        var staged = [(temp:String,name:String,size:Int64,source:MigrationStamp,destination:MigrationStamp,handle:FileHandle)]()
        var publishedCount = 0
        defer {
            for (i,file) in staged.enumerated() {
                if i >= publishedCount, let stamp = try? MigrationStamp(directory,file.temp),
                   stamp.sameFile(as:file.destination) { unlinkat(directory,file.temp,0) }
                try? file.handle.close()
            }
        }
        let destinationFolder = (row.writes[0].relative as NSString).deletingLastPathComponent
        for add in row.writes {
            let name = (add.relative as NSString).lastPathComponent
            guard (add.relative as NSString).deletingLastPathComponent == destinationFolder,
                  !name.isEmpty, name != ".", name != "..", !name.contains("\0"),
                  !DeviceMetadata.isReservedPath(name) else { throw CatalogError("目标组件目录不一致。") }
            var info = stat()
            guard fstatat(directory,name,&info,AT_SYMLINK_NOFOLLOW) != 0 && errno == ENOENT else {
                throw CatalogError("目标已有文件，未覆盖 · "+name)
            }
            let inputFile = try inputReader(add.part,copy:row.incoming,root:src)
            let sourceStamp = try MigrationStamp(inputFile.fileDescriptor)
            let temp = direct ? name : ".kept-"+UUID().uuidString
            let fd = openat(directory,temp,O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW,0o600)
            guard fd >= 0 else { throw CatalogError("目标目录无法写入") }
            let out = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            var ready = false
            defer {
                if !ready, let owned = try? MigrationStamp(fd), let current = try? MigrationStamp(directory,temp),
                   current.sameFile(as:owned) { unlinkat(directory,temp,0) }
            }
            // FAT lacks exclusive rename. O_EXCL claims a new file and the
            // hidden flag keeps incomplete bytes out of Finder and scans.
            if direct { try Self.setHidden(true,fd:fd) }
            try verify(inputFile,expected:add.part,copyingTo:out)
            try out.synchronize()
            try out.seek(toOffset:0)
            try verify(out,expected:add.part)
            if fstat(inputFile.fileDescriptor,&info) == 0 {
                let times = [info.st_atimespec,info.st_mtimespec]
                _ = futimens(fd,times)
            }
            let changed = CatalogError("复制期间原件发生变化。")
            guard try sourceStamp.verifiedRead(ending:MigrationStamp(inputFile.fileDescriptor),recheck:{
                guard recheckMetadata else { throw changed }
                let current = try inputReader(add.part,copy:row.incoming,root:src)
                try verify(current,expected:add.part)
                return try MigrationStamp(current.fileDescriptor)
            }) else { throw changed }
            let targetStamp = try MigrationStamp(fd)
            staged.append((temp,name,add.part.size,sourceStamp,targetStamp,out))
            ready = true
        }
        // Recheck the resources linking a new component to an existing photo.
        for part in row.incoming.files where !row.writes.contains(where:{ $0.part == part }) {
            try verify(inputReader(part,copy:row.incoming,root:src),expected:part)
        }
        for part in row.anchor?.files ?? [] {
            try verify(reader(part,root:dst),expected:part)
        }
        try Task.checkCancellation()
        // Publish only after all components and existing anchors verify.
        var stamps = [MigrationReceipts.File]()
        for (part,addition) in zip(staged,row.writes) {
            if direct {
                guard try MigrationStamp(directory,part.name).sameFile(as:part.destination) else {
                    throw CatalogError("目标已被更换，保留原件。")
                }
                try Self.setHidden(false,fd:part.handle.fileDescriptor)
            } else if renameatx_np(directory,part.temp,directory,part.name,UInt32(RENAME_EXCL)) != 0 {
                let reason = String(cString:strerror(errno))
                throw CatalogError("未能安全写入 "+part.name+" · "+reason)
            }
            publishedCount += 1
            report.written.append(ImportFile(addition.output))
            report.files += 1
            report.bytes += part.size
            let published = try MigrationStamp(directory,part.name)
            guard published.sameFile(as:part.destination) else { throw CatalogError("刚写入的文件已更换。") }
            stamps.append(.init(part:addition.part,output:addition.output,source:part.source,target:published))
        }
        receipts.record(stamps,for:row.id)
    }
}
