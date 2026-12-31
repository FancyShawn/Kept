import Foundation
import Darwin

enum ManagedLocation:String,Codable {
    case app, package
    static let packageExtension = "keptlib"
    static let packageName = "default."+packageExtension
    // macOS FAT and SMB mounts can reject RENAME_EXCL with ENOTSUP.
    // Reserve the final name with O_EXCL so existing files stay untouched.
    static func needsExclusiveCreate(_ directory:Int32) throws -> Bool {
        var fs = statfs()
        guard fstatfs(directory,&fs) == 0 else { throw CatalogError("无法确认硬盘格式。") }
        let format = withUnsafeBytes(of:fs.f_fstypename) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
        return format == "exfat" || format == "msdos" || format == "smbfs"
    }

    static func insidePackage(_ path:String) -> Bool {
        path.lowercased().split(separator:"/").contains { $0.hasSuffix("."+packageExtension) }
    }
}

extension Source {
    func isAppOriginals(in root:URL) -> Bool {
        managedLocation == .app && medium == .mac && diskUUID == nil && deviceID == nil &&
        path == root.appendingPathComponent("Originals",isDirectory:true).path
    }
}

extension Storage {
    // Only create the managed directory when setup is confirmed. A link
    // substituted for Originals must never redirect writes to another disk.
    func prepareOriginals() throws {
        let failure = CatalogError("无法安全打开 Mac 原件库，请检查 Kept 应用数据目录和可用空间。")
        guard PreviewMounts().localWorkDirectory(root.path) else { throw failure }
        let parent = try DirectoryIdentity(root.path)
        let fd = try parent.openCurrent()
        defer { close(fd) }
        let name = originals.lastPathComponent
        guard mkdirat(fd,name,0o700) == 0 || errno == EEXIST,
              PreviewMounts().localWorkDirectory(originals.path),
              try DirectoryIdentity(originals.path).device == parent.device,
              try LocalImport.medium(at:originals.path) == .mac else { throw failure }
    }
}

// The selection is a mounted local volume, never an arbitrary directory.
// Capture its identity before creating anything, then work relative to its fd.
struct ManagedVolume {
    private let root:DirectoryIdentity
    let uuid:String
    var path:String { root.path + "/" + ManagedLocation.packageName }
    private var name:String { (root.path as NSString).lastPathComponent }

    init(_ disk:MountedDisk) throws {
        let mounts = PreviewMounts()
        guard let id = disk.uuid, !id.isEmpty, MountedDisk.root(of:disk.root) == disk.root,
              MountedDisk.match(disk.root,expected:id,in:MountedDisk.list(mounts)) == .matched,
              mounts.localWorkDirectory(disk.root) else { throw CatalogError("请接入原硬盘后再添加。") }
        root = try DirectoryIdentity(disk.root)
        uuid = id
        guard try LocalImport.medium(at:disk.root) == .disk,
              try DeviceMetadata.volume(disk.root,medium:.disk) == id else {
            throw CatalogError("硬盘不可写或身份已变化，请重新接入。")
        }
    }

    #if KEPT_TESTING
    init(simulatedRoot:URL,uuid:String) throws {
        root = try DirectoryIdentity(simulatedRoot.resolvingSymlinksInPath().path)
        self.uuid = uuid
    }
    #endif

