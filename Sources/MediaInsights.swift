import Foundation
import AVFoundation
import Vision
import ImageIO

struct CapturePoint:Hashable {
    let lat:Double
    let lon:Double
    var label:String { String(format:"%.3f°, %.3f°",lat,lon) }
    func km(to other:Self) -> Double {
        let y = (lat-other.lat)*111.2
        let x = min(abs(lon-other.lon),360-abs(lon-other.lon))*111.2*cos((lat+other.lat)*Double.pi/360)
        return hypot(x,y)
    }
}

// A session-only index. No transcript, face print or coordinate is written
// to the catalog, the shared drive or a backup.
struct MediaInsight {
    var text = ""
    var camera = ""
    var point:CapturePoint?
    var hour:Int?
    var duration:Double?
    var frames = [PhotoAnalysis]()
    var qr = false
    var faces = 0
    var closedEyes = false
    var previewOnly = false
    var flags = [String]()
    var searchText:String { ([text,camera,point?.label ?? ""]+flags).joined(separator:" ") }

    static func textFlags(_ text:String,qr:Bool) -> [String] {
        let raw = text.lowercased().filter { !$0.isWhitespace }
        func has(_ terms:[String]) -> Bool { terms.contains { raw.contains($0) } }
        if has(["发票","身份证","证件号码","护照","合同","病历","诊断证明","出生证明","收据","凭证","保险单","passport","invoice"]) {
            return ["疑似重要文档"]
        }
        var result = qr ? ["二维码"] : []
        if has(["验证码","动态口令","verificationcode","一次性密码"]) { result.append("验证码") }
        if has(["取件码","取货码","取餐码","快递柜","菜鸟驿站"]) { result.append("取件取餐") }
        if has(["支付成功","付款成功","转账成功","交易成功","收款成功"]) { result.append("支付记录") }
        if has(["订单编号","订单详情","订单号","查看物流","配送中","骑手已","预计送达"]) { result.append("订单物流") }
        if has(["加入购物车","立即购买","立即下单","领券购买","商品详情"]) { result.append("商品页面") }
        return result
    }

    mutating func metadata(_ url:URL) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
              let info = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any] else { return }
        if let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString:Any],
           let model = tiff[kCGImagePropertyTIFFModel] as? String {
            camera = String(model.trimmingCharacters(in:.whitespacesAndNewlines).prefix(80))
        }
        if let exif = info[kCGImagePropertyExifDictionary] as? [CFString:Any],
           let stamp = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
           let h = Int(stamp.dropFirst(11).prefix(2)), (0...23).contains(h) { hour = h }
        if let gps = info[kCGImagePropertyGPSDictionary] as? [CFString:Any],
           let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double,
           let ns = gps[kCGImagePropertyGPSLatitudeRef] as? String, let ew = gps[kCGImagePropertyGPSLongitudeRef] as? String,
           ["N","S"].contains(ns), ["E","W"].contains(ew), abs(lat) <= 90, abs(lon) <= 180 {
            point = CapturePoint(lat:abs(lat)*(ns == "S" ? -1:1),lon:abs(lon)*(ew == "W" ? -1:1))
        }
    }

    func similarVideo(_ other:Self) -> Bool {
        guard let a = duration, let b = other.duration, abs(a-b) <= min(1,max(0.18,a*0.01)),
              frames.count == 5, other.frames.count == 5,
              Set(frames.map(\.fingerprint)).count >= 3 else { return false }
        return zip(frames,other.frames).filter { $0.resembles($1) }.count >= 4
    }
}

struct InsightIndex {
    var entries = [String:MediaInsight]()
    var people = [[String]]()
    var versions = [[String]]()
    var movies = [[String]]()
    var unavailable = 0
    var finished = false
    mutating func restrict(_ ids:Set<String>) {
        entries = entries.filter { ids.contains($0.key) }
        func trim(_ groups:[[String]]) -> [[String]] {
            groups.map { $0.filter(ids.contains) }.filter { $0.count > 1 }
        }
        people = trim(people)
        versions = trim(versions)
        movies = trim(movies)
    }
}

// One worker per run. Representatives keep grouping non-transitive. Cap
// the comparison window to bound memory and work on long photo histories.
private final class Prints {
    var samples = [(VNFeaturePrintObservation,Int)]()
    var groups = [[String]]()
    func insert(_ image:CGImage,id:String,threshold:Float) {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        request.imageCropAndScaleOption = .scaleFill
        guard (try? VNImageRequestHandler(cgImage:image).perform([request])) != nil,
              let value = request.results?.first else { return }
        var best = threshold, match:Int?
        for (sample,i) in samples.reversed() where groups[i].last != id {
            var d:Float = 1
            if (try? value.computeDistance(&d,to:sample)) != nil, d < best { best = d; match = i }
        }
        if let match { groups[match].append(id) }
        else {
            if samples.count == 384 { samples.removeFirst() }
            samples.append((value,groups.count))
            groups.append([id])
        }
    }
}

enum MediaReader {
    private static func eyeRatio(_ eye:VNFaceLandmarkRegion2D?,_ box:CGRect,_ frame:CGSize) -> CGFloat? {
        guard let eye, eye.pointCount >= 4 else { return nil }
        let points = eye.normalizedPoints
        let xs = points.map(\.x), ys = points.map(\.y)
        let w = (xs.max()!-xs.min()!)*box.width*frame.width
        guard w > 12 else { return nil }
        return (ys.max()!-ys.min()!)*box.height*frame.height/w
    }

