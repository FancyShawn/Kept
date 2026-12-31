import Foundation

// Keep the inventory's actual base separate from the intended backup root.
// A user can register the device, the library, or a single year's folder.
struct ArchiveRule {
    let root:String
    let library:String
    let album:String
    var validName:Bool {
        Catalog.validateName(library) && !library.hasPrefix(".") && !ManagedLocation.insidePackage(library) &&
        !ScannerEngine.forbidden.contains((library as NSString).pathExtension.lowercased())
    }

    init(_ source:Source,library:String,deviceRoot:String? = nil) {
        self.library = library
        let base = source.uploadRoot
        root = base
        let parts = base.split(separator:"/").map(String.init)
        if let deviceRoot, !deviceRoot.isEmpty, source.inventory?.aliScope == nil,
           DirectoryIdentity.contains(deviceRoot,base) {
            album = (deviceRoot as NSString).lastPathComponent == library ? deviceRoot : UploadLayout.join(deviceRoot,library)
        } else if source.path.isEmpty && source.inventory?.listingLibrary != nil {
            album = "/"+library
        } else if let i = parts.firstIndex(of:library) {
            album = "/"+parts[...i].joined(separator:"/")
        } else if let last = parts.last, Self.isYear(last) {
            // A standalone year folder is legacy evidence, not a root in
            // which to create yet another library and year.
            album = UploadLayout.join((base as NSString).deletingLastPathComponent,library)
        } else {
            album = UploadLayout.join(base,library)
        }
    }
    static let undated = "时间待确认"
    static func validProject(_ name:String) -> Bool {
        Catalog.validateName(name) && name.utf8.count <= 255 && !name.hasPrefix(".") &&
        !ManagedLocation.insidePackage(name) && !ScannerEngine.forbidden.contains((name as NSString).pathExtension.lowercased())
    }
    func directory(_ year:Int,project:String? = nil) -> String {
        if let project { return album+"/项目/"+project }
        return album+"/年度/"+(year > 0 ? String(year) : Self.undated)
    }
    func relativeDirectory(_ year:Int,project:String? = nil) -> String? {
        if let project, !Self.validProject(project) { return nil }
        let path = directory(year,project:project)
        guard validName else { return nil }
        if path == root { return "" }
        let prefix = root == "/" ? "/" : root+"/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }
    var template:UploadLayout {
        let prefix = album == root ? "" : library+"/"
        return UploadLayout(folder:prefix+"年度/{年份}/{月份}")
    }
    static func isYear(_ component:String) -> Bool {
        component.count == 4 && (1900...2200).contains(Int(component) ?? 0)
    }
    static func month(_ day:String,year:Int) -> String {
        guard year > 0 else { return "" }
        let fields = day.split(separator:"-")
        guard fields.count >= 2, Int(fields[0]) == year,
              let value = Int(fields[1]), (1...12).contains(value) else { return "月份待确认" }
        return String(format:"%02d",value)
    }
    static func suffix(_ part:Component,day:String,year:Int) -> String {
        UploadLayout.join(month(day,year:year),part.name)
    }
    func issue(at path:String,year:Int,month:String,project:String? = nil) -> String? {
        guard validName else { return "库名待核对" }
        guard path.hasPrefix(album+"/") else { return "库目录外" }
        if let project {
            return (path as NSString).deletingLastPathComponent == directory(year,project:project) ? nil : "项目目录不符"
        }
        let parts = path.dropFirst(album.count+1).split(separator:"/").dropLast().map(String.init)
        guard parts.first == "年度" else { return "缺少年度层" }
        guard parts.count > 1 else { return "缺少年份" }
        if parts[1] != (year > 0 ? String(year) : Self.undated) { return "年份错放" }
        if parts.count > 2 && Self.isYear(parts[2]) { return "重复层级" }
        return (path as NSString).deletingLastPathComponent == UploadLayout.join(directory(year),month) ? nil : "月份目录不符"
    }
    func proposal(_ part:Component,asset:Asset) -> String {
        asset.archiveProject == nil ? Self.suffix(part,day:asset.day,year:asset.year) : part.name
    }
}

extension Catalog {
    func archiveRule(_ source:Source) -> ArchiveRule {
        ArchiveRule(source,library:current.name,deviceRoot:device(source.deviceID)?.root)
    }
}

// Check every visible copy once, including originals that exist only on this
// device. Never infer a file's year from an unverified listing alone.
struct DirectoryAudit {
    struct Finding:Identifiable {
        let id:Int
        let reason:String
        let actual:String
        let suggested:String?
        let listed:Bool
    }
    let findings:[Finding]
    let checked:Int
    let unknown:Int
    let root:String

    init(source:Source,rule:ArchiveRule,assets:[Asset]) {
        root = rule.album
        var rows = [Finding](), total = 0, skipped = 0
        typealias Key = InventoryIndex.Key
        var owners = [String:Int](), names = [Key:Set<String>]()
        let list = source.inventory
        for (id,asset) in assets.enumerated() where asset.deleted == nil {
            for location in asset.locations {
                for part in location.copy.files {
                    if list != nil {
                        names[Key(name:part.name.lowercased(),size:part.size),default:[]].insert(part.hash)
                    }
                    if let prior = owners[part.hash], prior != id { owners[part.hash] = -1 }
                    else { owners[part.hash] = id }
                }
            }
        }
        func inspect(_ relative:String,_ hash:String?,duplicate:Bool) {
            guard let hash, let id = owners[hash], id >= 0, source.activeManual(assets[id].year) == nil else {
                skipped += 1
                return
            }
            total += 1
            let asset = assets[id]
            let month = asset.archiveProject == nil ? ArchiveRule.month(asset.day,year:asset.year) : ""
            let actual = UploadLayout.join(rule.root,relative)
            var reason = rule.issue(at:actual,year:asset.year,month:month,project:asset.archiveProject)
            if duplicate { reason = reason.map { $0+" · 重复" } ?? "重复副本" }
            if let reason {
                rows.append(Finding(id:rows.count,reason:reason,actual:actual,
                                    suggested:rule.validName ? UploadLayout.join(rule.directory(asset.year,project:asset.archiveProject),month) : nil,listed:list != nil))
            }
        }
        if let list {
            for entry in list.files {
                let key = Key(name:(entry.path as NSString).lastPathComponent.lowercased(),size:entry.size)
                let matches = names[key]
                let hash = entry.sha256 ?? (entry.size > 0 && matches?.count == 1 ? matches?.first : nil)
                inspect(entry.path,hash,duplicate:false)
            }
        } else {
            let files = source.catalogView.copies.flatMap(\.files)
            let counts = Dictionary(grouping:files,by:\.hash)
            for part in files {
                inspect(part.file,part.hash,duplicate:(counts[part.hash]?.count ?? 0) > 1)
            }
        }
        findings = rows
        checked = total
        unknown = skipped
    }
}
