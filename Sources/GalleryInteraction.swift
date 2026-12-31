import SwiftUI
import AppKit

// Use a real column count so every slider step changes the layout.
struct GalleryDensity:Equatable {
    let columns:Int
    let maximum:Int
    let gap:CGFloat
    let tileWidth:CGFloat
    var compact:Bool { tileWidth < 138 }
    var small:Bool { tileWidth < 196 }
    init(width:CGFloat,preferred:Int) {
        let width = max(1,width)
        maximum = max(2,min(24,Int((width+7)/85)))
        let automatic = max(1,Int((width+14)/216))
        let count = min(maximum,preferred > 0 ? preferred : automatic)
        columns = count
        gap = width/CGFloat(count) < 146 ? 7 : 14
        tileWidth = max(1,(width-CGFloat(count-1)*gap)/CGFloat(count))
    }
}

struct GalleryZoomBar:View {
    let layout:GalleryDensity
    let set:(Int)->Void
    let step:(Int)->Void
    var body:some View {
        HStack(spacing:4) {
            Button { step(1) } label:{
                Image(systemName:"minus").frame(width:22,height:24).contentShape(Rectangle())
            }.keyboardShortcut("-").disabled(layout.columns == layout.maximum)
                .help("缩小缩略图 (⌘−)").accessibilityLabel("缩小缩略图")
            Slider(value:Binding(get:{ Double(layout.maximum-layout.columns) },
                                 set:{ set(layout.maximum-Int($0.rounded())) }),
                   in:0...Double(layout.maximum-1),step:1)
                .controlSize(.small).frame(width:92)
                .accessibilityLabel("缩略图大小").accessibilityValue("每行 \(layout.columns) 张")
                .help("每行 \(layout.columns) 张 · ⌘0 恢复默认")
            Button { step(-1) } label:{
                Image(systemName:"plus").frame(width:22,height:24).contentShape(Rectangle())
            }.keyboardShortcut("=").disabled(layout.columns == 1)
                .help("放大缩略图 (⌘+)").accessibilityLabel("放大缩略图")
        }.foregroundStyle(Color.primary)
            .background {
                Button("") { set(0) }.keyboardShortcut("0").opacity(0)
                Button("") { step(-1) }.keyboardShortcut("+",modifiers:[.command,.shift]).opacity(0)
            }
    }
}

struct GalleryBounds:PreferenceKey {
    struct Value {
        var cells:[String:Anchor<CGRect>] = [:]
        var controls:[Anchor<CGRect>] = []
    }
    static var defaultValue:Value { Value() }
    static func reduce(value:inout Value,nextValue:()->Value) {
        let next = nextValue()
        value.cells.merge(next.cells,uniquingKeysWith:{ _,new in new })
        value.controls.append(contentsOf:next.controls)
    }
}

// The overlay lives in document coordinates. Only blank space accepts mouse
// downs, leaving normal clicks, context menus and project drags to the cells.
@MainActor final class GalleryViewport {
    weak var surface:MarqueeView?
    func fullyVisible(_ id:String) -> Bool {
        guard let surface, let frame = surface.cells[id] else { return false }
        return surface.visibleRect.contains(frame)
    }
    func anchor(_ selected:String?) -> String? {
        guard let surface, surface.visibleRect.minY > 1 else { return nil }
        let visible = surface.visibleRect
        let frames = surface.cells.filter { visible.intersects($0.value) }
        if let selected, frames[selected] != nil { return selected }
        return frames.min { ($0.value.minY,$0.value.minX) < ($1.value.minY,$1.value.minX) }?.key
    }
}

struct GalleryMarquee:NSViewRepresentable {
    let viewport:GalleryViewport
    let cells:[String:CGRect]
    let controls:[CGRect]
    let selected:String?
    let batch:Set<String>
    let change:(Set<String>,Bool)->Void

