import Foundation
import Darwin
import CryptoKit

// Write grants live on this Mac only. A restored catalog cannot authorize a new destination.
struct BackupGrant:Codable {
    let path:String
    let volume:String
    let inode:ino_t
    var automatic = false
    var nas:NASLogin?
    var onMount = true
    var onLaunch = true
    var onImport = true
    var onIndex = true
    var snapshots = false
    var previews = false
    var history = [String]()
    var lastSuccess:Date?

    static func identify(_ source:Source,demo:Bool) throws -> Self {
        if demo { return Self(path:"",volume:source.id,inode:0) }
        let error = CatalogError("请连接原移动硬盘或挂载原 SMB 共享，并核对目录身份与写入权限。")
        guard let mount = MountedDisk.root(of:source.path), mount != source.path,
              PreviewMounts().entries.contains(where:{ $0.root == mount }) else { throw error }
        let fd = open(source.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw error }
        defer { close(fd) }
        var fs = statfs(), info = stat()
        func string<T>(_ field:T) -> String {
            withUnsafeBytes(of:field) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
        }
        guard fstatfs(fd,&fs) == 0, fstat(fd,&info) == 0, string(fs.f_mntonname) == mount else { throw error }
        guard fs.f_flags & UInt32(MNT_RDONLY) == 0 else { throw CatalogError("备份位置以只读方式挂载，请以可写方式重新挂载。") }
        if faccessat(fd,".",W_OK,0) != 0 {
            if errno == EACCES || errno == EPERM || errno == EROFS {
                throw CatalogError("当前账号没有备份目录的写入权限，请检查目录或共享权限。")
            }
            throw error
        }
        let key:String
        if source.medium == .disk {
            guard let uuid = source.diskUUID, MountedDisk.match(source.path,expected:uuid,in:MountedDisk.list()) == .matched else { throw error }
            key = uuid
        } else {
            guard source.medium == .network, string(fs.f_fstypename) == "smbfs" else { throw error }
            key = SHA256.hash(data:Data(string(fs.f_mntfromname).utf8)).map { String(format:"%02x",$0) }.joined()
        }
        return Self(path:source.path,volume:key,inode:info.st_ino)
    }

    func verify(_ source:Source,catalog:Catalog) throws -> DirectoryIdentity? {
        if catalog.demo { return nil }
        let root = try DirectoryIdentity(source.path)
        let current = try Self.identify(source,demo:false)
        guard current.path == path, volume == current.volume, inode == current.inode, inode == root.inode else {
            throw CatalogError("备份位置身份已变化，请重新授权。")
        }
        try DeviceMetadata.requireIdentity(for:path,catalog:catalog)
        return root
    }
}

// Receipts stay on this Mac across forced ejects. The caller verifies the grant
// before recovery. Device numbers can change when the same disk is mounted again.
struct BackupJournal {
    let folder:URL
    private struct Receipt:Codable {
        let path:String
        let inode:ino_t
        let birth:Int64
        let nanos:Int64
        let direct:Bool
    }

    func record(_ path:String,fd:Int32,direct:Bool) throws -> URL {
        var info = stat()
        guard fstat(fd,&info) == 0 else { throw CatalogError("无法确认暂存文件身份。") }
        let receipt = Receipt(path:path,inode:info.st_ino,birth:Int64(info.st_birthtimespec.tv_sec),
                              nanos:Int64(info.st_birthtimespec.tv_nsec),direct:direct)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let url = folder.appendingPathComponent(UUID().uuidString+".json")
        try JSONEncoder().encode(receipt).write(to:url,options:.atomic)
        return url
    }

    func recover(_ root:DirectoryIdentity) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath:folder.path) else { return }
        let base = try root.openCurrent()
        defer { close(base) }
        for url in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) where url.pathExtension == "json" {
            try Task.checkCancellation()
            let receipt = try JSONDecoder().decode(Receipt.self,from:Data(contentsOf:url))
            let (dir,name) = try ImportSession.openParent(receipt.path,root:base)
            defer { close(dir) }
            var info = stat()
            let failure = CatalogError("无法清理中断的备份，请核对目标目录。")
            if fstatat(dir,name,&info,AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { throw failure }
            } else if info.st_dev == root.device, info.st_ino == receipt.inode,
                      info.st_birthtimespec.tv_sec == receipt.birth, info.st_birthtimespec.tv_nsec == receipt.nanos,
                      info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                      receipt.direct ? (info.st_flags & UInt32(UF_HIDDEN) != 0) :
                        (name.hasPrefix(".kept-") && UUID(uuidString:String(name.dropFirst(6))) != nil) {
                guard unlinkat(dir,name,0) == 0 else { throw failure }
            }
            try fm.removeItem(at:url)
        }
    }
}

// Measure time without SMB progress, not the total duration of a large copy.
final class BackupActivity: @unchecked Sendable {
    private let lock = NSLock()
    private var last:ContinuousClock.Instant? = .now
    func touch(_ now:ContinuousClock.Instant = .now) { lock.withLock { last = now } }
    func pause() { lock.withLock { last = nil } }
    func stalled(at now:ContinuousClock.Instant = .now) -> Bool {
        lock.withLock { last.map { now - $0 >= .seconds(30) } ?? false }
    }
}

