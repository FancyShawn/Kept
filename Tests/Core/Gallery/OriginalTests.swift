import Foundation
import AVFoundation

func exerciseOriginal(_ cat:Catalog,base:URL) async throws {
    let live = cat.assets().first { $0.kind == .live }!
    let video = cat.assets().first { $0.kind == .video }!
    let large = await LocalOriginal.resolve(live,in:cat,expanded:true)
    precondition(large.still?.width == 1100 && large.stillLabel == "硬盘原片")
    let length = try await large.video?.load(.duration).seconds
    precondition(length == 8 && large.videoLabel == "硬盘原片")
    let fullMovie = await LocalOriginal.resolve(video,in:cat,expanded:true)
    let seconds = try await fullMovie.video?.load(.duration).seconds
    precondition(seconds == 8)
    let inspector = await LocalOriginal.resolve(live,in:cat,expanded:false)
    precondition(inspector.still?.width == 1024 && inspector.video == nil)
    print("PASS · native 1100px still, 1024px inspector and full 8s local video / live motion")

    let folder = URL(fileURLWithPath:cat.sources[0].path)
    let file = folder.appendingPathComponent(live.files[0].file)
    let fm = FileManager.default
    let mac = base.appendingPathComponent("mac")
    try fm.createDirectory(at:mac,withIntermediateDirectories:true)
    let localFile = mac.appendingPathComponent(file.lastPathComponent)
    try fm.copyItem(at:file,to:localFile)
    var macSource = cat.sources[0]
    macSource.path = mac.path
    macSource.id = UUID().uuidString
    macSource.medium = .mac
    macSource.connected = false // cold launch
    var justPhoto = live.locations[0].copy
    justPhoto.files = [justPhoto.files[0]]
    macSource.copies = [justPhoto]
    var merged = cat
    merged.sources.append(macSource)
    let item = merged.assets().first { $0.kind == .live }!
    let preferred = await LocalOriginal.resolve(item,in:merged,expanded:true)
    precondition(preferred.stillLabel == "Mac 原片" && preferred.videoLabel == "硬盘原片")
    var wrong = try Data(contentsOf:file)
    wrong[wrong.count-1] ^= 1
    try wrong.write(to:localFile)
    let second = await LocalOriginal.resolve(item,in:merged,expanded:true)
    precondition(second.stillLabel == "硬盘原片")
    try fm.removeItem(at:localFile)
    try fm.createSymbolicLink(at:localFile,withDestinationURL:file)
    let alias = await LocalOriginal.resolve(item,in:merged,expanded:true)
    precondition(alias.stillLabel == "硬盘原片")
    print("PASS · Mac preferred on cold launch, separate Live Photo sources, same-size replacement and symlink rejected")

    var registered = cat
    var device = StorageDevice(name:"Test disk",medium:.disk,root:folder.path)
    try registered.configure(device,locations:[cat.sources[0].id])
    device = try DeviceMetadata.write(device.id,catalog:registered)
    registered.devices[0] = device
    let linked = registered.assets().first { $0.kind == .live }!
    let confirmed = await LocalOriginal.resolve(linked,in:registered,expanded:true)
    precondition(confirmed.still != nil && confirmed.video != nil)
    try Data("foreign".utf8).write(to:folder.appendingPathComponent(".kept/storage.json"),options:.atomic)
    let refused = await LocalOriginal.resolve(linked,in:registered,expanded:true)
    precondition(refused.still == nil && refused.video == nil)
    print("PASS · a changed medium identity invalidates earlier preview checks")

    let mounts = PreviewMounts(entries:[.init(root:"/",local:true),.init(root:"/volumes/disk",local:true),
                                      .init(root:"/volumes/disk/smb",local:false),.init(root:"/volumes/nas",local:false)])
    precondition(mounts.allows("/Volumes/Disk/a.jpg"))
    for path in ["/Volumes/Disk/SMB/2026/a.jpg","/Volumes/NAS/a.jpg","/Volumes/Offline/a.jpg",
                 "/Users/test/Library/CloudStorage/Drive/a.jpg","/Users/test/Library/Mobile Documents/a.jpg",
                 "/users/a/../NAS/a.jpg","/Users/test/Photos.photoslibrary/IMG.jpg","/net/shared/a.jpg"] {
        precondition(!mounts.allows(path))
    }
    for kind:Medium in [.network,.cloud,.phone] {
        var remote = cat
        remote.sources[0].medium = kind
        let blocked = await LocalOriginal.resolve(remote.assets().first { $0.kind == .live }!,in:remote,expanded:true)
        precondition(blocked.still == nil && blocked.video == nil)
        remote.sources[0].medium = .mac
        remote.sources[0].groupID = .nas
        precondition(LocalOriginal.priority(remote.assets()[0].locations[0],in:remote) == nil)
    }
    print("PASS · remote roles, nested network mounts, offline disks and cloud paths excluded before file lookup")
}