    func attach(to catalog:inout Catalog,group:GroupID) throws -> Source {
        let fd = try root.openCurrent()
        defer { close(fd) }
        let conflict = CatalogError("「\(name)」上的在册图库与当前库不匹配或标识缺失，已保留原内容。")
        let known = catalog.devices.first { $0.volumeID == uuid }
        guard !catalog.demo, catalog.isMainLibrary, !uuid.isEmpty,
              !catalog.devices.contains(where:{ $0.root == path && $0.volumeID != uuid }) else { throw conflict }
        var device:StorageDevice
        var recovery:ProjectBackup?
        var source:Source
        var attrs = stat()
        let found = fstatat(fd,ManagedLocation.packageName,&attrs,AT_SYMLINK_NOFOLLOW) == 0
        if found {
            guard attrs.st_mode & S_IFMT == S_IFDIR, attrs.st_dev == root.device,
                  PreviewMounts().localWorkDirectory(path),
                  let data = try DeviceMetadata.read(root:path) else { throw conflict }
            let doc = try DeviceDocument.decode(data)
            let digest = DeviceMetadata.digest(data)
            guard doc.workspaceId == catalog.workspaceID, doc.volumeId == uuid, doc.medium == .disk,
                  let library = doc.libraries.first(where:{ $0.libraryId == catalog.current.id }),
                  let location = library.locations.first(where:{ $0.directory == "." }),
                  UUID(uuidString:location.locationId) != nil else { throw conflict }
            recovery = library.projectBackup
            if let known {
                guard known.id == doc.storageId, known.savedDigest == digest, known.medium == .disk,
                      let stored = catalog.sources.first(where:{ $0.id == location.locationId }),
                      stored.managedLocation == .package, stored.deviceID == known.id,
                      stored.diskUUID == uuid, stored.path == known.root else { throw conflict }
                device = known
                source = stored
                if source.path != path {
                    source.path = path
                    source.connected = false
                    device.root = path
                }
            } else {
                // An earlier setup could have published the package just before
                // the Mac catalog commit failed. Recover the same IDs on retry.
                guard catalog.device(doc.storageId) == nil,
                      !catalog.allSources.contains(where:{ $0.id == location.locationId }) else { throw conflict }
                device = StorageDevice(id:doc.storageId,name:doc.name,medium:.disk,root:path,created:doc.createdAt,
                                       volumeID:uuid,lastWrite:doc.writtenAt,savedDigest:digest,lastRevision:doc.revision)
                source = Source(id:location.locationId,name:device.name,groupID:group,path:path,connected:false,
                                medium:.disk,deviceID:device.id,diskUUID:uuid,managedLocation:.package)
            }
        } else {
            guard errno == ENOENT, known == nil, !catalog.allSources.contains(where:{
                $0.managedLocation == .package && ($0.path == path || $0.diskUUID == uuid)
            }) else { throw conflict }
            let base = Catalog.validateName(name) ? String(name.prefix(70)) : "移动硬盘"
            var label = base, suffix = 2
            while catalog.devices.contains(where:{ $0.name.lowercased() == label.lowercased() }) {
                label = "\(base) \(suffix)"
                suffix += 1
            }
            device = StorageDevice(name:label,medium:.disk,root:path,volumeID:uuid)
            source = Source(name:label,groupID:group,path:path,connected:false,medium:.disk,
                            deviceID:device.id,diskUUID:uuid,managedLocation:.package)
        }
        var next = catalog
        source.groupID = group
        if let i = next.sources.firstIndex(where:{ $0.id == source.id }) { next.sources[i] = source }
        else { next.sources.append(source) }
        let index = next.devices.firstIndex { $0.id == device.id } ?? next.devices.count
        if index == next.devices.count { next.devices.append(device) }
        else { next.devices[index] = device }
        if let recovery, next.current.mediaProjects == nil {
            try next.recoverProjects(recovery)
        }
        try next.validate()
        if !found {
            let doc = try DeviceDocument(catalog:next,device:device)
            let data = try doc.encoded()
            try publish(data,at:fd)
            next.devices[index].syncProjects = true
            next.devices[index].savedDigest = DeviceMetadata.digest(data)
            next.devices[index].lastWrite = doc.writtenAt
            next.devices[index].lastRevision = doc.revision
        }
        close(try root.openCurrent())
        guard let readback = try DeviceMetadata.read(root:path),
              DeviceMetadata.digest(readback) == next.devices[index].savedDigest else { throw conflict }
        catalog = next
        return source
    }

    // Publish the complete package by exclusive rename where supported.
    // On FAT a missing/incomplete identity will never qualify for adoption.
    private func publish(_ data:Data,at fd:Int32) throws {
        let direct = try ManagedLocation.needsExclusiveCreate(fd)
        let temp = direct ? ManagedLocation.packageName : ".kept-new-"+UUID().uuidString
        let failure = CatalogError("无法在「\(name)」创建在册图库，请确认硬盘可写且没有同名文件。")
        guard mkdirat(fd,temp,0o700) == 0 else { throw failure }
        var published = false
        defer { if !published { unlinkat(fd,temp,AT_REMOVEDIR) } }
        let stage = openat(fd,temp,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard stage >= 0 else { throw failure }
        defer { close(stage) }
        guard mkdirat(stage,DeviceMetadata.directory,0o700) == 0 else { throw failure }
        defer { if !published { unlinkat(stage,DeviceMetadata.directory,AT_REMOVEDIR) } }
        let metadata = openat(stage,DeviceMetadata.directory,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard metadata >= 0 else { throw failure }
        defer { close(metadata) }
        let file = openat(metadata,DeviceMetadata.fileName,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,0o600)
        guard file >= 0 else { throw failure }
        defer { if !published { unlinkat(metadata,DeviceMetadata.fileName,0) } }
        let handle = FileHandle(fileDescriptor:file,closeOnDealloc:true)
        try handle.write(contentsOf:data)
        try handle.synchronize()
        try handle.close()
        guard direct || renameatx_np(fd,temp,fd,ManagedLocation.packageName,UInt32(RENAME_EXCL)) == 0 else { throw failure }
        published = true
    }
}