struct BackupWriter {
    let catalog:Catalog
    let target:Source
    let grant:BackupGrant
    let items:[Asset]
    let cache:URL
    var activity:BackupActivity? = nil

    static func check(_ part:Component,base:Int32,device:dev_t,activity:BackupActivity? = nil) throws -> String {
        activity?.touch()
        let (dir,name) = try ImportSession.openParent(part.file,root:base)
        defer { close(dir) }
        let conflict = CatalogError("备份文件缺失或已变化 · "+name)
        var info = stat()
        guard fstatat(dir,name,&info,AT_SYMLINK_NOFOLLOW) == 0, info.st_dev == device,
              info.st_mode & S_IFMT == S_IFREG, info.st_size == part.size else { throw conflict }
        let stamp = LocalOriginal.stamp(info)
        if stamp.hasSuffix("/0") || (part.scanStamp ?? part.videoStamp) != stamp {
            let fd = openat(dir,name,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw conflict }
            let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            guard fstat(fd,&info) == 0, info.st_dev == device, LocalOriginal.stamp(info) == stamp else { throw conflict }
            try ImportSession.verifyContents(file,expected:part) { activity?.touch() }
            guard fstatat(dir,name,&info,AT_SYMLINK_NOFOLLOW) == 0, info.st_dev == device,
                  LocalOriginal.stamp(info) == stamp else { throw conflict }
        }
        return stamp
    }

    @discardableResult
    static func publish(_ part:Component,to root:DirectoryIdentity,journal:BackupJournal? = nil,
                        activity:BackupActivity? = nil,write:(FileHandle)throws->Void) throws -> String {
        try Task.checkCancellation()
        activity?.touch()
        let base = try root.openCurrent()
        defer { close(base) }
        let (dir,name) = try ImportSession.openParent(part.file,root:base,createOn:root.device)
        defer { close(dir) }
        let conflict = CatalogError("同名冲突或无法安全写入 · "+name)
        func verify(_ file:String) throws -> String {
            let fd = openat(dir,file,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw conflict }
            let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            var info = stat()
            guard fstat(fd,&info) == 0, info.st_dev == root.device, info.st_size == part.size,
                  info.st_mode & S_IFMT == S_IFREG else { throw conflict }
            try ImportSession.verifyContents(handle,expected:part) { activity?.touch() }
            return LocalOriginal.stamp(info)
        }
        var old = stat()
        if fstatat(dir,name,&old,AT_SYMLINK_NOFOLLOW) == 0 { return try verify(name) }
        guard errno == ENOENT else { throw conflict }
        let direct = try ManagedLocation.needsExclusiveCreate(dir)
        try Task.checkCancellation()
        let temp = direct ? name : ".kept-"+UUID().uuidString
        let fd = openat(dir,temp,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,0o600)
        guard fd >= 0 else { throw conflict }
        let out = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        func stillOwned() -> Bool {
            var opened = stat(), current = stat()
            return fstat(fd,&opened) == 0 && fstatat(dir,temp,&current,AT_SYMLINK_NOFOLLOW) == 0 &&
                opened.st_ino == current.st_ino && opened.st_dev == current.st_dev && current.st_nlink == 1
        }
        var published = false
        var receipt:URL?
        defer {
            if published || (stillOwned() && unlinkat(dir,temp,0) == 0) {
                if let receipt { try? FileManager.default.removeItem(at:receipt) }
            }
        }
        if direct { try ImportSession.setHidden(true,fd:fd) }
        let relative = String(part.file.dropLast(name.count))+temp
        receipt = try journal?.record(relative,fd:fd,direct:direct)
        try write(out)
        try out.synchronize()
        _ = try verify(temp)
        try Task.checkCancellation()
        close(try root.openCurrent())
        guard stillOwned() else { throw conflict }
        try Task.checkCancellation()
        if direct {
            try ImportSession.setHidden(false,fd:fd)
        } else if renameatx_np(dir,temp,dir,name,UInt32(RENAME_EXCL)) != 0 {
            throw conflict
        }
        published = true
        try out.close()
        return try verify(name)
    }

