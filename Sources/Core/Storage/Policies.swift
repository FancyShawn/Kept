import Foundation

// Stable IDs keep group membership independent of the display name.
struct GroupID: RawRepresentable, Codable, Hashable {
    let rawValue: String
    static let local = Self(rawValue:"本地")
    static let nas = Self(rawValue:"NAS")
    static let phone = Self(rawValue:"手机备份")
    static let cloud = Self(rawValue:"云盘")
    static func fresh() -> Self { Self(rawValue:UUID().uuidString) }
}

enum Medium: String, Codable, CaseIterable {
    case mac = "Mac", disk = "移动硬盘", network = "NAS", cloud = "云盘", phone = "手机备份", folder = "文件夹"
    var icon:String {
        switch self {
        case .mac: return "display"
        case .disk: return "externaldrive"
        case .network: return "externaldrive.connected.to.line.below"
        case .cloud: return "cloud"
        case .phone: return "iphone"
        case .folder: return "folder"
        }
    }
}
enum Tier: String, Codable, CaseIterable {
    case hot = "热数据", disaster = "容灾", cold = "冷备", other = "自定义"
}
// Legacy tier names stay readable. Each group ID now identifies one backup,
// independently of the tier and the number of locations it spans.
enum BackupLayer: String, CaseIterable, Identifiable {
    case backup = "备份层", cold = "冷备层"
    var id:Self { self }
    var tier:Tier { self == .backup ? .disaster : .cold }
    func draft(_ medium:Medium) -> StorageGroup {
        StorageGroup(name:self == .backup ? "备份" : "另一份备份",tier:tier,scope:.all,requireXMP:true,medium:medium)
    }
}
enum Scope: String, Codable, CaseIterable {
    case all = "全量", recent = "近年全量", phone = "手机图库", tagged = "指定来源", optional = "仅收录"
}
struct StorageGroup: Codable, Identifiable, Equatable {
    var id = GroupID.fresh()
    var name = ""
    // An absent override keeps the existing title, including automatic location names.
    var customBackupName:String?
    var tier = Tier.hot
    var scope = Scope.all
    var years = 3
    var origins = ""
    var requireXMP = true
    var medium = Medium.folder
    var isHotWindow:Bool { tier == .hot && scope == .recent }
    var isFullArchive:Bool { (tier == .cold || tier == .disaster) && scope == .all && requireXMP }
    var tags: [String] {
        origins.components(separatedBy:CharacterSet(charactersIn:"、,，")).map {
            $0.trimmingCharacters(in:.whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }
    func summary(_ now:Int) -> String {
        switch scope {
        case .recent: return "近 \(years) 个自然年 · \(now-years+1)–\(now)"
        case .phone: return "手机图库"
        case .tagged: return tags.joined(separator:"、")
        case .optional: return "仅记录，不检查缺失"
        case .all: return "所有素材"
        }
    }
    func applies(_ asset:Asset,_ now:Int) -> Bool {
        if tier == .hot, medium == .mac, asset.appleControlled { return false }
        switch scope {
        case .all: return true
        case .recent: return asset.year == 0 || asset.dateDisputed || asset.year > now - years || asset.retainedBy != nil
        case .phone: return asset.inPhone
        case .tagged: return tags.contains(asset.origin)
        case .optional: return false
        }
    }
    static let dailyTitle = "日常存储"
    static var defaults: [Self] {
        [Self(id:.local,name:dailyTitle,tier:.hot,scope:.recent,medium:.mac)]
    }
    // Only old snapshots and the example catalog use fixed backup IDs.
    static func legacyBackups(for kind:LibraryKind) -> [Self] {
        if kind == .files {
            return [
                Self(id:.nas,name:"NAS 归档",tier:.cold,scope:.all,requireXMP:false,medium:.network),
                Self(id:.cloud,name:"云端备份",tier:.disaster,scope:.optional,requireXMP:false,medium:.cloud)
            ]
        }
        return [
            Self(id:.phone,name:"NAS 手机备份",tier:.hot,scope:.phone,requireXMP:false,medium:.phone),
            Self(id:.cloud,name:"阿里云盘",tier:.disaster,scope:.all,medium:.cloud),
            Self(id:.nas,name:"NAS 归档",tier:.cold,scope:.all,medium:.network)
        ]
    }
    static func backup(_ medium:Medium) -> Self {
        switch medium {
        case .phone: return Self(name:"手机自动备份",tier:.hot,scope:.phone,requireXMP:false,medium:.phone)
        case .cloud: return Self(name:"云盘备份",tier:.disaster,scope:.all,medium:.cloud)
        case .network: return Self(name:"NAS 归档",tier:.cold,scope:.all,medium:.network)
        default: return Self(medium:medium)
        }
    }
}
struct OriginInfo: Codable, Equatable {
    var origin = ""
    var viaPhone = false
    var enteredPhone: Bool { viaPhone || origin == "手机" }
}
extension Asset {
    func status(_ id:GroupID) -> Coverage {
        guard let group = groups.first(where:{$0.id == id}) else { return .unknown }
        let matches = locations.filter { $0.source.groupID == id && !releasedIDs.contains($0.source.id) }
        if conflict && !matches.isEmpty { return .unknown }
        if matches.contains(where:{ completeCopy($0,in:group) }) { return .full }
        if inventoryHits[id] != nil { return .listed }
        if unchecked.contains(id) { return .unknown }
        return matches.isEmpty ? .absent : .partial
    }
    private func completeCopy(_ location:Location,in group:StorageGroup) -> Bool {
        location.source.verifiedIndex && location.source.activeManual(year) == nil && location.copy.missingLivePart == nil && files.allSatisfy { file in
            (!group.requireXMP && file.ext == "XMP") || location.copy.files.contains { $0.hash == file.hash }
        }
    }
    func gaps(_ now:Int) -> [StorageGroup] {
        groups.filter { $0.applies(self,now) && status($0.id) != .full }
    }
    func needsBackup(_ now:Int) -> Bool { !gaps(now).isEmpty }
    func expired(_ now:Int) -> Bool {
        year > 0 && !dateDisputed && !appleControlled && groups.contains { $0.isHotWindow && year <= now - $0.years }
    }
    // Each backup can supply this item from any one location with every part.
    // More than one complete copy inside one backup still counts only once.
    func hasSeparateArchives() -> Bool {
        guard !independentArchives.isEmpty else { return false }
        let copies = locations.compactMap { loc -> Source? in
            guard let group = groups.first(where:{ $0.id == loc.source.groupID }),
                  group.isFullArchive, loc.source.medium != .phone, loc.source.connected,
                  !releasedIDs.contains(loc.source.id), completeCopy(loc,in:group) else { return nil }
            return loc.source
        }
        return copies.enumerated().contains { i,a in
            guard let peers = independentArchives[a.groupID] else { return false }
            return copies.prefix(i).contains { b in
                peers.contains(b.groupID) && !a.sharesBackupStorage(with:b)
            }
        }
    }
    func releaseLocations(_ now:Int) -> [Location] {
        guard deleted == nil, !conflict, expired(now), retainedBy == nil, !needsBackup(now),
              groups.filter({ $0.applies(self,now) }).allSatisfy({ group in
                  locations.contains { loc in
                      loc.source.groupID == group.id && loc.source.connected && !releasedIDs.contains(loc.source.id) && completeCopy(loc,in:group)
                  }
              }),
              hasSeparateArchives() else { return [] }
        let expiredIDs = Set(groups.filter {
            $0.isHotWindow && !$0.applies(self,now) && status($0.id) == .full
        }.map(\.id))
        return locations.filter { $0.source.connected && $0.source.verifiedIndex && expiredIDs.contains($0.source.groupID) && !releasedIDs.contains($0.source.id) }
    }
    func candidate(_ now:Int) -> Bool { !releaseLocations(now).isEmpty }
    func releaseBytes(_ now:Int) -> Int64 {
        releaseLocations(now).flatMap(\.copy.files).reduce(0) { $0 + $1.size }
    }
    func missingComponent(at loc:Location) -> String? {
        if let part = loc.copy.missingLivePart { return part }
        let xmp = groups.first(where:{$0.id == loc.source.groupID})?.requireXMP ?? true
        return files.first { file in
            (xmp || file.ext != "XMP") && !loc.copy.files.contains { $0.hash == file.hash }
        }?.ext
    }
    // A known good copy makes missing components elsewhere a storage issue.
    // Keep the more conservative "incomplete" check for retention decisions.
    var needsReview:Bool {
        locations.isEmpty || conflict || dateDisputed ||
        locations.allSatisfy { missingComponent(at:$0) != nil }
    }
    var incomplete: Bool {
        locations.isEmpty || conflict || dateDisputed || locations.contains { missingComponent(at:$0) != nil }
    }
}

extension Catalog {
    // One row represents one independently checked copy. Its locations share a
    // scope, irrespective of which service was connected first.
    var visibleBackups:[StorageGroup] {
        let indexed = Dictionary(grouping:sources,by:\.groupID)
        return groups.filter { group in
            guard let locations = indexed[group.id] else { return false }
            return locations.allSatisfy { ($0.remote || $0.backupFolder == true) && !$0.isManagedOriginals && !$0.isApplePhotos }
        }
    }
    var shareableBackups:[StorageGroup] {
        visibleBackups.filter { backupLayer($0) != nil && $0.scope != .optional && $0.scope != .phone && $0.medium != .phone }
    }
    func storageTitle(_ group:StorageGroup) -> String {
        guard photoLibrary else { return group.name }
        if group.id == hotGroup?.id && (current.hotStorage != nil || ["原件","原件存储","本地热库"].contains(group.name)) {
            return StorageGroup.dailyTitle
        }
        if visibleBackups.contains(where:{ $0.id == group.id }) { return backupTitle(group.id) }
        return group.name
    }
    func backupTitle(_ id:GroupID) -> String {
        group(id)?.customBackupName ?? defaultBackupTitle(id)
    }
    func defaultBackupTitle(_ id:GroupID) -> String {
        if demo, let group = group(id) { return group.name }
        let members = sources.filter { $0.groupID == id }
        if let first = members.first, members.count > 1, members.allSatisfy({ $0.name == first.name }) {
            return first.name+"（\(members.count) 个位置）"
        }
        return members.map(backupLocationName).joined(separator:" + ")
    }
    func backupLocationName(_ source:Source) -> String {
        let matches = sources.filter { $0.remote && $0.name.localizedCaseInsensitiveCompare(source.name) == .orderedSame }
        guard matches.count > 1, let index = matches.firstIndex(where:{ $0.id == source.id }) else { return source.name }
        return source.name+"（\(index+1)）"
    }
    func suggestedBackupName(_ title:String) -> String {
        let base = String(title.prefix(72))
        var label = base
        var n = 2
        while sources.contains(where:{ $0.remote && $0.name.localizedCaseInsensitiveCompare(label) == .orderedSame }) {
            label = base+" \(n)"
            n += 1
        }
        return label
    }
}

extension Catalog {
    func backupLayer(_ group:StorageGroup) -> BackupLayer? {
        if let mac = current.hotStorage?.macID, sources.contains(where:{ $0.id == mac && $0.groupID == group.id }) { return nil }
        return BackupLayer.allCases.first { $0.tier == group.tier }
    }
    func backupGroup(_ layer:BackupLayer) -> StorageGroup? {
        let matches = groups.filter { backupLayer($0) == layer }
        let used = Set(sources.map(\.groupID))
        return matches.first { used.contains($0.id) } ?? matches.first
    }
    // Unbound rules stay available for reconnecting and undo, but have no coverage target.
    var activeStorageGroups:[StorageGroup] {
        guard isMainLibrary, photoLibrary else { return groups }
        let used = Set(sources.map(\.groupID))
        return groups.filter { group in
            if used.contains(group.id) { return true }
            // Removed example backups retain their rule for undo. A custom local
            // rule can still express an unmet requirement before a disk is added.
            if demo { return ![.phone,.network,.cloud].contains(group.medium) }
            return backupLayer(group) == nil
        }
    }
    var backupGroups:[StorageGroup] {
        let used = Set(sources.map(\.groupID))
        return groups.filter { used.contains($0.id) && backupLayer($0) != nil }
    }

    // Device edits can be made from another library. Compare the main album's
    // actual locations, including volumes registered via their enclosing root.
    private var backupBindings:[Source] {
        var album = self
        album.activeIndex = 0
        let ids = Set(album.backupGroups.map(\.id))
        return album.sources.compactMap { source in
            guard ids.contains(source.groupID) else { return nil }
            var resolved = source
            if let device = album.enclosingDevice(source) {
                resolved.deviceID = device.id
                resolved.diskUUID = source.diskUUID ?? device.volumeID
            }
            return resolved
        }
    }

    // Check the whole backup before considering any individual item for
    // release. Older catalogs can contain the same disk in both backups.
    // Compute once for the catalog, without contacting a disk or cloud.
    var independentArchives:[GroupID:Set<GroupID>] {
        let archives = backupGroups.filter(\.isFullArchive)
        guard isMainLibrary, archives.count >= 2 else { return [:] }
        let members = Dictionary(grouping:backupBindings,by:\.groupID)
        func independent(_ a:Source,_ b:Source) -> Bool {
            guard !a.sharesBackupStorage(with:b) else { return false }
            if let first = a.deviceID, let second = b.deviceID { return first != second }
            if let first = a.diskUUID, let second = b.diskUUID, !first.isEmpty, !second.isEmpty {
                return first.lowercased() != second.lowercased()
            }
            return Set([a.medium,b.medium]) == [.network,.cloud]
        }
        var peers = [GroupID:Set<GroupID>]()
        for (i,a) in archives.enumerated() {
            guard let first = members[a.id] else { continue }
            for b in archives.prefix(i) {
                guard let second = members[b.id],
                      first.allSatisfy({ x in second.allSatisfy { independent(x,$0) } }) else { continue }
                peers[a.id,default:[]].insert(b.id)
                peers[b.id,default:[]].insert(a.id)
            }
        }
        return peers
    }

    func validateBackupChanges(from previous:Catalog) throws {
        guard demo == previous.demo, workspaceID == previous.workspaceID, mainLibrary.id == previous.mainLibrary.id else { return }
        let bindings = backupBindings
        guard bindings.count > 1 else { return }
        let old = Dictionary(uniqueKeysWithValues:previous.backupBindings.map { ($0.id,$0) })
        for (i,a) in bindings.enumerated() {
            for b in bindings.prefix(i) where a.sharesBackupStorage(with:b) {
                // Keep an existing overlap readable and removable. Moving one
                // of its locations into a different backup is a new conflict.
                guard let priorA = old[a.id], let priorB = old[b.id],
                      priorA.groupID == a.groupID, priorB.groupID == b.groupID,
                      priorA.sharesBackupStorage(with:priorB) else {
                    throw CatalogError("「\(b.name)」和「\(a.name)」使用了同一存储位置或账号。请选择另一块硬盘、NAS 或云盘。")
                }
            }
        }
    }
    // A registered target is enough, including offline NAS and cloud accounts without a mount.
    var hasBackupTarget:Bool {
        photoLibrary && sources.contains { $0.remote || group($0.groupID).flatMap(backupLayer) != nil }
    }
    var localStorageOnly:Bool {
        photoLibrary && !activeStorageGroups.contains { [.network,.cloud,.phone].contains($0.medium) || $0.tier == .cold || $0.tier == .disaster }
            && !sources.contains(where:\.remote)
    }
    var firstGroup: StorageGroup { groups.first ?? StorageGroup.defaults[0] }
    func group(_ id:GroupID) -> StorageGroup? { groups.first { $0.id == id } }
    var windowSummary:String {
        let groups = activeStorageGroups
        let windows = groups.filter(\.isHotWindow)
        if windows.isEmpty { return "日常存储保留全部年份。" }
        let limits = windows.map { "日常存储保留近 \($0.years) 个自然年" }.joined(separator:"，")
        if independentArchives.isEmpty {
            return limits+"。需要两份互相独立的完整备份，才能估算可释放空间。"
        }
        return limits+"。更早的原件和附件需在两份独立备份中完成校验。"
    }
    func validatePolicies() throws {
        guard !groups.isEmpty, Set(groups.map(\.id)).count == groups.count,
              Set(groups.map{$0.name.lowercased()}).count == groups.count else { throw CatalogError("请保留至少一个存储组，且组名不能重复。") }
        for group in groups {
            guard !group.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  (1...100).contains(group.years), group.scope != .tagged || !group.tags.isEmpty else {
                throw CatalogError("请核对存储组名称和备份范围。")
            }
        }
        for source in sources {
            guard group(source.groupID) != nil, !source.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                throw CatalogError("每个介质都需要名称和有效的存储组。")
            }
        }
    }
    mutating func rememberPhone() {
        let hidden = current.suppressedIDs
        let phoneGroups = Set(groups.filter { $0.scope == .phone }.map(\.id))
        for source in sources where phoneGroups.contains(source.groupID) || source.viaPhone == true {
            for copy in source.copies where !hidden.contains(copy.id) { phoneHistory.insert(copy.id) }
        }
    }
    mutating func rememberImport(from input:Source,rows:[ImportRow],completed:Set<UUID>) {
        // A newly picked folder can inherit any group ID. Only an actual
        // registered location provides evidence of prior phone membership.
        guard let known = sources.first(where:{ $0.id == input.id && $0.path == input.path }) else { return }
        let origin = known.origin?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let phone = known.viaPhone == true || group(known.groupID)?.scope == .phone || origin == "手机"
        guard phone || !origin.isEmpty else { return }
        for row in rows where completed.contains(row.id) {
            let id = row.anchor.flatMap { $0.files[0].still ? $0.id : nil } ?? row.incoming.id
            if !origin.isEmpty { originInfo[id,default:OriginInfo()].origin = origin }
            if phone { phoneHistory.insert(id) }
        }
    }
    mutating func simulateRelease(_ ids:Set<String>, now:Int) {
        guard demo else { return }
        for a in assets() where ids.contains(a.id) && a.deleted == nil {
            let sources = a.releaseLocations(now).map(\.source.id)
            if !sources.isEmpty { releasedMedia[a.id,default:[]].formUnion(sources) }
        }
    }

    mutating func seedOrigins() {
        for id in Set(sources.flatMap(\.copies).map(\.id)) {
            let origin = ["4","8","3","12","19","24"].contains(id) ? "无人机" : ["0","2","7","17","29","31"].contains(id) ? "手机" : "相机"
            originInfo[id] = OriginInfo(origin:origin)
        }
        rememberPhone()
    }
}

// Use the same classification for the overview counters and the gallery drill-down.
enum BackupGap: String {
    case missing = "待补齐", unknown = "待核对", listed = "清单匹配"

