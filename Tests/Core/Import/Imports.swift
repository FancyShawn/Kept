import Foundation
import ImageIO
import UniformTypeIdentifiers
import AVFoundation

func exerciseImports(_ root:URL,_ cache:URL) async throws {
    let fm = FileManager.default
    let src = root.appendingPathComponent("transfer")
    let dst = root.appendingPathComponent("archive")
    let other = root.appendingPathComponent("outside")
    for dir in [src,dst,other] {
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
    }
    let input = Source(name:"transfer",groupID:.local,path:src.path)
    let output = Source(name:"work",groupID:.local,path:dst.path,medium:.disk)
    var library = Catalog(demo:false)
    for (group,type) in [(GroupID.cloud,Medium.cloud),(.nas,.network),(.phone,.phone),(.local,.network),(.cloud,.mac)] {
        let blocked = Source(name:"不可导入",groupID:group,path:dst.path,medium:type)
        precondition(!library.acceptsImport(blocked))
        do {
            _ = try await ImportSession.preview(input:input,output:blocked,library:library,cache:cache) { _ in
                preconditionFailure("Scanned before validating destination")
            }
            preconditionFailure("Unexpected remote destination")
        } catch { precondition(error.localizedDescription == LocalImport.requirement) }
    }
    var registered = library
    registered.sources = [Source(name:"同步目录",groupID:.cloud,path:dst.path,medium:.cloud)]
    precondition((try? LocalImport.validate(output,library:registered)) == nil)
    for path in ["Library/CloudStorage/drive","Library/Mobile Documents/iCloud","Photos.photoslibrary/originals",".kept","x/.KePt/album"] {
        let bad = root.appendingPathComponent(path)
        try fm.createDirectory(at:bad,withIntermediateDirectories:true)
        precondition((try? LocalImport.medium(at:bad.path)) == nil)
    }
    var custom = library
    let localGroup = StorageGroup(name:"外置工作盘",medium:.disk)
    custom.groups.append(localGroup)
    try LocalImport.validate(Source(name:"SSD",groupID:localGroup.id,path:dst.path,medium:.disk),library:custom)
    var demoLibrary = Catalog.example(year:2026)
    precondition(demoLibrary.importLocations.map(\.medium) == [.mac])
    demoLibrary.sources.removeAll { $0.medium == .mac }
    precondition(ImportPlan.sample(demoLibrary,year:2026) == nil)
    print("PASS · local import policy, remote targets blocked before scan, managed directories, demos")
    func scan() async throws -> ImportSession {
        try await ImportSession.preview(input:input,output:output,library:library,cache:cache) { _ in }
    }
    func row(_ session:ImportSession,_ name:String) -> ImportRow {
        guard let r = session.plan.rows.first(where:{$0.incoming.primary == name}) else {
            fatalError("Missing "+name+" in "+session.plan.rows.map(\.incoming.primary).joined(separator:","))
        }
        return r
    }
    func put(_ dir:URL,_ relative:String,_ value:String) throws {
        let file = dir.appendingPathComponent(relative)
        try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data(value.utf8).write(to:file)
    }
    func photo(_ dir:URL,_ relative:String,_ index:Int) throws {
        let file = dir.appendingPathComponent(relative)
        try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/\(index).jpg"),to:file)
    }
    func bytes(_ dir:URL,_ name:String) -> Data? { try? Data(contentsOf:dir.appendingPathComponent(name)) }

    try photo(src,"旅行/全新.jpg",0)
    try photo(src,"旅行/重复.jpg",0)
    try photo(src,"renamed.jpeg",1)
    try photo(dst,"old.jpg",1)
    try photo(src,"existing.jpg",2)
    let pending = dst.appendingPathComponent("人生相册/年度/时间待确认")
    try photo(pending,"existing.jpg",3)
    try photo(src,"photo.jpg",4)
    try photo(dst,"2024/real.jpg",4)
    try put(dst,"2024/real.xmp","history")
    try put(src,"photo.MOV","live video")
    try photo(src,"metadata.jpg",5)
    try photo(dst,"metadata.jpg",5)
    try put(src,"metadata.XMP","sidecar")
    try photo(src,"edited.jpg",6)
    try photo(dst,"edited.jpg",6)
    try put(src,"edited.XMP","revision")
    try put(dst,"edited.XMP","original")
    try photo(src,"trashed.jpg",7)
    library.deleted[try ScannerEngine.digest(src.appendingPathComponent("trashed.jpg"))] = Date()
    try put(src,"movie.mp4","video")
    try put(src,"movie-copy.mp4","video")
    let first = try await scan()
    let live = row(first,"photo.jpg")
    precondition(live.kind == .review && live.allowed && !live.recommended)
    precondition(live.writes.map(\.relative) == ["2024/real.MOV"])
    precondition(row(first,"renamed.jpeg").kind == .duplicate)
    precondition(row(first,"existing.jpg").writes.first?.relative == "人生相册/年度/时间待确认/existing (2).jpg")
    precondition(row(first,"metadata.jpg").kind == .fill)
    precondition(row(first,"trashed.jpg").kind == .removed)
    precondition(!row(first,"edited.jpg").allowed)
    precondition(first.plan.rows.filter { $0.kind == .duplicate }.count == 3)
    precondition(bytes(dst,"2024/real.MOV") == nil && bytes(pending,"旅行/全新.jpg") == nil)
    let ready = Set(first.plan.rows.filter(\.allowed).map(\.id))
    let report = first.run(ready) { _ in }
    precondition(report.errors.isEmpty && report.files == 5 && report.finished == ready, "\(report)")
    precondition(bytes(dst,"2024/real.MOV") == Data("live video".utf8))
    precondition(bytes(dst,"2024/real.xmp") == Data("history".utf8))
    precondition(bytes(dst,"edited.XMP") == Data("original".utf8))
    precondition(bytes(pending,"existing (2).jpg") == bytes(src,"existing.jpg"))
    precondition(bytes(pending,"existing.jpg") != bytes(src,"existing.jpg"))
    precondition(bytes(dst,"renamed.jpeg") == nil && bytes(dst,"trashed.jpg") == nil)
    precondition(bytes(dst,"metadata.XMP") == Data("sidecar".utf8))
    let again = try await scan()
    precondition(!again.plan.rows.contains(where:\.allowed))
    print("PASS · exact and batch dedupe, preview, non-overwrite, manual MOV repair, XMP fill, deletion, repeat import")

    try put(src,"race.mp4","from source")
    try put(src,"changed.mp4","before")
    try put(src,"2022/file.mp4","outside")
    try photo(src,"check.jpg",8)
    try photo(dst,"check.jpg",8)
    try put(src,"check.xmp","data")
    let stale = try await scan()
    try put(pending,"race.mp4","do not replace")
    try put(src,"changed.mp4","after!")
    let datedYear = dst.appendingPathComponent("人生相册/年度/2022")
    try fm.createDirectory(at:datedYear,withIntermediateDirectories:true)
    try fm.createSymbolicLink(at:datedYear.appendingPathComponent("月份待确认"),withDestinationURL:other)
    try put(dst,"check.jpg","replaced")
    let failed = stale.run(Set(stale.plan.rows.map(\.id))) { _ in }
    precondition(failed.errors.count == 4 && failed.files == 0)
    precondition(bytes(pending,"race.mp4") == Data("do not replace".utf8))
    precondition(bytes(pending,"changed.mp4") == nil && bytes(dst,"check.xmp") == nil)
    precondition(bytes(other,"file.mp4") == nil)
    let leftovers = try fm.contentsOfDirectory(atPath:pending.path)
    precondition(!leftovers.contains(where:{ $0.hasPrefix(".kept-") }))
    do {
        _ = try await ImportSession.preview(input:input,output:input,library:library,cache:cache) { _ in }
        preconditionFailure("Same directory was accepted")
    } catch {}
    print("PASS · source mutation, target mutation, race protection, temporary cleanup, symlink and overlap refusal")

    let card = root.appendingPathComponent("dated-card")
    let work = root.appendingPathComponent("dated-work")
    try fm.createDirectory(at:work,withIntermediateDirectories:true)
    let from = Source(name:"相机",groupID:.local,path:card.path)
    let to = Source(name:"工作",groupID:.local,path:work.path,medium:.disk)
    let originalPath = "2022/杭州/trip.jpg"
    let finalPath = "人生相册/年度/2022/月份待确认/trip.jpg"
    try photo(card,originalPath,9)
    let dated = try await ImportSession.preview(input:from,output:to,library:library,cache:cache) { _ in }
    precondition(dated.plan.rows[0].writes.first?.relative == finalPath && bytes(work,finalPath) == nil)
    let projected = dated.selecting(MediaProject(name:"杭州行",keepLocal:false,separateFolder:true))
    precondition(projected.plan.rows[0].writes.first?.relative == "人生相册/项目/杭州行/trip.jpg")
    precondition(!dated.selecting(MediaProject(name:"..",separateFolder:true)).plan.rows[0].allowed)
    precondition(projected.selecting(nil).plan.rows[0].writes.first?.relative == finalPath)
    let imported = dated.run([dated.plan.rows[0].id]) { _ in }
    precondition(imported.errors.isEmpty && imported.files == 1 && bytes(work,finalPath) == bytes(card,originalPath))
    let replay = try await ImportSession.preview(input:from,output:to,library:library,cache:cache) { _ in }
    precondition(replay.plan.rows[0].kind == .duplicate && !replay.plan.rows[0].allowed)
    print("PASS · actual dated import, single library/year prefix, source preserved and replay skipped")

    var stored = Source(name:"本机",groupID:.local,copies:[CopyInfo(day:"2022",files:dated.plan.rows[0].writes.map(\.output))],medium:.mac,managedLocation:.app)
    var oldCopy = stored.copies[0]
    oldCopy.day = "2022-07-23"
    oldCopy.dateEvidence = "目录日期"
    oldCopy.captureFolder = "origin"
    stored.preserveCaptureContext(from:[oldCopy])
    precondition(stored.copies[0].captureFolder == "origin" && stored.copies[0].day == oldCopy.day && stored.copies[0].dateEvidence == oldCopy.dateEvidence)
    let still = Component(ext:"HEIC",size:1,hash:"image",file:"a.HEIC",liveID:"abc")
    let clip = Component(ext:"MOV",size:1,hash:"clip",file:"b.MOV",liveID:"abc")
    let bad = Component(ext:"MOV",size:1,hash:"other",file:"a.MOV",liveID:"def")
    let picture = CopyInfo(day:"2025",files:[still])
    let pair = ScannerEngine.joinLivePairs([picture,CopyInfo(day:"2025",files:[clip])])
    precondition(pair.count == 1 && pair[0].files.count == 2)
    func inspect(_ files:[Component],_ target:[Component]) -> ImportRow {
        var one = input, two = output
        one.copies = [CopyInfo(day:"2025",files:files)]
        two.copies = [CopyInfo(day:"2025",files:target)]
        return ImportPlan(input:one,destination:two,library:library).rows[0]
    }
    precondition(inspect([clip],[still]).kind == .fill)
    precondition(inspect([still],[clip]).writes.first?.relative == "b.HEIC")
    precondition(!inspect([bad],[still]).allowed)
    precondition(!inspect([still,bad],[still]).allowed)
    let sample = Catalog.example(year:2026)
    let demo = ImportPlan.sample(sample,year:2026)!
    precondition(demo.destination.medium == .mac)
    let selected = Set(demo.rows.filter(\.recommended).map(\.id))
    precondition(selected.count == 4)
    var after = sample
    after.sources[0] = demo.simulatedResult(selected)
    precondition(after.assets().count == 30)
    precondition(!ImportPlan.sample(after,year:2026)!.rows.contains(where:\.recommended))
    print("PASS · Live Photo identifiers, reversed missing still, rejected mismatches, demo replay")
    try await verifyMetadata(root)
}

