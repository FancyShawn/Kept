import Foundation

// Keep the inventory's actual base separate from the intended backup root.
// A user can register the device, the library, or a single year's folder.
struct ArchiveRule {
    let root:String
    let library:String
    let album:String
    let kind:UploadLayout.Kind
    var validName:Bool {
        Catalog.validateName(library) && !library.hasPrefix(".") && !ManagedLocation.insidePackage(library) &&
        !ScannerEngine.forbidden.contains((library as NSString).pathExtension.lowercased())
    }

    init(_ source:Source,library:String,deviceRoot:String? = nil) {
        self.library = library
        kind = source.uploadLayout?.kind ?? .folders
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
    static func usableProject(_ name:String) -> Bool {
        Catalog.validateName(name) && !name.hasPrefix(".") && !ManagedLocation.insidePackage(name) &&
        !ScannerEngine.forbidden.contains((name as NSString).pathExtension.lowercased())
    }
    func directory(_ year:Int,project:String? = nil) -> String {
        if let project { return album+"/项目/"+project }
        return album+"/年度/"+(year > 0 ? String(year) : Self.undated)
    }
    func relativeDirectory(_ year:Int,project:String? = nil) -> String? {
        let path = directory(year,project:project)
        guard validName, project.map(Self.usableProject) != false else { return nil }
        if path == root { return "" }
        let prefix = root == "/" ? "/" : root+"/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }
    var template:UploadLayout {
        let prefix = album == root ? "" : library+"/"
        return UploadLayout(folder:prefix+"年度/{年份}",kind:kind,projectFolder:prefix+"项目/{项目名}")
    }
    static func isYear(_ component:String) -> Bool {
        component.count == 4 && (1900...2200).contains(Int(component) ?? 0)
    }
    // Strip only structural levels at the beginning. Keep event folders intact.
    func suffix(_ file:String,project:String? = nil) -> String {
        var parts = file.split(separator:"/").map(String.init)[...]
        if parts.count > 1 && parts.first == library { parts = parts.dropFirst() }
        if parts.count > 2, parts.first == "项目" || parts.first == "年度" {
            parts = parts.dropFirst(2)
        }
        while parts.count > 1, let first = parts.first,
              Self.isYear(first) || first == Self.undated || first == project { parts = parts.dropFirst() }
        return parts.joined(separator:"/")
    }
    func issue(at path:String,year:Int,project:String? = nil) -> String? {
        guard validName else { return "库名待核对" }
        guard path.hasPrefix(album+"/") else { return "库目录外" }
        let parts = path.dropFirst(album.count+1).split(separator:"/").dropLast().map(String.init)
        if let project {
            guard parts.first == "项目" else { return "应归项目" }
            guard parts.count > 1, parts[1] == project else { return "项目错放" }
        } else {
            if parts.first == "项目" { return "应归年度" }
            guard parts.first == "年度" else {
                if let first = parts.first, Self.isYear(first) { return first == String(year) ? "旧版目录" : "年份错放" }
                return "缺少年度层"
            }
            guard parts.count > 1 else { return "缺少年份" }
            if parts[1] != (year > 0 ? String(year) : Self.undated) { return "年份错放" }
            if parts.count > 2 && Self.isYear(parts[2]) { return "重复层级" }
        }
        if parts.count > 2 && [library,"年度","项目"].contains(parts[2]) { return "重复层级" }
        return nil
    }
    func proposal(_ part:Component,asset:Asset) -> String {
        if kind == .folders || asset.project != nil { return suffix(part.file,project:asset.project?.name) }
        return template.proposal(part,asset:asset)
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
            let project = asset.project?.name
            let actual = UploadLayout.join(rule.root,relative)
            var reason = rule.issue(at:actual,year:asset.year,project:project)
            if duplicate { reason = reason.map { $0+" · 重复" } ?? "重复副本" }
            if let reason {
                rows.append(Finding(id:rows.count,reason:reason,actual:actual,
                                    suggested:rule.validName && project.map(ArchiveRule.usableProject) != false ?
                                        rule.directory(asset.year,project:project) : nil,listed:list != nil))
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
