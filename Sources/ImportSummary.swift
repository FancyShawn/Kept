import Foundation

// A row is a logical asset. Adding a missing file or a second copy does not
// count as a new photo. Always derive the summary from the executable rows.
struct ImportSummary {
    let chosen:[ImportRow]
    let untouched:Int
    let fresh:Int
    let fills:Int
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
        replicas = counts[.replica,default:0]
        manual = counts[.review,default:0]
        files = fileCount
        bytes = total
    }

    var actions:String {
        var parts = [String]()
        if fresh > 0 { parts.append("新增 \(fresh) 项") }
        if fills > 0 { parts.append("补全 \(fills) 项") }
        if replicas > 0 { parts.append("另存 \(replicas) 份副本") }
        if manual > 0 { parts.append("手动确认 \(manual) 项") }
        return parts.isEmpty ? "未选择素材" : parts.joined(separator:"，")
    }
}

// Keep a review that can be manually accepted separate from a conflict that
// the writer refuses to resolve. Neither is preselected.
enum ImportCategory:Int,CaseIterable {
    case fresh, fill, replica, manual, duplicate, blocked, removed
    init(_ row:ImportRow) {
        switch row.kind {
        case .fresh: self = .fresh
        case .fill: self = .fill
        case .replica: self = .replica
        case .review: self = row.allowed ? .manual : .blocked
        case .duplicate: self = .duplicate
        case .removed: self = .removed
        }
    }
}

enum ImportStage:Int,CaseIterable {
    case included, completed, failed, pending, skipped

    // A cancelled batch can have both complete and unstarted rows. Never
    // announce completion based on the original selection alone.
    static func stage(_ row:ImportRow,selected:Set<UUID>,report:ImportReport?) -> Self {
        guard let report else { return row.allowed && selected.contains(row.id) ? .included : .skipped }
        if report.errors[row.id] != nil { return .failed }
        if report.finished.contains(row.id) { return .completed }
        return row.allowed && selected.contains(row.id) ? .pending : .skipped
    }
}

struct ImportGroup:Identifiable {
    let stage:ImportStage
    let category:ImportCategory
    let rows:[ImportRow]
    var id:ImportCategory { category }
}

struct ImportSection:Identifiable {
    let id:ImportStage
    let groups:[ImportGroup]
    var count:Int { groups.reduce(0) { $0 + $1.rows.count } }

    static func make(_ rows:[ImportRow],selected:Set<UUID>,report:ImportReport?) -> [Self] {
        var groups = [ImportStage:[ImportCategory:[ImportRow]]]()
        for row in rows {
            let stage = ImportStage.stage(row,selected:selected,report:report)
            groups[stage,default:[:]][ImportCategory(row),default:[]].append(row)
        }
        return ImportStage.allCases.compactMap { stage in
            guard let lookup = groups[stage] else { return nil }
            let sections = ImportCategory.allCases.compactMap { category in
                lookup[category].map { ImportGroup(stage:stage,category:category,rows:$0) }
            }
            return Self(id:stage,groups:sections)
        }
    }
}
