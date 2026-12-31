import Foundation

// Only the UUID is persisted. The suffix of the original /Volumes/<name>
// path is the directory relative to the volume, including an empty suffix.
struct MountedDisk:Equatable {
    let root:String
    let uuid:String?
    var name:String { (root as NSString).lastPathComponent }

    static func root(of path:String) -> String? {
        guard path.hasPrefix("/Volumes/"), let part = path.dropFirst(9).split(separator:"/").first else { return nil }
        return "/Volumes/"+part
    }
    static func list(_ mounts:PreviewMounts = PreviewMounts(),
                     identifier:(String)->String? = { try? DeviceMetadata.volume($0,medium:.disk) }) -> [Self] {
        mounts.entries.compactMap { entry in
            guard entry.local, root(of:entry.root) == entry.root, mounts.allows(entry.root) else { return nil }
            let id = identifier(entry.root)
            return Self(root:entry.root,uuid:id?.isEmpty == false ? id : nil)
        }
    }
    enum Match:Equatable {
        case offline, unknown, unavailable, wrong, ambiguous, matched, moved(String)
        var label:String {
            switch self {
            case .offline: return "硬盘离线"
            case .unknown: return "待确认硬盘"
            case .unavailable: return "无卷标识"
            case .wrong: return "硬盘不符"
            case .ambiguous: return "标识重复"
            case .matched: return "硬盘已接入"
            case .moved: return "路径已变"
            }
        }
    }
    static func match(_ path:String,expected:String?,in disks:[Self]) -> Match {
        guard let old = root(of:path) else { return .offline }
        let here = disks.first { $0.root == old }
        guard let expected else {
            guard let here else { return .offline }
            return here.uuid == nil ? .unavailable : .unknown
        }
        let found = disks.filter { $0.uuid == expected }
        guard found.count <= 1 else { return .ambiguous }
        guard let disk = found.first else { return here == nil ? .offline : .wrong }
        return disk.root == old ? .matched : .moved(disk.root+String(path.dropFirst(old.count)))
    }
}

extension Source {
    // Compare only recorded identities. A disconnected drive must not be
    // mounted or probed while editing a rule or calculating coverage.
    func sharesBackupStorage(with other:Source) -> Bool {
        if let deviceID, deviceID == other.deviceID { return true }
        if let diskUUID, diskUUID.lowercased() == other.diskUUID?.lowercased() { return true }
        if let account = inventory?.aliScope?.account, account == other.inventory?.aliScope?.account { return true }
        guard !path.isEmpty, !other.path.isEmpty else { return false }
        if DirectoryIdentity.overlaps(path,other.path) { return true }
        if let root = MountedDisk.root(of:path), let second = MountedDisk.root(of:other.path) {
            return root.lowercased() == second.lowercased()
        }
        return false
    }
    mutating func captureDisk() {
        guard !remote, let root = MountedDisk.root(of:path) else { return }
        let mounts = PreviewMounts()
        if mounts.entries.contains(where:{ $0.root == root && !$0.local }) { medium = .network; return }
        guard mounts.allows(path), let disk = MountedDisk.list(mounts).first(where:{ $0.root == root }) else { return }
        medium = .disk
        diskUUID = disk.uuid
    }
    func requireDisk() throws {
        guard let diskUUID else { return }
        let mounts = PreviewMounts()
        guard mounts.allows(path), MountedDisk.match(path,expected:diskUUID,in:MountedDisk.list(mounts)) == .matched else {
            throw CatalogError("无法确认原硬盘。请在「存储管理」核对硬盘与路径。")
        }
    }
}
extension Catalog {
    func enclosingDevice(_ source:Source) -> StorageDevice? {
        device(source.deviceID) ?? devices.first { DirectoryIdentity.contains($0.root,source.path) }
    }
    func diskID(_ source:Source) -> String? {
        source.diskUUID ?? enclosingDevice(source)?.volumeID
    }
    func sameDiskOverlap(_ a:Source,_ b:Source) -> Bool {
        guard let root = MountedDisk.root(of:a.path), let other = MountedDisk.root(of:b.path),
              let id = diskID(a), id == diskID(b) else { return false }
        return DirectoryIdentity.overlaps(a.path,root+String(b.path.dropFirst(other.count)))
    }
    func diskMatch(_ source:Source,in disks:[MountedDisk]) -> MountedDisk.Match? {
        guard !demo, !source.remote, MountedDisk.root(of:source.path) != nil else { return nil }
        if let stored = source.diskUUID, let registered = enclosingDevice(source)?.volumeID, registered != stored { return .wrong }
        return MountedDisk.match(source.path,expected:diskID(source),in:disks)
    }
    func canPreviewDisk(_ source:Source,mounts:PreviewMounts) -> Bool {
        guard MountedDisk.root(of:source.path) != nil else { return source.diskUUID == nil }
        return mounts.allows(source.path) && diskMatch(source,in:MountedDisk.list(mounts)) == .matched
    }
    func checkDisk(at path:String) throws {
        guard MountedDisk.root(of:path) != nil,
              let s = allSources.first(where:{ (!$0.remote || $0.diskUUID != nil) && DirectoryIdentity.contains($0.path,path) }) else { return }
        if s.remote { try s.requireDisk(); return }
        let mounts = PreviewMounts()
        let state = diskMatch(s,in:MountedDisk.list(mounts))
        if state == .unavailable && diskID(s) == nil { return }
        guard mounts.allows(path), state == .matched else {
            throw CatalogError("请先在「存储管理」确认原硬盘，或核对挂载路径。未修改目录。")
        }
    }
}

