import SwiftUI

extension ImportCategory {
    var title:String {
        switch self {
        case .fresh: return "新素材"
        case .fill: return "补全已有素材"
        case .replica: return "另存副本"
        case .manual: return "需要确认"
        case .duplicate: return "重复素材"
        case .blocked: return "暂时无法导入"
        case .removed: return "已标记删除"
        }
    }
    var symbol:String {
        switch self {
        case .fresh: return "plus"
        case .fill: return "doc.badge.plus"
        case .replica: return "externaldrive"
        case .manual: return "questionmark.circle"
        case .duplicate: return "square.on.square"
        case .blocked: return "exclamationmark.triangle"
        case .removed: return "trash"
        }
    }
    var tint:Color {
        switch self {
        case .fresh: return .accentInk
        case .fill: return Color(red:0.39,green:0.76,blue:1)
        case .replica: return Color(red:0.74,green:0.68,blue:1)
        case .blocked, .manual: return .warn
        case .duplicate, .removed: return Color(white:0.73)
        }
    }
}

extension ImportStage {
    var heading:String {
        switch self {
        case .included: return "本次处理"
        case .completed: return "已完成"
        case .failed: return "未能完成"
        case .pending: return "尚未完成"
        case .skipped: return "本次跳过"
        }
    }
}

extension ImportGroup {
    var editable:Bool { (stage == .included || stage == .skipped) && rows.first?.allowed == true }
    var videoConflict:Bool {
        category == .blocked && rows.allSatisfy { row in
            guard let anchor = row.anchor,
                  let video = row.incoming.files.first(where:{ $0.ext == "MOV" }) else { return false }
            return row.incoming.files.first?.still == true && row.incoming.id == anchor.id &&
                anchor.files.contains { $0.ext == "MOV" && $0.hash != video.hash }
        }
    }
    private var informationOnly:Bool {
        category == .fill && rows.allSatisfy { $0.writes.allSatisfy { $0.part.ext == "XMP" } }
    }
    var headline:String {
        let n = rows.count
        if stage == .failed || stage == .pending { return "\(titleForDetail) · \(n) 项" }
        switch category {
        case .fresh:
            let prefix = stage == .skipped ? "未选" : "新增"
            if rows.allSatisfy({ $0.incoming.files.first?.still == true }) { return "\(prefix) \(n) 张照片" }
            if rows.allSatisfy({ $0.incoming.files.first.map { ScannerEngine.movies.contains($0.ext) } == true }) {
                return "\(prefix) \(n) 个视频"
            }
            return "\(prefix) \(n) 项素材"
        case .fill:
            if stage == .skipped { return "\(n) 项可补全" }
            return informationOnly ? "给 \(n) 项已有素材补充信息" : "补全 \(n) 项已有素材"
        case .replica: return stage == .skipped ? "\(n) 项在其他位置已有" : "另存 \(n) 份副本"
        case .manual: return stage == .skipped ? "\(n) 项需要确认" : "手动确认 \(n) 项"
        case .duplicate: return "\(n) 项重复"
        case .blocked: return videoConflict ? "\(n) 张实况照片有冲突" : "\(n) 项暂时无法导入"
        case .removed: return "\(n) 项已标记删除"
        }
    }
    var titleForDetail:String { videoConflict ? "实况照片的视频版本冲突" : category.title }

    func explanation(project:MediaProject?) -> String {
        if stage == .failed { return "打开查看失败原因。重试前请核对已写入的文件。" }
        if stage == .pending { return "导入中途停止，请重新扫描后核对。" }
        switch category {
        case .fresh:
            if stage == .skipped { return "这次不添加，可重新选择。" }
            if let project { return "归入项目「"+project.name+"」。" }
            if let path = rows.first?.writes.first?.relative,
               let year = path.components(separatedBy:"年度/").dropFirst().first?.prefix(4),
               year.count == 4, Int(year) != nil,
               rows.allSatisfy({ $0.writes.first?.relative.contains("年度/\(year)/") == true }) {
                return "归入 \(year) 年相册。"
            }
            return "按拍摄年份归档，已有项目归属的素材跟随项目。"
        case .fill:
            if stage == .skipped { return "这次不补文件，已有素材保持原样。" }
            if informationOnly { return "只补上缺少的说明文件（XMP），图库数量不变。" }
            let parts = Set(rows.lazy.flatMap { $0.writes.map(\.part.ext) })
            if parts == ["MOV"] { return "给已有照片补上实况视频，不再添加一张照片。" }
            if parts.allSatisfy({ ScannerEngine.images.contains($0) }) { return "为已有实况视频补上静态照片。" }
            return "只补缺少的文件，保留已有原件。"
        case .replica: return "其他位置记录过相同原片，需要多存一份时再选。"
        case .manual: return stage == .skipped ? "请逐项确认拍摄日期或文件是否配对，暂时跳过。" : "请确认已核对日期和文件配对。"
        case .duplicate:
            if rows.allSatisfy({ $0.anchor != nil }) { return "图库已有相同内容，不再复制。" }
            return "图库或本批中已有相同内容，不再复制。"
        case .removed: return "保留原来的删除标记，避免重新导入。"
        case .blocked:
            if videoConflict { return "附带的视频版本不同，保留图库里的视频。" }
            return rows.count == 1 ? rows[0].detail : "文件存在冲突或信息不完整，点开查看原因。"
        }
    }
}

