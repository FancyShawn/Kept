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
    var listingOnly:Bool?
    var annualChecks: [Int:ManualRun]?
    var medium: Medium?
    var origin: String?
    var viaPhone: Bool?
    var deviceID:UUID?
    var diskUUID:String?
    var batches:[ImportBatch]?
    var backupHidden:[String:FolderMetadata.Status]?
    var backupMetadata:Bool?
    var folderRules:[String:FolderRule]?
    var managedLocation:ManagedLocation?
    var inPlace:Bool?
    var backupFolder:Bool?
    var appleLibraryID:String?
    var appleTrash:[AppleTrashItem]?
    // Live external index only. A cloud-evicted original still has a known
    // content ID, even after its former metadata has been discarded.
    var appleMatches:[String:String]?
    var isManagedOriginals:Bool { managedLocation != nil }
    // Logical ownership only. Never use this to authorize a filesystem operation.
    func storesOriginals(inSample sample:Bool) -> Bool {
        sample ? backupFolder != true && inPlace != true && !isApplePhotos && (medium == .mac || medium == .disk) : isManagedOriginals
    }
    var displayName:String {
        managedLocation == .app && name == "Mac 本机" ? MacModel.current.rawValue : name
    }
    var symbol:String {
        if isApplePhotos { return "photo.on.rectangle.angled" }
        if managedLocation == .app { return MacModel.current.symbol }
        return (medium ?? .folder).icon
    }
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
    var captureFolder:String?
    var dateEvidence:String? = nil
    var captureClock:String?
    var applePhoto:ApplePhoto?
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
    // Resolved from the library's registered media, without probing a volume.
    var device: StorageDevice? = nil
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
    var appleControlled:Bool {
        locations.contains { $0.source.isApplePhotos } && !locations.contains { $0.source.storesOriginals(inSample:sample) }
    }
    var released: Bool { !releasedIDs.isEmpty }
    var groups: [StorageGroup]
    var origin: String
    var inPhone: Bool
    var conflict: Bool
    var sample: Bool
    var independentArchives = [GroupID:Set<GroupID>]()
    var unchecked = Set<GroupID>()
    var listedSources = Set<String>()
    var inventoryHits = [GroupID:InventoryHit]()
    struct Project {
        let id:UUID
        let name:String
        let keepLocal:Bool
    }
    var projects = [Project]()
    var archiveProject:String?
    func belongs(to id:UUID) -> Bool { projects.contains { $0.id == id } }
    var retainedBy:String? {
        let names = projects.filter(\.keepLocal).map(\.name)
        return names.isEmpty ? nil : names.joined(separator:"、")
    }
    var dateEvidence:String?
    var dateDisputed = false
    var captureClock:String?
    var nameHint:ImageHint?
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
    var migratedDeletions = false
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
        for i in libraries.indices {
            if libraries[i].purgeHistory != nil {
                libraries[i].migrateDeletions(demo:demo)
                migratedDeletions = true
            }
            if !demo { libraries[i].removeUnusedBackupDefaults() }
        }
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
        let groups = activeStorageGroups
        let archivePeers = independentArchives
        let memberships = ProjectIndex(self)
        let suppressed = current.suppressedIDs
        let sources = self.sources.map { original -> Source in
            var view = original.catalogView
            if !suppressed.isEmpty {
                if !original.isManagedOriginals { view.copies.removeAll { suppressed.contains($0.id) } }
                view.previousCopies?.removeAll { suppressed.contains($0.id) }
            }
            return view
        }
        var grouped = [String: [Location]]()
        for s in sources {
            let device = enclosingDevice(s)
            for c in s.copies { grouped[c.id, default: []].append(Location(source:s,copy:c,device:device)) }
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
            let locations = sources.filter { $0.groupID == group.id && !$0.isApplePhotos }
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
                         favorite: favorites.contains(id) || (current.unstarredApplePhotos?.contains(id) != true && list.contains { $0.copy.applePhoto?.favorite == true }), deleted: deleted[id], releasedIDs: releasedMedia[id] ?? [],
                         groups:groups,origin:origin,inPhone:phone,
                         conflict: uncertain, sample: demo, independentArchives:archivePeers, unchecked:unchecked)
            if asset.kind == .photo {
                asset.nameHint = list.lazy.compactMap { ImageHint.name($0.copy.primary) }.first
            }
            asset.resolveDate(manual:current.yearOverrides?[id],migrated:current.migratedPhotoDays?[id])
            if let edit = current.captureEdits?[id] {
                asset.day = edit.day
                asset.captureClock = edit.clock
                asset.dateDisputed = false
                asset.dateEvidence = "已校正 · 仅在册"
            } else {
                asset.captureClock = list.first { $0.copy.day == asset.day && $0.copy.captureClock != nil }?.copy.captureClock
            }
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
            if $0.day == $1.day, $0.captureClock != $1.captureClock {
                return ($0.captureClock ?? "") > ($1.captureClock ?? "")
            }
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
        for (id,item) in current.pendingCleanup ?? [:] {
            guard current.suppressedIDs.contains(id), !item.locations.isEmpty,
                  demo ? Int(id) != nil : id.utf8.count == 64 && id.allSatisfy(\.isHexDigit)
            else { throw CatalogError("待清理项目无效。") }
        }
        let identifiers = appleSources.compactMap(\.appleLibraryID)
        guard Set(identifiers).count == identifiers.count else { throw CatalogError("Apple 照片图库重复。") }
        for source in appleSources {
            guard isMainLibrary, !source.isManagedOriginals, !source.remote,
                  (demo ? source.path.isEmpty : source.path.lowercased().hasSuffix(".photoslibrary")), source.inventory == nil,
                  UUID(uuidString:source.appleLibraryID ?? "") != nil,
                  (source.appleTrash ?? []).allSatisfy({ UUID(uuidString:$0.uuid) != nil && $0.hash.count == 64 && $0.hash.allSatisfy(\.isHexDigit) }),
                  (source.appleMatches ?? [:]).allSatisfy({ UUID(uuidString:$0.key) != nil && (demo ? Int($0.value) != nil : $0.value.count == 64 && $0.value.allSatisfy(\.isHexDigit)) }),
                  source.copies.allSatisfy({ $0.applePhoto != nil }) else { throw CatalogError("Apple 照片来源无效。") }
        }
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
    // Keep the original import exercise in a stable order. New scenes use
    // separate IDs, including 90...94 from the first standalone preview.
    @discardableResult
    mutating func addDemoScenes(year:Int) -> Bool {
        guard demo, isMainLibrary, let mac = sources.firstIndex(where:{ !$0.isApplePhotos && $0.medium == .mac }) else { return false }
        // A custom demo snapshot can have its own assets. Only expand the
        // shipped library, identified by its original scene IDs.
        let existing = sources.flatMap(\.copies)
        var known = Set(existing.map(\.id)).union(current.suppressedIDs)
        guard Set(["0","3","6","14","22","28"]).isSubset(of:known) else { return false }
        let originalCount = known.count
        let disk = sources.firstIndex { $0.medium == .disk } ?? mac
        let nas = sources.firstIndex { $0.medium == .network }
        let cloud = sources.firstIndex { $0.medium == .cloud }
        let days = ["09-21","05-12","03-18","12-08","04-06","06-15","11-23","07-05"]
        let places = ["窗边的猫","公园遛狗","周末餐桌","午后咖啡","春日花市","自然观察","城市漫步","在路上"]
        let series = [32,41,60,75]
        let reduced = [34,39,44,45,51,54,59,64,69,73,77]
        let anchor = existing.first { $0.id == "0" }
        let start = anchor.flatMap { Int($0.day.prefix(4)) } ?? year
        var additions = [Int:[CopyInfo]]()
        func insert(_ id:Int,day:String,place:String,stem:String,location:Int,backup:Bool) {
            guard known.insert(String(id)).inserted else { return }
            let url = Bundle.main.url(forResource:String(id),withExtension:"jpg",subdirectory:"Samples")
            let size = url.flatMap { try? $0.resourceValues(forKeys:[.fileSizeKey]).fileSize } ?? (id < 80 ? 160000 : 9500)
            let file = Component(ext:"JPG",size:Int64(size),hash:String(id),file:"人生相册/年度/\(day.prefix(4))/\(day.dropFirst(5).prefix(2))/\(stem).jpg")
            let copy = CopyInfo(day:day,place:place,files:[file])
            additions[location,default:[]].append(copy)
            if backup, let nas { additions[nas,default:[]].append(copy) }
            if backup, let cloud, id % 4 != 0 { additions[cloud,default:[]].append(copy) }
        }
        for id in 32...79 {
            let event = (id-32)/6
            let day = "\(start-event/3)-"+days[event]
            let place = places[event], stem = "IMG_\(6100+id)"
            let location = event.isMultiple(of:2) ? mac : disk
            if let n = series.firstIndex(of:id) {
                for (frame,key) in [id,300+2*n,301+2*n].enumerated() {
                    insert(key,day:day,place:place,stem:stem+"_BURST00\(frame+1)",location:location,backup:true)
                }
            } else {
                insert(id,day:day,place:place,stem:stem,location:location,backup:true)
                if let n = reduced.firstIndex(of:id) {
                    insert(308+n,day:day,place:place,stem:stem+"_转存",location:mac,backup:false)
                }
            }
        }
        for (id,key) in [(90,"0"),(91,"0"),(92,"3"),(93,"14"),(94,"6")] {
            guard let original = existing.first(where:{ $0.id == key }) else { continue }
            let stem = (original.files[0].name as NSString).deletingPathExtension
            insert(id,day:original.day,place:original.place,stem:stem+(id == 91 ? "_缩略版" : "_压缩版"),location:mac,backup:false)
        }
        let examples = ["截屏_在册图库","IMG_8102","Screenshot_放大预览","IMG_8104",
                        "IMG_8105","表情包_好耶","Sticker_先歇会儿","IMG_8108"]
        for (i,stem) in examples.enumerated() {
            insert(400+i,day:"\(start)-08-0\(i < 4 ? 2 : 3)",place:i < 4 ? "使用记录" : "聊天收藏",
                   stem:stem,location:mac,backup:false)
        }
        for (index,copies) in additions { sources[index].copies += copies }
        let upgraded = addCleanupDemoCopies(mac:mac,nas:nas,reduced:reduced)
        // Camera timestamps survived on the originals, but not the exported JPEGs.
        let clocks = ["0":"15:28:10","34":"09:12:48","45":"12:05:30","73":"17:46:21"]
        var seeded = false
        for s in sources.indices {
            for i in sources[s].copies.indices {
                let copy = sources[s].copies[i]
                if Int(copy.id) != nil, !["30","31"].contains(copy.id), !copy.place.isEmpty, copy.captureFolder == nil {
                    sources[s].copies[i].captureFolder = String(copy.day.prefix(4))+"/"+copy.place
                    seeded = true
                }
                if copy.id == "36", copy.day == "\(start)-09-21", copy.dateEvidence == nil,
                   copy.files.first?.name == "IMG_6136.jpg", current.yearOverrides?[copy.id] == nil {
                    sources[s].copies[i].day = String(start)
                    sources[s].copies[i].dateEvidence = "目录年份"
                    seeded = true
                }
                if let time = clocks[copy.id], copy.captureClock == nil, copy.day.count == 10 {
                    sources[s].copies[i].captureClock = time
                    seeded = true
                }
            }
        }
        // Refresh only bundled sample paths. Keep imports, manual rules, removals and user edits.
        for s in sources.indices where sources[s].path.isEmpty && !sources[s].isApplePhotos && sources[s].folderRules == nil {
            let batchFiles = Set((sources[s].batches ?? []).flatMap(\.files))
            for i in sources[s].copies.indices {
                let copy = sources[s].copies[i]
                guard Int(copy.id) != nil, let year = Int(copy.day.prefix(4)),
                      current.pendingCleanup?[copy.id] == nil, !copy.files.contains(where:{ batchFiles.contains(ImportFile($0)) }),
                      copy.primary.hasPrefix("\(year)/\(copy.place)/") ||
                        (copy.id == "36" && copy.day.count == 4 && copy.primary.contains("/09/")) else { continue }
                for k in copy.files.indices {
                    let suffix = ArchiveRule.suffix(copy.files[k],day:copy.day,year:year)
                    sources[s].copies[i].files[k].file = current.name+"/年度/\(year)/"+suffix
                }
                seeded = true
            }
        }
        return seeded || upgraded || known.count != originalCount
    }

    static func example(year: Int) -> Catalog {
        var cat = Catalog(demo: true, sources: [
            Source(name: "Mac 本机", groupID: .local,medium:.mac), Source(name: "移动硬盘", groupID: .local, connected: false,medium:.disk),
            Source(name: "绿联 NAS", groupID: .nas,medium:.network),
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
            let name = "人生相册/年度/\(y)/\(day.dropFirst(5).prefix(2))/IMG_\(8532-i*17)"
            let key = String(image)
            let size = Int64(3_820_500 + i*105_100) * (video ? 34 : 1)
            var files = [Component(ext: ext, size: size, hash: key, file: name+"."+ext)]
            if live { files.append(Component(ext: "MOV", size: 4_721_000, hash: "\(100+image)", file: name+".MOV")) }
            if live || i % 5 == 0 { files.append(Component(ext:"XMP",size: 3210,hash: "\(200+image)",file:name+".XMP")) }
            var indexes = [Int]()
            if i < 24 { indexes.append([3,11,22].contains(i) ? 1 : 0) }
            if i == 0 { indexes.append(1) }
            if ![5,10,20].contains(i) { indexes.append(2) }
            if ![1,6,13,21].contains(i) { indexes.append(3) }
            for j in indexes {
                var parts = files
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
