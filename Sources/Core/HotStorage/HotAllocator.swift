import Foundation

// The caller supplies a snapshot of local, online volumes. No file system
// access is necessary when the user changes the selection or the strategy.
enum HotAllocator {
    struct Volume {
        let id:String
        let total:Int64
        let free:Int64
        let reserve:Int64
        // A negative balance is intentional. The first bytes moved must
        // restore the reserve before a new item can be written here.
        var room:Int64 { free - reserve }
    }
    // One item includes the still, motion file and all of its sidecars.
    struct Item {
        let id:UUID
        let day:String
        let bytes:Int64
        let allowed:[String]
    }
    struct Plan:Equatable {
        let incoming:[UUID:String]
        let moves:[UUID:String]
        let unplaced:Set<UUID>
    }

    private static func online(_ volumes:[Volume]) -> [String:Volume] {
        let groups = Dictionary(grouping:volumes,by:\.id)
        return groups.compactMapValues { values in
            guard values.count == 1, let v = values.first, v.total > 0,
                  (0...v.total).contains(v.free), v.reserve >= 0 else { return nil }
            return v
        }
    }

    // Balance percentages, not raw bytes: a disk twice as large can take
    // roughly twice as much. Use the input order to break exact ties.
    private static func external(_ item:Item,macID:String,volumes:[String:Volume],
                                 room:[String:Int64],pack:Bool = false) -> String? {
        var best:String?
        var score = -Double.infinity
        for id in item.allowed where id != macID {
            guard let disk = volumes[id], let available = room[id], available >= item.bytes else { continue }
            let left = Double(available - item.bytes)
            let next = pack ? -left : left / Double(disk.total)
            if next > score { best = id; score = next }
        }
        return best
    }

    private struct Move {
        let item:Item
        let target:String
    }

    // Plan whole originals, oldest first. A date known only to the year
    // must be outside the preference window for that entire year.
    private static func relocate(_ request:Int64,mac:Volume,volumes:[String:Volume],
                                 residents:[Item],recentSince:String,excluded:Set<UUID>,
                                 room:inout [String:Int64]) -> [Move] {
        guard request > 0, volumes.count > 1, !recentSince.isEmpty else { return [] }
        var seen = excluded
        var duplicate = Set<UUID>()
        for item in residents where !seen.insert(item.id).inserted { duplicate.insert(item.id) }
        let old = residents.filter { item in
            guard !duplicate.contains(item.id), item.bytes > 0,
                  let year = Int(item.day.prefix(4)), (1900...2200).contains(year) else { return false }
            return item.day.count == 4 ? item.day < String(recentSince.prefix(4)) :
                item.day.count == 10 && item.day < recentSince
        }.sorted { $0.day < $1.day }
        var moves = [Move]()
        var released:Int64 = 0
        for item in old {
            guard item.bytes <= mac.total - mac.free - released,
                  let id = external(item,macID:mac.id,volumes:volumes,room:room) else { continue }
            room[id]! -= item.bytes
            released += item.bytes
            moves.append(Move(item:item,target:id))
            if released >= request { break }
        }
        return moves
    }

    static func optimize(macID:String,volumes:[Volume],residents:[Item],recentSince:String) -> Plan {
        let online = online(volumes)
        var room = online.mapValues(\.room)
        guard let mac = online[macID], mac.room < 0 else {
            return Plan(incoming:[:],moves:[:],unplaced:[])
        }
        let moves = relocate(-mac.room,mac:mac,volumes:online,residents:residents,
                             recentSince:recentSince,excluded:[],room:&room)
        return Plan(incoming:[:],moves:Dictionary(uniqueKeysWithValues:moves.map { ($0.item.id,$0.target) }),unplaced:[])
    }

