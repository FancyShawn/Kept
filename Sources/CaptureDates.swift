import Foundation
import ImageIO
import AVFoundation

// Read only the selected media. Reuse the same ImageIO properties for all three hints.
struct CaptureMetadata {
    var date: String?
    var liveID: String?
    var origin: String?

    static func read(_ url: URL) async -> Self {
        let ext = url.pathExtension.uppercased()
        var result = Self()
        var identifier: String?
        if ScannerEngine.images.contains(ext),
           let image = CGImageSourceCreateWithURL(url as CFURL, nil),
           let tags = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString:Any] {
            let exif = tags[kCGImagePropertyExifDictionary] as? [CFString:Any]
            result.date = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
            if let tiff = tags[kCGImagePropertyTIFFDictionary] as? [CFString:Any],
               let model = tiff[kCGImagePropertyTIFFModel] as? String,
               model.lowercased().hasPrefix("iphone") { result.origin = "手机" }
            if ["JPG","JPEG","HEIC","HEIF"].contains(ext),
               let notes = tags[kCGImagePropertyMakerAppleDictionary] as? NSDictionary {
                identifier = (notes["17"] ?? notes[17]) as? String
            }
        } else if ScannerEngine.movies.contains(ext) {
            let movie = AVURLAsset(url:url, options:[
                AVURLAssetReferenceRestrictionsKey:AVAssetReferenceRestrictions.forbidAll.rawValue
            ])
            let items = (try? await movie.loadMetadata(for:.quickTimeMetadata)) ?? []
            if ext == "MOV", let item = items.first(where:{ $0.identifier == .quickTimeMetadataContentIdentifier }) {
                identifier = try? await item.load(.stringValue)
            }
            // Keep the day in the recording's time zone, even at a New Year boundary.
            if let item = items.first(where:{ $0.identifier == .quickTimeMetadataCreationDate }) {
                result.date = try? await item.load(.stringValue)
            }
            if result.date == nil, let data = try? await movie.loadMetadata(for:.quickTimeUserData),
               let item = data.first(where:{ $0.identifier == .quickTimeUserDataCreationDate }) {
                result.date = try? await item.load(.stringValue)
            }
        }
        if let key = identifier?.trimmingCharacters(in:.whitespacesAndNewlines), !key.isEmpty {
            result.liveID = key.lowercased()
        }
        return result
    }
}

struct CaptureDate {
    let day: String
    let evidence: String

    // A four-digit frame number (IMG_2024) isn't a year. Only accept years alone in directories.
    private static let datePattern = try! NSRegularExpression(pattern:
        #"(?<![0-9])([0-9]{4})(?:"# +
        #"([-_.: ])([0-9]{1,2})\2([0-9]{1,2})"# +      // 2024-02-29, EXIF 2024:02:29
        #"|年([0-9]{1,2})月([0-9]{1,2})日"# +
        #"|([0-9]{2})([0-9]{2})"# +                       // 20240229, optionally followed by HHMMSS[mmm]
        #"(?:(?:[01][0-9]|2[0-3])[0-5][0-9][0-5][0-9](?:[0-9]{3})?)?)(?![0-9])"#)
    private static let yearPattern = try! NSRegularExpression(pattern:#"(?<![A-Za-z0-9])[0-9]{4}(?![A-Za-z0-9])"#)

    private static func hints(_ text: String, directory: Bool = false) -> [String] {
        let range = NSRange(text.startIndex...,in:text)
        let dates = datePattern.matches(in:text, range:range)
        let value = text as NSString
        if dates.isEmpty && directory {
            return yearPattern.matches(in:text,range:range).compactMap {
                let year = value.substring(with:$0.range)
                return (1900...2200).contains(Int(year) ?? 0) ? year : nil
            }
        }
        return dates.compactMap { match in
            guard let index = [3,5,7].first(where:{ match.range(at:$0).location != NSNotFound }),
                  let y = Int(value.substring(with:match.range(at:1))), (1900...2200).contains(y),
                  let m = Int(value.substring(with:match.range(at:index))), (1...12).contains(m),
                  let d = Int(value.substring(with:match.range(at:index+1))) else { return nil }
            let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
            let days = [31,leap ? 29 : 28,31,30,31,30,31,31,30,31,30,31]
            guard (1...days[m-1]).contains(d) else { return nil }
            return String(format:"%04d-%02d-%02d",y,m,d)
        }
    }

    static func resolve(raw: String?, video: Bool, motionRaw: String? = nil, relative: String, root: String,
                        modified: Date?, formatter: DateFormatter) -> Self {
        let file = relative as NSString
        let name = (file.lastPathComponent as NSString).deletingPathExtension
        let directories = [root] + relative.split(separator:"/").dropLast().map(String.init)
        let still = video ? nil : raw
        let movie = video ? raw : motionRaw
        let exif = still.map { hints(String($0.prefix(10))) } ?? []
        let quickTime = movie.map { hints(String($0.prefix(10))) } ?? []
        let filenames = hints(name)
        let folders = directories.reversed().flatMap { hints($0,directory:true) }
            .sorted { $0.count > $1.count }
        let sources = [("照片 EXIF",exif),("视频 QuickTime",quickTime),("文件名",filenames),("目录",folders)]
        let candidates = sources.flatMap { label, values in values.map { (label,$0) } }
        guard let (label,day) = candidates.first else {
            let hint = modified.map { " · 修改于 " + formatter.string(from:$0) } ?? ""
            return Self(day:"未知时间",evidence:"待核对 · 无拍摄日期" + hint)
        }
        if let (other,alternative) = candidates.first(where:{ !day.hasPrefix($0.1) && !$0.1.hasPrefix(day) }) {
            let reason = "\(label) \(day) 与\(other) \(alternative) 不符，待核对"
            return Self(day:label == other ? "未知时间" : day,evidence:reason)
        }
        return Self(day:day,evidence:label + (day.count == 4 ? "年份" : "日期"))
    }
}
