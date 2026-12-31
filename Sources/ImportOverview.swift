import SwiftUI
import ImageIO

extension ImportCategory {
    var title:String {
        switch self {
        case .fresh: return "新素材"
        case .restore: return "恢复已撤回的素材"
        case .fill: return "补全已有素材"
        case .replica: return "另存副本"
        case .manual: return "需要确认"
        case .duplicate: return "重复素材"
        case .blocked: return "暂时无法导入"
        case .removed: return "已标记删除"
        }
    }
}

extension ImportSection {
    var heading:String {
        switch id {
        case .duplicates: return "重复"
        case .deleted: return "已删除"
        case .suggested:
            if rows.allSatisfy({ $0.kind == .restore }) { return "可恢复" }
            return rows.allSatisfy { $0.kind == .fresh } ? "新素材" : "可导入"
        case .optional: return rows.allSatisfy { $0.previouslyDeleted } ? "曾经删除 · 默认跳过" : "需要确认"
        case .completed: return "已完成"
        case .failed: return "未能完成"
        case .pending: return "尚未完成"
        case .skipped: return "已跳过"
        }
    }
}

extension ImportRow {
    var videoConflict:Bool {
        guard !allowed, kind == .review, let anchor, incoming.files.first?.still == true,
              incoming.id == anchor.id, let clip = incoming.files.first(where:{ $0.ext == "MOV" }) else { return false }
        return anchor.files.contains { $0.ext == "MOV" && $0.hash != clip.hash }
    }
    var explanation:String {
        if previouslyDeleted {
            return "相同内容曾经删除。默认跳过，勾选后会重新导入。\n"+detail
        }
        if videoConflict { return "照片相同，附带的实况视频不同。保留图库中的视频，跳过来源中的版本。" }
        if kind == .removed { return "你已在图库中删除这项素材。本次会自动跳过，如需恢复，请前往回收站。" }
        if kind == .restore { return "这项素材曾被撤回。原件仍在原处，恢复到图库无需重新复制。" }
        if kind == .fill && !restores.isEmpty { return "恢复之前撤回的文件，只复制缺少的部分。" }
        if kind == .fill && writes.allSatisfy({ $0.part.ext == "XMP" }) {
            return "只补上缺少的说明文件，已有原片保持不变。"
        }
        if kind == .duplicate && anchor != nil { return "图库里已经有这份素材的全部文件。" }
        return detail
    }
    var gridLabel:String? {
        if previouslyDeleted { return "曾经删除" }
        switch ImportCategory(self) {
        case .fresh: return nil
        case .restore: return "曾撤回"
        case .fill where !restores.isEmpty: return "恢复并补全"
        case .fill: return writes.allSatisfy { $0.part.ext == "XMP" } ? "补充信息" : "补全文件"
        case .replica: return "另存副本"
        case .manual: return incoming.dateEvidence?.contains("待核对") == true ? "核对日期" : "核对配对"
        case .duplicate: return "重复"
        case .blocked: return videoConflict ? "视频冲突" : "无法导入"
        case .removed: return "已标记删除"
        }
    }
    var mediaSymbol:String? {
        guard let file = incoming.files.first else { return nil }
        if file.still && incoming.files.contains(where:{ $0.ext == "MOV" }) { return "livephoto" }
        return ScannerEngine.movies.contains(file.ext) ? "play.fill" : nil
    }
}

// Decode only posters already staged by this scan or cached locally. Never
// reach back into a source folder when scrolling or opening a larger preview.
private enum ImportPosters {
    static func read(_ paths:[URL],pixels:Int) async -> CGImage? {
        let options:[CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceShouldCacheImmediately:true,
            kCGImageSourceThumbnailMaxPixelSize:pixels
        ]
        for path in paths {
            if Task.isCancelled { return nil }
            if LocalPreview.present(path), let source = CGImageSourceCreateWithURL(path as CFURL,nil),
               let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) { return image }
        }
        return nil
    }
}

struct ImportThumbnail:View {
    let row:ImportRow
    let demo:Bool
    let staged:URL?
    let cache:URL
    var fit = false
    @State private var image:CGImage?
    @State private var missing = false

    private var paths:[URL] {
        let file = row.incoming.files[0]
        let key = file.ext == "XMP" ? row.anchor?.id ?? file.hash : file.hash
        if demo {
            return [Bundle.main.url(forResource:key,withExtension:"jpg",subdirectory:"Samples")].compactMap { $0 }
        }
        return [staged,cache].compactMap { $0.map { LocalPreview.poster(key,in:$0) } }
    }
    var body:some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(decorative:image,scale:1).resizable().interpolation(.high)
                        .aspectRatio(contentMode:fit ? .fit : .fill)
                } else if missing {
                    VStack(spacing:7) {
                        Image(systemName:row.mediaSymbol ?? "doc").font(.title2)
                        Text(row.incoming.files[0].name).font(.caption).lineLimit(1).truncationMode(.middle)
                    }.foregroundStyle(Color.muted).padding(.horizontal,8)
                }
            }.frame(width:geo.size.width,height:geo.size.height)
                .background(fit ? Color.photoMat : Color.surface).clipped()
        }
        .task(id:row.id) {
            missing = false
            let result = await ImportPosters.read(paths,pixels:fit ? 1200 : 480)
            guard !Task.isCancelled else { return }
            image = result
            missing = result == nil
        }
        .onDisappear { image = nil }
        .accessibilityHidden(true)
    }
}

