import Foundation
import Darwin

// Capture both ends of a successful exclusive copy. A matching digest alone
// cannot establish that a same-content file is still the one the user approved.
struct MigrationStamp:Equatable {
    let device:dev_t
    let inode:ino_t
    let links:nlink_t
    let size:off_t
    let modified:Int
    let nanos:Int
    let changed:Int
    let changeNanos:Int

    init(_ value:stat) throws {
        guard value.st_mode & S_IFMT == S_IFREG else { throw CatalogError("文件类型已变化，已停止迁移。") }
        device = value.st_dev
        inode = value.st_ino
        links = value.st_nlink
        size = value.st_size
        modified = value.st_mtimespec.tv_sec
        nanos = value.st_mtimespec.tv_nsec
        changed = value.st_ctimespec.tv_sec
        changeNanos = value.st_ctimespec.tv_nsec
    }
    init(_ fd:Int32) throws {
        var value = stat()
        guard fstat(fd,&value) == 0 else { throw CatalogError("无法核对文件身份。") }
        try self.init(value)
    }
    init(_ folder:Int32,_ name:String) throws {
        var value = stat()
        guard fstatat(folder,name,&value,AT_SYMLINK_NOFOLLOW) == 0 else { throw CatalogError("文件已离线或被替换。") }
        try self.init(value)
    }
    // A Finder tag or another extended attribute can change ctime while
    // bytes are being read. Accept that case only after a second, stable
    // content verification. Migration release always requires exact stamps.
    func verifiedRead(ending:Self,recheck:() throws -> Self) rethrows -> Bool {
        if self == ending { return true }
        guard sameFile(as:ending) else { return false }
        return try recheck() == ending
    }

    // Renaming can update ctime. This comparison alone cannot authorize a read.
    func sameFile(as other:Self) -> Bool {
        device == other.device && inode == other.inode && links == other.links &&
        size == other.size && modified == other.modified && nanos == other.nanos
    }
}

final class MigrationReceipts {
    struct File {
        let part:Component
        let output:Component
        let source:MigrationStamp
        let target:MigrationStamp
    }
    private var published = [UUID:[File]]()
    private let lock = NSLock()
    func record(_ files:[File],for id:UUID) {
        lock.lock(); defer { lock.unlock() }
        published[id] = files
    }
    func files(_ id:UUID) -> [File]? {
        lock.lock(); defer { lock.unlock() }
        return published[id]
    }
}

struct HotMigration {
    let session:ImportSession
    let row:ImportRow
    #if KEPT_TESTING
    var simulatedVolumes = false
    #else
    private var simulatedVolumes:Bool { false }
    #endif

    private typealias File = MigrationReceipts.File
    private var stopped:CatalogError { CatalogError("迁移文件或磁盘已变化，保留原件，请重新盘点。") }

    private func checkRoots() throws {
        try Task.checkCancellation()
        let from = session.plan.input, to = session.plan.destination
        guard !session.context.demo, from.path == session.input.path, to.path == session.output.path,
              !DirectoryIdentity.overlaps(from.path,to.path),
              session.context.acceptsImport(from), session.context.acceptsImport(to),
              simulatedVolumes || (session.input.device != session.output.device &&
                                   session.context.diskID(to) != nil && MountedDisk.root(of:to.path) != nil)
        else { throw stopped }
        try from.requireDisk()
        try to.requireDisk()
        try DeviceMetadata.requireIdentity(for:from.path,catalog:session.context)
        try DeviceMetadata.requireIdentity(for:to.path,catalog:session.context)
        if !simulatedVolumes {
            guard try LocalImport.medium(at:from.path) == .mac, try LocalImport.medium(at:to.path) == .disk else {
                throw stopped
            }
        }
        close(try session.input.openCurrent())
        close(try session.output.openCurrent())
    }

    private func recheck(_ part:Component,_ stamp:MigrationStamp,root:Int32) throws {
        let file = try session.reader(part,root:root)
        defer { try? file.close() }
        guard stamp.links == 1, try MigrationStamp(file.fileDescriptor) == stamp else { throw stopped }
        try session.verify(file,expected:part)
        guard try MigrationStamp(file.fileDescriptor) == stamp else { throw stopped }
    }

    // The caller commits the verified destination to the index between
    // verify and release. Neither step trusts a prior path lookup.
    func verify() throws { try checked(releasing:false) }
    func release() throws { try checked(releasing:true) }

    private func checked(releasing:Bool) throws {
        try checkRoots()
        guard let files = session.receipts.files(row.id), !files.isEmpty, row.anchor == nil,
              files.count == row.writes.count, files.count == row.incoming.files.count,
              Set(files.map(\.part)) == Set(row.incoming.files),
              Set(files.map { $0.source.inode }).count == files.count,
              Set(files.map { $0.target.inode }).count == files.count else { throw stopped }
        let src = try session.input.openCurrent()
        defer { close(src) }
        let dst = try session.output.openCurrent()
        defer { close(dst) }
        for (file,write) in zip(files,row.writes) {
            guard file.part == write.part, file.output == write.output,
                  file.source.device == session.input.device, file.target.device == session.output.device else { throw stopped }
            try recheck(file.part,file.source,root:src)
            try recheck(file.output,file.target,root:dst)
        }
        try Task.checkCancellation()
        guard releasing else { return }
        try checkRoots()
        try retire(files,src:src,dst:dst)
    }

    // Move the whole group to a new private folder on the Mac. A late path
    // replacement or cancellation restores the staged files without clobbering
    // anything that appeared at the source meanwhile.
    private func retire(_ files:[File],src:Int32,dst:Int32) throws {
        let folder = ".kept-move-"+UUID().uuidString
        guard mkdirat(src,folder,0o700) == 0 else { throw CatalogError("无法暂存本机原件，已停止迁移。") }
        let stage = openat(src,folder,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard stage >= 0 else { throw stopped }
        defer { close(stage); unlinkat(src,folder,AT_REMOVEDIR) }
        var staged = [(parent:FileHandle,name:String,temp:String,stamp:MigrationStamp)]()
        do {
            for (i,file) in files.enumerated() {
                try Task.checkCancellation()
                let (fd,name) = try session.parent(file.part.file,root:src)
                let parent = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
                let temp = String(i)+"."+file.part.ext
                guard !temp.contains("/"), !temp.contains("\0"),
                      try MigrationStamp(fd,name) == file.source,
                      renameatx_np(fd,name,stage,temp,UInt32(RENAME_EXCL)) == 0 else { throw stopped }
                staged.append((parent,name,temp,file.source))
                guard try MigrationStamp(stage,temp).sameFile(as:file.source) else { throw stopped }
            }
            try checkRoots()
            for file in files {
                let (fd,name) = try session.parent(file.output.file,root:dst)
                defer { close(fd) }
                guard try MigrationStamp(fd,name) == file.target else { throw stopped }
            }
            try Task.checkCancellation()
            // Once commit starts, finish this Live Photo group even on cancel.
            for entry in staged {
                guard try MigrationStamp(stage,entry.temp).sameFile(as:entry.stamp),
                      unlinkat(stage,entry.temp,0) == 0 else { throw stopped }
            }
        } catch {
            var retained = false
            for entry in staged.reversed() {
                if renameatx_np(stage,entry.temp,entry.parent.fileDescriptor,entry.name,UInt32(RENAME_EXCL)) != 0 && errno != ENOENT {
                    retained = true
                }
            }
            if retained { throw CatalogError("原路径已被占用，文件仍保存在 "+session.input.path+"/"+folder) }
            throw error
        }
    }
}
