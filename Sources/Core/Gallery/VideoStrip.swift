import Foundation
import AVFoundation
import VideoToolbox

// Only read the app's small silent proxies. In particular a pointer crossing a
// thumbnail must never resolve an original, mount a disk or start a download.
struct VideoStrip {
    static let durationKey = "KeptOriginalSeconds="
    struct Frame {
        let image:CGImage
        let position:Double
    }
    let frames:[Frame]
    let seconds:Double?

    func frame(at fraction:Double) -> Frame {
        let x = min(1,max(0,fraction))
        return frames.min { abs($0.position-x) < abs($1.position-x) } ?? frames[0]
    }

    func label(at fraction:Double) -> String {
        let x = min(1,max(0,fraction))
        guard let seconds else { return "\(Int((x*100).rounded()))%" }
        return Self.clock(x*seconds)+" / "+Self.clock(seconds)
    }
    private static func clock(_ seconds:Double) -> String {
        let n = Int(seconds)
        if n >= 3600 { return String(format:"%d:%02d:%02d",n/3600,n/60%60,n%60) }
        return String(format:"%02d:%02d",n/60,n%60)
    }

    static func read(_ item:Asset,cache:URL,knownDuration:Double?) async -> Self? {
        guard item.kind == .video, let url = LocalPreview.clipURL(item,in:cache),
              LocalPreview.present(url), !Task.isCancelled else { return nil }
        let movie = AVURLAsset(url:url,options:[AVURLAssetReferenceRestrictionsKey:AVAssetReferenceRestrictions.forbidAll.rawValue])
        do {
            let length = try await movie.load(.duration).seconds
            guard length.isFinite, length > 0, length <= 5.1,
                  let track = try await movie.loadTracks(withMediaType:.video).first else { return nil }
            let size = try await track.load(.naturalSize)
            guard size.width <= 480, size.height <= 480 else { return nil }
            var seconds = item.sample ? length : knownDuration
            if seconds == nil {
                for entry in (try? await movie.load(.commonMetadata)) ?? [] {
                    if let text = try? await entry.load(.stringValue), text.hasPrefix(durationKey) {
                        seconds = Double(text.dropFirst(durationKey.count))
                        break
                    }
                }
            }
            try Task.checkCancellation()
            let reader = try AVAssetReader(asset:movie)
            let output = AVAssetReaderTrackOutput(track:track,outputSettings:[
                kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA
            ])
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            guard reader.startReading() else { return nil }
            defer { if reader.status == .reading { reader.cancelReading() } }
            var frames = [Frame]()
            while frames.count < 40 && !Task.isCancelled {
                guard let sample = output.copyNextSampleBuffer() else { break }
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                var image:CGImage?
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard time.isFinite, VTCreateCGImageFromCVPixelBuffer(pixels,options:nil,imageOut:&image) == noErr,
                      let image else { continue }
                frames.append(Frame(image:image,position:time/length))
            }
            guard !Task.isCancelled, reader.status != .failed, frames.count >= 2 else { return nil }
            let duration = seconds.flatMap { $0.isFinite && $0 > 0 && $0 < 1e8 ? $0 : nil }
            return Self(frames:frames,seconds:duration)
        } catch { return nil }
    }
}
