import Foundation

// Logical bytes after permanent deletion. Never probe a mount here. A managed
// disk may need reconnecting, and TrashPlan still checks the live files.
struct CleanupEstimate {
    let bytes:Int64
    let macBytes:Int64
    let diskBytes:Int64
    let excluded:Int

    init(items:[Asset],demo:Bool) {
        var seen = Set<String>(), unsafe = Set<String>()
        var targets = [String:[Location]]()
        for item in items where seen.insert(item.id).inserted {
            guard !item.conflict, !item.appleControlled else { continue }
            for location in item.locations {
                let source = location.source
                guard !item.releasedIDs.contains(source.id),
                      demo ? (source.medium == .mac || source.medium == .disk) : source.isManagedOriginals else { continue }
                guard !source.isApplePhotos, !source.remote, source.inventory == nil,
                      demo || Self.managed(source), !location.copy.uncertain,
                      location.copy.files.first?.hash == item.id else {
                    unsafe.insert(item.id)
                    continue
                }
                targets[source.id,default:[]].append(location)
            }
        }

        var amounts = [String:(mac:Int64,disk:Int64)]()
        for locations in targets.values {
            guard let source = locations.first?.source else { continue }
            var owners = [String:String]()
            var selected = [String:Set<Component>]()
            for location in locations {
                let id = location.copy.id
                for file in location.copy.files {
                    let path = file.file.lowercased()
                    if let other = owners.updateValue(id,forKey:path) {
                        unsafe.insert(other)
                        unsafe.insert(id)
                    }
                    guard Self.safe(file,demo:demo) else { unsafe.insert(id); continue }
                    selected[id,default:[]].insert(file)
                }
            }
            // A previous scan may have left searchable history. Require a
            // current, unshared index entry for every component of the item.
            if !demo {
                var matched = [String:Int]()
                for copy in source.copies {
                    guard let id = copy.files.first?.hash else { continue }
                    for file in copy.files {
                        if let owner = owners[file.file.lowercased()], owner != id { unsafe.insert(owner) }
                        guard let files = selected[id] else { continue }
                        if !files.contains(file) { unsafe.insert(id) }
                        matched[id,default:0] += 1
                    }
                }
                for (id,files) in selected where matched[id] != files.count { unsafe.insert(id) }
            }
            for (id,files) in selected where !unsafe.contains(id) {
                var amount = amounts[id] ?? (mac:0,disk:0)
                for file in files {
                    if source.medium == .disk { amount.disk += file.size }
                    else { amount.mac += file.size }
                }
                amounts[id] = amount
            }
        }
        for id in unsafe { amounts[id] = nil }
        macBytes = amounts.values.reduce(0) { $0 + $1.mac }
        diskBytes = amounts.values.reduce(0) { $0 + $1.disk }
        bytes = macBytes + diskBytes
        excluded = seen.count - amounts.count
    }

    private static func managed(_ source:Source) -> Bool {
        let root = source.path
        guard root.hasPrefix("/"), !root.contains("\0"), !root.contains("//"),
              !root.split(separator:"/").contains(where:{ $0 == "." || $0 == ".." }) else { return false }
        switch source.managedLocation {
        case .app:
            return source.medium == .mac && source.deviceID == nil && source.diskUUID == nil && root.hasSuffix("/Originals")
        case .package:
            return source.medium == .disk && source.deviceID != nil && source.diskUUID?.isEmpty == false &&
                root.hasPrefix("/Volumes/") && root.hasSuffix("/"+ManagedLocation.packageName)
        case nil: return false
        }
    }

    private static func safe(_ part:Component,demo:Bool) -> Bool {
        part.size > 0 && part.size < (1 << 50) &&
        (demo ? Int(part.hash) != nil : part.hash.count == 64 && part.hash.allSatisfy(\.isHexDigit)) &&
        !DeviceMetadata.isReservedPath(part.file) &&
        !part.file.contains("\0") && !part.file.split(separator:"/",omittingEmptySubsequences:false)
            .contains { $0.isEmpty || $0.hasPrefix(".") } &&
        part.ext == (part.file as NSString).pathExtension.uppercased() &&
        (ScannerEngine.images.contains(part.ext) || ScannerEngine.movies.contains(part.ext) || part.ext == "XMP")
    }
}
