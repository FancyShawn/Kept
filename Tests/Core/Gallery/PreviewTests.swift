import Foundation
import AVFoundation
import ImageIO

func exercisePreview(_ root:URL) async throws {
    let fm = FileManager.default
    let base = root.appendingPathComponent("preview-check")
    let originals = base.appendingPathComponent("originals")
    let cache = base.appendingPathComponent("cache")
    for url in [originals,cache] { try fm.createDirectory(at:url,withIntermediateDirectories:true) }
    let movie = originals.appendingPathComponent("movie.mov")
    let writer = try AVAssetWriter(outputURL:movie,fileType:.mov)
    let input = AVAssetWriterInput(mediaType:.video,outputSettings:[
        AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:640,AVVideoHeightKey:360
    ])
    let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:nil)
    writer.add(input)
    precondition(writer.startWriting())
    writer.startSession(atSourceTime:.zero)
    for i in 0..<32 {
        var pixel:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,640,360,kCVPixelFormatType_32BGRA,nil,&pixel) == kCVReturnSuccess)
        let frame = pixel!
        CVPixelBufferLockBaseAddress(frame,[])
        memset(CVPixelBufferGetBaseAddress(frame),Int32(7*i),CVPixelBufferGetDataSize(frame))
        CVPixelBufferUnlockBaseAddress(frame,[])
        while !input.isReadyForMoreMediaData { try await Task.sleep(for:.milliseconds(5)) }
        precondition(adapter.append(frame,withPresentationTime:CMTime(value:Int64(i),timescale:4)))
    }
    writer.endSession(atSourceTime:CMTime(value:8,timescale:1))
    input.markAsFinished()
    await writer.finishWriting()
    precondition(writer.status == .completed)
    try fm.copyItem(at:movie,to:originals.appendingPathComponent("live.MOV"))
    let photo = originals.appendingPathComponent("live.JPG")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/0.jpg"),to:photo)
    let hash = try ScannerEngine.digest(movie)
    let source = Source(name:"盘",groupID:.local,path:originals.path,medium:.disk)
    let clip = LocalPreview.movie(hash,in:cache)
    _ = try await ScannerEngine.scan(source,cache:cache,forImport:true) { _ in }
    precondition(!LocalPreview.present(clip))
    let result = try await ScannerEngine.scan(source,cache:cache) { _ in }
    let cat = Catalog(demo:false,sources:[result])
    let assets = cat.assets()
    precondition(assets.count == 2 && assets.allSatisfy { $0.motionHash == hash })
    let insights = try await MediaReader.read(assets.filter { $0.kind == .video },catalog:cat,previews:cache) { _ in }
    precondition(insights.entries[hash]?.frames.count == 5 && insights.entries[hash]?.duration == 8)
    let summary = try PreviewSummary.read(assets:assets,cache:cache)
    precondition(summary.total == 2 && summary.posters == 2 && summary.videos == 1 && summary.clips == 1 && summary.missing.isEmpty)
    try await exerciseOriginal(cat,base:base)
    let offline = base.appendingPathComponent("offline")
    try fm.moveItem(at:originals,to:offline)
    let missingSource = await LocalOriginal.resolve(assets.first { $0.kind == .live }!,in:cat,expanded:true)
    precondition(missingSource.still == nil && missingSource.video == nil)
    let film = assets.first { $0.kind == .video }!
    let strip = await VideoStrip.read(film,cache:cache,knownDuration:nil)
    guard let strip else { preconditionFailure("offline clip should decode without the source") }
    precondition(strip.frames.count <= 40 && strip.frames.count > 10)
    precondition(strip.label(at:0.5) == "00:04 / 00:08","preview metadata: "+strip.label(at:0.5))
    precondition(strip.frame(at:0).position == 0 && strip.frame(at:1).position > 0.90)
    func brightness(_ x:Double) -> UInt8 {
        let context = CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:1,
                                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
        context.draw(strip.frame(at:x).image,in:CGRect(x:0,y:0,width:1,height:1))
        return context.data!.load(as:UInt8.self)
    }
    precondition(brightness(0) < brightness(0.5) && brightness(0.5) < brightness(1))
    let old = VideoStrip(frames:strip.frames,seconds:nil)
    precondition(old.label(at:0.5) == "50%" && old.label(at:1.1) == "100%")
    let empty = await VideoStrip.read(film,cache:base,knownDuration:nil)
    precondition(empty == nil)
    print("PASS · offline video skimming, ordered frames, source time and legacy progress")
    let player = AVURLAsset(url:clip)
    let duration = try await player.load(.duration).seconds
    let tracks = try await player.loadTracks(withMediaType:.audio)
    let reader = AVAssetImageGenerator(asset:player)
    let frame = try await reader.image(at:CMTime(value:3,timescale:1)).image
    precondition(frame.width == 480 && frame.height == 270 && duration == 5 && tracks.isEmpty)
    let live = assets.first { $0.kind == .live }!
    let jpeg = LocalPreview.poster(live.id,in:cache)
    let cover = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(jpeg as CFURL,nil)!,0,nil)!
    precondition(max(cover.width,cover.height) <= 640)
    print("PASS · offline photo, playable silent 5s preview, Live Photo MOV deduplication and no import preflight transcode")
    try fm.removeItem(at:jpeg)
    let missing = try PreviewSummary.read(assets:assets,cache:cache)
    precondition(missing.missing == [live.id+".jpg"] && missing.candidates[source.id] == 1)
    try fm.moveItem(at:offline,to:originals)
    let count = try await missing.repair(from:result,catalog:cat,cache:cache) { _ in }
    precondition(count == 1 && LocalPreview.present(jpeg))
    try fm.removeItem(at:jpeg)
    try Data("unexpected".utf8).write(to:photo)
    let skipped = try await missing.repair(from:result,catalog:cat,cache:cache) { _ in }
    precondition(skipped == 0, "changed original accepted")
    precondition(!LocalPreview.present(jpeg), "incorrect local presence")
    print("PASS · local preview accounting and selective rebuild reject a changed source")
}

