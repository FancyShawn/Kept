import Foundation
import Darwin

// A workspace owns the locations. Keep just their stable IDs in the policy so
// remounts and renamed folders don't leave independent copies of their paths.
struct HotSettings:Codable,Equatable {
    var macID:String
    var diskIDs:[String] = []
    var recentMonths = 6
    var reserveBytes:Int64 = 50_000_000_000
    var memberIDs:[String] { [macID]+diskIDs }
}

extension PreviewMounts {
    // An old local path may now contain a link to a sleeping NAS. Inspect
    // each component without following links before requesting volume data.
    func localWorkDirectory(_ path:String) -> Bool {
        let physical = path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private"+path : path
        guard allows(path), allows(physical) else { return false }
        var prefix = "", info = stat()
        for part in physical.split(separator:"/") {
            prefix += "/"+part
            guard lstat(prefix,&info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  info.st_flags & UInt32(SF_DATALESS) == 0 else { return false }
        }
        return true
    }
}

struct StorageCapacity {
    let total:Int64
    let free:Int64
    init(sampleMac:Bool) {
        total = sampleMac ? 512_000_000_000 : 2_000_000_000_000
        free = sampleMac ? 128_000_000_000 : 850_000_000_000
    }
    init?(_ root:URL) {
        guard let v = try? root.resourceValues(forKeys:[.volumeAvailableCapacityKey,.volumeTotalCapacityKey]),
              let total = v.volumeTotalCapacity, total > 0, let free = v.volumeAvailableCapacity else { return nil }
        self.total = Int64(total)
        self.free = Int64(free)
    }
}

extension Catalog {
    var hotGroup:StorageGroup? {
        let groups = importGroups.filter { $0.tier == .hot && ($0.scope == .recent || $0.scope == .all) }
        if let id = current.hotStorage?.macID,
           let mac = sources.first(where:{ $0.id == id && $0.managedLocation == .app }),
           let group = groups.first(where:{ $0.id == mac.groupID }) { return group }
        return groups.first { $0.id == .local } ?? groups.first
    }

    // This lookup is used on every view refresh. It must never touch a volume.
    func hotCandidate(_ source:Source,medium:Medium) -> Bool {
        guard source.backupFolder != true, source.inPlace != true, !source.isApplePhotos, !source.path.isEmpty, !source.remote, source.inventory?.aliScope == nil,
              let group = group(source.groupID), importGroups.contains(where:{ $0.id == group.id }),
              group.scope != .phone, group.tier == .hot || group.tier == .other,
              !DeviceMetadata.isReservedPath(source.path) else { return false }
        if let device = enclosingDevice(source), device.medium != medium && device.medium != .folder { return false }
        let external = MountedDisk.root(of:source.path) != nil
        return medium == .mac ? !external && source.medium != .disk && source.diskUUID == nil : external
    }

    // Shared configuration for presentation and planning. Only hotSettings authorizes real storage.
    var storagePreferences:HotSettings? {
        guard demo else { return hotSettings }
        guard photoLibrary, let local = group(.local) ?? hotGroup,
              let mac = sources.first(where:{ $0.groupID == local.id && !$0.isApplePhotos && $0.medium == .mac }) else { return nil }
        let disks = sources.filter { $0.groupID == local.id && !$0.isApplePhotos && $0.medium == .disk }
        let saved = current.hotStorage
        let ids = disks.map(\.id)
        return HotSettings(macID:mac.id,diskIDs:saved?.diskIDs.filter { ids.contains($0) } ?? ids,
                           recentMonths:saved?.recentMonths == 12 ? 12 : 6,
                           reserveBytes:max(0,saved?.reserveBytes ?? 50_000_000_000))
    }

    var hotSettings:HotSettings? {
        guard photoLibrary, !demo, var settings = current.hotStorage,
              [6,12].contains(settings.recentMonths), settings.reserveBytes >= 0,
              let mac = sources.first(where:{ $0.id == settings.macID }),
              mac.managedLocation == .app, hotCandidate(mac,medium:.mac), acceptsImport(mac) else { return nil }
        var seen = Set([mac.id])
        settings.diskIDs = settings.diskIDs.filter { id in
            guard seen.insert(id).inserted, let disk = sources.first(where:{ $0.id == id }) else { return false }
            return disk.managedLocation == .package && hotCandidate(disk,medium:.disk) && disk.medium == .disk && diskID(disk) != nil
        }
        return settings
    }
}

extension Model {
    func toggleSampleConnection(_ source:Source) {
        guard demo, !busy, !importWorking,
              let index = cat.sources.firstIndex(where:{ $0.id == source.id }) else { return }
        var next = cat
        next.sources[index].connected.toggle()
        perform { try commit(next); if next.sources[index].connected { scheduleBackups(\.onMount) } }
    }

    var usesPreviousMacLocation:Bool {
        guard !demo, let id = cat.current.hotStorage?.macID else { return false }
        return !cat.sources.contains { $0.id == id && $0.isAppOriginals(in:store.root) }
    }
    var hotSetupRequired:Bool { !demo && cat.isMainLibrary && (cat.hotSettings == nil || usesPreviousMacLocation) }

