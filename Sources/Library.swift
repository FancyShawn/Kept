import Foundation

struct Source: Codable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var groupID: GroupID
    var path = ""
    var connected = true
    var scanned = Date()
    var copies = [CopyInfo]()
    // Last seen records are searchable, but never treated as current copies.
    var previousCopies:[CopyInfo]?
    mutating func retainHistory(from old:Source) {
        guard old.id == id, old.path == path else { return }
        var seen = Set(copies.flatMap { $0.files.map(\.hash) })
        var history = [CopyInfo]()
        for prior in [old.copies,old.previousCopies ?? []] {
            for item in prior where seen.insert(item.id).inserted { history.append(item) }
        }
        previousCopies = history.isEmpty ? nil : history
    }
    var inventory: Inventory?
    var annualChecks: [Int:ManualRun]?
    var uploadLayout:UploadLayout?
    var medium: Medium?
    var origin: String?
    var viaPhone: Bool?
    var deviceID:UUID?
    var diskUUID:String?
    var batches:[ImportBatch]?
    var folderRules:[String:FolderRule]?
    var managedLocation:ManagedLocation?
    var isManagedOriginals:Bool { managedLocation != nil }
    var symbol: String { (medium ?? .folder).icon }
}

struct Component: Codable, Hashable {
    var ext: String
    var size: Int64
    var hash: String
    var file: String
    var liveID: String?
    var videoStamp:String? = nil
    var scanStamp:String? = nil
    var stem: String { (file as NSString).deletingPathExtension }
    var name: String { (file as NSString).lastPathComponent }
    var still: Bool { ["HEIC","HEIF","JPEG","JPG"].contains(ext) }
}
struct CopyInfo: Codable {
    var day: String
    var place = ""
    var files: [Component]
    var uncertain = false
    var detectedOrigin: String?
    var dateEvidence:String? = nil
    var id: String { files[0].hash }
    var primary: String { files[0].file }
    var missingLivePart: String? {
        guard files[0].liveID != nil else { return nil }
        if files[0].ext == "MOV" { return "照片" }
        if files[0].still && !files.contains(where:{ $0.ext == "MOV" }) { return "MOV" }
        return nil
    }
}
struct Location: Identifiable {
    var source: Source
    var copy: CopyInfo
    var id: String { source.id + ":" + copy.primary }
}
enum Kind: String, CaseIterable {
    case all = "全部", photo = "照片", live = "实况", video = "视频"
}
enum Coverage { case full, partial, absent, unknown, listed }
struct Asset: Identifiable {
    var id: String
    var locations: [Location]
    var files: [Component]
    var day: String
    var place: String
    var favorite: Bool
    var deleted: Date?
    var releasedIDs: Set<String>
    var released: Bool { !releasedIDs.isEmpty }
    var groups: [StorageGroup]
    var origin: String
    var inPhone: Bool
    var conflict: Bool
    var sample: Bool
    var unchecked = Set<GroupID>()
    var listedSources = Set<String>()
    var inventoryHits = [GroupID:InventoryHit]()
    struct Project {
        let id:UUID
        let name:String
        let keepLocal:Bool
    }
    var project:Project?
    var retainedBy:String? { project?.keepLocal == true ? project?.name : nil }
    var dateEvidence:String?
    var dateDisputed = false
    var name: String { files[0].name }
    var stem: String { (name as NSString).deletingPathExtension }
    var year: Int { Int(day.prefix(4)) ?? 0 }
    var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
    var kind: Kind {
        if ScannerEngine.movies.contains(files[0].ext) { return .video }
        return files.contains { $0.ext == "MOV" } ? .live : .photo
    }
}

struct Catalog: Codable {
    enum CodingKeys:String,CodingKey { case format,demo,libraries,workspaceID,devices,activeIndex }
    let format = "kept-catalog-1"
    var demo:Bool
    var workspaceID = UUID()
    var activeIndex = 0
    var libraries:[AssetLibrary]
    var devices = [StorageDevice]()
    init(demo:Bool,sources:[Source] = []) {
        self.demo = demo
        libraries = [AssetLibrary("人生相册",kind:.photos,sources:sources),
                     AssetLibrary("个人档案",kind:.files), AssetLibrary("其他备份",kind:.files)]
    }

    init(from decoder:Decoder) throws {
        let data = try decoder.container(keyedBy:CodingKeys.self)
        guard (try? data.decode(String.self,forKey:.format)) == format else {
            throw CatalogError("不支持此 Kept 管理数据格式。")
        }
        demo = try data.decode(Bool.self,forKey:.demo)
        workspaceID = try data.decode(UUID.self,forKey:.workspaceID)
        libraries = try data.decode([AssetLibrary].self,forKey:.libraries)
        for i in libraries.indices { libraries[i].normalizeProjects() }
        devices = try data.decode([StorageDevice].self,forKey:.devices)
        activeIndex = try data.decode(Int.self,forKey:.activeIndex)
        guard libraries.indices.contains(activeIndex), libraries.allSatisfy({ library in
            library.sources.allSatisfy { $0.copies.allSatisfy { !$0.files.isEmpty } }
        }) else { throw CatalogError("资产库或索引数据不完整。") }
    }

