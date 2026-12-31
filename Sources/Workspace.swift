import Foundation

enum LibraryKind:String,Codable,CaseIterable {
    case photos = "照片与视频", files = "普通文件"
    var symbol:String { self == .photos ? "photo.on.rectangle.angled" : "folder" }
}

struct AssetLibrary:Identifiable,Codable {
    var id = UUID()
    var name:String
    var kind:LibraryKind
    var sources = [Source]()
    var favorites = Set<String>()
    var unstarredApplePhotos:Set<String>?
    var migratedPhotoDays:[String:String]?
    var deleted = [String: Date]()
    var groups = StorageGroup.defaults
    var originInfo = [String:OriginInfo]()
    var phoneHistory = Set<String>()
    var releasedMedia = [String:Set<String>]()
    var revision = 1
    var lastWithdrawal:WithdrawnDirectory?
    var mediaProjects:[MediaProject]?
    var projectOrigin:ProjectOrigin?
    var clearedFavorites:Set<String>?
    var clearedCategories:Set<String>?
    var clearedDates:Set<String>?
    var pendingFolders:[String:Set<String>]?
    var restoredRevisions:[String:Int]?
    var removedProjectIDs:Set<UUID>?
    var annualArchiveIDs:Set<String>?
    var yearOverrides:[String:Int]?
    var captureEdits:[String:CaptureStamp]?
    var lastCaptureEdit:[String:CaptureBefore]?
    var versionDecisions:[VersionDecision]?
    var imageCategories:[String:ImageCategory]?
    var removedSamples:Set<String>?
    var cleanupDemoSeeded:Bool?
    // Keys are cleanup topics. Values are asset IDs, never OCR text or paths.
    var ignoredCleanup:[String:Set<String>]?
    var deletedHashes:DeletionIndex?
    var pendingCleanup:[String:CleanupItem]?
    // Read once when opening a catalog written before compact deletion IDs.
    var purgeHistory:[String:PurgeRecord]?
    var hotStorage:HotSettings?

    init(_ name:String,kind:LibraryKind,sources:[Source] = []) {
        self.name = name
        self.kind = kind
        self.sources = sources
        if kind == .files {
            groups = [StorageGroup(id:.local,name:"本地目录",scope:.all,requireXMP:false,medium:.mac)]
        }
        let used = Set(sources.map(\.groupID))
        groups += StorageGroup.legacyBackups(for:kind).filter { used.contains($0.id) }
    }

    mutating func removeUnusedBackupDefaults() {
        // Preserve edited rules, disconnected sources, pending bindings and undo.
        var used = Set(sources.map(\.groupID))
        if let undo = lastWithdrawal { used.insert(undo.source.groupID) }
        let legacy = StorageGroup.legacyBackups(for:kind)
        let kept = groups.filter { used.contains($0.id) || !legacy.contains($0) }
        if !kept.isEmpty { groups = kept }
    }
}

struct StorageDevice:Identifiable,Codable {
    var id = UUID()
    var name:String
    var medium:Medium
    var root = ""
    var created = Date()
    var volumeID:String?
    var lastWrite:Date?
    var savedDigest:String?
    var simulatedMetadata:Data?
    var syncProjects:Bool?
    var lastRevision:Int?
}

