import Foundation
import Darwin
import ImageIO
import AVFoundation

// Read the kernel's cached mount table before touching a recorded path.
// Do not stat, resolve aliases or construct file URLs on an unavailable share.
struct PreviewMounts {
    struct Entry {
        let root:String
        let local:Bool
        let key:String
        init(root:String,local:Bool) { self.root = root; self.local = local; key = root.lowercased() }
    }
    let entries:[Entry]

    init(entries:[Entry]) { self.entries = entries.sorted { $0.root.count > $1.root.count } }
    init() {
        var buffer:UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&buffer,MNT_NOWAIT)
        guard count > 0, let buffer else { self.init(entries:[]); return }
        defer { free(buffer) }
        let formats:Set<String> = ["apfs","hfs","exfat","msdos","ntfs","udf"]
        func text<T>(_ field:T) -> String {
            withUnsafeBytes(of:field) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
        }
        self.init(entries:(0..<Int(count)).map { index in
            let mount = buffer[index]
            return Entry(root:text(mount.f_mntonname),
                         local:mount.f_flags & UInt32(MNT_LOCAL) != 0 && formats.contains(text(mount.f_fstypename)))
        })
    }
    func allows(_ path:String) -> Bool {
        let lower = path.lowercased()
        guard lower.hasPrefix("/"), !lower.contains("\0"), !lower.contains("//"),
              !lower.contains("/library/cloudstorage/"), !lower.contains("/library/mobile documents/"),
              !lower.hasPrefix("/network/"), !lower.hasPrefix("/net/"), !lower.hasPrefix("/home/"),
              !lower.split(separator:"/").contains(where:{ $0 == "." || $0 == ".." || ScannerEngine.forbidden.contains(($0 as NSString).pathExtension) }),
              let volume = entries.first(where:{ $0.root == "/" || lower == $0.key || lower.hasPrefix($0.key+"/") }),
              volume.local else { return false }
        return !lower.hasPrefix("/volumes/") || volume.key.hasPrefix("/volumes/")
    }
    static func physicalPath(_ path:String) -> String {
        // NSURL standardizes /private/var back to the system's /var alias.
        // Expand only these fixed macOS roots, never resolve arbitrary links.
        path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private"+path : path
    }
    func regularFile(_ path:String) -> stat? {
        let physical = Self.physicalPath(path)
        guard allows(path), allows(physical) else { return nil }
        var current = "", info = stat()
        for part in physical.split(separator:"/") {
            current += "/"+part
            guard lstat(current,&info) == 0, (info.st_mode & S_IFMT) != S_IFLNK,
                  info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0 else { return nil }
        return info
    }
}

struct LocalOriginal {
    var still:CGImage?
    var stillLabel:String?
    var video:AVURLAsset?
    var videoLabel:String?

    // Newly scanned movies can be opened without hashing gigabytes per play.
    // If the file changed (or the index predates this stamp), verify its digest.
    static func stamp(_ info:stat) -> String {
        "\(info.st_ino)/\(info.st_mtimespec.tv_sec)/\(info.st_mtimespec.tv_nsec)/\(info.st_ctimespec.tv_sec)/\(info.st_ctimespec.tv_nsec)"
    }
    static func movieStamp(_ url:URL) -> String? {
        var info = stat()
        return lstat(url.path,&info) == 0 ? stamp(info) : nil
    }

    static func priority(_ location:Location,in catalog:Catalog) -> Int? {
        let source = location.source
        guard !catalog.demo, !source.path.isEmpty,
              let group = catalog.group(source.groupID),
              [.mac,.disk,.folder].contains(group.medium), group.scope != .phone,
              [.mac,.disk,.folder].contains(source.medium ?? group.medium) else { return nil }
        let device = catalog.device(source.deviceID) ?? catalog.devices.first {
            DirectoryIdentity.contains($0.root,source.path)
        }
        if let device, ![.mac,.disk,.folder].contains(device.medium) { return nil }
        return (device?.medium ?? source.medium ?? group.medium) == .disk || source.path.lowercased().hasPrefix("/volumes/") ? 1 : 0
    }

    // Keep only verification keys in memory. Revalidate the volume on each
    // access and re-read a manifest or a legacy movie if its file stamp changes.
    private static let checked:NSCache<NSString,NSNumber> = {
        let results = NSCache<NSString,NSNumber>()
        results.countLimit = 128
        return results
    }()
    private static func matches(_ device:StorageDevice,catalog:Catalog,mounts:PreviewMounts) -> Bool {
        if let expected = device.volumeID {
            guard (try? DeviceMetadata.volume(device.root,medium:device.medium)) == expected else { return false }
        }
        guard let digest = device.savedDigest else { return true }
        guard let info = mounts.regularFile(device.root+"/"+DeviceMetadata.relativePath) else { return false }
        let key = "\(catalog.workspaceID)-\(device.id)-\(device.medium.rawValue)-\(digest)-\(info.st_dev)-\(stamp(info))" as NSString
        if checked.object(forKey:key) != nil { return true }
        guard (try? DeviceMetadata.requireIdentity(for:device.root,catalog:catalog)) != nil else { return false }
        checked.setObject(true,forKey:key)
        return true
    }