struct ImportTile:View {
    let row:ImportRow
    let selected:Bool
    let editing:Bool
    let demo:Bool
    let staged:URL?
    let cache:URL
    let destination:String?
    let diskIndex:Int?
    let toggle:()->Void
    let inspect:()->Void
    @State private var hover = false
    private var selectable:Bool { editing && row.allowed }
    private var name:String { row.incoming.files[0].name }
    private let shape = RoundedRectangle(cornerRadius:KeptUI.photoRadius,style:.continuous)
    @FocusState private var focused:Bool

    private var size:String {
        if row.kind == .restore { return "无需复制" }
        if row.allowed && !row.writes.isEmpty { return sizeText(row.bytes) }
        return sizeText(row.incoming.files.reduce(0) { $0+$1.size })
    }

    var body:some View {
        VStack(spacing:6) {
            photo
            Button(action:inspect) {
                HStack(spacing:8) {
                    Text(name).font(KeptUI.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(hover ? Color.accentInk : Color.ink)
                    Spacer(minLength:0)
                    Text(size).font(KeptUI.caption).foregroundStyle(Color.muted).monospacedDigit().fixedSize()
                }.contentShape(Rectangle())
            }.help("查看 "+name+" 的详情").accessibilityLabel("查看 "+name+" 的详情，"+size)
        }.buttonStyle(.plain)
            .onHover { hover = $0 }
            .contextMenu { Button("查看详情",action:inspect) }
    }

    private var photo:some View {
        ZStack(alignment:.topTrailing) {
            Button(action:selectable ? toggle : inspect) {
                ImportThumbnail(row:row,demo:demo,staged:staged,cache:cache)
                    .aspectRatio(1.36,contentMode:.fit)
                    .overlay { if editing && !row.allowed { Color.black.opacity(0.18) } }
                    .overlay(alignment:.topLeading) {
                        if let symbol = row.mediaSymbol {
                            Image(systemName:symbol).font(.system(size:13,weight:.semibold))
                                .foregroundStyle(.white).shadow(color:.black,radius:2).padding(10)
                        }
                    }
                    .overlay(alignment:.bottomLeading) {
                        if hover, selected, let destination, let diskIndex {
                            HStack(spacing:5) {
                                Circle().fill(ImportDistribution.color(diskIndex,onPhoto:true)).frame(width:7,height:7)
                                Text(destination).font(.system(size:11,weight:.medium)).foregroundStyle(.white)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            .padding(.vertical,3).padding(.horizontal,7)
                            .background(.black.opacity(0.72),in:Capsule()).padding(.leading,8).padding(.bottom,8)
                            .padding(.trailing,35).allowsHitTesting(false)
                        } else if let label = row.gridLabel {
                            Text(label).font(.system(size:11,weight:.medium)).foregroundStyle(.white)
                                .padding(.vertical,3).padding(.horizontal,7)
                                .background(.black.opacity(0.62),in:Capsule()).padding(8)
                        }
                    }
                    .overlay(alignment:.bottomTrailing) { if selectable { mark.padding(8) } }
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(selectable && selected ? Color.accentInk : .white.opacity(hover ? 0.62 : 0.1),
                                           lineWidth:selectable && selected ? 2 : hover ? 1.5 : 1)
                    }
                    .contentShape(shape)
            }
            .focused($focused)
            .onKeyPress(.space) { inspect(); return .handled }
            .accessibilityLabel(name+"，"+(!row.previouslyDeleted ? ImportCategory(row).title : "曾经删除")+(destination.map { "，"+$0 } ?? ""))
            .accessibilityValue(selectable ? (selected ? "已选中" : "未选中") : "仅查看")
            .accessibilityAddTraits(selectable && selected ? .isSelected : [])
            .accessibilityAction(named:"查看详情") { inspect() }
            .help(name+(destination.map { " · "+$0 } ?? "")+" · "+row.explanation)
            if (hover || focused) && selectable {
                Button(action:inspect) {
                    Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:12,weight:.semibold))
                        .foregroundStyle(.white).frame(width:26,height:26)
                        .background(.black.opacity(0.56),in:Circle()).contentShape(Circle())
                }.padding(6).help("放大并查看详情（空格）").accessibilityLabel("放大并查看详情")
                    .focusable(false)
            }
        }
    }

    private var mark:some View {
        Circle().fill(selected ? Color.accentInk : .black.opacity(0.35))
            .overlay {
                if selected {
                    Image(systemName:"checkmark").font(.system(size:11,weight:.bold)).foregroundStyle(Color.onAccent)
                } else { Circle().strokeBorder(.white,lineWidth:1.5) }
            }.frame(width:21,height:21).shadow(color:.black.opacity(0.36),radius:2,y:1)
    }
}
