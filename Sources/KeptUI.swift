import SwiftUI

/// Shared desktop metrics. Semantic colors live in Appearance.swift.
enum KeptUI {
    static let title = Font.system(size:24,weight:.semibold)
    static let section = Font.system(size:16,weight:.semibold)
    static let body = Font.system(size:13)
    static let caption = Font.system(size:12)
    static let margin:CGFloat = 28
    static let panelRadius:CGFloat = 13
    static let photoRadius:CGFloat = 8
    static let controlRadius:CGFloat = 9
    static let controlHeight:CGFloat = 34
    static let browserTop:CGFloat = 30
    static let sidebarWidth:CGFloat = 194
    static let inspectorWidth:CGFloat = 282
    static let selection = Color.accentInk.opacity(0.11)
}

struct ActionStyle:ButtonStyle {
    var primary = false
    var danger = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    func makeBody(configuration:Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius:KeptUI.controlRadius,style:.continuous)
        let highlight = hovering && enabled
        configuration.label
            .font(.system(size:13,weight:primary ? .semibold : .medium))
            .foregroundStyle(primary ? Color.onAccent : (danger ? Color.dangerInk : .ink))
            .padding(.horizontal,13).frame(height:KeptUI.controlHeight)
            .background(primary ? Color.accentInk : highlight ? Color.edge : Color.surface,in:shape)
            .overlay {
                if primary && highlight { shape.fill(Color.ink.opacity(0.09)) }
                if contrast == .increased { shape.strokeBorder(Color.muted) }
            }
            .contentShape(shape)
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.68 : 1)
            .onHover { hovering = $0 }
    }
}

struct IconActionStyle:ButtonStyle {
    var selected = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration:Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius:8,style:.continuous)
        configuration.label.font(.system(size:14,weight:.medium))
            .foregroundStyle(selected ? Color.accentInk : hovering && enabled ? Color.ink : .muted)
            .frame(width:32,height:32)
            .background(selected ? KeptUI.selection : hovering && enabled ? Color.surface : Color.clear,in:shape)
            .contentShape(shape).opacity(!enabled ? 0.42 : configuration.isPressed ? 0.65 : 1)
            .onHover { hovering = $0 }
    }
}