    init?(_ asset:Asset, in group:StorageGroup, year:Int) {
        guard asset.deleted == nil, asset.groups.contains(where:{ $0.id == group.id }), group.applies(asset,year) else { return nil }
        self.init(asset.status(group.id))
    }

    init?(_ status:Coverage) {
        switch status {
        case .full: return nil
        case .absent, .partial: self = .missing
        case .unknown: self = .unknown
        case .listed: self = .listed
        }
    }
}

struct GroupCoverage {
    private(set) var total = 0
    private(set) var missing = 0
    private(set) var absent = 0
    private(set) var unknown = 0
    private(set) var listed = 0
    var complete:Int { total - missing - unknown - listed }
    var verifiedPercent:Int? { total == 0 || (unknown + listed == total) ? nil : complete * 100 / total }

    init(_ group:StorageGroup, assets:[Asset], year:Int) {
        for asset in assets where asset.deleted == nil && asset.groups.contains(where:{ $0.id == group.id }) && group.applies(asset,year) {
            total += 1
            let status = asset.status(group.id)
            switch BackupGap(status) {
            case .missing:
                missing += 1
                if status == .absent { absent += 1 }
            case .unknown: unknown += 1
            case .listed: listed += 1
            case nil: break
            }
        }
    }
}

extension GroupCoverage {
    var recheckSummary:String {
        if total == 0 { return "暂无适用素材" }
        if complete == total { return "\(total) 项完整" }
        var parts = [String]()
        if missing > 0 { parts.append("待备份 \(missing) 项") }
        if listed > 0 { parts.append("清单匹配 \(listed) 项") }
        if unknown > 0 { parts.append("未核实 \(unknown) 项") }
        return parts.joined(separator:" · ")
    }
}

extension Asset {
    func backupDetail(in group:StorageGroup,gap:BackupGap) -> (name:String,status:String) {
        switch gap {
        case .listed: return (inventoryHits[group.id]?.path ?? name,"清单匹配")
        case .unknown: return (name,conflict ? "版本有冲突" : "未核实")
        case .missing:
            let copies = locations.filter { $0.source.groupID == group.id && !releasedIDs.contains($0.source.id) }
            let required = files.filter { group.requireXMP || $0.ext != "XMP" }
            // Show the gaps in one copy. Parts across two disks do not make a complete original.
            guard let best = copies.max(by:{ $0.copy.files.count < $1.copy.files.count }) else {
                return (required.map(\.name).joined(separator:"、"),"缺少整项")
            }
            let missing = required.filter { part in !best.copy.files.contains { $0.hash == part.hash } }
            let names = missing.map(\.name).joined(separator:"、")
            let parts = missing.map(\.ext).joined(separator:"、")
            let reason = parts.isEmpty ? best.copy.missingLivePart : parts
            return (names.isEmpty ? best.copy.primary : names,reason.map { "缺 "+$0 } ?? "组件不全")
        }
    }
}
