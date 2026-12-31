import Foundation

func exerciseCleanupEstimate() throws {
    var demo = Catalog.example(year:2026)
    let pair = demo.assets().first { $0.id == "0" }!
    let sample = CleanupEstimate(items:[pair,pair],demo:true)
    demo.deleted[pair.id] = Date()
    let plan = try TrashPlan([pair.id],in:demo)
    precondition(sample.bytes == plan.bytes && sample.macBytes == pair.bytes && sample.diskBytes == pair.bytes)
    precondition(sample.excluded == 0)
    let remote = demo.assets().filter { $0.locations.allSatisfy { $0.source.remote } }
    precondition(!remote.isEmpty && CleanupEstimate(items:remote,demo:true).excluded == remote.count)

    func file(_ path:String,_ hash:String,_ size:Int64) -> Component {
        Component(ext:(path as NSString).pathExtension.uppercased(),size:size,
                  hash:String(repeating:hash,count:64),file:path)
    }
    let still = file("2026/IMG.jpg","a",100)
    let live = CopyInfo(day:"2026-01-01",files:[still,file("2026/IMG.mov","b",200),file("2026/IMG.xmp","c",10)])
    let second = CopyInfo(day:live.day,files:[file("copy.jpg","a",100)])
    let mac = Source(name:"Mac",groupID:.local,path:"/Library/Test/Originals",connected:false,
                     copies:[live,second],medium:.mac,managedLocation:.app)
    let disk = Source(name:"Disk",groupID:.local,path:"/Volumes/Offline/"+ManagedLocation.packageName,
                      connected:false,copies:[live],medium:.disk,deviceID:UUID(),diskUUID:"disk",managedLocation:.package)
    let other = Source(name:"Folder",groupID:.local,path:"/Folder",copies:[live],medium:.folder)
    let apple = Source(name:"Photos",groupID:.local,copies:[live],medium:.mac,appleLibraryID:"library")
    func assets(_ sources:[Source]) -> [Asset] { Catalog(demo:false,sources:sources).assets() }
    func estimate(_ sources:[Source]) -> CleanupEstimate { CleanupEstimate(items:assets(sources),demo:false) }
    let mixed = estimate([mac,disk,other,apple])
    precondition(mixed.macBytes == 410 && mixed.diskBytes == 310 && mixed.bytes == 720 && mixed.excluded == 0)
    precondition(estimate([other,apple]).excluded == 1 && estimate([other]).bytes == 0)
    var item = assets([mac,disk])[0]
    item.releasedIDs.insert(mac.id)
    precondition(CleanupEstimate(items:[item],demo:false).bytes == 310)
    item.conflict = true
    precondition(CleanupEstimate(items:[item],demo:false).excluded == 1)

    var stale = mac
    stale.previousCopies = mac.copies
    stale.copies = []
    precondition(estimate([stale]).excluded == 1)
    var collision = mac
    collision.copies.append(CopyInfo(day:live.day,files:[file("COPY.jpg","d",80)]))
    let first = assets([collision]).filter { $0.id == still.hash }
    precondition(CleanupEstimate(items:first,demo:false).excluded == 1)
    for path in ["../IMG.mov","/IMG.mov","a//IMG.mov","a/.hidden/IMG.mov","IMG.zip","IMG\0.mov"] {
        var broken = mac
        broken.copies[0].files[1].file = path
        precondition(estimate([broken,disk]).bytes == 0)
    }
}
