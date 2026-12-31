import AppKit
import SwiftUI

// An application preference shared by all libraries. A nil override keeps
// AppKit tracking changes to the system appearance, including automatic mode.
enum KeptAppearance:String,CaseIterable {
    case system, light, dark
    static let key = "keptAppearance"

    var title:String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "日间"
        case .dark: return "夜间"
        }
    }
    static func saved(in defaults:UserDefaults) -> Self {
        Self(rawValue:defaults.string(forKey:key) ?? "") ?? .system
    }
    @MainActor func apply(to app:NSApplication) {
        switch self {
        case .system: app.appearance = nil
        case .light: app.appearance = NSAppearance(named:.aqua)
        case .dark: app.appearance = NSAppearance(named:.darkAqua)
        }
    }
}

extension Color {
    // Keep colors dynamic through the SwiftUI to AppKit bridge, including sheets.
    private static func adaptive(_ light:UInt32,_ dark:UInt32) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            let rgb = appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed:CGFloat((rgb >> 16) & 255)/255,
                           green:CGFloat((rgb >> 8) & 255)/255,blue:CGFloat(rgb & 255)/255,alpha:1)
        })
    }

    static let plane = adaptive(0xFFFFFF,0x131519)
    static let shelf = adaptive(0xF2F4F6,0x191C20)
    static let photoMat = adaptive(0xEAEDF0,0x090A0B)
    static let ink = adaptive(0x242B30,0xEAECEF)
    static let muted = adaptive(0x5E6973,0xA3ABB5)
    static let accentInk = adaptive(0x006E59,0x64DFBF)
    static let onAccent = adaptive(0xFFFFFF,0x0B2922)
    static let warn = adaptive(0x914B00,0xFFC27F)
    static let dangerInk = adaptive(0xB82932,0xFF8988)
    static let infoInk = adaptive(0x006981,0x60D5F5)
    static let diskBlue = adaptive(0x175EA8,0x70BCFF)
    static let diskPurple = adaptive(0x6946AA,0xBAA6FF)
    static let diskPink = adaptive(0xA52665,0xFF8CB9)
    static let diskGold = adaptive(0x865900,0xFCD25D)
    static let diskLime = adaptive(0x50720C,0xBCE873)
    static let raisedSelection = adaptive(0xFFFFFF,0x353A40)
    static let panelFill = adaptive(0xF5F6F8,0x1D2025)
    static let surface = adaptive(0x0E2631,0xFFFFFF).opacity(0.065)
    static let edge = adaptive(0x0E2631,0xFFFFFF).opacity(0.11)
    static let track = adaptive(0x0E2631,0xFFFFFF).opacity(0.14)
}
