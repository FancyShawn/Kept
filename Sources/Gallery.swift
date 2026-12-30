import SwiftUI
import AppKit

extension Color {
    static let accentInk = Color(red:0.38,green:0.88,blue:0.75)
    static let plane = Color(red:0.073,green:0.082,blue:0.096)
    static let shelf = Color(red:0.101,green:0.113,blue:0.13)
    static let surface = Color.white.opacity(0.065)
    static let edge = Color.white.opacity(0.09)
    static let muted = Color(white:0.63)
    static let warn = Color(red:0.99,green:0.72,blue:0.37)
}
extension Coverage {
    var color: Color {
        switch self {
        case .listed: return .cyan
        case .full: return .accentInk
        case .partial: return .warn
        case .absent: return .white.opacity(0.28)
        case .unknown: return Color(red:0.66,green:0.74,blue:0.96)
        }
    }
    var label: String {
        switch self {
        case .listed: return "清单匹配，未校验原片"
        case .full: return "上次校验完整"
        case .partial: return "缺少组件"
        case .absent: return "上次校验未找到"
        case .unknown: return "尚未核实"
        }
    }
}
struct ActionStyle: ButtonStyle {
    var primary = false
    var danger = false
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.medium))
            .foregroundStyle(primary ? Color.plane : (danger ? Color(red:1,green:0.52,blue:0.51) : .white.opacity(0.9)))
            .padding(.horizontal,13).frame(height:34)
            .background(primary ? Color.accentInk : Color.surface,in:RoundedRectangle(cornerRadius:9))
            .opacity(configuration.isPressed ? 0.55 : 1)
            .contentShape(Rectangle())
    }
}
struct SidebarRow: View {
    var icon:String
    var title:String
    var selected:Bool
    var extra:String = ""
    var action:() -> Void
    @State var hover = false
    var body:some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:icon).font(.system(size:14,weight:.medium)).frame(width:18)
                Text(title).font(.system(size:13,weight:selected ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength:3)
                Text(extra).font(.system(size:12)).monospacedDigit().opacity(selected ? 1:0.66)
            }
            .foregroundStyle(selected ? Color.accentInk : Color.white.opacity(0.84))
            .padding(.horizontal,12).frame(height:35)
            .background(selected ? Color.accentInk.opacity(0.13) : (hover ? Color.surface : Color.clear),in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
        }.onHover { hover = $0 }
    }
}
struct Sidebar: View {
    @ObservedObject var m:Model
    @Binding var choosingLibrary:Bool
    private static let mark = Bundle.main.url(forResource:"KeptMark",withExtension:"png").flatMap { NSImage(contentsOf:$0) }
    func route(_ x:SectionID) -> some View {
        let selected = !m.organizing && !m.managing && m.section == x && m.groupFilter == nil
            && m.projectID == nil && (x != .all || m.year == 0)
        return SidebarRow(icon:x.icon,title:x.rawValue,selected:selected,
                   extra:String(m.all.filter { m.matches($0,x) }.count)) { m.go(x) }
    }
    var checks:some View {
        let pages:[SectionID] = [.needs,.issues,.release]
        let selected = !m.managing && !m.organizing && m.groupFilter == nil && pages.contains(m.section)
        return Menu {
            ForEach(pages,id:\.self) { page in
                Button { m.go(page) } label:{
                    Label("\(page.rawValue)  ·  \(m.all.filter { m.matches($0,page) }.count)",systemImage:page.icon)
                }
            }
        } label:{
            HStack(spacing:10) {
                Image(systemName:selected ? m.section.icon : "checklist").frame(width:18)
                Text(selected ? m.section.rawValue : "智能检查")
                Spacer()
                Image(systemName:"chevron.up.chevron.down").font(.caption)
            }.padding(.horizontal,12).frame(height:35)
                .foregroundStyle(selected ? Color.accentInk : .white.opacity(0.84))
                .background(selected ? Color.accentInk.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:8))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:5) {
                if let mark = Self.mark {
                    Image(nsImage:mark).renderingMode(.original).resizable().interpolation(.high)
                        .scaledToFit().frame(width:27,height:27).accessibilityHidden(true)
                }
                HStack(alignment:.firstTextBaseline,spacing:5) {
                    Text("在册").font(.system(size:18,weight:.semibold)).tracking(0.5)
                    Text("Kept").font(.system(size:13,weight:.medium)).foregroundStyle(Color.muted)
                }.fixedSize().accessibilityElement(children:.combine)
                Spacer(minLength:0)
                Menu {
                    Button("演示图库") { m.perform { try m.openLibrary(true) } }
                    Button("个人图库") { m.perform { try m.openLibrary(false) } }
                } label: {
                    Text(m.demo ? "演示库" : "个人库").font(.system(size:11))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(m.busy)
            }.padding(.horizontal,10).padding(.top,46).padding(.bottom,9)
            Button { choosingLibrary.toggle() } label:{
                HStack(spacing:8) {
                    Image(systemName:m.cat.current.kind.symbol).font(.system(size:15))
                        .foregroundStyle(Color.accentInk).frame(width:18)
                    Text(m.cat.current.name).font(.system(size:16,weight:.semibold)).lineLimit(1)
                    Image(systemName:"chevron.down").font(.system(size:11,weight:.medium))
                        .foregroundStyle(Color.muted)
                }.padding(.horizontal,10).frame(height:36)
                    .background(choosingLibrary ? Color.surface : Color.clear,in:RoundedRectangle(cornerRadius:10))
                    .contentShape(Rectangle())
            }
            .buttonStyle(LibraryButtonStyle())
            .anchorPreference(key:LibraryButtonBounds.self,value:.bounds) { $0 }
            .accessibilityLabel("切换资产库，"+m.cat.current.name)
            .help("切换资产库 · "+m.cat.current.name)
            .padding(.top,1).padding(.bottom,4).disabled(m.busy)
            if m.cat.isMainLibrary {
                ScrollView {
                    VStack(alignment:.leading,spacing:2) {
                        route(.all)
                        route(.favorites)
                        route(.trash)
                        ProjectNavigation(m:m).id(m.cat.current.id)
                    }
                }.scrollIndicators(.hidden)
                Divider().padding(.vertical,10)
                checks
                SidebarRow(icon:"internaldrive",title:"备份与空间",selected:false) { m.panel = .years }
                SidebarRow(icon:"server.rack",title:"存储管理",selected:!m.organizing && m.managing) {
                    m.organizing = false
                    m.managing = true
                }
                SidebarRow(icon:"clock.arrow.circlepath",title:"管理数据备份",selected:false) { m.panel = .backups }
                    .padding(.bottom,14)
            } else {
                Spacer()
            }
        }.padding(.horizontal,13).frame(width:202).background(Color.shelf)
    }
}

