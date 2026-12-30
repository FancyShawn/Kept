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
        case .mac: return "laptopcomputer"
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
enum Scope: String, Codable, CaseIterable {
    case all = "全量", recent = "近年全量", phone = "手机图库", tagged = "指定来源", optional = "仅收录"
}
struct StorageGroup: Codable, Identifiable, Equatable {
    var id = GroupID.fresh()
    var name = ""
    var tier = Tier.hot
    var scope = Scope.all
    var years = 3
    var origins = ""
    var requireXMP = true
    var medium = Medium.folder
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
        switch scope {
        case .all: return true
        case .recent: return asset.year == 0 || asset.dateDisputed || asset.year > now - years || asset.retainedBy != nil
        case .phone: return asset.inPhone
        case .tagged: return tags.contains(asset.origin)
        case .optional: return false
        }
    }
    static var defaults: [Self] {
        [Self(id:.local,name:"本地热库",tier:.hot,scope:.recent,medium:.mac)]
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
        year > 0 && !dateDisputed && groups.contains { $0.scope == .recent && year <= now - $0.years }
    }
    // Releasing a working copy requires separate full archives. A second
    // directory on the same registered device is not a second backup.
    func hasSeparateArchives() -> Bool {
        func copies(_ tier:Tier) -> [Source] {
            locations.compactMap { loc in
                guard let group = groups.first(where:{ $0.id == loc.source.groupID }),
                      group.scope == .all, group.tier == tier, group.requireXMP,
                      loc.source.medium != .phone, loc.source.connected,
                      !releasedIDs.contains(loc.source.id), completeCopy(loc,in:group) else { return nil }
                return loc.source
            }
        }
        let cold = copies(.cold), offsite = copies(.disaster)
        return cold.contains { first in offsite.contains { second in
            if let id = first.deviceID, second.deviceID == id { return false }
            if let disk = first.diskUUID, second.diskUUID == disk { return false }
            if sample { return true }
            if let a = first.deviceID, let b = second.deviceID { return a != b }
            if let a = first.diskUUID, let b = second.diskUUID { return a != b }
            return first.medium == .network && second.medium == .cloud
        } }
    }
    func releaseLocations(_ now:Int) -> [Location] {
        guard deleted == nil, !conflict, !dateDisputed, year > 0, retainedBy == nil, !needsBackup(now),
              groups.filter({ $0.applies(self,now) }).allSatisfy({ group in
                  locations.contains { loc in
                      loc.source.groupID == group.id && loc.source.connected && !releasedIDs.contains(loc.source.id) && completeCopy(loc,in:group)
                  }
              }),
              hasSeparateArchives() else { return [] }
        let expiredIDs = Set(groups.filter {
            $0.scope == .recent && !$0.applies(self,now) && status($0.id) == .full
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
    // A registered target is enough, including offline NAS and cloud accounts without a mount.
    var hasBackupTarget:Bool { photoLibrary && sources.contains(where:\.remote) }
    var localStorageOnly:Bool {
        photoLibrary && !groups.contains { [.network,.cloud,.phone].contains($0.medium) || $0.tier == .cold || $0.tier == .disaster }
            && !sources.contains(where:\.remote)
    }
    var firstGroup: StorageGroup { groups.first ?? StorageGroup.defaults[0] }
    func group(_ id:GroupID) -> StorageGroup? { groups.first { $0.id == id } }
    var windowSummary:String {
        let windows = groups.filter { $0.scope == .recent }
        let archives = groups.filter { $0.scope == .all }
        if windows.isEmpty { return "没有配置按自然年保留的存储组。" }
        let limits = windows.map { "\($0.name)保留近 \($0.years) 个自然年" }.joined(separator:"，")
        if ![Tier.cold,.disaster].allSatisfy({ tier in archives.contains { $0.tier == tier && $0.requireXMP } }) {
            return limits+"。需配置含附件的全量冷备和独立容灾组，才能估算释放空间。"
        }
        return limits+"。过期后需满足 " + archives.map(\.name).joined(separator:"、") + " 及其他适用规则。"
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
        let phoneGroups = Set(groups.filter { $0.scope == .phone }.map(\.id))
        for source in sources where phoneGroups.contains(source.groupID) || source.viaPhone == true {
            for copy in source.copies { phoneHistory.insert(copy.id) }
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
        guard asset.deleted == nil, group.applies(asset,year) else { return nil }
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
    private(set) var unknown = 0
    private(set) var listed = 0
    var complete:Int { total - missing - unknown - listed }
    var verifiedPercent:Int? { total == 0 || (unknown + listed == total) ? nil : complete * 100 / total }

    init(_ group:StorageGroup, assets:[Asset], year:Int) {
        for asset in assets where asset.deleted == nil && group.applies(asset,year) {
            total += 1
            switch BackupGap(asset.status(group.id)) {
            case .missing: missing += 1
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