    private static func analyze(_ image:CGImage,id:String,faces:Prints,versions:Prints,info:inout MediaInsight) {
        let ocr = VNRecognizeTextRequest()
        ocr.recognitionLevel = .accurate
        ocr.recognitionLanguages = ["zh-Hans","en-US"]
        ocr.usesLanguageCorrection = true
        let barcode = VNDetectBarcodesRequest()
        barcode.symbologies = [.qr]
        let landmarks = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage:image)
        try? handler.perform([ocr])
        try? handler.perform([barcode,landmarks])
        info.text = String((ocr.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:" ").prefix(8192))
        info.qr = barcode.results?.isEmpty == false
        info.flags = MediaInsight.textFlags(info.text,qr:info.qr)
        let frame = CGSize(width:image.width,height:image.height)
        let observations = landmarks.results ?? []
        info.faces = observations.count
        for face in observations.prefix(10) {
            let box = face.boundingBox
            let rect = VNImageRectForNormalizedRect(box,image.width,image.height)
            guard rect.width >= 58 else { continue }
            if let l = eyeRatio(face.landmarks?.leftEye,box,frame), let r = eyeRatio(face.landmarks?.rightEye,box,frame),
               l < 0.14 && r < 0.14 { info.closedEyes = true }
            let crop = CGRect(x:rect.minX,y:frame.height-rect.maxY,width:rect.width,height:rect.height)
            if let tile = image.cropping(to:crop.integral) { faces.insert(tile,id:id,threshold:0.43) }
        }
        if info.faces > 0 { info.flags.append(info.faces > 1 ? "合影" : "人像") }
        if info.closedEyes { info.flags.append("疑似闭眼") }
        versions.insert(image,id:id,threshold:0.31)
    }

    private static func movie(_ url:URL) async -> MediaInsight? {
        let asset = AVURLAsset(url:url,options:[AVURLAssetReferenceRestrictionsKey:AVAssetReferenceRestrictions.forbidAll.rawValue])
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0 else { return nil }
        var info = MediaInsight(duration:duration)
        let generator = AVAssetImageGenerator(asset:asset)
        generator.maximumSize = CGSize(width:256,height:256)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceAfter = CMTime(seconds:0.1,preferredTimescale:600)
        generator.requestedTimeToleranceBefore = generator.requestedTimeToleranceAfter
        for k in 0..<5 {
            if Task.isCancelled { return nil }
            let t = CMTime(seconds:duration*(Double(k)+0.5)/5,preferredTimescale:600)
            if let image = try? await generator.image(at:t).image,
               let signature = PhotoAnalysis.measure(image,tags:[]) { info.frames.append(signature) }
        }
        return info
    }

    static func read(_ items:[Asset],catalog:Catalog,previews:URL,
                     update:@Sendable (Int) async -> Void) async throws -> InsightIndex {
        var index = InsightIndex()
        let mounts = PreviewMounts(), faces = Prints(), versions = Prints()
        var videoGroups = [[String]](), bins = [Int:[Int]]()
        for (i,item) in items.enumerated() {
            try Task.checkCancellation()
            let original = item.locations.compactMap { location -> (Int,Location)? in
                guard !item.releasedIDs.contains(location.source.id),
                      let rank = LocalOriginal.priority(location,in:catalog) else { return nil }
                return (rank,location)
            }.sorted { $0.0 < $1.0 }.lazy.compactMap { _,location -> URL? in
                guard let part = location.copy.files.first, part.hash == item.id else { return nil }
                return LocalOriginal.file(part,at:location,catalog:catalog,mounts:mounts)
            }.first
            if item.kind == .video {
                if let original, let value = await movie(original), let duration = value.duration, duration < 1e8 {
                    let n = Int(duration)
                    let match = (n-1...n+1).lazy.flatMap { bins[$0] ?? [] }.first { group in
                        guard let first = videoGroups[group].first, let entry = index.entries[first] else { return false }
                        return entry.similarVideo(value)
                    }
                    if let match { videoGroups[match].append(item.id) }
                    else { bins[n,default:[]].append(videoGroups.count); videoGroups.append([item.id]) }
                    index.entries[item.id] = value
                }
            } else {
                let insight:MediaInsight? = autoreleasepool {
                    var result = MediaInsight()
                    if let url = original { result.metadata(url) }
                    let full = original.flatMap { LocalOriginal.decode($0,limit:1800) }
                    result.previewOnly = full == nil
                    guard let image = full ?? LocalOriginal.decode(LocalPreview.poster(item.id,in:previews),limit:1280) else { return nil }
                    analyze(image,id:item.id,faces:faces,versions:versions,info:&result)
                    return result
                }
                index.entries[item.id] = insight
            }
            if index.entries[item.id] == nil { index.unavailable += 1 }
            if i < 3 || (i+1).isMultiple(of:5) { await update(i+1) }
        }
        try Task.checkCancellation()
        index.people = faces.groups.filter { $0.count > 1 }
        index.movies = videoGroups.filter { $0.count > 1 }
        index.versions = versions.groups.filter { $0.count > 1 }
        index.finished = true
        return index
    }
}