private let pictures = NSCache<NSString,NSImage>()
struct MediaFrame: View {
    let asset:Asset
    let store:Storage
    var fit = false
    var revision = 0
    @State private var loaded:NSImage?
    var body:some View {
        GeometryReader { geo in
            ZStack {
                Color.surface
                if let loaded {
                    Image(nsImage:loaded).resizable().aspectRatio(contentMode:fit ? .fit : .fill)
                        .frame(width:geo.size.width,height:geo.size.height)
                } else {
                    Image(systemName:asset.kind == .video ? "film" : "photo").font(.largeTitle).foregroundStyle(Color.muted)
                }
            }.frame(width:geo.size.width,height:geo.size.height).clipped()
        }.task(id:asset.id+String(revision)) {
            let key = asset.id as NSString
            if let pic = pictures.object(forKey:key) { loaded = pic; return }
            loaded = nil
            let url = asset.sample ? Bundle.main.url(forResource:asset.id,withExtension:"jpg",subdirectory:"Samples") :
                store.cache.appendingPathComponent(asset.id+".jpg")
            if let url, let pic = NSImage(contentsOf:url) {
                pictures.countLimit = 85
                pictures.setObject(pic,forKey:key)
                loaded = pic
            }
        }
    }
}
struct Dots:View {
    let item:Asset
    var body:some View {
        HStack(spacing:4) {
            ForEach(item.groups.prefix(7)) { group in
                Circle().fill(item.status(group.id).color).frame(width:6,height:6)
            }
            if item.groups.count > 7 { Text("+\(item.groups.count-7)").font(.caption2) }
        }.padding(.horizontal,7).padding(.vertical,6)
            .background(.black.opacity(0.63),in:Capsule())
            .help(item.groups.map { $0.name + " · " + item.status($0.id).label }.joined(separator:"   "))
    }
}
struct Tile:View {
    @ObservedObject var m:Model
    let item:Asset
    let selected:Bool
    let layout:GalleryDensity
    @State var hover = false
    var body:some View {
        VStack(spacing:7) {
            ZStack {
                Color.clear.aspectRatio(1.48,contentMode:.fit)
                    .overlay { MediaFrame(asset:item,store:m.store,revision:m.previewRevision) }
                VStack {
                    HStack(alignment:.top,spacing:3) {
                        if item.locations.isEmpty {
                            if layout.compact {
                                Image(systemName:"clock").help("历史记录")
                            } else {
                                Text("历史记录").font(.caption2).padding(5).background(.black.opacity(0.6),in:RoundedRectangle(cornerRadius:4))
                            }
                        } else if item.kind != .photo {
                            HStack(spacing:4) {
                                Image(systemName:item.kind == .live ? "livephoto" : "play.fill")
                                if !layout.compact { Text(item.kind == .live ? "LIVE" : "视频") }
                            }.font(.system(size:10,weight:.semibold)).padding(.horizontal,6).padding(.vertical,4)
                                .background(.black.opacity(0.46),in:RoundedRectangle(cornerRadius:5))
                        }
                        Spacer()
                        if item.favorite || hover {
                            Button { m.toggleStar(item) } label:{
                                Image(systemName:item.favorite ? "heart.fill" : "heart")
                                    .foregroundStyle(item.favorite ? Color(red:1,green:0.42,blue:0.45) : .white)
                                    .shadow(radius:3).font(.system(size:15))
                            }
                        }
                    }
                    Spacer()
                    if !layout.small { HStack { Spacer(); Dots(item:item) } }
                }.padding(layout.compact ? 5 : 9)
            }.clipShape(RoundedRectangle(cornerRadius:10))
                .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(selected ? Color.accentInk : .white.opacity(hover ? 0.55 : 0.09),lineWidth:selected ? 2.5 : 1) }
            if !layout.compact {
                HStack {
                    Text(item.stem).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(selected ? Color.accentInk : Color.white.opacity(0.9))
                    Spacer(minLength:4)
                    if !layout.small { Text(sizeText(item.bytes)).font(.system(size:11)).foregroundStyle(Color.muted) }
                }.padding(.horizontal,2)
            }
        }.onHover { hover = $0 }
    }
}
private struct GalleryScope:Hashable {
    let workspace:UUID
    let library:UUID
    let page:SectionID
    let project:UUID?
    let group:GroupID?
    let gap:BackupGap?
    let year:Int
    let kind:Kind
    let source:String?
    let query:String