struct WithdrawnDirectory:Codable {
    let workspace:UUID
    let library:UUID
    let index:Int
    var source:Source
    struct Member:Codable {
        let index:Int
        var source:Source
    }
    var additional:[Member]?
    var members:[Member] { [Member(index:index,source:source)] + (additional ?? []) }
    mutating func updateSources(_ action:(inout Source)->Void) {
        action(&source)
        if var list = additional {
            for i in list.indices { action(&list[i].source) }
            additional = list
        }
    }
}

extension Model {
    // Maintenance is limited to existing user-selected locations. Kept's
    // managed volumes have a separate lifecycle in hot storage settings.
    var existingLocations:[Source] {
        if demo { return cat.sources.filter { $0.inPlace == true } }
        return cat.sources.filter { source in
            source.backupFolder != true && !source.isManagedOriginals && !source.path.isEmpty && (!cat.photoLibrary || !source.remote)
        }
    }
    private var withdrawn:WithdrawnDirectory? { cat.current.lastWithdrawal }
    var undoDirectory:Source? {
        guard let withdrawn, !withdrawn.source.isManagedOriginals, withdrawn.workspace == cat.workspaceID, withdrawn.library == cat.current.id else { return nil }
        return withdrawn.source
    }
    func disappearingAfterWithdrawal(_ id:String) -> Set<String> {
        disappearingAfterWithdrawal(ids:[id])
    }
    func disappearingAfterWithdrawal(ids:Set<String>) -> Set<String> {
        var remaining = cat
        remaining.sources.removeAll { ids.contains($0.id) }
        let known = Set(remaining.assets().map(\.id))
        return Set(all.filter { $0.deleted == nil && !known.contains($0.id) }.map(\.id))
    }
    func withdrawDirectory(_ id:String) throws {
        guard !busy, !importWorking, let index = cat.sources.firstIndex(where:{$0.id == id}) else {
            throw CatalogError("目录正在使用或已变化，请稍后重试。")
        }
        guard !cat.sources[index].isManagedOriginals else {
            throw CatalogError("在册管理的位置请在存储设置中调整。")
        }
        var next = cat
        let removed = next.sources.remove(at:index)
        next.libraries[next.activeIndex].lastWithdrawal = WithdrawnDirectory(workspace:cat.workspaceID,library:cat.current.id,index:index,source:removed)
        try commit(next)
        previewRevision += 1
    }
    func withdrawBackup(_ group:GroupID,expected:Set<String>,library:UUID,revision:Int) throws {
        let members = cat.sources.enumerated().compactMap { i,source in
            source.groupID == group ? WithdrawnDirectory.Member(index:i,source:source) : nil
        }
        guard !busy, !importWorking, cat.photoLibrary, cat.current.id == library,
              cat.current.revision == revision, let first = members.first,
              cat.visibleBackups.contains(where:{ $0.id == group }),
              Set(members.map { $0.source.id }) == expected else {
            throw CatalogError("备份位置已变化，请重新确认。")
        }
        var next = cat
        next.sources.removeAll { expected.contains($0.id) }
        next.libraries[next.activeIndex].lastWithdrawal = WithdrawnDirectory(
            workspace:cat.workspaceID,library:library,index:first.index,source:first.source,
            additional:members.count > 1 ? Array(members.dropFirst()) : nil)
        try commit(next)
        previewRevision += 1
    }

    func restoreDirectory() throws {
        guard !busy, !importWorking, let withdrawn, let first = undoDirectory, cat.group(first.groupID) != nil else {
            throw CatalogError("原存储组或位置已变化，请在「存储管理」中核对。")
        }
        var next = cat
        for member in withdrawn.members {
            var source = member.source
            guard member.index >= 0, source.groupID == first.groupID, !source.isManagedOriginals,
                  (withdrawn.additional == nil || (source.remote && !source.isApplePhotos)),
                  !next.allSources.contains(where:{ $0.id == source.id }),
                  source.copies.allSatisfy({ !$0.files.isEmpty }) else {
                throw CatalogError("原存储组或位置已变化，无法恢复。")
            }
            if !demo {
                if !source.path.isEmpty { try validateDirectory(source) }
                source.connected = false
            }
            next.sources.insert(source,at:min(next.sources.count,member.index))
        }
        next.libraries[next.activeIndex].lastWithdrawal = nil
        try next.validate()
        try commit(next)
        previewRevision += 1
    }