    var availableHotDisks:[MountedDisk] {
        if demo {
            return cat.sources.filter { $0.medium == .disk && !$0.isApplePhotos && $0.connected && $0.groupID == cat.hotGroup?.id }
                .map { MountedDisk(root:$0.name,uuid:$0.id) }
        }
        let mounts = PreviewMounts()
        return disks.filter { disk in
            guard let id = disk.uuid, !id.isEmpty,
                  MountedDisk.match(disk.root,expected:id,in:disks) == .matched,
                  mounts.localWorkDirectory(disk.root) else { return false }
            return (try? LocalImport.medium(at:disk.root)) == .disk
        }
    }

    func saveManagedStorage(keeping:[Source],adding:[MountedDisk],recentMonths:Int,reserveBytes:Int64,years:Int,scope:Scope? = nil) throws {
        guard cat.isMainLibrary, !busy, !importWorking, [6,12].contains(recentMonths),
              reserveBytes >= 0, (1...100).contains(years),
              scope == nil || scope == .recent || scope == .all else {
            throw CatalogError("请核对存储设置，等待当前任务完成。")
        }
        var next = cat
        var group = cat.hotGroup ?? StorageGroup(name:StorageGroup.dailyTitle,scope:.recent,medium:.mac)
        group.scope = scope ?? group.scope
        group.years = years
        if let index = next.groups.firstIndex(where:{ $0.id == group.id }) {
            next.groups[index] = group
        } else {
            var suffix = 2
            while next.groups.contains(where:{ $0.name == group.name }) {
                group.name = StorageGroup.dailyTitle+" \(suffix)"
                suffix += 1
            }
            next.groups.insert(group,at:0)
        }
        if demo {
            guard let current = cat.storagePreferences, keeping.allSatisfy({ current.diskIDs.contains($0.id) }),
                  adding.allSatisfy({ availableHotDisks.contains($0) }) else { throw CatalogError("模拟位置已变化，请重新选择。") }
            let ids = keeping.map(\.id) + adding.compactMap(\.uuid)
            guard Set(ids).count == ids.count else { throw CatalogError("每块硬盘只能添加一次。") }
            next.libraries[next.activeIndex].hotStorage = HotSettings(macID:current.macID,diskIDs:ids,recentMonths:recentMonths,reserveBytes:reserveBytes)
            try commit(next)
            expandedGroups.insert(group.id)
            return
        }
        var mac = cat.sources.first { $0.isAppOriginals(in:store.root) }
            ?? Source(name:"Mac 本机",groupID:group.id,path:store.originals.path,connected:false,medium:.mac,managedLocation:.app)
        mac.groupID = group.id
        try validateDirectory(mac)
        if let i = next.sources.firstIndex(where:{ $0.id == mac.id }) { next.sources[i] = mac }
        else { next.sources.append(mac) }

        var ids = [String]()
        var volumes = Set<String>()
        var pending = [ManagedVolume]()
        let mounted = keeping.isEmpty ? [] : MountedDisk.list()
        for draft in keeping {
            guard cat.current.hotStorage?.diskIDs.contains(draft.id) == true,
                  let i = next.sources.firstIndex(where:{ $0.id == draft.id && $0.managedLocation == .package }),
                  let id = next.sources[i].diskUUID, volumes.insert(id).inserted else {
                throw CatalogError("硬盘记录已变化，请重新打开存储设置。")
            }
            // Preferences remain editable offline. A renamed mount is rebound
            // only after the same package and physical volume are verified.
            if case .moved = MountedDisk.match(next.sources[i].path,expected:id,in:mounted),
               let disk = mounted.first(where:{ $0.uuid == id }) {
                pending.append(try ManagedVolume(disk))
            } else {
                next.sources[i].groupID = group.id
                ids.append(draft.id)
            }
        }
        for disk in adding {
            let volume = try ManagedVolume(disk)
            guard volumes.insert(volume.uuid).inserted else { throw CatalogError("每块硬盘只能添加一次。") }
            pending.append(volume)
        }
        try store.prepareOriginals()
        for volume in pending {
            let known = cat.sources.first { $0.diskUUID == volume.uuid && $0.managedLocation == .package }
            var proposal = known ?? Source(name:"移动硬盘",groupID:group.id,medium:.disk,diskUUID:volume.uuid,managedLocation:.package)
            proposal.path = volume.path
            try validateDirectory(proposal)
            let source = try volume.attach(to:&next,group:group.id)
            ids.append(source.id)
        }
        let settings = HotSettings(macID:mac.id,diskIDs:ids,recentMonths:recentMonths,reserveBytes:reserveBytes)
        next.libraries[next.activeIndex].hotStorage = settings
        guard next.hotSettings == settings else { throw CatalogError("原件位置已变化，请重新选择。") }
        try commit(next)
        expandedGroups.insert(group.id)
    }
}