    mutating func updateSource(_ new:Source) {
        if let index = sources.firstIndex(where:{ $0.id == new.id }) {
            var next = new
            next.batches = sources[index].batches
            if photoLibrary && !demo && new.inventory == nil { next.retainHistory(from:sources[index]) }
            sources[index] = next
        } else { sources.append(new) }
    }

    func assets() -> [Asset] {
        guard photoLibrary else { return [] }
        let memberships = ProjectIndex(self)
        let sources = self.sources.map(\.catalogView)
        var grouped = [String: [Location]]()
        for s in sources {
            for c in s.copies { grouped[c.id, default: []].append(Location(source: s, copy: c)) }
        }
        var historical = Set<String>()
        if sources.contains(where:{ $0.previousCopies != nil }) {
            let indexed = Set(sources.flatMap { $0.copies.flatMap { $0.files.map(\.hash) } })
            for source in sources {
                for copy in source.previousCopies ?? [] where !indexed.contains(copy.id) {
                    historical.insert(copy.id)
                    grouped[copy.id,default:[]].append(Location(source:source,copy:copy))
                }
            }
        }
        let indexes = sources.compactMap(InventoryIndex.init)
        var ambiguous = Set<InventoryIndex.Key>()
        if !indexes.isEmpty || sources.contains(where:{ $0.annualChecks?.isEmpty == false }) {
            var hashes = [InventoryIndex.Key:String]()
            for source in sources {
                for copy in source.copies + (source.previousCopies ?? []).filter({ historical.contains($0.id) }) {
                    for file in copy.files {
                        let key = InventoryIndex.Key(name:file.name.lowercased(),size:file.size)
                        if let previous = hashes[key], previous != file.hash { ambiguous.insert(key) }
                        hashes[key] = file.hash
                    }
                }
            }
        }
        let unchecked = Set(groups.filter { group in
            let locations = sources.filter { $0.groupID == group.id }
            return locations.isEmpty || locations.contains { !$0.verifiedIndex }
        }.map(\.id))
        var result = grouped.map { id, list in
            let first = list[0].copy
            var components = first.files
            var uncertain = list.contains { $0.copy.uncertain }
            for item in list.dropFirst() {
                for part in item.copy.files {
                    if let known = components.first(where: { $0.ext == part.ext }) {
                        if known.hash != part.hash { uncertain = true }
                    } else if !components.contains(where: { $0.hash == part.hash }) {
                        components.append(part)
                    }
                }
            }
            let info = originInfo[id] ?? OriginInfo()
            let hints = Set(list.compactMap { $0.source.origin }.filter { !$0.isEmpty })
            let detected = list.compactMap { $0.copy.detectedOrigin }.first ?? ""
            let origin = !info.origin.isEmpty ? info.origin : (hints.count == 1 ? hints.first! : detected)
            let phone = phoneHistory.contains(id) || origin == "手机" || info.enteredPhone || list.contains {
                $0.source.viaPhone == true || group($0.source.groupID)?.scope == .phone
            }
            var asset = Asset(id: id, locations: list, files: components, day: first.day, place: first.place,
                         favorite: favorites.contains(id), deleted: deleted[id], releasedIDs: releasedMedia[id] ?? [],
                         groups:groups,origin:origin,inPhone:phone,
                         conflict: uncertain, sample: demo, unchecked:unchecked)
            asset.resolveDate(manual:current.yearOverrides?[id])
            memberships.apply(to:&asset)
            for index in indexes {
                if index.source.activeManual(asset.year) == nil, let group = group(index.source.groupID), let hit = index.match(asset,group:group,ambiguous:ambiguous) {
                    asset.listedSources.insert(index.source.id)
                    asset.inventoryHits[group.id] = hit
                }
            }
            // Historical filenames may match an independent directory listing.
            // Drop these locations before computing coverage, retrieval and release.
            if historical.contains(id) { asset.locations = [] }
            return asset
        }.sorted {
            if ($0.year == 0) != ($1.year == 0) { return $1.year == 0 }
            return ($0.day, $0.name, $0.id) > ($1.day, $1.name, $1.id)
        }
        let manual = sources.filter { $0.annualChecks?.isEmpty == false }
        if !manual.isEmpty {
            let byYear = Dictionary(grouping:result.indices,by:{ result[$0].year })
            for source in manual {
                guard let group = group(source.groupID), let checks = source.annualChecks else { continue }
                for year in checks.keys {
                    guard let run = source.activeManual(year), let indices = byYear[year] else { continue }
                    for i in indices { result[i].unchecked.insert(group.id) }
                    guard let receipt = run.currentReceipt else { continue }
                    let plan = ManualPlan(source:source,group:group,year:year,
                                          now:Calendar(identifier:.gregorian).component(.year,from:Date()),
                                          all:indices.map { result[$0] },rule:archiveRule(source),ambiguousKeys:ambiguous)
                    for i in indices {
                        if let path = plan.matchedAssets[result[i].id] {
                            result[i].listedSources.insert(source.id)
                            result[i].inventoryHits[group.id] = InventoryHit(name:source.name,path:path,at:receipt.date)
                        }
                    }
                }
            }
        }
        return result
    }

