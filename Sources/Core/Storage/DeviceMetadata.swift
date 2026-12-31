import Foundation
import Darwin
import CryptoKit

enum DeviceMetadata {
    static let directory = ".kept"
    static let fileName = "storage.json"
    static let relativePath = directory + "/" + fileName

    static func isReservedPath(_ path:String) -> Bool {
        path.lowercased().split(separator:"/").contains { $0 == directory }
    }

    static func checkPath(_ path:String) throws {
        let components = path.split(separator:"/").map { String($0).lowercased() }
        guard path.hasPrefix("/"), !components.isEmpty,
              !components.contains(where:{ $0 == "." || $0 == ".." || $0 == directory || ScannerEngine.forbidden.contains(($0 as NSString).pathExtension) }),
              !path.contains("\0")
        else { throw CatalogError("请选择独立的资产根目录，避开系统根目录、照片图库包和管理目录。") }
    }
}

// One replaceable document per registered root. A single commit keeps the
// identity, index and sync state together even if the device is disconnected.
struct DeviceDocument:Codable {
    struct Record:Codable {
        let path:String
        let bytes:Int64
        let sha256:String?
        let primary:String?
        let markedDeleted:Bool?
    }
    struct Annual:Codable {
        let year:Int
        let status:String
        let lastTransfer:Date?
        let lastEvidence:Date?
        let reportedFiles:Int?
        let reportedBytes:Int64?
        let listing:[Inventory.Entry]?
        let listingFolder:String?
    }
    struct Directory:Codable {
        let locationId:String
        let name:String
        let directory:String?
        let policy:StorageGroup
        let uploadLayout:UploadLayout?
        let lastInventory:Date?
        let lastFullScan:Date?
        let files:[Record]
        let annualSync:[Annual]
    }
    struct Library:Codable {
        let libraryId:UUID
        let name:String
        let kind:LibraryKind
        let catalogRevision:Int
        let locations:[Directory]
        let projectBackup:ProjectBackup?
    }
    private static let currentFormat = "kept-storage-1"
    let format:String
    let workspaceId:UUID
    let storageId:UUID
    let volumeId:String?
    let name:String
    let medium:Medium
    let createdAt:Date
    let writtenAt:Date
    let revision:Int
    let libraries:[Library]

