import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

func exerciseCaptureDates(_ temp: URL) async throws {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier:"en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT:0)
    formatter.dateFormat = "yyyy-MM-dd"
    func resolve(_ path:String, raw:String? = nil, root:String = "照片") -> CaptureDate {
        CaptureDate.resolve(raw:raw,video:false,relative:path,root:root,
                            modified:Date(timeIntervalSince1970:0),formatter:formatter)
    }
    precondition(resolve("旅行2021/IMG_001.jpg").day == "2021")
    precondition(resolve("相机/IMG_001.jpg",root:"2024年日本旅行").day == "2024")
    precondition(resolve("2020/IMG_001.jpg").day == "2020")
    precondition(resolve("2024-02-29 春游/IMG_001.jpg").day == "2024-02-29")
    precondition(resolve("2024-02-29 春游/2024/IMG_001.jpg").day == "2024-02-29")
    precondition(resolve("2023-02-29/IMG_001.jpg").day == "未知时间")
    precondition(resolve("IMG_20240229_220000.heic").day == "2024-02-29")
    precondition(resolve("DJI_20240905173021_0001_D.MP4").day == "2024-09-05")
    precondition(resolve("2023年5月1日.JPG").day == "2023-05-01")
    precondition(resolve("IMG_20230931.JPG").day == "未知时间")
    precondition(resolve("2018/2019/IMG_001.JPG").day == "未知时间")
    let unknown = resolve("IMG_2024.jpg",raw:"0000:00:00 00:00:00")
    precondition(unknown.day == "未知时间" && unknown.evidence.contains("修改于 1970-01-01"))
    let conflict = resolve("2020/IMG_2019-01-03.jpg",raw:"2024:02:30 00:00:00")
    precondition(conflict.day == "2019-01-03" && conflict.evidence.contains("待核对"))
    let disagreement = CaptureDate.resolve(raw:"2023:12:31 00:00:00",video:false,motionRaw:"2024-01-01T00:01:00+0800",
                                           relative:"test.jpg",root:"相册",modified:nil,formatter:formatter)
    precondition(disagreement.day == "2023-12-31" && disagreement.evidence.contains("待核对"))

    let root = temp.appendingPathComponent("capture-dates")
    let folder = root.appendingPathComponent("2025")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let still = folder.appendingPathComponent("IMG_20240301.jpg")
    let image = CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    let destination = CGImageDestinationCreateWithURL(still as CFURL,UTType.jpeg.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(destination,image,[
        kCGImagePropertyExifDictionary:[kCGImagePropertyExifDateTimeOriginal:"2023:12:31 23:59:59"]
    ] as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))

    let movie = root.appendingPathComponent("video.mov")
    let writer = try AVAssetWriter(outputURL:movie,fileType:.mov)
    let tag = AVMutableMetadataItem()
    tag.identifier = .quickTimeMetadataCreationDate
    tag.value = "2022-01-01T00:01:00+1400" as NSString
    tag.dataType = kCMMetadataBaseDataType_UTF8 as String
    let key = UUID().uuidString
    let identifier = AVMutableMetadataItem()
    identifier.identifier = .quickTimeMetadataContentIdentifier
    identifier.value = key as NSString
    identifier.dataType = kCMMetadataBaseDataType_UTF8 as String
    writer.metadata = [tag,identifier]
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
    precondition(writer.status == .completed)

    let source = Source(name:"日期",groupID:.local,path:root.path)
    let scanned = try await ScannerEngine.scan(source,cache:temp.appendingPathComponent("date-previews"),forImport:true) { _ in }
    let photo = scanned.copies.first { $0.primary.hasSuffix(".jpg") }!
    let video = scanned.copies.first { $0.primary.hasSuffix(".mov") }!
    precondition(photo.day == "2023-12-31" && photo.dateEvidence?.contains("EXIF") == true && photo.dateEvidence?.contains("待核对") == true)
    precondition(video.day == "2022-01-01" && video.dateEvidence?.contains("QuickTime") == true)

    // An identifier match across filenames can provide a missing capture day without reading either file twice.
    let live = root.appendingPathComponent("photo.jpg")
    let out = CGImageDestinationCreateWithURL(live as CFURL,UTType.jpeg.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(out,image,[kCGImagePropertyMakerAppleDictionary:["17":key]] as CFDictionary)
    precondition(CGImageDestinationFinalize(out))
    let paired = try await ScannerEngine.scan(source,cache:temp.appendingPathComponent("date-previews"),forImport:true) { _ in }
    let pair = paired.copies.first { $0.primary == "photo.jpg" }!
    precondition(pair.files.count == 2 && pair.day == "2022-01-01" && pair.dateEvidence?.contains("QuickTime") == true)
    print("PASS · capture dates, EXIF and QuickTime precedence, local day, conflicts and undated items")
}
