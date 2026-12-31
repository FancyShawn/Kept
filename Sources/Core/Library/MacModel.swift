import Foundation
import IOKit

// Presentation only. A library can move to another Mac, so never persist a
// model name as the identity of the original files or their storage volume.
enum MacModel:String, CaseIterable {
    case mini = "Mac mini", studio = "Mac Studio", pro = "Mac Pro"
    case iMac = "iMac", iMacPro = "iMac Pro"
    case book = "MacBook", air = "MacBook Air", bookPro = "MacBook Pro"
    case unknown = "这台 Mac"

    var symbol:String {
        switch self {
        case .mini: return "macmini"
        case .studio: return "macstudio"
        case .pro: return "macpro.gen3"
        case .iMac,.iMacPro: return "desktopcomputer"
        case .book,.air,.bookPro: return "laptopcomputer"
        case .unknown: return "display"
        }
    }

    // Newer hardware identifiers such as Mac15,6 don't encode a family.
    // Prefer the device tree's product name. Older Macs expose Macmini8,1 etc.
    static let current:MacModel = {
        let model = family(productName())
        guard model == .unknown else { return model }
        var size = 0
        guard sysctlbyname("hw.model",nil,&size,nil,0) == 0, size > 0 else { return .unknown }
        var bytes = [UInt8](repeating:0,count:size)
        guard sysctlbyname("hw.model",&bytes,&size,nil,0) == 0 else { return .unknown }
        return family(String(decoding:bytes.prefix { $0 != 0 },as:UTF8.self))
    }()

    static func family(_ name:String) -> MacModel {
        let key = name.prefix { $0.isLetter || $0.isWhitespace }.filter { !$0.isWhitespace }.lowercased()
        return allCases.first { $0 != .unknown && $0.rawValue.replacingOccurrences(of:" ",with:"").lowercased() == key } ?? .unknown
    }

    private static func productName() -> String {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault,"IODeviceTree:/product")
        guard entry != 0 else { return "" }
        defer { IOObjectRelease(entry) }
        for key in ["product-name","product-description"] {
            let property = IORegistryEntryCreateCFProperty(entry,key as CFString,kCFAllocatorDefault,0)?.takeRetainedValue()
            if let text = property as? String, !text.isEmpty { return text }
            if let data = property as? Data, !data.isEmpty {
                return String(decoding:data.prefix { $0 != 0 },as:UTF8.self)
            }
        }
        return ""
    }
}