    func refreshBackupMounts() {
        backupMounts = demo ? nil : PreviewMounts()
    }

    func refreshDisks(mounted path:String? = nil) {
        guard !demo else { disks = []; backupMounts = nil; return }
        let mounts = PreviewMounts()
        if let path {
            for source in cat.sources where MountedDisk.root(of:source.path) == path && grant(source)?.onMount == true {
                nasMounts.removeValue(forKey:source.id)?.cancel()
                if nasStatus[source.id] != nil { nasStatus[source.id] = nil }
            }
            scheduleBackups(\.onMount)
        }
        backupMounts = mounts
        if let path, mounts.entries.contains(where:{ $0.root == path }),
           cat.sources.contains(where:{ $0.maintainsFolders(in:cat) && DirectoryIdentity.contains(path,$0.path) }) {
            scheduleFolderRefresh()
            scheduleProjectRefresh()
        }
        if let path, !mounts.entries.contains(where:{$0.local && $0.root == path}) { return }
        disks = MountedDisk.list(mounts)
        guard let path, let disk = disks.first(where:{$0.root == path}), let uuid = disk.uuid else { return }
        let matches = cat.sources.filter { !$0.remote && cat.diskID($0) == uuid && MountedDisk.root(of:$0.path) != nil }
        guard !matches.isEmpty else {
            if disks.filter({ $0.uuid == uuid }).count > 1 {
                note("硬盘标识重复，请在「存储管理」核对")
            } else if cat.sources.contains(where:{ !$0.remote && MountedDisk.root(of:$0.path) == path }) {
                note("发现同名硬盘，请到「存储管理」核对")
            } else { offerDisk(disk) }
            return
        }
        if disks.filter({ $0.uuid == uuid }).count > 1 {
            note("硬盘标识重复，请在「存储管理」核对")
        } else {
            if matches.contains(where:{ $0.inPlace == true }) { offerDisk(disk) }
            note("已识别 \(disk.name)，可在「存储管理」查看")
        }
    }

    // Explicit confirmation for legacy records or a changed mount point only.
    func confirmDisk(_ id:String,at path:String) throws {
        guard !busy, !importWorking, !demo, let i = cat.sources.firstIndex(where:{$0.id == id}) else {
            throw CatalogError("目录正在使用或已变化。")
        }
        var source = cat.sources[i]
        guard !source.isManagedOriginals else { throw CatalogError("请在存储设置中核对这块硬盘。") }
        let mounts = PreviewMounts()
        let current = MountedDisk.list(mounts)
        let state = cat.diskMatch(source,in:current)
        guard (state == .unknown && path == source.path) || state == .moved(path),
              let disk = current.first(where:{$0.root == MountedDisk.root(of:path)}), disks.contains(disk), let uuid = disk.uuid,
              MountedDisk.match(path,expected:uuid,in:current) == .matched, mounts.allows(path) else {
            throw CatalogError("当前硬盘标识或路径无法唯一确认，请重新接入原硬盘。")
        }
        try DeviceMetadata.checkPath(path)
        let url = URL(fileURLWithPath:path,isDirectory:true)
        var dir:ObjCBool = false
        guard url.resolvingSymlinksInPath().path == path, FileManager.default.fileExists(atPath:path,isDirectory:&dir),
              dir.boolValue, try DeviceMetadata.volume(path,medium:.disk) == uuid else {
            throw CatalogError("未找到原目录，或目录已指向别处。保留原记录。")
        }
        var next = cat
        if let device = cat.enclosingDevice(source), !device.root.isEmpty, source.path != path,
           let old = MountedDisk.root(of:device.root), old != disk.root {
            let root = disk.root+String(device.root.dropFirst(old.count))
            if device.savedDigest == nil { try next.remountUnwritten(device.id,to:root) }
            else { try next.relocate(device.id,to:root) }
        }
        source.path = path
        source.medium = .disk
        source.diskUUID = uuid
        source.connected = false
        next.sources[i] = source
        for changed in next.allSources where cat.allSources.first(where:{$0.id == changed.id})?.path != changed.path {
            guard !changed.isManagedOriginals else { throw CatalogError("此操作会改变托管位置，请先在存储设置中核对硬盘。") }
            try validateDirectory(changed)
        }
        try DeviceMetadata.requireIdentity(for:path,catalog:next)
        try commit(next)
        disks = current
        previewRevision += 1
    }
}
