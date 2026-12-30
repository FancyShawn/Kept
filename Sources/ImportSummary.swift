import Foundation

// A row is a logical asset. Adding a missing file or a second copy does not
// count as a new photo. Always derive the summary from the executable rows.
struct ImportSummary {
    let chosen:[ImportRow]
    let untouched:Int
    let fresh:Int
    let fills:Int
    let restores:Int
    let replicas:Int
    let manual:Int
    let files:Int
    let bytes:Int64

    init(rows:[ImportRow],selected:Set<UUID>) {
        let picked = rows.filter { $0.allowed && selected.contains($0.id) }
        chosen = picked
        untouched = rows.count - picked.count
        var counts = [ImportClass:Int]()
        var total:Int64 = 0, fileCount = 0
        for row in picked {
            counts[row.kind,default:0] += 1
            total += row.bytes
            fileCount += row.writes.count
        }
        fresh = counts[.fresh,default:0]
        fills = counts[.fill,default:0]
        restores = counts[.restore,default:0]
        replicas = counts[.replica,default:0]
        manual = counts[.review,default:0]
        files = fileCount
        bytes = total
    }

    var actions:String {
        var parts = [String]()
        if fresh > 0 { parts.append("新增 \(fresh) 项") }
        if fills > 0 { parts.append("补全 \(fills) 项") }
        if restores > 0 { parts.append("恢复 \(restores) 项") }
        if replicas > 0 { parts.append("另存 \(replicas) 份副本") }
        if manual > 0 { parts.append("手动确认 \(manual) 项") }
        return parts.isEmpty ? "未选择素材" : parts.joined(separator:"，")
    }
}

// Keep a review that can be manually accepted separate from a conflict that
// the writer refuses to resolve. Neither is preselected.
enum ImportCategory:Int,CaseIterable {
    case fresh, fill, restore, replica, manual, duplicate, blocked, removed
    init(_ row:ImportRow) {
        switch row.kind {
        case .fresh: self = .fresh
        case .fill: self = .fill
        case .restore: self = .restore
        case .replica: self = .replica
        case .review: self = row.allowed ? .manual : .blocked
        case .duplicate: self = .duplicate
        case .removed: self = .removed
        }
    }
}

enum ImportStage:Int,CaseIterable {
    case duplicates, deleted, suggested, optional, completed, failed, pending, skipped

    // Preview groups are stable when selection changes. The report instead
    // groups by outcome, including manually deselected rows under skipped.
    static func stage(_ row:ImportRow,selected:Set<UUID>,report:ImportReport?) -> Self {
        guard let report else {
            if row.kind == .duplicate { return .duplicates }
            if row.kind == .removed { return .deleted }
            guard row.allowed else { return .skipped }
            return row.recommended ? .suggested : .optional
        }
        if report.errors[row.id] != nil { return .failed }
        if report.finished.contains(row.id) { return .completed }
        return row.allowed && selected.contains(row.id) ? .pending : .skipped
    }
}

struct ImportSection:Identifiable {
    let id:ImportStage
    let rows:[ImportRow]

    static func make(_ rows:[ImportRow],selected:Set<UUID>,report:ImportReport?) -> [Self] {
        let parts = Dictionary(grouping:rows) { ImportStage.stage($0,selected:selected,report:report) }
        return ImportStage.allCases.compactMap { stage in
            parts[stage].map { ImportSection(id:stage,rows:$0) }
        }
    }
}
