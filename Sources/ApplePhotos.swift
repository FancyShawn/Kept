import Foundation
import Darwin
import SQLite3
import CryptoKit

// An Apple library is a read-only source. The library UUID identifies the
// catalog, the volume UUID identifies the disk, and neither identifies a file.
struct ApplePhoto:Codable {
    let uuid:String
    let favorite:Bool
    let albums:[String]
    let local:Bool
    let originalExtension:String
    // The catalog path is UUID/display name. Read only the two known
    // originals inside Photos, never a path supplied by the display name.
    func relativePath(_ part:Component,in copy:CopyInfo) -> String? {
        guard UUID(uuidString:uuid) != nil, !originalExtension.isEmpty,
              !originalExtension.contains("/"), !originalExtension.contains("\0"),
              part.file == uuid+"/"+part.name else { return nil }
        let suffix = part.file == copy.primary ? "."+originalExtension : "_3.mov"
        return "originals/\(uuid.prefix(1))/\(uuid)"+suffix
    }

    static func placeholder(_ library:String,_ uuid:String,_ index:Int) -> String {
        SHA256.hash(data:Data("photos:\(library):\(uuid):\(index)".utf8)).map { String(format:"%02x",$0) }.joined()
    }
}

// Only previously visible items can be mirrored here. Do not fetch
// original files, posters or metadata from Recently Deleted.
struct AppleTrashItem:Codable,Identifiable {
    let uuid:String
    let hash:String
    let name:String
    var id:String { uuid }
}

extension Source {
    var isApplePhotos:Bool { appleLibraryID != nil }
    // Keep only the ID mapping for matches that still exist in this
    // library. Rebuild it on each successful sync, never on disconnect.
    mutating func compactAppleMatches(_ hidden:Set<String>) {
        guard isApplePhotos, !hidden.isEmpty else { return }
        var matches = appleMatches ?? [:]
        copies.removeAll { copy in
            guard !copy.files.isEmpty, hidden.contains(copy.id), let uuid = copy.applePhoto?.uuid else { return false }
            matches[uuid] = copy.id
            return true
        }
        appleTrash?.removeAll { hidden.contains($0.hash) }
        if appleTrash?.isEmpty == true { appleTrash = nil }
        appleMatches = matches.isEmpty ? nil : matches
    }
    var photoDeviceName:String {
        MountedDisk.root(of:path).map { ($0 as NSString).lastPathComponent } ?? MacModel.current.rawValue
    }
    func mountedPhotos(_ disks:[MountedDisk]) -> Source? {
        guard isApplePhotos else { return nil }
        var result = self
        if MountedDisk.root(of:path) != nil {
            switch MountedDisk.match(path,expected:diskUUID,in:disks) {
            case .matched: break
            case .moved(let newPath): result.path = newPath
            default: return nil
            }
        } else if diskUUID != nil { return nil }
        return result
    }
}

extension Catalog {
    func samplePhotos(year:Int) throws -> Source {
        guard demo, isMainLibrary, let group = hotGroup else { throw CatalogError("请先打开演示相册。") }
        if let existing = appleSources.first { return existing }
        var source = Source(name:"Photos Library",groupID:group.id,medium:.mac,appleLibraryID:UUID().uuidString)
        source.copies = ImportPlan.sampleSource(self,year:year).copies.prefix(2).enumerated().map { index,copy in
            var item = copy
            let id = UUID().uuidString
            item.applePhoto = ApplePhoto(uuid:id,favorite:index == 0,albums:["旅行"],local:true,originalExtension:copy.files[0].ext)
            item.files = copy.files.map { file in
                var part = file
                part.file = id+"/"+file.name
                return part
            }
            return item
        }
        return source
    }