    func execute(progress:@Sendable (String)->Void) throws -> (Source,Int,[String],Bool) {
        guard catalog.demo ? target.connected : !target.path.isEmpty else { throw CatalogError("备份位置离线。") }
        let directory = try grant.verify(target,catalog:catalog)
        try Task.checkCancellation()
        var result = target
        var journal:BackupJournal?
        var invalid = Set<String>()
        var refreshed = false
        if let directory {
            let identity = [catalog.workspaceID.uuidString,target.id,grant.volume,String(grant.inode),grant.path].joined(separator:"\0")
            let key = SHA256.hash(data:Data(identity.utf8)).map { String(format:"%02x",$0) }.joined()
            journal = BackupJournal(folder:cache.deletingLastPathComponent().appendingPathComponent("BackupRecovery/"+key))
            try journal?.recover(directory)
            let base = try directory.openCurrent()
            defer { close(base) }
            let ids = Set(items.map(\.id))
            result.copies = try target.copies.compactMap { copy in
                try Task.checkCancellation()
                guard ids.contains(copy.id) else { return copy }
                var checked = copy
                do {
                    for i in copy.files.indices {
                        let stamp = try Self.check(copy.files[i],base:base,device:directory.device,activity:activity)
                        if (copy.files[i].scanStamp ?? copy.files[i].videoStamp) != stamp {
                            checked.files[i].scanStamp = stamp
                            refreshed = true
                        }
                    }
                    return checked
                } catch is CancellationError { throw CancellationError() }
                catch { invalid.insert(copy.primary); return nil }
            }
            close(try directory.openCurrent())
        }
        activity?.pause()
        let items = self.items.filter { asset in
            var current = asset
            if !invalid.isEmpty {
                current.locations.removeAll { $0.source.id == target.id && invalid.contains($0.copy.primary) }
            }
            return current.status(target.groupID) != .full
        }
        let exporter = OriginalExport(catalog:catalog,items:items,root:cache.deletingLastPathComponent())
        let rule = catalog.archiveRule(target)
        var completed = 0, failures = [String]()
        var copies = Dictionary(grouping:result.copies,by:\.id)
        let mounts = catalog.demo ? PreviewMounts(entries:[]) : PreviewMounts()
        for (i,item) in items.enumerated() {
            try Task.checkCancellation()
            activity?.pause()
            progress("备份原件 · \(i+1) / \(items.count)")
            do {
                guard let location = exporter.candidates(item).first(where:{ location in
                    let source = location.source
                    guard source.inPlace == true || source.storesOriginals(inSample:catalog.demo),
                          !source.sharesBackupStorage(with:target) else { return false }
                    return catalog.demo || location.copy.files.allSatisfy { LocalOriginal.file($0,at:location,catalog:catalog,mounts:mounts) != nil }
                }) else { throw CatalogError("缺少独立、可读取的完整来源") }
                guard let folder = rule.relativeDirectory(item.year,project:item.archiveProject) else { throw CatalogError("目标目录与归档规则不匹配") }
                var copy = location.copy
                for index in copy.files.indices {
                    let part = copy.files[index]
                    var output = part
                    output.file = UploadLayout.join(folder,rule.proposal(part,asset:item))
                    output.scanStamp = nil
                    output.videoStamp = nil
                    if let directory {
                        output.scanStamp = try Self.publish(output,to:directory,journal:journal,activity:activity) { file in
                            if let available = StorageCapacity(URL(fileURLWithPath:directory.path)), available.free < part.size {
                                throw CatalogError("备份位置剩余空间不足，当前可用 "+sizeText(available.free))
                            }
                            guard let url = LocalOriginal.file(part,at:location,catalog:catalog,mounts:mounts) else { throw CatalogError("原件已变化") }
                            let fd = open(PreviewMounts.physicalPath(url.path),O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
                            guard fd >= 0 else { throw CatalogError("原件已断开") }
                            try ImportSession.verifyContents(FileHandle(fileDescriptor:fd,closeOnDealloc:true),expected:part,copyingTo:file) {
                                activity?.touch()
                            }
                        }
                    }
                    copy.files[index] = output
                }
                copies[item.id,default:[]].removeAll { $0.primary == copy.primary }
                copies[item.id,default:[]].append(copy)
                completed += 1
            } catch is CancellationError { throw CancellationError() }
            catch { failures.append(item.name+" · "+error.localizedDescription) }
        }
        if let directory {
            try Task.checkCancellation()
            activity?.touch()
            func extra(_ data:Data,_ name:String) throws {
                let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
                let part = Component(ext:"",size:Int64(data.count),hash:hash,file:".kept-backups/"+name)
                try Self.publish(part,to:directory,journal:journal,activity:activity) { try $0.write(contentsOf:data) }
            }
            if grant.snapshots {
                try extra(PropertyListEncoder().encode(Snapshot(catalog)),UUID().uuidString+".kept")
            }
            if grant.previews {
                for hash in Set(items.flatMap { $0.files.map(\.hash) }) {
                    try Task.checkCancellation()
                    guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { continue }
                    for ext in ["jpg","mp4"] {
                        let name = hash+"."+ext
                        let url = cache.appendingPathComponent(name)
                        if LocalPreview.present(url) { try extra(Data(contentsOf:url),"Previews/"+name) }
                    }
                }
            }
            guard try grant.verify(target,catalog:catalog) == directory else { throw CatalogError("备份目录已变化。") }
        }
        if completed > 0 { result.copies = copies.values.flatMap { $0 }.sorted { $0.primary < $1.primary } }
        if completed > 0 { result.backupMetadata = true }
        result.connected = true
        result.scanned = Date()
        return (result,completed,failures,completed > 0 || refreshed || !invalid.isEmpty)
    }
}