    func validate() throws { try validateWorkspace() }

    func validateLibrary() throws {
        try validatePolicies()
        try validateProjects()
        guard Set(sources.map(\.id)).count == sources.count, demo || releasedMedia.isEmpty else {
            throw CatalogError("管理数据来源不匹配")
        }
        var batchIDs = Set<UUID>()
        for s in sources {
            for batch in s.batches ?? [] {
                guard batchIDs.insert(batch.id).inserted, !batch.files.isEmpty, batch.files.allSatisfy({ !$0.file.isEmpty && !$0.file.hasPrefix("/") && !$0.file.split(separator:"/").contains("..") && !$0.hash.isEmpty }) else { throw CatalogError("导入记录不完整或重复。") }
            }
            try s.inventory?.validate()
            try s.uploadLayout?.validate()
            for (year,run) in s.annualChecks ?? [:] {
                guard (0...9999).contains(year), !run.fingerprint.isEmpty,
                      run.receipt == nil || run.receiptFolder != nil else { throw CatalogError("无效的年度同步记录。") }
                if let folder = run.receiptFolder { try UploadLayout(folder:folder).validate() }
                try run.receipt?.validate()
            }
            guard demo || s.path.hasPrefix("/") || (s.path.isEmpty && s.copies.isEmpty && !s.connected) else { throw CatalogError("目录路径无效") }
            for c in s.copies + (s.previousCopies ?? []) {
                guard !c.files.isEmpty, c.files.count <= 8, c.files.allSatisfy({
                    !$0.file.hasPrefix("/") && !$0.file.split(separator: "/").contains("..") &&
                    $0.size >= 0 && $0.size < (1 << 50) && !$0.hash.isEmpty &&
                    (demo ? Int($0.hash) != nil : $0.hash.count == 64 && $0.hash.allSatisfy(\.isHexDigit))
                }) else { throw CatalogError("管理数据包含无效的文件记录") }
            }
        }
    }
    static func example(year: Int) -> Catalog {
        var cat = Catalog(demo: true, sources: [
            Source(name: "Mac 本机", groupID: .local,medium:.mac), Source(name: "移动硬盘", groupID: .local, connected: false,medium:.disk),
            Source(name: "绿联 NAS", groupID: .nas,medium:.network), Source(name: "手机备份", groupID: .phone,medium:.phone),
            Source(name: "阿里云盘", groupID: .cloud,medium:.cloud)
        ])
        let images = [0,2,1,4,3,5,12,17,13,16,15,14,8,6,29,9,7,24,19,18,10,22,25,26,21,11,23,28]
        let places = ["山间湖泊", "日本旅行", "海岸漫游", "公路旅行", "林间散步", "往日时光"]
        for (i, image) in images.enumerated() {
            let group = i < 18 ? i / 6 : 3 + (i - 18) / 4
            let y = year - [0,1,2,3,4,5][group]
            let day = "\(y)-" + ["10-04","04-12","08-23","07-19","06-03","02-15"][group]
            let video = [2,8,14,18,24].contains(i)
            let live = [0,4,7,9,12,15,19,22,26].contains(i)
            let ext = video ? "MOV" : (i % 3 == 1 && !live ? "JPG" : "HEIC")
            let name = "\(y)/\(places[group])/IMG_\(8532-i*17)"
            let key = String(image)
            let size = Int64(3_820_500 + i*105_100) * (video ? 34 : 1)
            var files = [Component(ext: ext, size: size, hash: key, file: name+"."+ext)]
            if live { files.append(Component(ext: "MOV", size: 4_721_000, hash: "\(100+image)", file: name+".MOV")) }
            if live || i % 5 == 0 { files.append(Component(ext:"XMP",size: 3210,hash: "\(200+image)",file:name+".XMP")) }
            var indexes = [Int]()
            if i < 24 { indexes.append([3,11,22].contains(i) ? 1 : 0) }
            if i == 0 { indexes.append(1) }
            if ![5,10,20].contains(i) { indexes.append(2) }
            if live && i < 16 { indexes.append(3) }
            if ![1,6,13,21].contains(i) { indexes.append(4) }
            for j in indexes {
                var parts = files
                if j == 3 { parts.removeAll { $0.ext == "XMP" } }
                if [4,9,19].contains(i) && j == 2 { parts.removeAll { $0.ext == "MOV" } }
                cat.sources[j].copies.append(CopyInfo(day:day,place:places[group],files:parts))
            }
            if [1,5,8,12,17].contains(i) { cat.favorites.insert(key) }
        }
        cat.seedOrigins()
        cat.addSampleDevices()
        cat.seedSampleProjects()
        return cat
    }
}
struct CatalogError: LocalizedError {
    var message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}
func sizeText(_ bytes: Int64) -> String {
    bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