    var appleSources:[Source] { sources.filter(\.isApplePhotos) }
    func photoSelection(_ disks:[MountedDisk],only:String?) -> Set<String> {
        Set(appleSources.filter { ($0.id == only || only == nil) && $0.mountedPhotos(disks) != nil }.map(\.id))
    }
    mutating func mergeApplePhotos(_ source:Source) throws {
        guard let uuid = source.appleLibraryID, isMainLibrary, demo == source.path.isEmpty,
              !allSources.contains(where:{ $0.id != source.id && $0.appleLibraryID == uuid }) else {
            throw CatalogError("这个 Apple 照片图库已接入，请从「同步 Apple 照片」更新。")
        }
        var visible = source
        visible.compactAppleMatches(current.suppressedIDs)
        if let index = sources.firstIndex(where:{ $0.id == source.id }) {
            guard sources[index].appleLibraryID == uuid else { throw CatalogError("图库身份已变化，保留上次记录。") }
            // An iCloud-only asset acquires a real content ID on the first
            // sync after its original is downloaded. Keep local decisions.
            var pending = [String:String]()
            for old in sources[index].copies where old.files.first?.scanStamp == nil {
                if let id = old.applePhoto?.uuid, old.id == ApplePhoto.placeholder(uuid,id,0) { pending[id] = old.id }
            }
            if !pending.isEmpty {
                var library = current
                for copy in visible.copies {
                    guard let id = copy.applePhoto?.uuid, let prior = pending[id], prior != copy.id else { continue }
                    library.promotePhoto(prior,to:copy.id)
                }
                libraries[activeIndex] = library
            }
            let prior = sources[index]
            sources[index] = visible
            var gone = Set(prior.copies.map(\.id))
            gone.formUnion((prior.appleTrash ?? []).map(\.hash))
            for remaining in sources {
                gone.subtract(remaining.copies.map(\.id))
                gone.subtract((remaining.previousCopies ?? []).map(\.id))
                gone.subtract((remaining.appleTrash ?? []).map(\.hash))
            }
            libraries[activeIndex].forgetMetadata(gone)
            libraries[activeIndex].refreshPurgeLocations([source])
        } else { sources.append(visible) }
    }
}

private extension AssetLibrary {
    mutating func promotePhoto(_ old:String,to new:String) {
        migratePhotoEdits(from:old,to:new)
        if favorites.remove(old) != nil { favorites.insert(new) }
        if unstarredApplePhotos?.remove(old) != nil { unstarredApplePhotos?.insert(new) }
        if let date = deleted.removeValue(forKey:old), deleted[new] == nil { deleted[new] = date }
        if let year = yearOverrides?.removeValue(forKey:old), yearOverrides?[new] == nil { yearOverrides?[new] = year }
        if let category = imageCategories?.removeValue(forKey:old), imageCategories?[new] == nil { imageCategories?[new] = category }
        for i in mediaProjects?.indices ?? 0..<0 {
            let included = mediaProjects?[i].members.remove(old) != nil
            let excluded = mediaProjects?[i].excluded.remove(old) != nil
            if included && mediaProjects?[i].excluded.contains(new) != true { mediaProjects?[i].members.insert(new) }
            if excluded && mediaProjects?[i].members.contains(new) != true { mediaProjects?[i].excluded.insert(new) }
        }
    }
}

// Only inspect paths inside an explicitly selected local Photos package.
// Never allow an index entry to point at a referenced file outside the package.
struct ApplePackage {
    let root:String
    let identity:DirectoryIdentity
    init(_ source:Source) throws {
        let parent = (source.path as NSString).deletingLastPathComponent
        let mounts = PreviewMounts()
        guard (source.path as NSString).pathExtension.lowercased() == "photoslibrary",
              !source.path.contains("\0"), mounts.localWorkDirectory(parent),
              !ManagedLocation.insidePackage(source.path),
              source.mountedPhotos(MountedDisk.list(mounts))?.path == source.path else {
            throw CatalogError("请接入原硬盘，并选择本机或移动硬盘上的 .photoslibrary 图库。")
        }
        root = source.path
        identity = try DirectoryIdentity(root)
        guard identity.device == (try DirectoryIdentity(parent)).device else { throw CatalogError("图库所在卷已变化。") }
    }

    func original(_ file:Component,copy:CopyInfo) -> URL? {
        guard let path = copy.applePhoto?.relativePath(file,in:copy), let stamp = file.scanStamp else { return nil }
        guard let value = info(path), value.st_size == file.size, stamp == LocalOriginal.stamp(value) else { return nil }
        return url(path)
    }

