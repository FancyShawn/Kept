import Foundation
import CryptoKit
import Darwin

struct ImportAccessRequired:Error {}

extension Catalog {
    // Read the cached mount table and registered roles before touching a
    // path chosen in Finder. A child of a remote root is remote as well.
    func canAutoInspect(_ input:Source,mounts:PreviewMounts = PreviewMounts()) -> Bool {
        let path = input.path
        guard !input.remote, input.inventory?.aliScope == nil, mounts.allows(path),
              !path.lowercased().hasSuffix("/library/cloudstorage"),
              !path.lowercased().hasSuffix("/library/mobile documents"),
              !allSources.contains(where:{ $0.remote && !$0.path.isEmpty && DirectoryIdentity.overlaps($0.path,path) }),
              !devices.contains(where:{
                  [.cloud,.network,.phone].contains($0.medium) && !$0.root.isEmpty && DirectoryIdentity.overlaps($0.root,path)
              }),
              mounts.localWorkDirectory(path) else { return false }
        let url = URL(fileURLWithPath:path,isDirectory:true)
        guard let resource = try? url.resourceValues(forKeys:[.isUbiquitousItemKey]) else { return false }
        return resource.isUbiquitousItem != true
    }
}

extension Source {
    mutating func preserveCaptureContext(from prior:[CopyInfo]) {
        let known = Dictionary(prior.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        for i in copies.indices {
            let current = copies[i]
            guard let old = known[current.id] else { continue }
            copies[i].captureFolder = old.captureFolder
            guard old.day.count == 10, old.dateEvidence?.hasPrefix("目录") == true,
                  current.day.count == 4, old.day.hasPrefix(current.day),
                  current.dateEvidence?.contains("待核对") != true else { continue }
            copies[i].day = old.day
            copies[i].dateEvidence = old.dateEvidence
        }
    }
}

enum ScannerEngine {
    static let movies: Set<String> = ["MOV","MP4","M4V","AVI","MKV","MTS"]
    static let images: Set<String> = ["JPG","JPEG","HEIC","HEIF","PNG","GIF","WEBP","TIFF","TIF","DNG","ARW","NEF","CR2","CR3","RAF","RW2","ORF","AVIF","BMP"]
    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: 1024*1024), !chunk.isEmpty else { break }
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }
    static func liveIdentifier(_ url: URL) async -> String? {
        await CaptureMetadata.read(url).liveID
    }

    // A unique Apple identifier can also pair resources exported under different names.
    static func joinLivePairs(_ copies: [CopyInfo],
                              dateForPair: (CopyInfo,CopyInfo) -> CaptureDate? = { _,_ in nil }) -> [CopyInfo] {
        var result = copies
        var consumed = Set<Int>()
        var photos = [String:[Int]](), videos = [String:[Int]]()
        for (i,c) in copies.enumerated() {
            let main = c.files[0]
            guard let key = main.liveID, !c.uncertain else { continue }
            if main.still { photos[key,default:[]].append(i) }
            if main.ext == "MOV", c.files.count == 1 { videos[key,default:[]].append(i) }
        }
        for (key,indices) in videos {
            guard let choices = photos[key], choices.count == 1, indices.count == 1,
                  !result[choices[0]].files.contains(where:{ $0.ext == "MOV" }) else { continue }
            let photo = choices[0], motion = copies[indices[0]]
            result[photo].files.append(motion.files[0])
            if let date = dateForPair(copies[photo],motion) {
                result[photo].day = date.day
                result[photo].dateEvidence = date.evidence
                if result[photo].captureClock == nil, motion.day == date.day {
                    result[photo].captureClock = motion.captureClock
                }
            }
            consumed.insert(indices[0])
        }
        return result.indices.compactMap { consumed.contains($0) ? nil : result[$0] }
    }

    static let forbidden = ["photoslibrary","photolibrary","aplibrary","app","bundle"]
    static func inPackage(_ url:URL) -> Bool {
        url.pathComponents.contains(where:{ forbidden.contains(($0 as NSString).pathExtension.lowercased()) })
    }

    private static func attributes(_ url:URL,localInputOnly:Bool) throws -> stat {
        var info = stat()
        guard lstat(url.path,&info) == 0 else { throw CatalogError("无法检查文件，请核对读取权限。") }
        if localInputOnly && info.st_flags & UInt32(SF_DATALESS) != 0 { throw ImportAccessRequired() }
        return info
    }

    static func scan(_ input: Source, cache: URL, forImport: Bool = false, reuseCache:URL? = nil,
                     reuseLocalIndex:Bool = false, localInputOnly:Bool = false, skipPreviews:Set<String> = [], makePreviews:Bool = true,
                     progress: @escaping @Sendable (String) -> Void) async throws -> Source {
        var source = input
        if source.diskUUID == nil { source.captureDisk() }
        try source.requireDisk()
        let root = URL(fileURLWithPath: input.path, isDirectory:true).resolvingSymlinksInPath().standardizedFileURL
        source.path = root.path
        let keys: Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.isDirectoryKey,.fileSizeKey,.contentModificationDateKey]
        if inPackage(root) {
            throw CatalogError("请选普通文件夹。Apple 照片图库请使用「导入 → 接入 Apple 照片」。")
        }
        var readError: Error?
        guard let dir = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options:[.skipsHiddenFiles,.skipsPackageDescendants], errorHandler: { _,error in readError = error; return false })
        else { throw CatalogError("无法访问目录") }
        let prefix = root.path == "/" ? "/" : root.path + "/"
        let nestedMounts = Set(PreviewMounts().entries.map(\.root).filter { $0.hasPrefix(prefix) })
        var grouped = [String: [URL]]()
        while let url = dir.nextObject() as? URL {
            try Task.checkCancellation()
            if nestedMounts.contains(url.path) { dir.skipDescendants(); continue }
            let v = try url.resourceValues(forKeys: keys)
            let ext = url.pathExtension.uppercased()
            if v.isDirectory == true {
                let path = url.standardizedFileURL.path
                guard path.hasPrefix(prefix) else { throw CatalogError("目录路径已变化") }
                if ext.lowercased() == ManagedLocation.packageExtension || input.excludesDirectory(String(path.dropFirst(prefix.count))) ||
                    v.isSymbolicLink == true || forbidden.contains(ext.lowercased()) {
                    dir.skipDescendants()
                } else if localInputOnly {
                    _ = try attributes(url,localInputOnly:true)
                }
                continue
            }
            if v.isSymbolicLink == true || forbidden.contains(ext.lowercased()) { dir.skipDescendants(); continue }
            if v.isRegularFile == true && (images.contains(ext) || movies.contains(ext) || ext == "XMP") {
                grouped[url.deletingPathExtension().path, default:[]].append(url)
            }
        }
        if let readError { throw readError }
        let df = DateFormatter()
        df.locale = Locale(identifier:"en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        var copies = [CopyInfo]()
        // Only the hot-storage destination inventory uses this shortcut. A
        // normal verification, incoming card, or release always hashes bytes.
        var known = [String:Component]()
        if reuseLocalIndex && !input.remote && input.path == root.path {
            for copy in input.copies {
                for file in copy.files { known[file.file] = file }
            }
        }
        var unpairedDates = [String:String]()
        for (idx,key) in grouped.keys.sorted().enumerated() {
            try Task.checkCancellation()
            if idx % 10 == 0 { progress("校验 \(idx+1) / \(grouped.count)") }
            let urls = grouped[key]!
            let photos = urls.filter { images.contains($0.pathExtension.uppercased()) }
            let clips = urls.filter { $0.pathExtension.uppercased() == "MOV" }
            let pair = photos.count == 1 && clips.count == 1 && ["HEIC","HEIF","JPG","JPEG"].contains(photos[0].pathExtension.uppercased())
            let xmp = urls.filter { $0.pathExtension.uppercased() == "XMP" }
            var mains = urls.filter { !xmp.contains($0) && !(pair && clips.contains($0)) }
            if mains.isEmpty && forImport { mains = xmp }
            for main in mains {
                var parts = [main]
                if pair && photos.contains(main) { parts += clips }
                if mains.count == 1 && xmp.count == 1 && !xmp.contains(main) { parts += xmp }
                var components = [Component]()
                var modified: Date?
                var metadata = CaptureMetadata()
                var motionDate: String?
                for url in parts {
                    let before = try url.resourceValues(forKeys: keys)
                    let normalized = url.standardizedFileURL.path
                    guard normalized.hasPrefix(prefix) else { throw CatalogError("文件路径已变化") }
                    let relative = String(normalized.dropFirst(prefix.count))
                    let start = try attributes(url,localInputOnly:localInputOnly)
                    let identity = try MigrationStamp(start)
                    let stamp = LocalOriginal.stamp(start)
                    let hash:String
                    if let old = known[relative], !stamp.hasSuffix("/0"),
                       (old.scanStamp ?? old.videoStamp) == stamp, before.fileSize == Int(old.size) {
                        hash = old.hash
                    } else { hash = try digest(url) }
                    let tags = await CaptureMetadata.read(url)
                    let after = try URL(fileURLWithPath:url.path).resourceValues(forKeys: keys)
                    let end = try attributes(url,localInputOnly:localInputOnly)
                    let changed = CatalogError("文件在扫描时发生变化，请重试。")
                    guard before.fileSize == after.fileSize, before.contentModificationDate == after.contentModificationDate,
                          after.isSymbolicLink != true, let size = after.fileSize, Int64(size) == end.st_size,
                          try identity.verifiedRead(ending:MigrationStamp(end),recheck:{
                              guard localInputOnly || reuseLocalIndex, try digest(url) == hash else { throw changed }
                              return try MigrationStamp(attributes(url,localInputOnly:localInputOnly))
                          }) else { throw changed }
                    let verifiedStamp = LocalOriginal.stamp(end)
                    if url == main {
                        modified = before.contentModificationDate
                        metadata = tags
                    } else if url.pathExtension.uppercased() == "MOV" {
                        motionDate = tags.date
                    }
                    let ext = url.pathExtension.uppercased()
                    components.append(Component(ext:ext,size:Int64(size),hash:hash,file:relative,liveID:tags.liveID,
                                                videoStamp:movies.contains(ext) ? verifiedStamp : nil,
                                                scanStamp:movies.contains(ext) ? nil : verifiedStamp))
                }
                let verified = pair && components.count > 1 && components[0].liveID != nil && components[0].liveID == components[1].liveID
                let date = CaptureDate.resolve(raw:metadata.date,video:movies.contains(components[0].ext),
                                               motionRaw:verified ? motionDate : nil,
                                               relative:components[0].file,root:root.lastPathComponent,
                                               modified:modified,formatter:df)
                let copy = CopyInfo(day:date.day,files:components,uncertain:(pair && !verified) || mains.count > 1 || xmp.count > 1,
                                    detectedOrigin:metadata.origin,dateEvidence:date.evidence,
                                    captureClock:CaptureStamp.readClock(metadata.date ?? (verified ? motionDate : nil),day:date.day))
                if !pair && metadata.liveID != nil { unpairedDates[copy.primary] = metadata.date }
                copies.append(copy)
                for (index,file) in components.enumerated() where makePreviews && file.ext != "XMP" && !skipPreviews.contains(file.hash) {
                    if !forImport && movies.contains(file.ext) && !LocalPreview.present(LocalPreview.movie(file.hash,in:cache)) {
                        progress("生成动态预览 · "+file.name)
                    }
                    await LocalPreview.generate(parts[index],component:file,primary:index == 0,cache:cache,motion:!forImport,reuseCache:reuseCache)
                    try Task.checkCancellation()
                }
            }
        }
        try Task.checkCancellation()
        guard !copies.isEmpty || forImport else { throw CatalogError("未发现支持的照片或视频，保留原有索引。") }
        if source.diskUUID != nil && source.path != input.path { throw CatalogError("硬盘目录发生变化，请重新选择。") }
        try source.requireDisk()
        source.copies = joinLivePairs(copies) { photo,motion in
            guard let timestamp = unpairedDates[motion.primary] else { return nil }
            let date = CaptureDate.resolve(raw:unpairedDates[photo.primary],video:false,motionRaw:timestamp,
                                           relative:photo.primary,root:root.lastPathComponent,
                                           modified:nil,formatter:df)
            return date.day == "未知时间" ? nil : date
        }
        if input.isManagedOriginals { source.preserveCaptureContext(from:input.copies) }
        source.inventory = nil
        source.scanned = Date()
        source.connected = true
        return source
    }
}