    static func file(_ component:Component,at location:Location,catalog:Catalog,mounts:PreviewMounts) -> URL? {
        let source = location.source
        if source.isApplePhotos {
            guard !Task.isCancelled, let mounted = source.mountedPhotos(MountedDisk.list(mounts)),
                  let package = try? ApplePackage(mounted) else { return nil }
            return package.original(component,copy:location.copy)
        }
        let path = source.path+"/"+component.file
        guard !component.file.hasPrefix("/"), !Task.isCancelled,
              catalog.canPreviewDisk(source,mounts:mounts),
              let info = mounts.regularFile(path), info.st_size == component.size else { return nil }
        if let device = catalog.devices.first(where:{ DirectoryIdentity.contains($0.root,source.path) }) {
            guard [.mac,.disk,.folder].contains(device.medium) else { return nil }
            guard matches(device,catalog:catalog,mounts:mounts) else { return nil }
        }
        let url = URL(fileURLWithPath:path,isDirectory:false)
        let key = "\(component.hash)-\(info.st_dev)-\(stamp(info))" as NSString
        let unchangedVideo = ScannerEngine.movies.contains(component.ext) && component.videoStamp == stamp(info)
        if !unchangedVideo && checked.object(forKey:key) == nil {
            guard (try? ScannerEngine.digest(url)) == component.hash else { return nil }
        }
        guard !Task.isCancelled, let after = mounts.regularFile(path), info.st_dev == after.st_dev, stamp(info) == stamp(after) else { return nil }
        checked.setObject(true,forKey:key)
        return url
    }

    static func decode(_ url:URL,limit:Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:limit,
            kCGImageSourceShouldCacheImmediately:true
        ] as CFDictionary)
    }

    static func resolve(_ item:Asset,in catalog:Catalog,expanded:Bool) async -> Self {
        var result = Self()
        guard !item.sample, !catalog.demo else { return result }
        let choices = item.locations.compactMap { loc -> (Int,Location)? in
            guard !item.releasedIDs.contains(loc.source.id), let rank = priority(loc,in:catalog) else { return nil }
            return (rank,loc)
        }.sorted { $0.0 < $1.0 }
        guard !choices.isEmpty else { return result }
        let mounts = PreviewMounts()
        let limit = expanded ? 3200 : 1024
        if item.kind != .video {
            for (rank,loc) in choices {
                guard !Task.isCancelled else { return Self() }
                guard let main = loc.copy.files.first, main.hash == item.id, ScannerEngine.images.contains(main.ext),
                      let url = file(main,at:loc,catalog:catalog,mounts:mounts),
                      let image = decode(url,limit:limit) else { continue }
                result.still = image
                result.stillLabel = rank == 0 ? "Mac 原片" : "硬盘原片"
                break
            }
        }
        if let hash = item.motionHash, expanded || item.kind == .video {
            for (rank,loc) in choices {
                guard !Task.isCancelled else { return Self() }
                guard let movie = loc.copy.files.first(where:{ $0.hash == hash && ScannerEngine.movies.contains($0.ext) }),
                      let url = file(movie,at:loc,catalog:catalog,mounts:mounts) else { continue }
                let asset = AVURLAsset(url:url,options:[AVURLAssetReferenceRestrictionsKey:AVAssetReferenceRestrictions.forbidAll.rawValue])
                guard (try? await asset.load(.isPlayable)) == true,
                      let tracks = try? await asset.loadTracks(withMediaType:.video), !tracks.isEmpty else { continue }
                let label = rank == 0 ? "Mac 原片" : "硬盘原片"
                if expanded {
                    result.video = asset
                    result.videoLabel = label
                } else {
                    let generator = AVAssetImageGenerator(asset:asset)
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width:limit,height:limit)
                    let seconds = (try? await asset.load(.duration).seconds) ?? 0
                    let time = seconds.isFinite && seconds > 0 ? min(seconds*0.25,1.2) : 0
                    guard let image = try? await generator.image(at:CMTime(seconds:time,preferredTimescale:600)).image else { continue }
                    result.still = image
                    result.stillLabel = label
                }
                break
            }
        }
        return result
    }
}