    @MainActor init(_ m:Model) {
        workspace = m.cat.workspaceID
        library = m.cat.current.id
        page = m.section
        project = m.projectID
        group = m.groupFilter?.id
        gap = m.groupFilter?.gap
        year = m.year
        kind = m.kind
        source = m.sourceID
        query = m.search
    }
}

struct Gallery:View {
    @ObservedObject var m:Model
    @FocusState var focused:Bool
    @State private var creatingFor:ProjectSelection?
    @State private var batch = Set<String>()
    @AppStorage("galleryColumns") private var columns = 0
    @State private var galleryWidth:CGFloat = 720
    @State private var viewport = GalleryViewport()
    @State private var zoomAnchor:String?
    @State private var pinchStart:Int?
    private var layout:GalleryDensity { GalleryDensity(width:galleryWidth,preferred:columns) }
    private func zoom(_ count:Int) {
        let next = max(0,min(layout.maximum,count))
        guard next != columns else { return }
        viewport.surface?.stop()
        zoomAnchor = viewport.anchor(m.selected)
        columns = next
    }
    private var title:String {
        if m.section == .all && m.groupFilter == nil && m.projectID == nil && m.year != 0 {
            return captureYearTitle(m.year)
        }
        return m.heading
    }
    var body:some View {
        let scope = GalleryScope(m)
        let shown = m.visible
        let active = shown.first(where:{ $0.id == m.selected })?.id ?? shown.first?.id
        let selection = ProjectSelection(batch.isEmpty ? [] : shown.filter { batch.contains($0.id) && $0.deleted == nil })
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Text(title).font(.system(size:24,weight:.bold)).lineLimit(1).minimumScaleFactor(0.72).help(title)
                Text("\(shown.count)").foregroundStyle(Color.muted).font(.system(size:15,weight:.medium))
                Spacer(minLength:0)
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass")
                    TextField("搜索文件名、日期",text:$m.search).textFieldStyle(.plain).focused($focused)
                    if m.search.isEmpty {
                        Text("⌘F").font(.system(size:11))
                    } else { Button { m.search = "" } label:{ Image(systemName:"xmark.circle.fill") } }
                }.foregroundStyle(Color.muted).padding(.horizontal,11).frame(minWidth:100,idealWidth:165,maxWidth:186).frame(height:34)
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:9))
                    .overlay { Button("") { focused = true }.keyboardShortcut("f").opacity(0) }
                Button { m.importing = true } label: { Label("导入",systemImage:"square.and.arrow.down") }
                    .help("去重并复制到 Mac 或移动硬盘")
                    .buttonStyle(ActionStyle(primary:true)).fixedSize().disabled(m.busy)
            }.padding(.top,34).padding(.bottom,20)
            if let project = m.activeProject {
                ProjectHeader(m:m,project:project).padding(.bottom,14)
            }
            HStack(spacing:4) {
                ForEach(Kind.allCases,id:\.self) { k in
                    Button { m.kind = k; m.selected = nil } label: {
                        Text(k.rawValue).font(.system(size:13,weight:.medium))
                            .foregroundStyle(m.kind == k ? Color.accentInk : Color.muted)
                            .padding(.horizontal,13).frame(height:29)
                            .background(m.kind == k ? Color.accentInk.opacity(0.12) : Color.clear,in:Capsule())
                            .contentShape(Rectangle())
                    }
                }
                Spacer()
                if !m.cat.sources.isEmpty {
                    LocationFilter(m:m)
                    Spacer().frame(width:9)
                }
                CaptureYearFilter(m:m)
                Divider().frame(height:15).padding(.horizontal,10)
                ForEach([true,false],id:\.self) { grid in
                    Button { m.grid = grid } label: {
                        Image(systemName:grid ? "square.grid.2x2.fill":"list.bullet")
                            .font(.system(size:15)).frame(width:26,height:28)
                            .foregroundStyle(m.grid == grid ? Color.accentInk : Color.muted)
                    }.help(grid ? "网格视图" : "列表视图")
                }
            }.padding(.bottom,13)
            Divider()
            if let filter = m.groupFilter {
                HStack {
                    switch filter.gap {
                    case .missing: Text("上次完整校验未找到副本或组件不全")
                    case .listed: Text("清单中的文件名和大小一致，尚未校验文件内容")
                    case .unknown: Text("未盘点、清单未匹配或组件信息冲突，尚不能确认")
                    }
                    Spacer()
                    Button("返回存储管理") { m.managing = true }.foregroundStyle(Color.accentInk)
                }.font(.caption).padding(.top,10)
            }
            if let src = m.source {
                HStack {
                    Text(src.inventory != nil || src.latestManual != nil ? "按历史索引和清单匹配筛选，未确认的文件不计入。" : "正在按上次记录的位置筛选")
                        .foregroundStyle(Color.muted)
                    Spacer()
                    Button("清除位置筛选") { m.sourceID = nil; m.selected = nil }.foregroundStyle(Color.accentInk)
                }.font(.caption).padding(.top,10)
            }
            if m.section == .trash || m.section == .release || m.section == .issues {
                Text(hint).font(.caption).foregroundStyle(Color.muted).padding(.top,10)
            }
            if shown.isEmpty, let project = m.activeProject {
                EmptyProjectView(m:m,project:project)
            } else if shown.isEmpty {
                VStack(spacing:14) {
                    Image(systemName:m.all.isEmpty ? "photo.stack" : "rectangle.and.text.magnifyingglass").font(.system(size:38))
                    Text(m.all.isEmpty ? "导入照片和视频，建立个人图库" : "没有符合条件的素材")
                    if m.all.isEmpty {
                        Text(m.demo ? "可先用示例素材体验导入。" : "选择来源后，在册会检查重复项，按拍摄年份归档。")
                            .font(.callout)
                        Button { m.importing = true } label: { Label("导入",systemImage:"square.and.arrow.down") }
                            .buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
                    } else {
                        Button("查看全部素材") { m.go(.all) }.buttonStyle(ActionStyle()).disabled(m.busy)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).foregroundStyle(Color.muted)
            } else {
                browser(shown,active:active,selection:selection)
            }
            Divider()
            HStack(spacing:6) {
                if m.busy {
                    ProgressView().controlSize(.small)
                    Text(m.progress)
                    Spacer()
                    Button("取消") { m.job?.cancel() }.foregroundStyle(Color.accentInk)
                } else if !selection.ids.isEmpty {
                    Text("已选 \(selection.ids.count) 项").foregroundStyle(Color.accentInk)
                    Spacer()
                    BatchProjectMenus(m:m,selection:selection) { creatingFor = selection }
                        .menuStyle(.borderlessButton).fixedSize().font(.system(size:12))
                    Button("取消选择") {
                        viewport.surface?.stop()
                        batch.removeAll()
                    }
                        .keyboardShortcut(.cancelAction).padding(.leading,10)
                } else {
                    Image(systemName:m.demo ? "square.on.square" : "photo.stack")
                    Text(m.demo ? "演示数据" : "素材合计")
                    Text("·  "+sizeText(shown.reduce(0){ $0+$1.bytes }))
                    Spacer()
                    if !shown.isEmpty && m.section != .trash {
                        Text("拖动框选").help("从空白处拖动框选，⇧ 追加，⌘ 切换。可将选中的素材拖到左侧项目。")
                        Spacer()
                    }
                    Button { m.panel = .cache } label:{
                        Label("离线预览",systemImage:"internaldrive")
                    }.foregroundStyle(Color.accentInk).help("查看本机缩略图和动态预览占用，按需补齐")

                }
                if m.grid && !shown.isEmpty {
                    Divider().frame(height:14).padding(.horizontal,3)
                    GalleryZoomBar(layout:layout,set:zoom)
                }
            }.font(.system(size:11)).foregroundStyle(Color.muted).frame(height:37)
        }.padding(.horizontal,24).background(Color.plane)
            .onChange(of:scope) { _,_ in batch.removeAll() }
            .onChange(of:m.cat.current.revision) { _,_ in batch.removeAll() }
            .sheet(item:$creatingFor) { selection in
                ProjectEditor(m:m,adding:selection.ids)
            }
    }

    private func browser(_ shown:[Asset],active:String?,selection:ProjectSelection) -> some View {
        let grouped = Dictionary(grouping:shown,by:\.day)
        let days = grouped.keys.sorted { lhs,rhs in
            if (Int(lhs.prefix(4)) == nil) != (Int(rhs.prefix(4)) == nil) { return Int(lhs.prefix(4)) != nil }
            return lhs > rhs
        }
        let compact = m.grid && layout.compact
        let tracks = Array(repeating:GridItem(.flexible(),spacing:layout.gap),count:m.grid ? layout.columns : 1)
        return GeometryReader { size in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(days,id:\.self) { day in
                            let list = grouped[day] ?? []
                            HStack(spacing:9) {
                                Text(chineseDate(day)).font(.system(size:compact ? 13 : 16,weight:.semibold))
                                if let place = list.first?.place, !place.isEmpty {
                                    Text("·  "+place).font(.system(size:13)).foregroundStyle(Color.muted)
                                }
                                Spacer()
                                Text("\(list.count) 项").font(.caption).foregroundStyle(Color.muted)
                            }.lineLimit(1).padding(.top,compact ? 12 : 21).padding(.bottom,compact ? 8 : 13)
                            LazyVGrid(columns:tracks,spacing:m.grid ? (compact ? 7 : 18) : 5) {
                                ForEach(list) { a in
                                    item(a,active:active,selection:selection)
                                }
                            }
                        }
                    }.padding(.bottom,24).padding(.horizontal,12)
                        .frame(minHeight:size.size.height,alignment:.topLeading)
                        .overlayPreferenceValue(GalleryBounds.self) { bounds in
                            if !m.busy && m.section != .trash {
                                GeometryReader { proxy in
                                    GalleryMarquee(viewport:viewport,cells:bounds.mapValues { proxy[$0] },
                                                   selected:active == m.selected ? active : nil,batch:batch) { ids,finished in
                                        focused = false
                                        batch = ids
                                        if finished && !ids.isEmpty {
                                            m.selected = shown.first(where:{ ids.contains($0.id) })?.id
                                        }
                                    }.id(m.grid)
                                }
                            }
                        }
                }.scrollIndicators(.hidden).padding(.horizontal,-12).id(GalleryScope(m))
                    .onChange(of:size.size.width,initial:true) { _,width in galleryWidth = width }
                    .onChange(of:columns) { _,_ in
                        if let zoomAnchor { reader.scrollTo(zoomAnchor,anchor:.top) }
                    }
                    .simultaneousGesture(MagnifyGesture().onChanged { value in
                        guard m.grid else { return }
                        let first = pinchStart ?? layout.columns
                        pinchStart = first
                        zoom(max(1,Int((CGFloat(first)/max(value.magnification,0.1)).rounded())))
                    }.onEnded { _ in pinchStart = nil })
            }
        }
    }

    @ViewBuilder private func item(_ a:Asset,active:String?,selection:ProjectSelection) -> some View {
        let checked = selection.ids.contains(a.id)
        let selected = selection.ids.isEmpty ? a.id == active : checked
        let cell = Group {
            if m.grid { Tile(m:m,item:a,selected:selected,layout:layout) }
            else { line(a,selected) }
        }.contentShape(Rectangle())
            .overlay(alignment:.bottomLeading) {
                if checked {
                    Image(systemName:"checkmark.circle.fill").font(.system(size:17,weight:.medium))
                        .foregroundStyle(Color.accentInk,Color.plane)
                        .padding(.leading,5).padding(.bottom,m.grid && !layout.compact ? 29 : 5).allowsHitTesting(false)
                }
            }
            .anchorPreference(key:GalleryBounds.self,value:.bounds) { [a.id:$0] }
            .onTapGesture(count:2) {
                if !NSEvent.modifierFlags.contains(.command) { preview(a) }
            }
            .simultaneousGesture(TapGesture().onEnded { select(a,active:active) })
            .contextMenu {
                if checked {
                    Text("已选 \(selection.ids.count) 项")
                    BatchProjectMenus(m:m,selection:selection) { creatingFor = selection }
                } else {
                    Button("预览") { preview(a) }
                    Button(a.favorite ? "取消收藏" : "加入收藏") { m.toggleStar(a) }
                    if a.deleted == nil {
                        ProjectActions(m:m,a:a) { creatingFor = ProjectSelection([a]) }
                    }
                    Divider()
                    Button(a.deleted == nil ? "标记全局删除" : "恢复素材") { m.mark(a) }
                }
            }
        if a.deleted == nil && !m.busy {
            cell.draggable(ProjectDrag(m:m,ids:checked ? selection.ids : [a.id])) {
                Label(checked ? "\(selection.ids.count) 项素材" : a.name,systemImage:"photo.stack")
                    .lineLimit(1).padding(10).frame(maxWidth:210)
                    .background(Color.shelf,in:RoundedRectangle(cornerRadius:8))
            }
        } else {
            cell
        }
    }
    private func select(_ asset:Asset,active:String?) {
        focused = false
        guard NSEvent.modifierFlags.contains(.command), asset.deleted == nil, !m.busy else {
            batch.removeAll()
            m.selected = asset.id
            return
        }
        if batch.isEmpty, let active, active == m.selected { batch.insert(active) }
        if batch.remove(asset.id) == nil {
            batch.insert(asset.id)
            m.selected = asset.id
        } else {
            m.selected = batch.first
        }
    }
    private func preview(_ asset:Asset) {
        batch.removeAll()
        m.selected = asset.id
        m.panel = .preview
    }
    var hint:String {
        switch m.section {
        case .trash: return "删除标记会跟随素材，所有原件均保留。"
        case .issues: return "请核对拍摄日期、缺失组件、冲突版本或仅凭同名配对的实况照片。"
        default: return m.cat.windowSummary
        }
    }
    func line(_ a:Asset,_ selected:Bool) -> some View {
        HStack(spacing:12) {
            MediaFrame(asset:a,store:m.store,revision:m.previewRevision).frame(width:68,height:44).clipShape(RoundedRectangle(cornerRadius:5))
            Text(a.name).lineLimit(1)
            Spacer()
            Text(sizeText(a.bytes)).foregroundStyle(Color.muted)
            Dots(item:a)
        }.padding(7).background(selected ? Color.accentInk.opacity(0.1) : Color.surface,in:RoundedRectangle(cornerRadius:8))
    }
}
func chineseDate(_ day:String) -> String {
    let parts = day.split(separator:"-").compactMap{ Int($0) }
    if parts.count == 3 { return "\(parts[0]) 年 \(parts[1]) 月 \(parts[2]) 日" }
    return parts.count == 1 ? day+" 年" : day
}

struct LocationFilter:View {
    @ObservedObject var m:Model
    var body:some View {
        Menu {
            Picker("位置",selection:$m.sourceID) {
                Text("全部位置").tag(nil as String?)
                ForEach(m.cat.sources) { source in
                    Label(source.name,systemImage:source.symbol).tag(Optional(source.id))
                }
            }.pickerStyle(.inline).labelsHidden()
        } label:{
            HStack(spacing:5) {
                Text(m.source?.name ?? "全部位置").lineLimit(1).truncationMode(.middle)
                Image(systemName:"chevron.down").font(.caption2)
            }.foregroundStyle(m.sourceID == nil ? Color.primary : Color.accentInk)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(maxWidth:94)
            .onChange(of:m.sourceID) { _,_ in m.selected = nil }
            .help("只筛选 Mac 上的历史记录，不连接设备")
    }
}
