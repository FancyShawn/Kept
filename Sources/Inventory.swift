import Foundation

// Simulated mounts expose the same two kinds of evidence as a scanned directory.
enum SampleCheck {
    case contents
    case listing(relative:Bool)

    func read(_ source:Source,in catalog:Catalog) throws -> Source {
        guard catalog.demo, source.connected, !source.isApplePhotos else {
            throw CatalogError("请先接入模拟设备。")
        }
        var result = source
        result.scanned = Date()
        if !catalog.photoLibrary {
            result.inventory = Inventory(date:result.scanned,origin:"模拟目录清单",
                files:source.inventory?.files ?? [.init(path:"项目/说明.txt",size:512)],ordinaryFiles:true)
        } else {
            guard source.remote || source.backupFolder == true else { throw CatalogError("请选择模拟备份位置。") }
            switch self {
            case .contents: result.inventory = nil
            case .listing(let relative):
                let entries = source.copies.flatMap { $0.files.map { Inventory.Entry(path:$0.file,size:$0.size) } }
                guard !entries.isEmpty || source.inventory != nil else { throw CatalogError("模拟目录为空，没有可核对的清单。") }
                result.inventory = Inventory(date:result.scanned,origin:"模拟目录清单",
                    files:entries.isEmpty ? source.inventory?.files ?? [] : entries,
                    listingLibrary:relative ? catalog.current.name : nil)
            }
        }
        try result.inventory?.validate()
        return result
    }
}

// A listing is a separate observation. It never creates an asset or a verified copy.
struct Inventory:Codable {
    struct Entry:Codable {
        let path:String
        let size:Int64
        var sha256:String? = nil
    }
    let date:Date
    let origin:String
    let files:[Entry]
    var ordinaryFiles:Bool? = nil
    var aliScope:AliInventory.Scope? = nil
    // For an unmounted position a JSON listing may start inside the album.
    var listingLibrary:String? = nil

    static func supported(_ path:String) -> Bool {
        let ext = (path as NSString).pathExtension.uppercased()
        return ScannerEngine.images.contains(ext) || ScannerEngine.movies.contains(ext) || ext == "XMP"
    }
    func validate() throws {
        if let listingLibrary {
            guard Catalog.validateName(listingLibrary), !listingLibrary.hasPrefix("."), aliScope == nil else {
                throw CatalogError("清单所属的资产库目录无效。")
            }
        }
        guard !files.isEmpty, Set(files.map(\.path)).count == files.count,
              files.allSatisfy({ entry in
                  entry.size >= 0 && entry.size < (1 << 50) && !entry.path.contains("\0") && !entry.path.hasPrefix("/") &&
                  !DeviceMetadata.isReservedPath(entry.path) &&
                  !entry.path.split(separator:"/",omittingEmptySubsequences:false).contains(where: { $0 == "." || $0 == ".." || $0.isEmpty }) &&
                  (ordinaryFiles == true || Self.supported(entry.path))
              }) else { throw CatalogError("清单为空、路径重复或格式有误，保留上次记录。") }
    }
    static func folder(_ source:Source, ordinary:Bool = false, progress:(String)->Void) throws -> Self {
        let root = URL(fileURLWithPath:source.path,isDirectory:true).resolvingSymlinksInPath().standardizedFileURL
        guard !source.path.isEmpty, root.path != "/", !DeviceMetadata.isReservedPath(root.path), !ScannerEngine.inPackage(root) else {
            throw CatalogError("请选择普通素材目录。")
        }
        let keys:Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.isDirectoryKey,.fileSizeKey]
        var failure:Error?
        guard let walker = FileManager.default.enumerator(at:root,includingPropertiesForKeys:Array(keys),
              options:[.skipsHiddenFiles,.skipsPackageDescendants],errorHandler:{ _,error in failure = error; return false })
        else { throw CatalogError("无法读取目录。") }
        var files = [Entry]()
        while let url = walker.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys:keys)
            if values.isSymbolicLink == true || url.lastPathComponent.lowercased() == DeviceMetadata.directory || url.pathExtension.lowercased() == ManagedLocation.packageExtension || ScannerEngine.inPackage(url) { walker.skipDescendants(); continue }
            guard values.isRegularFile == true, ordinary || supported(url.path) else { continue }
            guard let size = values.fileSize, url.standardizedFileURL.path.hasPrefix(root.path+"/") else { throw CatalogError("无法获取文件大小。") }
            files.append(Entry(path:String(url.standardizedFileURL.path.dropFirst(root.path.count+1)),size:Int64(size)))
            if files.count.isMultiple(of:200) { progress("已列出 \(files.count) 个文件") }
        }
        if let failure { throw failure }
        return Self(date:Date(),origin:"目录清单",files:files,ordinaryFiles:ordinary ? true : nil)
    }

    static func json(_ url:URL,ordinary:Bool = false) throws -> Self {
        try jsonData(Data(contentsOf:url),ordinary:ordinary)
    }
    static func jsonData(_ data:Data,ordinary:Bool = false) throws -> Self {
        struct Row:Decodable { let Path:String; let Size:Int64; let IsDir:Bool? }
        let rows = try JSONDecoder().decode([Row].self,from:data)
        let files = rows.filter {
            $0.IsDir != true && (ordinary || supported($0.Path)) && !DeviceMetadata.isReservedPath($0.Path)
        }.map { Entry(path:$0.Path,size:$0.Size) }
        return Self(date:Date(),origin:"导入清单",files:files,ordinaryFiles:ordinary ? true : nil)
    }
}