@MainActor
func exercisePreviewHistory(_ root:URL) async throws {
    let base = root.appendingPathComponent("history")
    let storage = try Storage(root:base.appendingPathComponent("app"))
    let photos = base.appendingPathComponent("camera")
    try FileManager.default.createDirectory(at:photos,withIntermediateDirectories:true)
    let old = photos.appendingPathComponent("2020-Trip.jpg")
    try FileManager.default.copyItem(at:URL(fileURLWithPath:"Resources/Samples/0.jpg"),to:old)
    let library = Source(name:"Mac",groupID:.local,path:photos.path,medium:.mac)
    let first = try await ScannerEngine.scan(library,cache:storage.cache) { _ in }
    let file = first.copies[0].files[0]
    var cloud = Source(name:"Cloud",groupID:.cloud,connected:false,medium:.cloud)
    cloud.inventory = Inventory(date:Date(),origin:"test",files:[.init(path:"2020/"+file.file,size:file.size)])
    var cat = Catalog(demo:false,sources:[first,cloud])
    try FileManager.default.moveItem(at:old,to:base.appendingPathComponent("archived.jpg"))
    try FileManager.default.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:photos.appendingPathComponent("new.jpg"))
    let next = try await ScannerEngine.scan(first,cache:storage.cache) { _ in }
    cat.updateSource(next)
    try storage.save(cat)
    let suite = "history-"+UUID().uuidString
    defer { UserDefaults().removePersistentDomain(forName:suite) }
    let m = try Model(storage,sample:false,defaults:UserDefaults(suiteName:suite)!)
    precondition(m.all.count == 2)
    m.search = "Trip"
    let asset = m.chosen!
    precondition(asset.locations.isEmpty && asset.status(.cloud) == .listed && asset.status(.local) != .full && !asset.candidate(m.current))
    precondition(asset.name == file.name && LocalPreview.present(LocalPreview.poster(asset.id,in:storage.cache)))
    m.sourceID = first.id
    precondition(m.visible.isEmpty)
    m.sourceID = cloud.id
    precondition(m.visible.count == 1 && m.heading == "全部素材")
    m.go(.all)
    precondition(m.visible.count == 2)
    cat.updateSource(first)
    precondition(cat.assets().filter { $0.id == file.hash }.count == 1 && cat.assets().first { $0.id == file.hash }?.locations.count == 1)
    print("PASS · migrated original stays searchable offline, list-only filter and no phantom verified backup")
}
