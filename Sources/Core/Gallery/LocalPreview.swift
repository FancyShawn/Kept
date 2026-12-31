import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

extension Asset {
    var motionHash:String? { files.first { ScannerEngine.movies.contains($0.ext) }?.hash }
}

// Only content identifiers are used as local filenames. A Live Photo's motion
// and the same MOV indexed on its own deliberately share the same MP4.
enum LocalPreview {
    static func poster(_ hash:String,in cache:URL) -> URL { cache.appendingPathComponent(hash+".jpg") }
    static func movie(_ hash:String,in cache:URL) -> URL { cache.appendingPathComponent(hash+".mp4") }
    static func clipURL(_ asset:Asset,in cache:URL) -> URL? {
        guard let hash = asset.motionHash else { return nil }
        if asset.sample {
            // The exported copy uses the same silent sample as its original.
            return Bundle.main.url(forResource:hash == "501" ? "1" : hash,withExtension:"mp4",subdirectory:"Samples")
        }
        return movie(hash,in:cache)
    }
    static func present(_ url:URL) -> Bool {
        guard let info = try? URL(fileURLWithPath:url.path,isDirectory:false).resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]) else { return false }
        return info.isRegularFile == true && info.isSymbolicLink != true && (info.fileSize ?? 0) > 0
    }

    static func generate(_ url:URL,component:Component,primary:Bool,cache:URL,motion:Bool = true,reuseCache:URL? = nil) async {
        let isMovie = ScannerEngine.movies.contains(component.ext)
        let still = poster(component.hash,in:cache)
        let clip = movie(component.hash,in:cache)
        let needPhoto = primary && !present(still) && reuseCache.map { present(poster(component.hash,in:$0)) } != true
        let needMovie = isMovie && motion && !present(clip) && reuseCache.map { present(movie(component.hash,in:$0)) } != true
        guard !Task.isCancelled, needPhoto || needMovie else { return }
        if isMovie {
            let video = AVURLAsset(url:url)
            let frames = AVAssetImageGenerator(asset:video)
            frames.appliesPreferredTrackTransform = true
            frames.maximumSize = CGSize(width:640,height:640)
            let length = (try? await video.load(.duration).seconds) ?? 0
            if needPhoto {
                let cover = await representativeFrame(frames,length:length)
                if let cover { save(cover,to:still) }
            }
            if needMovie && length.isFinite && length > 0 && !Task.isCancelled {
                // A failed codec must never invalidate a successful original-file scan.
                try? await encode(frames,duration:length,to:clip)
            }
        } else if needPhoto, let src = CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary),
            let image = CGImageSourceCreateThumbnailAtIndex(src,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceThumbnailMaxPixelSize:640,
                kCGImageSourceCreateThumbnailWithTransform:true
            ] as CFDictionary) {
            save(image,to:still)
        }
    }

    // Avoid opening slates and near-black fades, keeping the first readable
    // frame as a fallback for deliberately low-contrast material.
    private static func representativeFrame(_ generator:AVAssetImageGenerator,length:Double) async -> CGImage? {
        var fallback:CGImage?
        let positions = length.isFinite && length > 0 ? [0.18,0.48,0.72,0.0] : [0.0]
        for f in positions {
            if Task.isCancelled { return nil }
            let time = f == 0 ? CMTime.zero : CMTime(seconds:length*f,preferredTimescale:600)
            guard let image = try? await generator.image(at:time).image else { continue }
            if fallback == nil { fallback = image }
            guard let ctx = CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:16,
                                      space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
                  let buffer = ctx.data else { return image }
            ctx.interpolationQuality = .high
            ctx.draw(image,in:CGRect(x:0,y:0,width:16,height:16))
            let levels = UnsafeBufferPointer(start:buffer.assumingMemoryBound(to:UInt8.self),count:256)
            if Int(levels.max()!) - Int(levels.min()!) > 30 && levels.filter({ $0 > 16 && $0 < 242 }).count > 48 {
                return image
            }
        }
        return fallback
    }

    private static func save(_ image:CGImage,to output:URL) {
        for quality in [0.69,0.54] {
            let bytes = NSMutableData()
            guard let out = CGImageDestinationCreateWithData(bytes,UTType.jpeg.identifier as CFString,1,nil) else { return }
            CGImageDestinationAddImage(out,image,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
            guard CGImageDestinationFinalize(out), !Task.isCancelled else { return }
            if bytes.length > 96*1024 && quality > 0.6 { continue }
            try? (bytes as Data).write(to:output,options:.atomic)
            return
        }
    }

    private static func pixel(_ frame:CGImage,_ w:Int,_ h:Int) throws -> CVPixelBuffer {
        var storage:CVPixelBuffer?
        guard CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,nil,&storage) == kCVReturnSuccess,
              let buffer = storage, CVPixelBufferLockBaseAddress(buffer,[]) == kCVReturnSuccess
        else { throw PreviewError.encode }
        defer { CVPixelBufferUnlockBaseAddress(buffer,[]) }
        guard let context = CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:w,height:h,bitsPerComponent:8,
                bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw PreviewError.encode }
        context.draw(frame,in:CGRect(x:0,y:0,width:w,height:h))
        return buffer
    }
    private enum PreviewError:Error { case encode }

    // Spread samples over the whole timeline. Duration, frame count and bit rate
    // of the local reference stay bounded even for long or high-resolution films.
    private static func encode(_ generator:AVAssetImageGenerator,duration:Double,to output:URL) async throws {
        let count = max(2,Int(ceil(min(5,duration)*8)))
        generator.maximumSize = CGSize(width:480,height:480)
        let tolerance = CMTime(seconds:min(1,duration/Double(count)*0.48),preferredTimescale:600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let first = try await generator.image(at:.zero).image
        let w = max(16,first.width/2*2), h = max(16,first.height/2*2)
        let tmp = output.deletingLastPathComponent().appendingPathComponent("."+UUID().uuidString+".mp4")
        defer { try? FileManager.default.removeItem(at:tmp) }
        let writer = try AVAssetWriter(outputURL:tmp,fileType:.mp4)
        // The proxy runs at 8 fps, regardless of the original's duration.
        let stamp = AVMutableMetadataItem()
        stamp.identifier = .commonIdentifierDescription
        stamp.value = (VideoStrip.durationKey + String(duration)) as NSString
        writer.metadata = [stamp]
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:w, AVVideoHeightKey:h,
            AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:275000,AVVideoMaxKeyFrameIntervalKey:8,AVVideoExpectedSourceFrameRateKey:8]
        ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:nil)
        guard writer.canAdd(input) else { throw PreviewError.encode }
        writer.add(input)
        guard writer.startWriting() else { throw PreviewError.encode }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime:.zero)
        var appended = 0
        for i in 0..<count {
            try Task.checkCancellation()
            let image:CGImage
            if i == 0 { image = first }
            else {
                let time = CMTime(seconds:duration*Double(i)/Double(count),preferredTimescale:600)
                guard let next = try? await generator.image(at:time).image else { continue }
                image = next
            }
            var retries = 0
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, retries < 500 else { throw PreviewError.encode }
                try await Task.sleep(for:.milliseconds(10))
                retries += 1
            }
            guard try adapter.append(pixel(image,w,h),withPresentationTime:CMTime(value:Int64(i),timescale:8))
            else { throw PreviewError.encode }
            appended += 1
        }
        try Task.checkCancellation()
        guard appended > 1 else { throw PreviewError.encode }
        writer.endSession(atSourceTime:CMTime(value:Int64(count),timescale:8))
        input.markAsFinished()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed, present(tmp) else { throw PreviewError.encode }
        if present(output) { return }
        if FileManager.default.fileExists(atPath:output.path) { _ = try FileManager.default.replaceItemAt(output,withItemAt:tmp) }
        else { try FileManager.default.moveItem(at:tmp,to:output) }
    }
}