struct ImportThumbnail:View {
    let row:ImportRow
    let demo:Bool
    let staged:URL?
    let cache:URL
    private var image:NSImage? {
        let file = row.incoming.files[0]
        let key = file.ext == "XMP" ? row.anchor?.id ?? file.hash : file.hash
        if demo {
            return Bundle.main.url(forResource:key,withExtension:"jpg",subdirectory:"Samples")
                .flatMap { NSImage(contentsOf:$0) }
        }
        if let staged, let image = NSImage(contentsOf:LocalPreview.poster(key,in:staged)) { return image }
        return NSImage(contentsOf:LocalPreview.poster(key,in:cache))
    }
    var body:some View {
        GeometryReader { geo in
            if let image {
                Image(nsImage:image).resizable().scaledToFill()
                    .frame(width:geo.size.width,height:geo.size.height).clipped()
            } else {
                Image(systemName:"doc").foregroundStyle(Color.muted)
                    .frame(width:geo.size.width,height:geo.size.height).background(Color.surface)
            }
        }.clipShape(RoundedRectangle(cornerRadius:7)).accessibilityHidden(true)
    }
}

struct ImportOverviewRow:View {
    let group:ImportGroup
    let project:MediaProject?
    let demo:Bool
    let staged:URL?
    let cache:URL
    let canSelect:Bool
    let open:(ImportRow)->Void
    @State private var hover = false
    var body:some View {
        let color = group.category.tint
        let editable = canSelect && group.editable
        HStack(spacing:14) {
            Button { open(group.rows[0]) } label: {
                HStack(spacing:15) {
                    Image(systemName:group.category.symbol)
                        .font(.system(size:19,weight:.medium)).foregroundStyle(color)
                        .frame(width:40,height:40)
                        .background(color.opacity(0.105),in:RoundedRectangle(cornerRadius:11))
                    VStack(alignment:.leading,spacing:6) {
                        Text(group.headline).font(.system(size:15,weight:.semibold))
                        Text(group.explanation(project:project)).font(.system(size:12.5))
                            .foregroundStyle(Color(white:0.7)).lineLimit(2)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(maxHeight:.infinity).contentShape(Rectangle())
            }
            HStack(spacing:6) {
                ForEach(group.rows.prefix(4)) { row in
                    Button { open(row) } label: {
                        ImportThumbnail(row:row,demo:demo,staged:staged,cache:cache).frame(width:75,height:54)
                            .overlay {
                                if group.rows.count > 4 && row.id == group.rows[3].id {
                                    RoundedRectangle(cornerRadius:7).fill(.black.opacity(0.62))
                                    Text("+\(group.rows.count - 4)").font(.system(size:14,weight:.semibold))
                                }
                            }
                    }.help(row.incoming.files[0].name).accessibilityLabel("查看 "+row.incoming.files[0].name)
                }
            }
            Button { open(group.rows[0]) } label: {
                HStack(spacing:6) {
                    Text(editable ? "调整" : "查看")
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))
                }.font(.system(size:12,weight:.medium))
                    .foregroundStyle(hover || editable ? Color.accentInk : Color.muted)
                    .frame(width:56,height:54,alignment:.trailing).contentShape(Rectangle())
            }.accessibilityLabel((editable ? "调整" : "查看")+group.headline)
        }.buttonStyle(.plain).padding(.horizontal,18).frame(height:84)
            .background(hover ? Color.white.opacity(0.032) : Color.clear)
            .onHover { hover = $0 }
    }
}
