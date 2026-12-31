import Foundation

// Assign colors before filtering for a particular photo. The same group keeps
// its slot and hue regardless of scope, connection, name or verification.
enum StorageMarkTint:String,CaseIterable {
    case mint = "青绿", violet = "紫", blue = "蓝", gold = "金", pink = "粉", cyan = "青蓝", lime = "黄绿"

    static func palette(_ groups:[StorageGroup]) -> [GroupID:Self] {
        var colors = [GroupID:Self]()
        var used = Set<Self>()
        for group in groups {
            let preferred:Self
            switch group.medium {
            case .mac,.disk: preferred = .mint
            case .cloud: preferred = .violet
            case .network: preferred = .blue
            case .phone: preferred = .gold
            case .folder: preferred = .pink
            }
            let hue = used.contains(preferred) ? allCases.reversed().first { !used.contains($0) } ?? preferred : preferred
            colors[group.id] = hue
            used.insert(hue)
        }
        return colors
    }
}

/// Shared evidence for the grid and list. A gap in one target does not say how
/// many independent, verified copies exist. Neither requires a device read.
struct GalleryEvidence {
    struct Marker:Identifiable {
        let id:GroupID
        let tint:StorageMarkTint
        let coverage:Coverage?
    }
    let markers:[Marker]
    let warning:String?
    let status:String
    let detail:String

    init(_ asset:Asset,year:Int,titles:[GroupID:String] = [:],palette:[GroupID:StorageMarkTint]? = nil) {
        let colors = palette ?? StorageMarkTint.palette(asset.groups)
        var marks = [Marker]()
        var summary = [String]()
        var problem:String?
        var missing = 0, unchecked = 0, listed = 0
        for group in asset.groups {
            let state = asset.status(group.id)
            let required = group.applies(asset,year)
            let tint = colors[group.id] ?? .mint
            let title = tint.rawValue+" · "+(titles[group.id] ?? group.name)
            // Keep each group in the same slot across photos. Existing copies
            // are visible past the retention window without implying a gap.
            let visible = required || state == .full || state == .listed
            marks.append(Marker(id:group.id,tint:tint,coverage:visible ? state : nil))
            if !visible {
                summary.append(title + " · 不在核对范围")
                continue
            }
            let message:String
            switch state {
            case .full: message = "完整"
            case .absent: message = "未找到"; missing += 1
            case .partial:
                let reason = asset.backupDetail(in:group,gap:.missing).status
                message = reason == "缺 MOV" && asset.kind == .live ? "缺实况视频" : reason
                if problem == nil { problem = message }
            case .listed: message = "清单匹配，未校验原件"; if required { listed += 1 }
            case .unknown: message = "待核对"; unchecked += 1
            }
            summary.append(title + " · " + message + (required ? "" : "（范围外）"))
        }
        markers = asset.deleted == nil ? marks : []
        if asset.locations.isEmpty { problem = "历史记录" }
        else if asset.needsReview { problem = "待核对" }
        warning = asset.deleted == nil ? problem : nil
        if let problem { status = problem }
        else if missing > 0 { status = "\(missing) 组待补齐" }
        else if unchecked > 0 { status = "\(unchecked) 组待核对" }
        else if listed > 0 { status = "清单匹配" }
        else if asset.appleControlled { status = "Apple 照片" }
        else { status = asset.copyProtection.rawValue }
        detail = ([asset.copyProtection.rawValue+" · 上次记录"]+summary).joined(separator:"\n")
    }
}
