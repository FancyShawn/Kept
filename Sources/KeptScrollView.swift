import AppKit
import SwiftUI

/// Keep the scrollbar in the page margin, or inside a panel's own padding.
struct KeptScrollView<Content:View>:View {
    enum Gutter {
        case page       // Borrow 18 pt from the surrounding page or sheet.
        case panel      // Rows already have 8–12 pt of trailing padding.
        case padded     // Content already leaves room for the entire scroller.
    }
    var gutter:Gutter = .page
    @ViewBuilder var content:() -> Content

    var body:some View {
        ScrollView {
            content().background(ScrollAppearance().allowsHitTesting(false))
        }
        .contentMargins(.trailing,gutter == .page ? 18 : gutter == .panel ? 8 : 0,for:.scrollContent)
        .padding(.trailing,gutter == .page ? -18 : 0)
    }
}

// On macOS .scrollIndicators(.hidden) can still produce a permanent legacy
// track. Configure only the containing scroll view, keeping native dragging,
// accessibility, wheel events and ScrollViewReader intact.
private struct ScrollAppearance:NSViewRepresentable {
    final class Anchor:NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self,name:NSScroller.preferredScrollerStyleDidChangeNotification,object:nil)
            guard window != nil else { return }
            center.addObserver(self,selector:#selector(styleChanged),name:NSScroller.preferredScrollerStyleDidChangeNotification,object:nil)
            configure()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            styleChanged()
        }

        // AppKit resets all scroll views when a mouse is connected or the
        // system preference changes. Apply our style after that notification.
        @objc private func styleChanged() {
            DispatchQueue.main.async { [weak self] in self?.configure() }
        }

        func configure() {
            guard let scroll = enclosingScrollView else { return }
            if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
            if !scroll.autohidesScrollers { scroll.autohidesScrollers = true }
            for bar in [scroll.verticalScroller,scroll.horizontalScroller].compactMap({ $0 }) {
                if bar.controlSize != .small { bar.controlSize = .small }
            }
        }
    }

    func makeNSView(context:Context) -> Anchor { Anchor() }
    func updateNSView(_ view:Anchor,context:Context) { view.configure() }
}