    init(catalog:Catalog,device:StorageDevice) throws {
        guard device.medium != .phone, catalog.device(device.id) != nil else {
            throw CatalogError("请先登记可管理的介质。")
        }
        try catalog.validate()
        format = Self.currentFormat
        workspaceId = catalog.workspaceID
        storageId = device.id
        volumeId = device.volumeID
        name = device.name
        medium = device.medium
        createdAt = device.created
        writtenAt = Date()
        revision = (device.lastRevision ?? 0) + 1
        var results = [Library]()
        for lib in catalog.libraries {
            let linked = lib.sources.filter { $0.deviceID == device.id }
            if linked.isEmpty { continue }
            var entries = [Directory]()
            var view = catalog
            try view.selectLibrary(lib.id)
            let assets = view.photoLibrary && (!view.projects.isEmpty || linked.contains(where:{ $0.annualChecks != nil })) ? view.assets() : []
            for raw in linked {
                let s = raw.catalogView
                guard s.medium != .phone, let policy = view.group(s.groupID) else { throw CatalogError("无效的介质位置。") }
                let relative:String?
                if s.path.isEmpty || device.root.isEmpty { relative = nil }
                else {
                    guard s.path == device.root || s.path.hasPrefix(device.root+"/") else {
                        throw CatalogError("已登记位置不在该介质根目录内。")
                    }
                    relative = s.path == device.root ? "." : String(s.path.dropFirst(device.root.count+1))
                }
                let files:[Record]
                if let list = s.inventory {
                    files = list.files.map { .init(path:$0.path,bytes:$0.size,sha256:$0.sha256,primary:nil,markedDeleted:nil) }
                } else {
                    files = s.copies.flatMap { copy in
                        copy.files.map { .init(path:$0.file,bytes:$0.size,sha256:catalog.demo ? nil : $0.hash,primary:copy.primary,markedDeleted:lib.deleted[copy.id] != nil) }
                    }
                }
                let annual:[Annual] = (s.annualChecks ?? [:]).sorted { $0.key < $1.key }.map { year,run in
                    let plan = ManualPlan(source:s,group:policy,year:year,now:Calendar(identifier:.gregorian).component(.year,from:Date()),all:assets,rule:view.archiveRule(s))
                    return Annual(year:year,status:plan.status,lastTransfer:run.transferred,lastEvidence:run.currentReceipt?.date,
                                  reportedFiles:run.totals?.count,reportedBytes:run.totals?.bytes,listing:run.currentReceipt?.files,
                                  listingFolder:run.currentReceipt == nil ? nil : run.receiptFolder)
                }
                entries.append(.init(locationId:s.id,name:s.name,directory:relative,policy:policy,uploadLayout:view.photoLibrary ? view.archiveRule(s).template : nil,
                                     lastInventory:s.inventory?.date,lastFullScan:s.copies.isEmpty ? nil : s.scanned,
                                     files:files,annualSync:annual))
            }
            let links = view.photoLibrary ? try ProjectBackup(catalog:view,device:device.id,assets:assets) : nil
            results.append(.init(libraryId:lib.id,name:lib.name,kind:lib.kind,catalogRevision:lib.revision,
                                 locations:entries,projectBackup:links))
        }
        libraries = results
    }
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.prettyPrinted,.withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
    static func decode(_ data:Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let doc = try? decoder.decode(Self.self,from:data), doc.format == currentFormat,
              doc.revision > 0, doc.revision < Int.max, doc.medium != .phone else {
            throw CatalogError("无法识别 Kept 介质文件，请检查文件格式和内容。")
        }
        var seen = Set<UUID>()
        for library in doc.libraries {
            guard seen.insert(library.libraryId).inserted, library.projectBackup == nil || library.kind == .photos else {
                throw CatalogError("介质中的资产库记录不匹配。")
            }
            try library.projectBackup?.validate(workspace:doc.workspaceId,library:library.libraryId,
                                                storage:doc.storageId,revision:library.catalogRevision)
        }
        return doc
    }
}

