import SwiftUI
import AppKit

@MainActor final class PreviewZoom:ObservableObject {
    @Published fileprivate(set) var scale:CGFloat = 1
    static let maximum:CGFloat = 8
    // Each comparison shares the same normalized focus, even when a tile
    // is off screen or the two photos have different resolutions.
    fileprivate let canvases = NSHashTable<PreviewCanvas>.weakObjects()
    fileprivate var focus = CGPoint.zero

    func set(_ value:CGFloat) {
        let scale = min(Self.maximum,max(1,value))
        guard scale != self.scale else { return }
        self.scale = scale
        if scale == 1 { focus = .zero }
        synchronize()
    }
    func pan(x:CGFloat,y:CGFloat) {
        guard scale > 1 else { return }
        let extent = (1-1/scale)/2
        focus = CGPoint(x:min(extent,max(-extent,focus.x+x/scale)),
                        y:min(extent,max(-extent,focus.y+y/scale)))
        synchronize()
    }
    fileprivate func synchronize() {
        for canvas in canvases.allObjects {
            canvas.followFocus()
            canvas.window?.invalidateCursorRects(for:canvas)
        }
    }
}

struct PreviewPhoto:NSViewRepresentable {
    let image:NSImage
    let zoom:PreviewZoom
    var scrollToZoom = true
    func makeNSView(context:Context) -> PreviewCanvas {
        PreviewCanvas(zoom:zoom)
    }
    func updateNSView(_ view:PreviewCanvas,context:Context) {
        view.scrollToZoom = scrollToZoom
        if view.image !== image { view.image = image }
    }
}

// Draw only inside the viewport, including when the zoomed photo is much
// larger than the screen. The origin is at the bottom left, as in AppKit.
final class PreviewCanvas:NSView {
    let control:PreviewZoom
    var scrollToZoom = true
    var image:NSImage? { didSet { followFocus() } }
    private var offset = CGPoint.zero
    private var lastPoint:CGPoint?
    private var center:CGPoint { CGPoint(x:bounds.midX,y:bounds.midY) }
    override var mouseDownCanMoveWindow:Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }

    init(zoom:PreviewZoom) {
        control = zoom
        super.init(frame:.zero)
        clipsToBounds = true
        zoom.canvases.add(self)
    }
    required init?(coder:NSCoder) { nil }

    var imageRect:CGRect {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return .zero }
        let factor = min(bounds.width/size.width,bounds.height/size.height) * control.scale
        let w = size.width*factor, h = size.height*factor
        return CGRect(x:center.x+offset.x-w/2,y:center.y+offset.y-h/2,width:w,height:h)
    }
    override func draw(_ dirtyRect:NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        image?.draw(in:imageRect)
    }
    override func setFrameSize(_ newSize:NSSize) {
        super.setFrameSize(newSize)
        followFocus()
    }
    fileprivate func followFocus() {
        let size = imageRect.size
        position(CGPoint(x:control.focus.x*size.width,y:control.focus.y*size.height))
    }
    private func shareFocus(_ point:CGPoint) {
        position(point)
        let size = imageRect.size
        guard size.width > 0, size.height > 0 else { return }
        control.focus = CGPoint(x:offset.x/size.width,y:offset.y/size.height)
        control.synchronize()
    }
    private func position(_ desired:CGPoint) {
        let size = imageRect.size
        let x = max(0,(size.width-bounds.width)/2)
        let y = max(0,(size.height-bounds.height)/2)
        offset = CGPoint(x:min(x,max(-x,desired.x)),y:min(y,max(-y,desired.y)))
        needsDisplay = true
    }
    func zoom(to value:CGFloat,at point:CGPoint? = nil) {
        let scale = min(PreviewZoom.maximum,max(1,value))
        guard scale != control.scale else { return }
        let ratio = scale/control.scale
        let anchor = point ?? center
        // Keep the same image point under the cursor until an edge is reached.
        let next = CGPoint(x:offset.x*ratio+(anchor.x-center.x)*(1-ratio),
                           y:offset.y*ratio+(anchor.y-center.y)*(1-ratio))
        control.scale = scale
        shareFocus(next)
    }
    override func resetCursorRects() {
        if control.scale > 1 { addCursorRect(bounds,cursor:.openHand) }
    }
    override func scrollWheel(with event:NSEvent) {
        guard scrollToZoom else { super.scrollWheel(with:event); return }
        guard event.momentumPhase.isEmpty else { return }
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.006 : 0.16)
        zoom(to:control.scale*exp(delta),at:convert(event.locationInWindow,from:nil))
    }
    override func magnify(with event:NSEvent) {
        zoom(to:control.scale*(1+event.magnification),at:convert(event.locationInWindow,from:nil))
    }
    override func mouseDown(with event:NSEvent) {
        let point = convert(event.locationInWindow,from:nil)
        if event.clickCount == 2 {
            zoom(to:control.scale > 1 ? 1 : 2,at:point)
        } else if control.scale > 1 {
            lastPoint = point
            NSCursor.closedHand.set()
        }
    }
    override func mouseDragged(with event:NSEvent) {
        guard let lastPoint else { return }
        let p = convert(event.locationInWindow,from:nil)
        shareFocus(CGPoint(x:offset.x+p.x-lastPoint.x,y:offset.y+p.y-lastPoint.y))
        self.lastPoint = p
    }
    override func mouseUp(with event:NSEvent) {
        if lastPoint != nil { NSCursor.openHand.set() }
        lastPoint = nil
    }
}