    func info(_ relative:String) -> stat? {
        var path = root, info = stat()
        for part in relative.split(separator:"/",omittingEmptySubsequences:false) {
            guard !part.isEmpty, part != ".", part != "..", !part.contains("\0") else { return nil }
            path += "/" + part
            guard lstat(path,&info) == 0, info.st_dev == identity.device,
                  info.st_mode & S_IFMT != S_IFLNK, info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        }
        return info.st_mode & S_IFMT == S_IFREG ? info : nil
    }
    func url(_ relative:String) -> URL { URL(fileURLWithPath:root+"/"+relative,isDirectory:false) }

    // SQLite can create -shm or recover a WAL even during reads. Give it an
    // isolated copy of a stable database + WAL pair, never the user's files.
    func index(known:Set<String> = []) throws -> AppleIndex {
        let manager = FileManager.default
        let work = manager.temporaryDirectory.appendingPathComponent("KeptPhotos-"+UUID().uuidString)
        try manager.createDirectory(at:work,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? manager.removeItem(at:work) }
        let name = "database/Photos.sqlite"
        let db = work.appendingPathComponent("Photos.sqlite")
        func versions() throws -> [String:String] {
            var versions = [String:String]()
            for suffix in ["","-wal","-journal"] {
                if let file = info(name+suffix) {
                    guard suffix != "-journal" || file.st_size == 0 else { throw CatalogError("图库正在更新，请关闭「照片」后重试。") }
                    if file.st_size > 0 { versions[suffix] = LocalOriginal.stamp(file) }
                } else {
                    var attributes = stat()
                    guard lstat(root+"/"+name+suffix,&attributes) != 0, errno == ENOENT else {
                        throw CatalogError("无法安全读取图库，请检查「隐私与安全性」中的照片或完全磁盘访问权限。")
                    }
                }
            }
            guard versions[""] != nil else { throw CatalogError("找不到 Photos.sqlite，请选择完整的 Apple 照片图库。") }
            return versions
        }
        let before = try versions()
        for suffix in before.keys {
            try Task.checkCancellation()
            try manager.copyItem(at:url(name+suffix),to:work.appendingPathComponent("Photos.sqlite"+suffix))
        }
        guard before == (try versions()) else { throw CatalogError("读取时图库发生变化，请关闭「照片」后重试。") }
        let fd = try identity.openCurrent()
        close(fd)
        // macOS read-only SQLite expects both sidecars to exist in WAL mode.
        if before["-wal"] == nil { try Data().write(to:URL(fileURLWithPath:db.path+"-wal")) }
        try Data().write(to:URL(fileURLWithPath:db.path+"-shm"))
        return try AppleIndex.read(db,known:known)
    }
}

struct AppleIndex {
    struct Row {
        let uuid:String
        let original:String
        let file:String
        let day:String
        let favorite:Bool
        let video:Bool
        let live:Bool
        let size:Int64
        let albums:[String]
    }
    let uuid:String
    let rows:[Row]
    let recentlyDeleted:Set<String>