extension Catalog {
    // The first library is the permanent main album, even after a rename.
    var mainLibrary:AssetLibrary { libraries[0] }
    var isMainLibrary:Bool { current.id == mainLibrary.id }
    var current:AssetLibrary { libraries[activeIndex] }
    var photoLibrary:Bool { current.kind == .photos }
    var allSources:[Source] { libraries.flatMap(\.sources) }
    var sources:[Source] {
        get { current.sources }
        _modify { yield &libraries[activeIndex].sources }
    }
    var groups:[StorageGroup] {
        get { current.groups }
        _modify { yield &libraries[activeIndex].groups }
    }
    var deleted:[String:Date] {
        get { current.deleted }
        _modify { yield &libraries[activeIndex].deleted }
    }
    var favorites:Set<String> {
        get { current.favorites }
        _modify { yield &libraries[activeIndex].favorites }
    }
    var releasedMedia:[String:Set<String>] {
        get { current.releasedMedia }
        _modify { yield &libraries[activeIndex].releasedMedia }
    }
    var originInfo:[String:OriginInfo] {
        get { current.originInfo }
        _modify { yield &libraries[activeIndex].originInfo }
    }
    var phoneHistory:Set<String> {
        get { current.phoneHistory }
        _modify { yield &libraries[activeIndex].phoneHistory }
    }
    mutating func selectLibrary(_ id:UUID) throws {
        guard let index = libraries.firstIndex(where:{ $0.id == id }) else { throw CatalogError("找不到该资产库。") }
        activeIndex = index
    }
    mutating func resetConnections() {
        for i in libraries.indices {
            for j in libraries[i].sources.indices { libraries[i].sources[j].connected = false }
        }
    }
    func device(_ id:UUID?) -> StorageDevice? { devices.first { $0.id == id } }
    func links(_ id:UUID) -> [(AssetLibrary,Source)] {
        libraries.flatMap { lib in lib.sources.filter { $0.deviceID == id }.map { (lib,$0) } }
    }
    static func validateName(_ name:String) -> Bool {
        !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name.count <= 80 &&
        name.rangeOfCharacter(from:.controlCharacters) == nil && !name.contains("/")
    }
    func validateWorkspace() throws {
        guard libraries.indices.contains(activeIndex), libraries.first?.kind == .photos,
              Set(libraries.map(\.id)).count == libraries.count,
              Set(libraries.map { $0.name.lowercased() }).count == libraries.count,
              libraries.allSatisfy({ Self.validateName($0.name) && $0.revision > 0 && $0.revision < Int.max })
        else { throw CatalogError("请保留主相册，资产库名称不能为空、包含斜线或重复。") }
        guard Set(devices.map(\.id)).count == devices.count,
              Set(devices.map { $0.name.lowercased() }).count == devices.count,
              devices.allSatisfy({ Self.validateName($0.name) && $0.medium != .phone && ($0.lastRevision ?? 0) >= 0 && ($0.lastRevision ?? 0) < Int.max })
        else { throw CatalogError("介质名称或身份重复，手机自动备份不能单独写入管理信息。") }
        for (index,device) in devices.enumerated() where !device.root.isEmpty {
            try DeviceMetadata.checkPath(device.root)
            guard !devices.prefix(index).contains(where:{ other in
                (!other.root.isEmpty && DirectoryIdentity.overlaps(other.root,device.root)) ||
                (other.volumeID != nil && other.volumeID == device.volumeID)
            }) else { throw CatalogError("该目录或卷已有介质身份，请复用登记的介质。") }
            for s in allSources where !s.path.isEmpty {
                guard !DirectoryIdentity.contains(s.path,device.root) || (s.path == device.root && s.medium != .phone) else {
                    throw CatalogError("介质根目录不能位于素材子目录、其他位置或手机自动备份内。")
                }
                if DirectoryIdentity.contains(device.root,s.path), let id = s.deviceID, id != device.id {
                    throw CatalogError("根目录内的位置已属于其他介质。")
                }
            }
        }
        guard Set(allSources.map(\.id)).count == allSources.count else { throw CatalogError("检测到重复的位置标识。") }
        for (index,lib) in libraries.enumerated() {
            var one = self
            one.activeIndex = index
            try one.validateLibrary()
            for source in lib.sources {
                if source.managedLocation == .package {
                    guard index == 0, source.medium == .disk, let device = device(source.deviceID),
                          source.diskUUID != nil, device.volumeID == source.diskUUID, device.medium == .disk,
                          source.path == device.root, source.path.hasSuffix("/"+ManagedLocation.packageName) else {
                        throw CatalogError("在册图库与硬盘身份不符。")
                    }
                } else if source.managedLocation == .app {
                    guard index == 0, source.medium == .mac, source.deviceID == nil, source.diskUUID == nil,
                          source.path.hasSuffix("/Originals") else { throw CatalogError("Mac 原件库记录不完整。") }
                }
                if lib.kind == .files {
                    guard source.copies.isEmpty, source.previousCopies == nil, source.annualChecks == nil else { throw CatalogError("文件库不能包含照片索引。") }
                } else if source.inventory?.ordinaryFiles == true { throw CatalogError("普通文件清单不能计入相册。") }
                if !source.path.isEmpty && !demo {
                    guard !DeviceMetadata.isReservedPath(source.path) else { throw CatalogError("请选择管理目录以外的位置。") }
                    guard !libraries.prefix(index).contains(where:{ other in
                        other.sources.contains { !$0.path.isEmpty && DirectoryIdentity.overlaps($0.path,source.path) }
                    }) else { throw CatalogError("资产库之间请使用互不包含的独立目录。") }
                }
                if let id = source.deviceID {
                    guard let device = device(id), source.medium != .phone,
                          device.root.isEmpty || source.path.isEmpty || DirectoryIdentity.contains(device.root,source.path)
                    else { throw CatalogError("位置与介质根目录不匹配，或正在尝试关联手机自动备份。") }
                }
            }
        }
    }