    static func allocate(macID:String,volumes:[Volume],incoming:[Item],residents:[Item],
                         recentSince:String,balance:Bool) -> Plan {
        let online = online(volumes)
        let mac = online[macID]
        let canMove = balance && !residents.isEmpty && mac != nil && online.count > 1
        var ids = Set<UUID>(), invalid = Set<UUID>()
        for item in incoming {
            if !ids.insert(item.id).inserted || item.bytes <= 0 { invalid.insert(item.id) }
        }
        // Plan fixed targets (e.g. missing MOV next to a particular still)
        // before the rows that can go on any volume.
        var externalOnly = [Item](), macOnly = [Item](), recent = [Item](), flexible = [Item]()
        for item in incoming where !invalid.contains(item.id) {
            let eligible = item.allowed.filter { id in
                guard let v = online[id] else { return false }
                return item.bytes <= (id == macID && canMove ? v.total - v.reserve : v.room)
            }
            if eligible.isEmpty { invalid.insert(item.id); continue }
            let row = Item(id:item.id,day:item.day,bytes:item.bytes,allowed:eligible)
            if !eligible.contains(macID) { externalOnly.append(row) }
            else if eligible.count == 1 { macOnly.append(row) }
            else if !recentSince.isEmpty, let y = Int(item.day.prefix(4)), (1900...2200).contains(y),
                    item.day >= recentSince || (item.day.count == 4 && recentSince.hasPrefix(item.day)) {
                recent.append(row)
            } else { flexible.append(row) }
        }
        func constrained(_ a:Item,_ b:Item) -> Bool {
            a.allowed.count == b.allowed.count ? a.bytes > b.bytes : a.allowed.count < b.allowed.count
        }
        externalOnly.sort(by:constrained)
        macOnly.sort(by:constrained)
        recent.sort { $0.day == $1.day ? constrained($0,$1) : $0.day > $1.day }
        flexible.sort(by:constrained)

        func route(pack:Bool) -> Plan {
            var room = online.mapValues(\.room)
            var placed = [UUID:String](), moves = [UUID:String]()
            var unplaced = invalid
            func place(_ item:Item,_ id:String) {
                placed[item.id] = id
                room[id]! -= item.bytes
            }
            func placeOutside(_ item:Item) -> Bool {
                guard let target = external(item,macID:macID,volumes:online,room:room,pack:pack) else { return false }
                place(item,target)
                return true
            }
            for item in externalOnly where !placeOutside(item) { unplaced.insert(item.id) }
            if let mac {
                var candidates = [Move]()
                let preferred = macOnly + recent
                if canMove && !preferred.isEmpty && mac.total > mac.reserve {
                    let ceiling = mac.total - mac.reserve
                    var requested:Int64 = 0
                    for item in preferred { requested += min(ceiling - requested,item.bytes) }
                    candidates = relocate(requested - mac.room,mac:mac,volumes:online,
                                          residents:residents,recentSince:recentSince,excluded:ids,room:&room)
                    for move in candidates { room[macID]! += move.item.bytes }
                }
                var deferred = [Item]()
                var usedMac = false
                for item in preferred {
                    if room[macID]! >= item.bytes { place(item,macID); usedMac = true }
                    else if item.allowed.count > 1 { deferred.append(item) }
                    else { unplaced.insert(item.id) }
                }
                // An oversized incoming video may not fit even after moving
                // everything. Undo every speculative move we don't need.
                for move in candidates.reversed() {
                    if !usedMac || room[macID]! >= move.item.bytes {
                        room[macID]! -= move.item.bytes
                        room[move.target]! += move.item.bytes
                    } else { moves[move.item.id] = move.target }
                }
                for item in deferred + flexible {
                    if placeOutside(item) { continue }
                    if room[macID]! >= item.bytes { place(item,macID) }
                    else { unplaced.insert(item.id) }
                }
            }
            return Plan(incoming:placed,moves:moves,unplaced:unplaced)
        }
        let preferred = route(pack:false)
        if preferred.unplaced == invalid { return preferred }
        let packed = route(pack:true)
        let best = packed.unplaced.count < preferred.unplaced.count ? packed : preferred
        guard canMove, best.unplaced != invalid else { return best }
        // A migration may have consumed the only viable destination for a
        // later row. Recompute eligibility using the original free space.
        let baseline = allocate(macID:macID,volumes:volumes,incoming:incoming,residents:[],
                                recentSince:recentSince,balance:false)
        return baseline.unplaced.count <= best.unplaced.count ? baseline : best
    }
}