extension DeviceMetadata {
    static func digest(_ data:Data) -> String {
        Data(SHA256.hash(data:data)).base64EncodedString()
    }
    static func volume(_ path:String,medium:Medium) throws -> String? {
        guard medium == .mac || medium == .disk else { return nil }
        return try URL(fileURLWithPath:path,isDirectory:true).resourceValues(forKeys:[.volumeUUIDStringKey]).volumeUUIDString
    }
    static func rootDescriptor(_ path:String) throws -> Int32 {
        try checkPath(path)
        let url = URL(fileURLWithPath:path,isDirectory:true)
        guard url.resolvingSymlinksInPath().standardizedFileURL.path == path else {
            throw CatalogError("介质根目录已变化或为符号链接，请重新选择。")
        }
        let fd = Darwin.open(path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw CatalogError("介质离线或根目录不可读。") }
        return fd
    }
    private static func contents(_ folder:Int32) throws -> Data? {
        let fd = openat(folder,fileName,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw CatalogError("无法安全读取 storage.json。") }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? handle.close() }
        var attrs = stat()
        guard fstat(fd,&attrs) == 0, (attrs.st_mode & S_IFMT) == S_IFREG, attrs.st_nlink == 1,
              attrs.st_size > 0, attrs.st_size <= 512*1024*1024, let data = try handle.readToEnd(),
              data.count == attrs.st_size else { throw CatalogError("无效的管理文件，保留原记录。") }
        return data
    }
    static func read(root:String) throws -> Data? {
        let fd = try rootDescriptor(root)
        defer { close(fd) }
        let folder = openat(fd,directory,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if folder < 0 && errno == ENOENT { return nil }
        guard folder >= 0 else { throw CatalogError("无法安全打开 \(directory)，请检查目录权限和符号链接。") }
        defer { close(folder) }
        return try contents(folder)
    }
    static func verify(_ data:Data,device:StorageDevice,workspace:UUID) throws -> DeviceDocument {
        let doc = try DeviceDocument.decode(data)
        guard doc.storageId == device.id, doc.workspaceId == workspace, doc.medium == device.medium else {
            throw CatalogError("介质身份或所属工作区不匹配，请确认是否选错磁盘。原记录未改动。")
        }
        return doc
    }
    // Only call from a user-initiated operation on this path.
    static func requireIdentity(for path:String,catalog:Catalog) throws {
        guard !catalog.demo, !path.isEmpty else { return }
        try catalog.checkDisk(at:path)
        guard let device = catalog.devices.first(where:{
            !$0.root.isEmpty && DirectoryIdentity.contains($0.root,path)
        }) else { return }
        if let expected = device.volumeID {
            guard try volume(device.root,medium:device.medium) == expected else {
                throw CatalogError("磁盘卷标识变化，请先核对介质。")
            }
        }
        guard let expected = device.savedDigest else { return }
        guard let data = try read(root:device.root) else { throw CatalogError("缺少介质身份文件，已停止访问。") }
        guard digest(data) == expected else { throw CatalogError("介质身份或版本有变化，请到「资产库与介质」读取身份后核对。") }
        _ = try verify(data,device:device,workspace:catalog.workspaceID)
    }
    static func simulateWrite(_ id:UUID,catalog:Catalog) throws -> StorageDevice {
        guard catalog.demo, var device = catalog.device(id) else { throw CatalogError("未找到模拟介质。") }
        let data = try DeviceDocument(catalog:catalog,device:device).encoded()
        let readback = try verify(data,device:device,workspace:catalog.workspaceID)
        device.simulatedMetadata = data
        device.lastWrite = readback.writtenAt
        device.lastRevision = readback.revision
        device.syncProjects = true
        device.savedDigest = digest(data)
        return device
    }

    static func write(_ id:UUID,catalog:Catalog) throws -> StorageDevice {
        guard var device = catalog.device(id), !catalog.demo, !device.root.isEmpty else { throw CatalogError("请先登记根目录。") }
        let document = try DeviceDocument(catalog:catalog,device:device)
        let data = try document.encoded()
        guard data.count <= 512*1024*1024 else { throw CatalogError("介质清单超过 512 MB，未写入。") }
        let fd = try rootDescriptor(device.root)
        defer { close(fd) }
        let uid = try volume(device.root,medium:device.medium)
        guard device.volumeID == nil || device.volumeID == uid else { throw CatalogError("磁盘卷标识变化，可能是克隆盘，已停止写入。") }
        device.volumeID = uid
        var checked = catalog
        guard let i = checked.devices.firstIndex(where:{ $0.id == id }) else { throw CatalogError("找不到介质。") }
        checked.devices[i] = device
        try checked.validate()
        if device.savedDigest == nil && mkdirat(fd,directory,0o700) != 0 && errno != EEXIST {
            throw CatalogError("无法创建介质管理目录。")
        }
        let folder = openat(fd,directory,O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard folder >= 0 else { throw CatalogError("管理目录丢失、为符号链接或不可访问，已停止写入。") }
        defer { close(folder) }
        if let existing = try contents(folder) {
            _ = try verify(existing,device:device,workspace:catalog.workspaceID)
            guard digest(existing) == device.savedDigest else {
                throw CatalogError("磁盘记录与本机上次写入不一致，请先核对身份和版本，未覆盖。")
            }
        } else if device.savedDigest != nil {
            throw CatalogError("找不到原介质记录，未在空目录重建。")
        }
        let temp = ".new-"+UUID().uuidString
        let raw = openat(folder,temp,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,0o600)
        guard raw >= 0 else { throw CatalogError("无法写入临时管理文件。") }
        defer { unlinkat(folder,temp,0) }
        let output = FileHandle(fileDescriptor:raw,closeOnDealloc:true)
        try output.write(contentsOf:data)
        try output.synchronize()
        try output.close()
        guard try contents(folder).map(digest) == device.savedDigest else { throw CatalogError("介质记录已变化，请重新核对。") }
        let flags = device.savedDigest == nil ? UInt32(RENAME_EXCL) : 0
        guard renameatx_np(folder,temp,folder,fileName,flags) == 0 else {
            throw CatalogError("介质不支持安全替换或目录发生变化。请改用导出。")
        }
        guard try read(root:device.root) == data else { throw CatalogError("写入后回读不符，请核对介质。") }
        device.lastWrite = document.writtenAt
        device.lastRevision = document.revision
        device.syncProjects = true
        device.savedDigest = digest(data)
        return device
    }
}
