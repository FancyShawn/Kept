import Foundation

// A camera records wall time, often without any time zone. Keep its exact
// precision. A calendar with no DST is only used for arithmetic.
struct CaptureStamp:Codable,Equatable,Hashable {
    let day:String
    var clock:String?
    var text:String { day + (clock.map { " "+$0 } ?? "") }
    private static var calendar:Calendar {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = TimeZone(secondsFromGMT:0)!
        return c
    }
    static func readClock(_ raw:String?,day:String) -> String? {
        guard let raw, raw.count >= 19, day.count == 10,
              raw.prefix(10).replacingOccurrences(of:":",with:"-") == day,
              ["T"," "].contains(String(raw.dropFirst(10).prefix(1))) else { return nil }
        let clock = String(raw.dropFirst(11).prefix(8))
        return validClock(clock) ? clock : nil
    }
    static func validClock(_ value:String) -> Bool {
        let parts = value.split(separator:":",omittingEmptySubsequences:false)
        guard parts.count == 3, parts.allSatisfy({ $0.count == 2 && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let h = Int(parts[0]), let m = Int(parts[1]), let s = Int(parts[2]) else { return false }
        return h < 24 && m < 60 && s < 60
    }
    var valid:Bool {
        guard let year = Int(day.prefix(4)), (1900...2200).contains(year) else { return false }
        if day.count == 4 { return clock == nil }
        guard day.count == 10, let parts = components, let date = Self.calendar.date(from:parts),
              let month = parts.month, let d = parts.day else { return false }
        return day == String(format:"%04d-%02d-%02d",year,month,d) && Self.calendar.component(.day,from:date) == d
            && Self.calendar.component(.month,from:date) == month
    }
    private var components:DateComponents? {
        let ymd = day.split(separator:"-").compactMap { Int($0) }
        guard ymd.count == 3, clock.map(Self.validClock) != false else { return nil }
        let hms = (clock ?? "00:00:00").split(separator:":").compactMap { Int($0) }
        return DateComponents(year:ymd[0],month:ymd[1],day:ymd[2],hour:hms[0],minute:hms[1],second:hms[2])
    }
    func shifted(minutes:Int) -> Self? {
        guard (-5256000...5256000).contains(minutes), minutes != 0, valid, clock != nil || minutes % 1440 == 0,
              let parts = components, let date = Self.calendar.date(from:parts),
              let shifted = Self.calendar.date(byAdding:.minute,value:minutes,to:date) else { return nil }
        let c = Self.calendar.dateComponents([.year,.month,.day,.hour,.minute,.second],from:shifted)
        let result = Self(day:String(format:"%04d-%02d-%02d",c.year!,c.month!,c.day!),
                          clock:clock == nil ? nil : String(format:"%02d:%02d:%02d",c.hour!,c.minute!,c.second!))
        return result.valid ? result : nil
    }
}

extension Asset {
    var stamp:CaptureStamp { CaptureStamp(day:day,clock:captureClock) }
}

struct CaptureBefore:Codable {
    let edit:CaptureStamp?
    let year:Int?
}

struct TimeSuggestion:Identifiable {
    let id:String
    let value:CaptureStamp
    let reason:String
    let confidence:String

    private struct Frame {
        let number:Int
        let asset:Asset
    }
    static func build(_ items:[Asset],links:[String:[VersionMatch]],assets:[String:Asset],library:AssetLibrary) -> [Self] {
        var suggestions = [String:Self]()
        var sequences = [String:[Frame]]()
        var events = [String:[Asset]]()
        var paths = [String:String]()
        for item in items {
            let id = item.id
            let manual = library.yearOverrides?[id] != nil || library.captureEdits?[id] != nil
            let incomplete = item.day.count != 10 || item.dateDisputed
            if !manual && (incomplete || item.captureClock == nil || links[id]?.contains(where:\.confirmed) == true) {
                let related = (links[id] ?? []).filter { $0.variant == id }
                let preferred = related.filter(\.confirmed)
                let candidates = (preferred.isEmpty ? related : preferred).compactMap { pair -> (VersionMatch,Asset)? in
                    guard let source = assets[pair.source], !source.dateDisputed, source.day.count == 10, source.stamp.valid,
                          source.stamp != item.stamp, pair.confirmed || incomplete || source.day == item.day,
                          item.captureClock == nil || source.captureClock != nil else { return nil }
                    return (pair,source)
                }
                if let (pair,source) = candidates.first, Set(candidates.map { $0.1.stamp }).count == 1 {
                    let label = pair.confirmed ? "已确认原图" : "疑似原图"
                    suggestions[id] = Self(id:id,value:source.stamp,reason:label+" "+source.name+" · "+(source.dateEvidence ?? "图库日期"),
                        confidence:pair.confirmed ? "较高" : "需核对")
                }
            }
            if !manual && incomplete && suggestions[id] == nil, item.dateDisputed, item.day.count == 10, item.stamp.valid {
                suggestions[id] = Self(id:id,value:item.stamp,reason:item.dateEvidence ?? "日期冲突",confidence:"有冲突")
            }
            guard let loc = item.locations.first else { continue }
            let path = loc.copy.primary as NSString
            let folder = loc.copy.captureFolder ?? (loc.source.id+"/"+path.deletingLastPathComponent)
            if !path.deletingLastPathComponent.isEmpty {
                paths[id] = folder
                if !incomplete { events[folder,default:[]].append(item) }
            }
            let stem = (path.deletingPathExtension as NSString).lastPathComponent
            let suffix = stem.reversed().prefix(while:\.isNumber)
            if (2...6).contains(suffix.count), let n = Int(String(suffix.reversed())) {
                sequences[folder+"/"+stem.dropLast(suffix.count),default:[]].append(Frame(number:n,asset:item))
            }
        }
        // Interpolate only the precision shared by both sides of a numbered run.
        let pending = Set(items.filter {
            ($0.day.count != 10 || $0.dateDisputed) && library.yearOverrides?[$0.id] == nil && suggestions[$0.id] == nil
        }.map(\.id))
        if !pending.isEmpty {
            for series in sequences.values where series.count > 2 && series.contains(where:{ pending.contains($0.asset.id) }) {
                let ordered = series.sorted { $0.number < $1.number }
                var lower:Int?
                for (index,frame) in ordered.enumerated() where frame.asset.day.count == 10 && !frame.asset.dateDisputed {
                    defer { lower = index }
                    guard let previous = lower else { continue }
                    let prior = ordered[previous]
                    guard frame.number-prior.number <= 40,
                          frame.asset.year == prior.asset.year else { continue }
                    for mid in ordered[(previous+1)..<index] where pending.contains(mid.asset.id) && mid.number > prior.number && mid.number < frame.number
                        && mid.number-prior.number <= 20 && frame.number-mid.number <= 20 {
                        let day = frame.asset.day == prior.asset.day ? frame.asset.day : String(frame.asset.year)
                        guard mid.asset.day != day, mid.asset.year == 0 || mid.asset.year == frame.asset.year else { continue }
                        suggestions[mid.asset.id] = Self(id:mid.asset.id,value:CaptureStamp(day:day),
                            reason:"同一来源目录相邻编号 · "+prior.asset.name+"、"+frame.asset.name,confidence:"需核对")
                    }
                }
            }
            let sameDay = events.compactMapValues { event -> (String,Int)? in
                guard event.count >= 3, let day = event.first?.day, event.allSatisfy({ $0.day == day }) else { return nil }
                return (day,event.count)
            }
            for id in pending where suggestions[id] == nil {
                guard let path = paths[id], let (day,count) = sameDay[path],
                      let a = assets[id], a.year == 0 || day.hasPrefix(String(a.year)) else { continue }
                suggestions[id] = Self(id:id,value:CaptureStamp(day:day),reason:"同一文件夹中有日期的 \(count) 项均拍于同一天",confidence:"仅供参考")
            }
        }
        let ordered = items.compactMap { suggestions[$0.id] }
        return ordered.filter { assets[$0.id]?.day.count != 10 } + ordered.filter { assets[$0.id]?.day.count == 10 }
    }
}

extension Model {
    func editCaptures(_ changes:[String:CaptureStamp],reset:Set<String> = [],token:LibraryEditToken) throws {
        let ids = Set(changes.keys).union(reset)
        try validateEdits(token,ids:ids)
        guard reset.isDisjoint(with:changes.keys), changes.values.allSatisfy(\.valid) else {
            throw CatalogError("请输入有效的年份、日期或时间。")
        }
        var library = cat.current
        var edits = library.captureEdits ?? [:], years = library.yearOverrides ?? [:]
        var before = [String:CaptureBefore]()
        for id in ids {
            before[id] = CaptureBefore(edit:edits[id],year:years[id])
            let stamp = changes[id]
            edits[id] = stamp
            years[id] = stamp.flatMap { Int($0.day.prefix(4)) }
        }
        library.lastCaptureEdit = before
        library.captureEdits = edits.isEmpty ? nil : edits
        library.yearOverrides = years.isEmpty ? nil : years
        var next = cat
        next.libraries[next.activeIndex] = library
        try commit(next)
        track(.dates,.gallery,items:changes.count + reset.count)
    }

    func undoCaptureEdit(_ token:LibraryEditToken) throws {
        let previous = cat.current.lastCaptureEdit ?? [:]
        try validateEdits(token,ids:Set(previous.keys))
        var next = cat
        var edits = cat.current.captureEdits ?? [:], years = cat.current.yearOverrides ?? [:]
        for (id,before) in previous { edits[id] = before.edit; years[id] = before.year }
        next.libraries[next.activeIndex].captureEdits = edits.isEmpty ? nil : edits
        next.libraries[next.activeIndex].yearOverrides = years.isEmpty ? nil : years
        next.libraries[next.activeIndex].lastCaptureEdit = nil
        try commit(next)
    }
}
