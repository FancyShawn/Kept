import SwiftUI
import AppKit

@MainActor final class PreviewZoom:ObservableObject {
    @Published fileprivate(set) var scale:CGFloat = 1
    static let maximum:CGFloat = 8
    fileprivate weak var canvas:PreviewCanvas?

    func set(_ value:CGFloat) { canvas?.zoom(to:value) }
}

struct PreviewPhoto:NSViewRepresentable {
    let image:NSImage
    let zoom:PreviewZoom
    func makeNSView(context:Context) -> PreviewCanvas {
        let view = PreviewCanvas(zoom:zoom)
        zoom.canvas = view
        return view
    }
    func updateNSView(_ view:PreviewCanvas,context:Context) {
        if view.image !== image { view.image = image }
    }
}

// Draw only inside the viewport, including when the zoomed photo is much
// larger than the screen. The origin is at the bottom left, as in AppKit.
final class PreviewCanvas:NSView {
    let control:PreviewZoom
    var image:NSImage? { didSet { position(offset) } }
    private var offset = CGPoint.zero
    private var lastPoint:CGPoint?
    private var center:CGPoint { CGPoint(x:bounds.midX,y:bounds.midY) }
    override var mouseDownCanMoveWindow:Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }

    init(zoom:PreviewZoom) {
        control = zoom
        super.init(frame:.zero)
        clipsToBounds = true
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
        position(offset)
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
        position(next)
        window?.invalidateCursorRects(for:self)
    }
    override func resetCursorRects() {
        if control.scale > 1 { addCursorRect(bounds,cursor:.openHand) }
    }
    override func scrollWheel(with event:NSEvent) {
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
        position(CGPoint(x:offset.x+p.x-lastPoint.x,y:offset.y+p.y-lastPoint.y))
        self.lastPoint = p
    }
    override func mouseUp(with event:NSEvent) {
        if lastPoint != nil { NSCursor.openHand.set() }
        lastPoint = nil
    }
}

struct PreviewZoomBar:View {
    @ObservedObject var zoom:PreviewZoom
    var body:some View {
        HStack(spacing:4) {
            Button { zoom.set(zoom.scale/1.25) } label:{
                Image(systemName:"minus").frame(width:28,height:28).contentShape(Rectangle())
            }.keyboardShortcut("-").disabled(zoom.scale <= 1).help("缩小 (⌘−)")
            Slider(value:Binding(get:{ log2(zoom.scale) },set:{ zoom.set(exp2($0)) }),
                   in:0...log2(PreviewZoom.maximum))
                .controlSize(.small).frame(width:86)
                .accessibilityLabel("图片缩放").accessibilityValue(String(format:"%.0f%%",zoom.scale*100))
                .help("拖动缩放，⌘0 恢复适应窗口")
            Button { zoom.set(zoom.scale*1.25) } label:{
                Image(systemName:"plus").frame(width:28,height:28).contentShape(Rectangle())
            }.keyboardShortcut("=").disabled(zoom.scale >= PreviewZoom.maximum).help("放大 (⌘+)")
            Button { zoom.set(1) } label:{
                Text(zoom.scale == 1 ? "适应" : String(format:"%.0f%%",zoom.scale*100))
                    .monospacedDigit().font(.caption).frame(width:40,height:28).contentShape(Rectangle())
            }.keyboardShortcut("0").help("恢复适应窗口 (⌘0)，百分比相对适应窗口的大小")
        }.padding(3).background(Color.surface,in:Capsule())
            .background {
                Button("") { zoom.set(zoom.scale*1.25) }.keyboardShortcut("+",modifiers:[.command,.shift]).opacity(0)
            }
    }
}