    mutating func addSampleDevices() {
        guard demo, devices.isEmpty else { return }
        for i in sources.indices {
            let s = sources[i]
            guard let kind = s.medium, kind != .phone else { continue }
            let valid = Self.validateName(s.name) && !devices.contains { $0.name.lowercased() == s.name.lowercased() }
            let device = StorageDevice(name:valid ? s.name : "示例介质 "+UUID().uuidString.prefix(8),medium:kind)
            devices.append(device)
            sources[i].deviceID = device.id
        }
    }
}

extension Catalog {
    mutating func configure(_ draft:StorageDevice,locations:Set<String>) throws {
        var value = self
        if let index = devices.firstIndex(where:{ $0.id == draft.id }) {
            let old = devices[index]
            guard old.savedDigest == nil || (old.root == draft.root && old.medium == draft.medium) else {
                throw CatalogError("请用「重新定位」核对原介质身份，不能直接改写已登记根目录。")
            }
            value.devices[index] = draft
        } else { value.devices.append(draft) }
        guard locations.isSubset(of:Set(allSources.map(\.id))) else { throw CatalogError("位置已变化，请重新选择。") }
        for i in libraries.indices {
            var changed = false
            for j in libraries[i].sources.indices {
                let s = libraries[i].sources[j]
                if locations.contains(s.id) {
                    guard s.deviceID == nil || s.deviceID == draft.id else { throw CatalogError("请先从原介质解除此位置的关联。") }
                    value.libraries[i].sources[j].deviceID = draft.id
                    changed = changed || s.deviceID == nil
                } else if s.deviceID == draft.id {
                    value.libraries[i].sources[j].deviceID = nil
                    changed = true
                }
            }
            if changed { value.libraries[i].revision += 1 }
        }
        try value.validateBackupChanges(from:self)
        try value.validate()
        self = value
    }
    mutating func relocate(_ id:UUID,to path:String) throws {
        guard !demo, let i = devices.firstIndex(where:{ $0.id == id }), let saved = devices[i].savedDigest,
              !devices[i].root.isEmpty, let data = try DeviceMetadata.read(root:path) else {
            throw CatalogError("所选根目录没有可核对的原介质记录。")
        }
        let device = devices[i]
        _ = try DeviceMetadata.verify(data,device:device,workspace:workspaceID)
        let newVolume = try DeviceMetadata.volume(path,medium:device.medium)
        guard DeviceMetadata.digest(data) == saved, device.volumeID == nil || device.volumeID == newVolume else {
            throw CatalogError("同一身份的卷或版本不同，可能是克隆。已保留原绑定。")
        }
        try moveLinkedPaths(i,to:path)
    }
    // No identity file has been written yet. Only the mount point may change.
    mutating func remountUnwritten(_ id:UUID,to path:String) throws {
        guard !demo, let i = devices.firstIndex(where:{$0.id == id}), devices[i].savedDigest == nil,
              let volume = devices[i].volumeID, let old = MountedDisk.root(of:devices[i].root),
              let new = MountedDisk.root(of:path), path == new+String(devices[i].root.dropFirst(old.count)),
              try DeviceMetadata.volume(path,medium:devices[i].medium) == volume else {
            throw CatalogError("缺少可核对的卷标识，请到「资产库与介质」检查绑定。")
        }
        try moveLinkedPaths(i,to:path)
    }
    private mutating func moveLinkedPaths(_ i:Int,to path:String) throws {
        let device = devices[i]
        var value = self
        value.devices[i].root = path
        for x in libraries.indices {
            for y in libraries[x].sources.indices {
                let s = libraries[x].sources[y]
                guard s.deviceID == device.id, !s.path.isEmpty else { continue }
                guard s.path == device.root || s.path.hasPrefix(device.root+"/") else { throw CatalogError("原目录结构不一致。") }
                value.libraries[x].sources[y].path = path+String(s.path.dropFirst(device.root.count))
                value.libraries[x].sources[y].connected = false
            }
        }
        try value.validateBackupChanges(from:self)
        try value.validate()
        self = value
    }
}