    func makeNSView(context:Context) -> MarqueeView {
        let view = MarqueeView()
        viewport.surface = view
        return view
    }
    func updateNSView(_ view:MarqueeView,context:Context) {
        view.change = change
        view.batch = batch
        view.selected = selected
        view.controls = controls
        view.cells = cells
    }
    static func dismantleNSView(_ view:MarqueeView,coordinator:()) { view.stop() }
}

final class MarqueeView:NSView {
    var change:((Set<String>,Bool)->Void)?
    var batch = Set<String>()
    var controls = [CGRect]()
    var selected:String?
    var cells = [String:CGRect]() {
        didSet {
            if start != nil { visited.merge(cells,uniquingKeysWith:{ _,new in new }) }
        }
    }
    private var visited = [String:CGRect]()
    private var start:CGPoint?
    private var base = Set<String>()
    private var toggle = false
    private var original = Set<String>()
    private var lastEvent:NSEvent?
    private var timer:Timer?
    private let band = NSView()
    override var isFlipped:Bool { true }
    override var mouseDownCanMoveWindow:Bool { false }

    override init(frame:NSRect) {
        super.init(frame:frame)
        band.wantsLayer = true
        let tint = NSColor(Color.accentInk)
        band.layer?.backgroundColor = tint.withAlphaComponent(0.16).cgColor
        band.layer?.borderColor = tint.withAlphaComponent(0.95).cgColor
        band.layer?.borderWidth = 1
        band.isHidden = true
        addSubview(band)
    }
    required init?(coder:NSCoder) { nil }
    override func hitTest(_ point:NSPoint) -> NSView? {
        let p = convert(point,from:superview)
        guard visibleRect.contains(p), !controls.contains(where:{ $0.contains(p) }),
              !cells.values.contains(where:{ $0.contains(p) }) else { return nil }
        return self
    }
    override func mouseDown(with event:NSEvent) {
        stop()
        start = convert(event.locationInWindow,from:nil)
        original = batch
        toggle = event.modifierFlags.contains(.command)
        base = []
        if toggle || event.modifierFlags.contains(.shift) {
            base = batch
            if base.isEmpty, let selected { base.insert(selected) }
        }
        visited = cells
    }
    override func mouseDragged(with event:NSEvent) {
        guard let start else { return }
        let p = convert(event.locationInWindow,from:nil)
        guard !band.isHidden || hypot(p.x-start.x,p.y-start.y) >= 3 else { return }
        lastEvent = event
        updateBand(event,finished:false)
        if timer == nil {
            let timer = Timer(timeInterval:1.0/30,repeats:true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrollIfNeeded() }
            }
            RunLoop.main.add(timer,forMode:.common)
            self.timer = timer
        }
    }
    private func scrollIfNeeded() {
        guard let event = lastEvent, window != nil else { stop(); return }
        let p = convert(event.locationInWindow,from:nil)
        if p.y < visibleRect.minY || p.y > visibleRect.maxY {
            if autoscroll(with:event) { updateBand(event,finished:false) }
        }
    }
    private func updateBand(_ event:NSEvent,finished:Bool) {
        guard let start else { return }
        let p = convert(event.locationInWindow,from:nil)
        let rect = CGRect(x:min(start.x,p.x),y:min(start.y,p.y),
                          width:max(1,abs(start.x-p.x)),height:max(1,abs(start.y-p.y))).intersection(bounds)
        band.frame = rect.intersection(visibleRect)
        band.isHidden = false
        let hits = Set(visited.compactMap { rect.intersects($0.value) ? $0.key : nil })
        let ids = toggle ? base.symmetricDifference(hits) : base.union(hits)
        if finished || ids != batch { change?(ids,finished) }
    }
    override func mouseUp(with event:NSEvent) {
        guard start != nil else { return }
        if band.isHidden { change?(base,true) }
        else { updateBand(event,finished:true) }
        stop()
    }
    override func cancelOperation(_ sender:Any?) {
        guard start != nil else { return }
        change?(original,false)
        stop()
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        start = nil
        lastEvent = nil
        original.removeAll()
        base.removeAll()
        visited.removeAll()
        band.isHidden = true
    }
}