struct PreviewZoomBar:View {
    @ObservedObject var zoom:PreviewZoom
    var compact = false
    var synchronized = false

    private var factor:String {
        zoom.scale == 1 ? "适应" : Double(zoom.scale).formatted(.number.precision(.fractionLength(0...2)))+"×"
    }

    var body:some View {
        HStack(spacing:3) {
            Button { zoom.set(zoom.scale/1.25) } label:{ Image(systemName:"minus") }
                .buttonStyle(IconActionStyle()).keyboardShortcut("-").disabled(zoom.scale <= 1)
                .help("缩小 (⌘−)").accessibilityLabel("缩小")
            if !compact {
                Slider(value:Binding(get:{ log2(zoom.scale) },set:{ zoom.set(exp2($0)) }),
                       in:0...log2(PreviewZoom.maximum))
                    .controlSize(.small).frame(width:80)
                    .accessibilityLabel("图片缩放").accessibilityValue(factor)
                    .help("拖动缩放，⌘0 恢复适应窗口")
            }
            Button { zoom.set(1) } label:{
                Text(factor).monospacedDigit().font(KeptUI.caption).frame(width:38,height:28).contentShape(Rectangle())
            }.keyboardShortcut("0").help("恢复适应窗口 (⌘0)，倍率相对适应窗口的大小")
                .accessibilityLabel("适应窗口").accessibilityValue(factor)
            Button { zoom.set(zoom.scale*1.25) } label:{ Image(systemName:"plus") }
                .buttonStyle(IconActionStyle()).keyboardShortcut("=").disabled(zoom.scale >= PreviewZoom.maximum)
                .help("放大 (⌘+)").accessibilityLabel("放大")
        }.background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius))
            .background {
                Group {
                    Button("") { zoom.set(zoom.scale*1.25) }.keyboardShortcut("+",modifiers:[.command,.shift])
                    Button("") { zoom.set(1) }.keyboardShortcut("0",modifiers:[])
                    Button("") { zoom.set(zoom.scale*1.25) }.keyboardShortcut("=",modifiers:[])
                    Button("") { zoom.set(zoom.scale*1.25) }.keyboardShortcut("+",modifiers:[.shift])
                    Button("") { zoom.set(zoom.scale/1.25) }.keyboardShortcut("-",modifiers:[])
                    if synchronized {
                        Button("") { zoom.pan(x:0.12,y:0) }.keyboardShortcut(.leftArrow,modifiers:.shift)
                        Button("") { zoom.pan(x:-0.12,y:0) }.keyboardShortcut(.rightArrow,modifiers:.shift)
                        Button("") { zoom.pan(x:0,y:-0.12) }.keyboardShortcut(.upArrow,modifiers:.shift)
                        Button("") { zoom.pan(x:0,y:0.12) }.keyboardShortcut(.downArrow,modifiers:.shift)
                    }
                }.opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}