struct PreviewSummary {
    var total = 0
    var posters = 0
    var videos = 0
    var clips = 0
    var bytes:Int64 = 0
    var missing = Set<String>()
    var candidates = [String:Int]()

    static func read(assets:[Asset],cache:URL) throws -> Self {
        var result = Self()
        var needed = Set<String>()
        for item in assets where item.deleted == nil {
            if needed.insert(item.id+".jpg").inserted { result.total += 1 }
            if !item.sample, let hash = item.motionHash, needed.insert(hash+".mp4").inserted { result.videos += 1 }
        }
        let keys:Set<URLResourceKey> = [.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]
        let files = try FileManager.default.contentsOfDirectory(at:cache,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles])
        for url in files where needed.contains(url.lastPathComponent) {
            try Task.checkCancellation()
            guard let info = try? url.resourceValues(forKeys:keys), info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size > 0 else { continue }
            result.bytes += Int64(size)
            if url.pathExtension == "jpg" { result.posters += 1 } else { result.clips += 1 }
            needed.remove(url.lastPathComponent)
        }
        result.missing = needed
        guard !needed.isEmpty else { return result }
        var bySource = [String:Set<String>]()
        for item in assets where item.deleted == nil {
            for place in item.locations where !item.sample && !place.source.isApplePhotos && !place.source.path.isEmpty {
                if needed.contains(item.id+".jpg") { bySource[place.source.id,default:[]].insert(item.id+".jpg") }
                if let hash = item.motionHash, needed.contains(hash+".mp4"), place.copy.files.contains(where:{ $0.hash == hash }) {
                    bySource[place.source.id,default:[]].insert(hash+".mp4")
                }
            }
        }
        result.candidates = bySource.mapValues(\.count)
        return result
    }

    // A rebuild is independent of the inventory. Never fall back to another
    // source, even if the selected drive has gone offline since the last scan.
    func repair(from source:Source,catalog:Catalog,cache:URL,progress:@Sendable (String)->Void) async throws -> Int {
        guard !catalog.demo, !source.path.isEmpty, let count = candidates[source.id], count > 0 else { return 0 }
        try DeviceMetadata.requireIdentity(for:source.path,catalog:catalog)
        let root = URL(fileURLWithPath:source.path,isDirectory:true)
        guard root.resolvingSymlinksInPath().standardizedFileURL.path == source.path else { throw CatalogError("目录路径已变化，请检查介质。") }
        let identity = try DirectoryIdentity(source.path)
        var done = Set<String>()
        for copy in source.catalogView.copies where catalog.deleted[copy.id] == nil {
            try Task.checkCancellation()
            for (index,file) in copy.files.enumerated() {
                let poster = file.hash+".jpg", clip = file.hash+".mp4"
                let still = index == 0 && missing.contains(poster) && !done.contains(poster)
                let movie = ScannerEngine.movies.contains(file.ext) && missing.contains(clip) && !done.contains(clip)
                guard still || movie else { continue }
                progress("补齐离线预览 · \(done.count) / \(count) · "+file.name)
                let url = root.appendingPathComponent(file.file,isDirectory:false)
                guard url.standardizedFileURL.path.hasPrefix(source.path+"/"),
                      !ScannerEngine.inPackage(url), url.resolvingSymlinksInPath().path == url.path,
                      (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true,
                      (try? ScannerEngine.digest(url)) == file.hash else { continue }
                try Task.checkCancellation()
                let handle = try identity.openCurrent()
                close(handle)
                await LocalPreview.generate(url,component:file,primary:still,cache:cache,motion:movie)
                if still && LocalPreview.present(cache.appendingPathComponent(poster)) { done.insert(poster) }
                if movie && LocalPreview.present(cache.appendingPathComponent(clip)) { done.insert(clip) }
            }
        }
        try Task.checkCancellation()
        return done.count
    }
}