    // Photos uses Core Data. Relation numbers vary with the model version.
    // Accept only known numeric table/column patterns, never raw identifiers.
    static func read(_ file:URL,known:Set<String> = []) throws -> Self {
        let unsupported = CatalogError("无法识别这个 Photos 图库版本或索引不完整，原有记录未更改。")
        var handle:OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(file.path,&handle,SQLITE_OPEN_READONLY,nil) == SQLITE_OK, let db = handle else { throw unsupported }
        func query(_ sql:String,_ cursor:Int64? = nil,_ body:(OpaquePointer)throws->Void) throws {
            var raw:OpaquePointer?
            guard sqlite3_prepare_v2(db,sql,-1,&raw,nil) == SQLITE_OK, let stmt = raw else { throw unsupported }
            defer { sqlite3_finalize(stmt) }
            if let cursor { sqlite3_bind_int64(stmt,1,cursor) }
            while true {
                try Task.checkCancellation()
                switch sqlite3_step(stmt) {
                case SQLITE_DONE: return
                case SQLITE_ROW: try body(stmt)
                default: throw unsupported
                }
            }
        }
        func string(_ stmt:OpaquePointer,_ index:Int32) -> String {
            sqlite3_column_text(stmt,index).map { String(cString:$0) } ?? ""
        }
        try query("PRAGMA trusted_schema=OFF") { _ in }
        var uuid = ""
        try query("SELECT Z_UUID FROM Z_METADATA WHERE Z_VERSION > 0 LIMIT 1") { uuid = string($0,0) }
        guard UUID(uuidString:uuid) != nil else { throw unsupported }
        var tables = [String]()
        try query("SELECT name FROM sqlite_master WHERE type = 'table' AND name GLOB 'Z_[0-9]*ASSETS' LIMIT 64") {
            let name = string($0,0)
            if name.wholeMatch(of:#/Z_[0-9]+ASSETS/#) != nil { tables.append(name) }
        }
        guard tables.count == 1, let table = tables.first else { throw unsupported }
        let album = String(table.dropLast(6))+"ALBUMS"
        var asset = ""
        try query("SELECT name FROM pragma_table_info('\(table)') WHERE name GLOB 'Z_[0-9]*ASSETS' LIMIT 2") {
            let col = string($0,0)
            if col.wholeMatch(of:#/Z_[0-9]+ASSETS/#) != nil { asset = col }
        }
        guard !asset.isEmpty else { throw unsupported }
        var albums = [Int64:[String]]()
        var cursor:Int64 = 0
        while true {
            let prior = cursor
            try query("""
                SELECT r.rowid,r.\(asset),g.ZTITLE FROM \(table) r
                JOIN ZGENERICALBUM g ON g.Z_PK=r.\(album)
                WHERE r.rowid > ? AND g.ZKIND=2 AND g.ZTRASHEDSTATE=0 AND g.ZTITLE IS NOT NULL
                ORDER BY r.rowid LIMIT 2048
                """,cursor) { stmt in
                cursor = sqlite3_column_int64(stmt,0)
                albums[sqlite3_column_int64(stmt,1),default:[]].append(string(stmt,2))
            }
            if cursor == prior { break }
        }
        var rows = [Row]()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "yyyy-MM-dd"
        cursor = 0
        while true {
            let prior = cursor
            try query("""
                SELECT a.Z_PK,a.ZUUID,a.ZFILENAME,d.ZORIGINALFILENAME,a.ZDATECREATED,d.ZTIMEZONEOFFSET,
                       a.ZFAVORITE,a.ZKIND,a.ZKINDSUBTYPE,d.ZORIGINALFILESIZE
                FROM ZASSET a LEFT JOIN ZADDITIONALASSETATTRIBUTES d ON d.Z_PK=a.ZADDITIONALATTRIBUTES
                WHERE a.Z_PK > ? AND a.ZTRASHEDSTATE=0 AND a.ZHIDDEN=0 AND a.ZKIND IN (0,1)
                ORDER BY a.Z_PK LIMIT 2048
                """,cursor) { stmt in
                cursor = sqlite3_column_int64(stmt,0)
                let id = string(stmt,1), file = string(stmt,2), name = string(stmt,3)
                guard UUID(uuidString:id) != nil else { throw unsupported }
                let seconds = sqlite3_column_double(stmt,4)+sqlite3_column_double(stmt,5)
                let day = sqlite3_column_type(stmt,4) == SQLITE_NULL ? "未知" : formatter.string(from:Date(timeIntervalSinceReferenceDate:seconds))
                let original = (name.isEmpty ? file : name) as NSString
                rows.append(Row(uuid:id,original:original.lastPathComponent,file:file,day:day,
                                favorite:sqlite3_column_int(stmt,6) != 0,video:sqlite3_column_int(stmt,7) == 1,
                                live:sqlite3_column_int(stmt,8) == 2,size:max(0,sqlite3_column_int64(stmt,9)),
                                albums:albums[cursor]?.sorted() ?? []))
            }
            if prior == cursor { break }
        }
        var recent = Set<String>()
        let missing = Array(known.subtracting(rows.map(\.uuid)))
        // Scope the lookup to missing, previously indexed UUIDs. Any query
        // failure invalidates the entire scan, including apparent deletions.
        for start in stride(from:0,to:missing.count,by:400) {
            let batch = missing[start..<min(missing.count,start+400)]
            let parameters = Array(repeating:"?",count:batch.count).joined(separator:",")
            let sql = "SELECT ZUUID FROM ZASSET WHERE ZTRASHEDSTATE=1 AND ZHIDDEN=0 AND ZUUID IN (\(parameters))"
            var raw:OpaquePointer?
            guard sqlite3_prepare_v2(db,sql,-1,&raw,nil) == SQLITE_OK, let stmt = raw else { throw unsupported }
            defer { sqlite3_finalize(stmt) }
            for (i,id) in batch.enumerated() {
                guard sqlite3_bind_text(stmt,Int32(i+1),id,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) == SQLITE_OK else { throw unsupported }
            }
            var status = sqlite3_step(stmt)
            while status == SQLITE_ROW {
                try Task.checkCancellation()
                recent.insert(string(stmt,0))
                status = sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { throw unsupported }
        }
        return Self(uuid:uuid,rows:rows,recentlyDeleted:recent)
    }
}

struct AppleRequest:Identifiable {
    let id = UUID()
    var newSource:Source?
    var only:String?
}

extension ApplePackage {
    static func draft(_ url:URL,group:GroupID) throws -> Source {
        let path = url.standardizedFileURL.path
        var source = Source(name:url.deletingPathExtension().lastPathComponent,groupID:group,path:path,
                            medium:.mac,origin:"Apple 照片",appleLibraryID:"")
        let mounts = PreviewMounts()
        if MountedDisk.root(of:path) != nil {
            source.medium = .disk
            source.diskUUID = MountedDisk.list(mounts).first { $0.root == MountedDisk.root(of:path) }?.uuid
        }
        _ = try ApplePackage(source)
        return source
    }

    // Migrate the registered selection only. A fresh, read-only snapshot
    // excludes hidden/deleted items. New arrivals require an explicit sync.
    func migrationSource(_ source:Source,selection:[CopyInfo]? = nil) throws -> Source {
        let snapshot = try index()
        let changed = CatalogError("Apple 照片图库已变化，请重新同步后再迁移。")
        guard snapshot.uuid == source.appleLibraryID else { throw changed }
        var active = [String:AppleIndex.Row]()
        for row in snapshot.rows {
            guard active.updateValue(row,forKey:row.uuid) == nil else { throw changed }
        }
        var result = source
        result.copies = []
        for var copy in selection ?? source.copies {
            try Task.checkCancellation()
            guard let photo = copy.applePhoto, let row = active[photo.uuid] else {
                if selection != nil { throw changed }
                continue
            }
            let available = photo.local && photo.originalExtension == (row.file as NSString).pathExtension &&
                (!row.live || copy.files.count == 2) && copy.files.allSatisfy { original($0,copy:copy) != nil }
            if selection != nil {
                guard available, copy.day == row.day, photo.favorite == row.favorite else { throw changed }
            }
            copy.day = row.day
            copy.applePhoto = ApplePhoto(uuid:photo.uuid,favorite:row.favorite,albums:row.albums,
                                          local:available,originalExtension:photo.originalExtension)
            result.copies.append(copy)
        }
        close(try identity.openCurrent())
        return result
    }

    func scan(_ source:Source,cache:URL,skipPreviews:Set<String> = [],progress:@Sendable (String)->Void) async throws -> Source {
        try Task.checkCancellation()
        var known = Set(source.copies.compactMap { $0.applePhoto?.uuid })
        known.formUnion((source.appleTrash ?? []).map(\.uuid))
        let index = try self.index(known:known)
        guard source.appleLibraryID == "" || source.appleLibraryID == index.uuid else {
            throw CatalogError("这个位置的图库身份已变化，已保留原索引。")
        }
        var old = [String:CopyInfo]()
        for copy in source.copies {
            if let id = copy.applePhoto?.uuid { old[id] = copy }
        }
        var result = source
        result.appleLibraryID = index.uuid
        result.copies = []
        result.appleMatches = nil
        var priorHashes = source.appleMatches ?? [:]
        for item in source.appleTrash ?? [] { priorHashes[item.uuid] = item.hash }
        var trash = (source.appleTrash ?? []).filter { index.recentlyDeleted.contains($0.uuid) }
        for id in index.recentlyDeleted {
            guard let copy = old[id], !skipPreviews.contains(copy.id) else { continue }
            trash.append(AppleTrashItem(uuid:id,hash:copy.id,name:copy.files[0].name))
        }
        result.appleTrash = trash.isEmpty ? nil : trash
        for (i,row) in index.rows.enumerated() {
            try Task.checkCancellation()
            if i % 25 == 0 { progress("同步「\(source.name)」 · \(i + 1) / \(index.rows.count)") }
            let copy = try await makeCopy(row,previous:old[row.uuid],priorHash:priorHashes[row.uuid],library:index.uuid,cache:cache,skipPreviews:skipPreviews)
            result.copies.append(copy)
        }
        try Task.checkCancellation()
        let fd = try identity.openCurrent()
        close(fd)
        guard info("database/Photos.sqlite") != nil, source.mountedPhotos(MountedDisk.list())?.path == root else {
            throw CatalogError("图库已离线，已保留上次记录。")
        }
        result.connected = true
        result.scanned = Date()
        return result
    }

    private func makeCopy(_ row:AppleIndex.Row,previous:CopyInfo?,priorHash:String?,library:String,cache:URL,skipPreviews:Set<String>) async throws -> CopyInfo {
        let base = "originals/\(row.uuid.prefix(1))/\(row.uuid)"
        let primaryExt = (row.file as NSString).pathExtension
        let name = row.original.isEmpty || ["..","/","."].contains(row.original) ? row.uuid+"."+primaryExt : row.original
        let motion = base+"_3.mov"
        let live = !row.video && (row.live || info(motion) != nil)
        var files = [Component]()
        for index in 0..<(live ? 2 : 1) {
            let path = index == 0 ? base+"."+primaryExt : motion
            let display = index == 0 ? name : (name as NSString).deletingPathExtension+".MOV"
            let ext = index == 0 ? (row.video && !ScannerEngine.movies.contains(primaryExt.uppercased()) ? "MOV" : primaryExt.uppercased()) : "MOV"
            let prior = previous.flatMap { $0.files.indices.contains(index) ? $0.files[index] : nil }
            var part = Component(ext:ext,size:index == 0 ? row.size : 0,hash:"",file:row.uuid+"/"+display,
                                 liveID:live ? row.uuid : nil)
            if let attributes = info(path), attributes.st_size > 0 {
                let stamp = LocalOriginal.stamp(attributes)
                part.size = attributes.st_size
                if let prior, prior.scanStamp == stamp && prior.size == part.size { part.hash = prior.hash }
                else { part.hash = try ScannerEngine.digest(url(path)) }
                part.scanStamp = stamp
                if ScannerEngine.movies.contains(ext) { part.videoStamp = stamp }
                if !skipPreviews.contains(part.hash) && !skipPreviews.contains(files.first?.hash ?? part.hash) {
                    await LocalPreview.generate(url(path),component:part,primary:index == 0,cache:cache)
                }
                guard let after = info(path), LocalOriginal.stamp(after) == stamp else {
                    throw CatalogError("同步时原件发生变化，请重新同步。")
                }
            } else {
                // Never match a cloud placeholder to a real file by name or size.
                part.hash = prior?.hash ?? (index == 0 ? priorHash : nil) ?? ApplePhoto.placeholder(library,row.uuid,index)
                if index == 0 && !skipPreviews.contains(part.hash) && !LocalPreview.present(LocalPreview.poster(part.hash,in:cache)) {
                    for suffix in ["_1_105_c.jpeg","_1_201_a.jpeg","_1_102_o.jpeg"] {
                        let thumbnail = "resources/derivatives/\(row.uuid.prefix(1))/\(row.uuid)"+suffix
                        guard info(thumbnail) != nil else { continue }
                        var still = part
                        still.ext = "JPEG"
                        await LocalPreview.generate(url(thumbnail),component:still,primary:true,cache:cache)
                        if LocalPreview.present(LocalPreview.poster(part.hash,in:cache)) { break }
                    }
                }
            }
            files.append(part)
        }
        let photo = ApplePhoto(uuid:row.uuid,favorite:row.favorite,albums:row.albums,local:files.allSatisfy { $0.scanStamp != nil },originalExtension:primaryExt)
        return CopyInfo(day:row.day,files:files,dateEvidence:"Apple 照片",applePhoto:photo)
    }
}
