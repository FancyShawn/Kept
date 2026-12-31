import SwiftUI

/// The same thumbnail is used in the grid and in the list. No player or
/// original-file request is created by a pointer event.
struct GalleryThumbnail:View {
    let m:Model
    let item:Asset
    let selecting:Bool

    var body:some View {
        let poster = MediaFrame(asset:item,store:m.store,fit:m.section.showWholeImage,revision:m.previewRevision)
        if item.kind == .video && !selecting && !m.previewing && item.deleted == nil && m.settingsPage == nil {
            SkimmableVideo(poster:poster,knownDuration:m.insights.entries[item.id]?.duration)
                .id(item.id+"|"+m.cat.current.id.uuidString+"|"+String(m.previewRevision))
        } else {
            poster
        }
    }
}

private struct SkimmableVideo:View {
    let poster:MediaFrame
    let knownDuration:Double?
    @State private var progress:Double?
    @State private var strip:VideoStrip?
    @State private var unavailable = false

    var body:some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment:.bottomLeading) {
                poster
                if let strip, let progress {
                    Image(decorative:strip.frame(at:progress).image,scale:1)
                        .resizable().aspectRatio(contentMode:poster.fit ? .fit : .fill)
                        .frame(width:size.width,height:size.height).clipped()
                    indicator(strip,progress:progress,size:size)
                } else if unavailable && size.width >= 160 {
                    Text("暂无动态预览").font(.caption).foregroundStyle(.white)
                        .padding(.horizontal,6).padding(.vertical,3)
                        .background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:5)).padding(8)
                }
            }
            .frame(width:size.width,height:size.height)
            .contentShape(Rectangle())
            .background {
                SkimTracking { value in
                    if let value { progress = value } else { reset() }
                }
            }
            .accessibilityHint("在缩略图上左右移动鼠标，静音预览视频")
        }
        // Position changes select frames in memory without restarting the decoder.
        .task(id:progress != nil) {
            guard progress != nil else { return }
            do { try await Task.sleep(for:.milliseconds(65)) } catch { return }
            let result = await VideoStrip.read(poster.asset,cache:poster.store.cache,knownDuration:knownDuration)
            guard !Task.isCancelled, progress != nil else { return }
            strip = result
            unavailable = result == nil
        }
        .onDisappear { reset() }
    }
    private func reset() {
        progress = nil
        strip = nil
        unavailable = false
    }

    private func indicator(_ strip:VideoStrip,progress:Double,size:CGSize) -> some View {
        let compact = size.width < 112
        let inset:CGFloat = compact ? 5 : 10
        let width = max(1,size.width-inset*2)
        let x = width*progress
        return VStack(alignment:.leading,spacing:5) {
            if !compact {
                Text(strip.label(at:progress))
                    .font(.system(size:11,weight:.semibold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.white)
                    .shadow(color:.black,radius:2,y:1)
            }
            ZStack(alignment:.leading) {
                Capsule().fill(.white.opacity(0.4)).frame(width:width,height:3)
                Capsule().fill(.white).frame(width:x,height:3)
                Circle().fill(.white).frame(width:7,height:7).offset(x:x-3.5)
            }.shadow(color:.black.opacity(0.42),radius:1)
        }
        .padding(.horizontal,inset).padding(.bottom,inset).padding(.top,compact ? 5 : 18)
        .frame(width:size.width,alignment:.leading)
        .background(LinearGradient(colors:[.clear,.black.opacity(0.66)],startPoint:.top,endPoint:.bottom))
        .allowsHitTesting(false)
    }
}

// Listen for movement in the clipped portion of the thumbnail only.
// Leave every click and drag, including the favorite button, to the tile.
private struct SkimTracking:NSViewRepresentable {
    let update:(Double?) -> Void
    func makeNSView(context:Context) -> VideoTrackingView {
        let view = VideoTrackingView()
        view.update = update
        return view
    }
    func updateNSView(_ view:VideoTrackingView,context:Context) { view.update = update }
}

final class VideoTrackingView:NSView {
    var update:((Double?) -> Void)?
    override init(frame frameRect:NSRect) {
        super.init(frame:frameRect)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInKeyWindow,.mouseEnteredAndExited,.mouseMoved],
                                       owner:self,userInfo:nil))
    }
    required init?(coder:NSCoder) { return nil }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override func mouseEntered(with event:NSEvent) { mouseMoved(with:event) }
    override func mouseExited(with event:NSEvent) { update?(nil) }
    override func mouseMoved(with event:NSEvent) {
        let point = convert(event.locationInWindow,from:nil)
        guard bounds.width > 0, visibleRect.contains(point) else { update?(nil); return }
        update?((point.x-bounds.minX)/bounds.width)
    }
}
