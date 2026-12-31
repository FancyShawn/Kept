import Foundation

/// Facts available from the last scan only. Constructing a row must never
/// resolve a path, mount a share or fetch the original.
struct LocationEvidence:Identifiable {
    let location:Location
    let state:State
    let required:[Component]
    let missing:[Component]
    var id:String { location.id }

    enum State:Equatable {
        case verified, incomplete(String), offline, disk(String), index, apple(Bool), released, conflict

        var label:String {
            switch self {
            case .verified: return "完整"
            case .incomplete(let label): return "缺"+label
            case .offline: return "离线 · 上次记录"
            case .disk(let issue): return issue
            case .index: return "历史索引"
            case .apple(let local): return local ? "Apple 照片" : "仅索引"
            case .released: return "已模拟释放"
            case .conflict: return "待核对"
            }
        }
        var warning:Bool {
            switch self {
            case .incomplete, .disk, .conflict: return true
            default: return false
            }
        }
    }

    init(_ location:Location,asset:Asset,catalog:Catalog,disks:[MountedDisk]) {
        self.location = location
        let source = location.source
        let requiresXMP = asset.groups.first { $0.id == source.groupID }?.requireXMP ?? true
        required = asset.files.filter { requiresXMP || $0.ext != "XMP" }
        missing = required.filter { part in !location.copy.files.contains { $0.hash == part.hash } }
        if asset.releasedIDs.contains(source.id) { state = .released }
        else if let photo = location.copy.applePhoto {
            state = source.mountedPhotos(disks) == nil ? .offline : .apple(photo.local)
        } else if !source.verifiedIndex || source.activeManual(asset.year) != nil { state = .index }
        // resetConnections() clears every personal-library flag on open.
        // Only simulated mounts use that flag as proof of disconnection.
        else if catalog.demo && !source.connected { state = .offline }
        else if let match = catalog.diskMatch(source,in:disks), match != .matched {
            state = match == .offline ? .offline : .disk(match.label)
        } else if location.copy.uncertain || asset.conflict { state = .conflict }
        else if let part = asset.missingComponent(at:location) {
            let name = part == "MOV" ? "实况视频" : part == "照片" ? "实况照片" : " "+part
            state = .incomplete(name)
        } else { state = .verified }
    }

    func title(for asset:Asset) -> String {
        guard state == .verified, required.count < asset.files.count,
              !location.copy.files.contains(where:{ $0.ext == "XMP" }) else { return state.label }
        return asset.kind == .live ? "照片和视频齐全" : "原片齐全"
    }

    func result(_ part:Component) -> String {
        let present = location.copy.files.contains { $0.hash == part.hash }
        switch state {
        case .released: return "已释放"
        case .disk, .conflict: return "待核对"
        case .index: return "历史记录"
        case .apple(let local): return local && present ? "图库原件" : "仅索引"
        case .offline where location.source.isApplePhotos: return "历史记录"
        default: break
        }
        if !present && !required.contains(part) { return "不要求" }
        if !present { return state == .offline ? "上次未找到" : "未找到" }
        return state == .offline ? "上次已校验" : "已校验"
    }
}

/// A user can copy a missing companion in Finder only when the expected
/// primary file and companion are unambiguous at the two recorded locations.
struct CompanionRepair {
    let from:Location
    let to:Location
    let original:Component
    let destination:String
    init?(target:LocationEvidence,among rows:[LocationEvidence]) {
        let to = target.location
        guard case .incomplete = target.state, to.source.medium == .network,
              !to.source.isManagedOriginals, target.missing.count == 1,
              let part = target.missing.first, part.ext == "MOV" || part.ext == "XMP",
              let from = rows.first(where:{ row in
                  row.state == .verified && row.location.source.id != to.source.id &&
                  row.location.copy.id == to.copy.id && row.location.copy.files.contains { $0.hash == part.hash }
              })?.location,
              let original = from.copy.files.first(where:{ $0.hash == part.hash }),
              let still = to.copy.files.first, still.still || part.ext == "XMP" else { return nil }
        let path = still.stem+"."+(original.file as NSString).pathExtension
        guard !to.source.copies.contains(where:{ copy in
            copy.files.contains { $0.file.caseInsensitiveCompare(path) == .orderedSame }
        }) else { return nil }
        self.from = from
        self.to = to
        self.original = original
        destination = path
    }
}