func verifyMetadata(_ root:URL) async throws {
    let key = "7654b64a-6865-40fd-b137-55e587431c62"
    let still = root.appendingPathComponent("metadata-test.jpg")
    let image = CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    let out = CGImageDestinationCreateWithURL(still as CFURL,UTType.jpeg.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(out,image,[kCGImagePropertyMakerAppleDictionary:["17":key]] as CFDictionary)
    precondition(CGImageDestinationFinalize(out))
    let actual = await ScannerEngine.liveIdentifier(still)
    precondition(actual == key, "JPEG maker note was not recognized")
    print("PASS · ImageIO reading JPEG Apple maker note")
    let movie = root.appendingPathComponent("motion.mov")
    let writer = try AVAssetWriter(outputURL:movie,fileType:.mov)
    let tag = AVMutableMetadataItem()
    tag.identifier = .quickTimeMetadataContentIdentifier
    tag.value = key as NSString
    tag.dataType = kCMMetadataBaseDataType_UTF8 as String
    writer.metadata = [tag]
    let input = AVAssetWriterInput(mediaType:.video,outputSettings:[
        AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:64, AVVideoHeightKey:64
    ])
    let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:nil)
    writer.add(input)
    var pixel:CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil,64,64,kCVPixelFormatType_32BGRA,nil,&pixel) == kCVReturnSuccess)
    precondition(writer.startWriting())
    writer.startSession(atSourceTime:.zero)
    precondition(adapter.append(pixel!,withPresentationTime:.zero))
    writer.endSession(atSourceTime:CMTime(value:1,timescale:10))
    input.markAsFinished()
    await writer.finishWriting()
    let identifier = await ScannerEngine.liveIdentifier(movie)
    precondition(identifier == actual)
    print("PASS · AVFoundation reading matching MOV content identifier")
    let sourceDir = root.appendingPathComponent("motion export")
    let destinationDir = root.appendingPathComponent("photo export")
    for dir in [sourceDir,destinationDir] { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false) }
    let target = destinationDir.appendingPathComponent("IMG_0398.JPG")
    try FileManager.default.copyItem(at:still,to:target)
    try FileManager.default.copyItem(at:movie,to:sourceDir.appendingPathComponent("different-name.mov"))
    let src = Source(name:"来源",groupID:.local,path:sourceDir.path)
    let dst = Source(name:"目标",groupID:.local,path:destinationDir.path)
    let cache = root.appendingPathComponent("app/Previews")
    let transfer = try await ImportSession.preview(input:src,output:dst,library:Catalog(demo:false),cache:cache) { _ in }
    let row = transfer.plan.rows[0]
    precondition(row.kind == .fill && row.writes[0].relative == "IMG_0398.mov")
    let outcome = transfer.run([row.id]) { _ in }
    precondition(outcome.errors.isEmpty && outcome.files == 1)
    let indexed = try await ScannerEngine.scan(dst,cache:cache) { _ in }
    precondition(indexed.copies.count == 1 && indexed.copies[0].files.count == 2 && !indexed.copies[0].uncertain)
    let next = try await ImportSession.preview(input:src,output:dst,library:Catalog(demo:false),cache:cache) { _ in }
    precondition(next.plan.rows[0].kind == .duplicate && !next.plan.rows[0].allowed)
    print("PASS · end-to-end renamed MOV → JPEG repair, verified gallery pair, no-op replay")
}
