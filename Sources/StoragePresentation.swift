import Foundation

// The cached mount table can establish a mount, not server reachability.
// Never use an earlier scan or the persisted connection flag for this.
enum BackupConnection:Equatable {
    case offline, mounted, unbound, listing, unconfirmed, simulatedOnline, mixed
    case partialOffline(Int,Int), partialUnbound(Int,Int)

    init(_ source:Source,demo:Bool,mounts:PreviewMounts?) {
        if demo { self = source.connected ? .simulatedOnline : .offline; return }
        if source.inventory?.aliScope != nil { self = .unconfirmed; return }
        if source.path.isEmpty {
            self = source.inventory == nil ? .unbound : .listing
            return
        }
        let path = source.path.lowercased()
        guard let mounts, mounts.entries.contains(where:{ $0.root == "/" }),
              path.hasPrefix("/volumes/"), path.count > "/volumes/".count else {
            self = .unconfirmed
            return
        }
        guard let volume = mounts.entries.first(where:{
            $0.key.hasPrefix("/volumes/") && (path == $0.key || path.hasPrefix($0.key+"/"))
        }) else { self = .offline; return }
        // A local volume with the same name cannot confirm a network share.
        self = volume.local == (source.medium == .disk && source.backupFolder == true) ? .mounted : .unconfirmed
    }

    static func summary(_ states:[Self]) -> Self {
        guard let first = states.first else { return .unconfirmed }
        if states.allSatisfy({ $0 == first }) { return first }
        let offline = states.filter { $0 == .offline }.count
        if offline > 0 { return .partialOffline(offline,states.count) }
        let unbound = states.filter { $0 == .unbound }.count
        if unbound > 0 { return .partialUnbound(unbound,states.count) }
        return .mixed
    }
}

extension Source {
    // A plan, a hand-entered total or a transfer alone cannot be rechecked.
    var hasCheckRecord:Bool {
        lastCheck != nil || annualChecks?.values.contains { $0.currentReceipt != nil } == true
    }
}

/// A display of the last known managed originals, independent of retention,
/// connection state, and whether an asset could be moved or released.
struct RecordedOriginalYears {
    private(set) var years = Set<Int>()
    private(set) var undated = 0

    init(_ assets:[Asset],group:GroupID) {
        for asset in assets where asset.deleted == nil {
            guard asset.locations.contains(where:{ location in
                let source = location.source
                return source.groupID == group && source.storesOriginals(inSample:asset.sample)
                    && !asset.releasedIDs.contains(source.id) && source.verifiedIndex
                    && source.activeManual(asset.year) == nil
            }) else { continue }
            if asset.dateDisputed || asset.year <= 0 { undated += 1 }
            else { years.insert(asset.year) }
        }
    }

    var label:String {
        guard let first = years.min(), let last = years.max() else {
            return undated == 0 ? "暂无原件记录" : "年份待确认"
        }
        if first == last { return "\(first) 年" }
        if last-first+1 == years.count { return "\(first)–\(last) 年" }
        return "\(years.count) 个年份"
    }

    var fullLabel:String {
        guard !years.isEmpty else { return label }
        return years.sorted().map(String.init).joined(separator:"、")+" 年"
    }
}