struct InventoryHit {
    let name:String
    let path:String
    let at:Date
}

// Require an unambiguous file name and byte count, with all required components
// in the same remote directory. Never combine evidence across locations.
struct InventoryIndex {
    struct Key:Hashable { let name:String; let size:Int64 }
    let source:Source
    let paths:[Key:[String]]
    init?(_ source:Source) {
        guard let snapshot = source.inventory else { return nil }
        self.source = source
        paths = Dictionary(grouping:snapshot.files) { entry in
            Key(name:(entry.path as NSString).lastPathComponent.lowercased(),size:entry.size)
        }.mapValues { $0.map(\.path) }
    }
    func match(_ asset:Asset,group:StorageGroup,ambiguous:Set<Key>) -> InventoryHit? {
        guard !asset.conflict, let snapshot = source.inventory else { return nil }
        let required = asset.files.filter { group.requireXMP || $0.ext != "XMP" }
        for location in asset.locations where location.copy.missingLivePart == nil {
            var results = [String]()
            for file in required {
                guard let part = location.copy.files.first(where:{ $0.hash == file.hash }), part.size > 0 else { break }
                let key = Key(name:part.name.lowercased(),size:part.size)
                guard !ambiguous.contains(key), let choices = paths[key], choices.count == 1 else { break }
                results.append(choices[0])
            }
            if let path = results.first, results.count == required.count,
               Set(results.map { ($0 as NSString).deletingLastPathComponent }).count == 1 {
                return InventoryHit(name:source.name,path:path,at:snapshot.date)
            }
        }
        return nil
    }
}

extension Source {
    func accessLabel(demo:Bool) -> String {
        if demo { return connected ? "在线" : "离线" }
        if path.isEmpty { return inventory == nil ? "未绑定" : "清单" }
        return "按需访问"
    }
    var remote:Bool { medium == .cloud || medium == .network || medium == .phone }
    var lastCheck:Date? { inventory?.date ?? (copies.isEmpty ? nil : scanned) }
    var verifiedIndex:Bool { !isApplePhotos && inventory == nil && !copies.isEmpty }
}

// Repeat only an established directory check. A listing, a different account
// or a manual report must never silently turn into a read of the originals.
enum BackupRecheck {
    case example, directory, contents, chooseEvidence
}

extension Source {
    func recheckMode(in catalog:Catalog) -> BackupRecheck {
        if catalog.demo { return .example }
        guard !isManagedOriginals, remote || backupFolder == true, !path.isEmpty,
              inventory?.aliScope == nil,
              annualChecks?.keys.contains(where:{ activeManual($0) != nil }) != true else { return .chooseEvidence }
        if inventory?.origin == "目录清单" { return .directory }
        guard verifiedIndex, medium != .cloud, catalog.group(groupID)?.medium != .cloud else {
            return .chooseEvidence
        }
        return .contents
    }
}
