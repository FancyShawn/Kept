import SwiftUI
import AppKit

extension Coverage {
    var color: Color {
        switch self {
        case .listed: return .infoInk
        case .full: return .accentInk
        case .partial: return .warn
        case .absent: return .muted
        case .unknown: return .diskPurple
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
            .foregroundStyle(primary ? Color.onAccent : (danger ? Color.dangerInk : .ink))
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
            .foregroundStyle(selected ? Color.accentInk : Color.ink)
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
            && m.projectID == nil && m.smartScope == nil && (x != .all || m.year == 0)
        return SidebarRow(icon:x.icon,title:x.rawValue,selected:selected,
                   extra:String(x == .trash ? m.trashCount : m.all.filter { m.matches($0,x) }.count)) { m.go(x) }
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
                        SidebarRow(icon:SectionID.smart.icon,title:SectionID.smart.rawValue,
                                   selected:!m.managing && !m.organizing && (m.section == .smart || m.section == .issues || m.section.isImageReview || m.smartScope != nil)) { m.go(.smart) }
                        route(.trash)
                        ProjectNavigation(m:m).id(m.cat.current.id)
                    }
                }.scrollIndicators(.hidden)
                Divider().padding(.vertical,10)
                SidebarRow(icon:"server.rack",title:"存储管理",selected:!m.organizing && (m.managing || m.groupFilter != nil)) {
                    m.panel = nil
                    m.organizing = false
                    m.managing = true
                }.padding(.bottom,14)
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
            loaded = Self.poster(asset,store:store)
        }
    }
    static func poster(_ asset:Asset,store:Storage) -> NSImage? {
        let key = asset.id as NSString
        if let pic = pictures.object(forKey:key) { return pic }
        let url = asset.sample ? Bundle.main.url(forResource:asset.id,withExtension:"jpg",subdirectory:"Samples") :
            LocalPreview.poster(asset.id,in:store.cache)
        guard let url, let pic = NSImage(contentsOf:url) else { return nil }
        pictures.countLimit = 85
        pictures.setObject(pic,forKey:key)
        return pic
    }
}
struct Dots:View {
    let item:Asset
    var body:some View {
        HStack(spacing:4) {
            ForEach(item.groups.prefix(7)) { group in
                Circle().fill(item.status(group.id).color).frame(width:6,height:6)
            }
            if item.groups.count > 7 { Text("+\(item.groups.count-7)").font(.caption2).foregroundStyle(Color.ink) }
        }.padding(.horizontal,7).padding(.vertical,6)
            .background(Color.plane.opacity(0.92),in:Capsule())
            .help(item.groups.map { $0.name + " · " + item.status($0.id).label }.joined(separator:"   "))
    }
}
struct Tile:View {
    @ObservedObject var m:Model
    let item:Asset
    let selected:Bool
    let selecting:Bool
    let layout:GalleryDensity
    @State var hover = false
    var body:some View {
        VStack(spacing:7) {
            ZStack {
                Color.clear.aspectRatio(m.section.showWholeImage ? 1 : 1.48,contentMode:.fit)
                    .overlay { MediaFrame(asset:item,store:m.store,fit:m.section.showWholeImage,revision:m.previewRevision) }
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
                        if (selecting || m.section == .trash) && item.favorite {
                            Image(systemName:"heart.fill").foregroundStyle(Color.red).shadow(radius:3)
                        } else if m.section != .trash && !selecting && (item.favorite || hover) {
                            Button { m.toggleStar(item) } label:{
                                Image(systemName:item.favorite ? "heart.fill" : "heart")
                                    .foregroundStyle(item.favorite ? Color(red:1,green:0.42,blue:0.45) : .white)
                                    .shadow(radius:3).font(.system(size:15))
                            }
                        }
                    }
                    Spacer()
                    if !layout.small && m.section != .trash { HStack { Spacer(); Dots(item:item) } }
                }.foregroundStyle(.white).padding(layout.compact ? 5 : 9)
            }.clipShape(RoundedRectangle(cornerRadius:10))
                .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(selected ? Color.accentInk : (hover ? Color.ink.opacity(0.55) : Color.edge),lineWidth:selected ? 2.5 : 1) }
            if !layout.compact {
                HStack {
                    Text(item.stem).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(selected ? Color.accentInk : Color.ink)
                    Spacer(minLength:4)
                    if !layout.small && m.section != .trash { Text(sizeText(item.bytes)).font(.system(size:11)).foregroundStyle(Color.muted) }
                }.padding(.horizontal,2)
            }
        }.onHover { hover = $0 }
    }
}
private struct GalleryDay:Identifiable {
    let id:String
    let title:String
    let items:[Asset]

    static func groups(_ shown:[Asset],trash:Bool) -> [Self] {
        if trash {
            let calendar = Calendar.current
            let groups = Dictionary(grouping:shown) { calendar.startOfDay(for:$0.deleted ?? .distantPast) }
            return groups.keys.sorted(by:>).map { day in
                let date = calendar.isDateInToday(day) ? "今天" : (calendar.isDateInYesterday(day) ? "昨天" :
                    day.formatted(.dateTime.year().month().day().locale(Locale(identifier:"zh_CN"))))
                return Self(id:String(day.timeIntervalSinceReferenceDate),title:date+"移入",items:groups[day] ?? [])
            }
        }
        let groups = Dictionary(grouping:shown,by:\.day)
        let days = groups.keys.sorted { lhs,rhs in
            if (Int(lhs.prefix(4)) == nil) != (Int(rhs.prefix(4)) == nil) { return Int(lhs.prefix(4)) != nil }
            return lhs > rhs
        }
        return days.map { Self(id:$0,title:chineseDate($0),items:groups[$0] ?? []) }
    }
}

private struct GalleryScope:Hashable {
    let collection:UUID?
    let hideFavorites:Bool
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
        collection = m.smartScope?.id
        hideFavorites = m.hideFavorites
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
    @State private var pendingTab = false
    @State private var batch = Set<String>()
    @State private var selectionMode = false
    @State private var rangeAnchor:String?
    private var selecting:Bool { selectionMode || !batch.isEmpty }
    @AppStorage("galleryColumns") private var columns = 0
    @State private var galleryWidth:CGFloat = 720
    @State private var viewport = GalleryViewport()
    @State private var zoomAnchor:String?
    @State private var previewAnchor:String?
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
        if m.section == .all && m.groupFilter == nil && m.projectID == nil && m.smartScope == nil && m.year != 0 {
            return captureYearTitle(m.year)
        }
        return m.heading
    }
    var body:some View {
        let scope = GalleryScope(m)
        let pending = pendingTab && m.section == .trash
        let shown = pending ? [] : m.visible
        let active = shown.first(where:{ $0.id == m.selected }) ?? (m.section == .trash ? nil : shown.first)
        let items = batch.isEmpty ? [] : shown.filter { batch.contains($0.id) }
        let selection = ProjectSelection(items)
        HStack(spacing:0) {
            if pending {
                PendingCleanupView(m:m,pending:$pendingTab)
            } else if m.section == .trash {
                trash(shown,active:active,selection:selection,items:items)
            } else {
                content(shown,active:active?.id,selection:selection)
            }
            if let active, m.section != .trash {
                Divider()
                if selecting {
                    GallerySelectionInspector(m:m,items:items,selection:selection,
                                              create:{ creatingFor = selection },preview:preview)
                } else {
                    Inspector(m:m,a:active).id(active.id)
                }
            }
        }
        .onChange(of:scope) { _,_ in finishSelection() }
        .onChange(of:m.cat.current.revision) { _,_ in
            if case .preview = m.panel, selecting {
                batch.formIntersection(m.visible.map(\.id))
                if batch.isEmpty { finishSelection() }
            } else { finishSelection() }
        }
        .sheet(item:$creatingFor) { selection in
            ProjectEditor(m:m,adding:selection.ids)
        }
        .sheet(item:$m.trashPlan) { plan in
            TrashReview(m:m,plan:plan)
        }
        .onChange(of:pendingTab) { _,_ in
            focused = false
            finishSelection()
            if m.section == .trash { m.selected = nil }
        }
        .onChange(of:m.section) { _,_ in pendingTab = false }
        .onChange(of:m.cat.current.id) { _,_ in pendingTab = false }
        .onChange(of:m.previewRevision) { _,_ in pictures.removeAllObjects() }
        .onChange(of:m.purging) { _,active in
            if active { pictures.removeAllObjects() }
        }
        .background {
            if !focused && !m.busy && !m.importWorking && !shown.isEmpty && m.panel == nil &&
                m.settingsPage == nil && !m.importing && creatingFor == nil {
                Button("") { replaceSelection(Set(m.visible.map(\.id))) }.keyboardShortcut("a").opacity(0)
                if !selection.ids.isEmpty && m.section != .trash {
                    // The Mac backspace key sends NSEvent's delete character (DEL).
                    Button("") { m.mark(batch,restoring:false) }
                        .keyboardShortcut("\u{7f}",modifiers:.command).opacity(0)
                }
            }
        }
    }

    private func trash(_ shown:[Asset],active:Asset?,selection:ProjectSelection,items:[Asset]) -> some View {
        let recent = m.appleTrash.filter { row in
            m.kind == .all && m.year == 0 && (m.sourceID == nil || row.sourceID == m.sourceID) &&
            (m.search.isEmpty || row.item.name.localizedCaseInsensitiveContains(m.search) ||
                row.library.localizedCaseInsensitiveContains(m.search))
        }
        let chosen = selecting ? items : active.map { [$0] } ?? []
        let filtered = m.year != 0 || m.sourceID != nil || m.kind != .all
        return VStack(alignment:.leading,spacing:0) {
            TrashHeader(m:m,pending:$pendingTab,query:$m.search,focus:$focused) {
                if m.trashCount > 0 {
                    TrashFilters(m:m,filtered:filtered)
                    if !shown.isEmpty {
                        Button(selecting ? "完成" : "选择") {
                            if selecting { clearTrashSelection() } else { replaceSelection(Set(chosen.map(\.id))) }
                        }.buttonStyle(ActionStyle()).disabled(m.busy || m.importWorking)
                        if !selecting && chosen.isEmpty {
                            let all = shown.count == m.trashCount - m.appleTrash.count
                            Button(all ? "清空回收站…" : "删除筛选结果…") {
                                m.reviewTrash(Set(shown.map(\.id)))
                            }.buttonStyle(ActionStyle(danger:true)).disabled(m.busy || m.importWorking)
                        }
                    }
                }
            }
            if filtered {
                HStack(spacing:10) {
                    if m.kind != .all { Text(m.kind.rawValue) }
                    if let source = m.source { Text(source.displayName).lineLimit(1) }
                    if m.year != 0 { Text(captureYearTitle(m.year)) }
                    Button("清除筛选") { m.kind = .all; m.sourceID = nil; m.year = 0 }
                        .foregroundStyle(Color.accentInk)
                }.font(.callout).foregroundStyle(Color.muted).padding(.top,14)
            }
            if !recent.isEmpty {
                AppleTrashList(rows:recent,fillsSpace:shown.isEmpty)
            }
            if !shown.isEmpty {
                browser(shown,active:active?.id,selection:selection)
            } else if recent.isEmpty {
                TrashEmptyState(icon:"trash",title:"回收站是空的",searching:filtered || !m.search.isEmpty,
                                detail:"移入回收站的素材可以在这里恢复。") { m.go(.trash) }
            }
            if !shown.isEmpty || m.busy {
                Divider()
                if m.busy {
                    HStack(spacing:10) {
                        ProgressView().controlSize(.small)
                        Text(m.progress)
                        Spacer()
                        if m.job != nil { Button("取消") { m.job?.cancel() }.foregroundStyle(Color.accentInk) }
                    }.frame(height:56)
                } else if selecting || !chosen.isEmpty {
                    TrashSelectionBar(m:m,items:chosen,total:shown.count,selecting:selecting,
                                      selectAll:{ replaceSelection(Set(shown.map(\.id))) },
                                      invert:{ replaceSelection(Set(shown.map(\.id)).subtracting(batch)) },
                                      dismiss:clearTrashSelection,preview:preview)
                } else {
                    HStack(spacing:10) {
                        let bytes = sizeText(shown.reduce(0){ $0+$1.bytes })
                        Text(filtered || !m.search.isEmpty || !recent.isEmpty ? "在册 \(shown.count) 项  ·  "+bytes : "共 "+bytes)
                        Spacer()
                        if m.grid { GalleryZoomBar(layout:layout,set:zoom) { zoom(max(1,layout.columns+$0)) } }
                    }.font(.callout).foregroundStyle(Color.muted).frame(height:44)
                }
            }
        }.padding(.horizontal,28).background(Color.plane)
    }

    private func clearTrashSelection() {
        finishSelection()
        m.selected = nil
    }

    private func content(_ shown:[Asset],active:String?,selection:ProjectSelection) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Text(title).font(.system(size:24,weight:.bold)).lineLimit(1).minimumScaleFactor(0.72).help(title)
                Text("\(shown.count)").foregroundStyle(Color.muted).font(.system(size:15,weight:.medium))
                Spacer(minLength:0)
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass")
                    TextField(m.insights.finished ? "文字、设备、标签" : "文件名、日期、标签",text:$m.search).textFieldStyle(.plain).focused($focused)
                        .help("空格组合条件，如 2025 海滩。输入 #海滩 只匹配标签。在智能整理中分析原片后可搜图片文字和相机型号。")
                    if m.search.isEmpty {
                        Text("⌘F").font(.system(size:11))
                    } else { Button { m.search = "" } label:{ Image(systemName:"xmark.circle.fill") } }
                }.foregroundStyle(Color.muted).padding(.horizontal,11).frame(minWidth:100,idealWidth:165,maxWidth:186).frame(height:34)
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:9))
                    .overlay { Button("") { focused = true }.keyboardShortcut("f").opacity(0) }
                if selecting {
                    Button("完成",action:finishSelection).keyboardShortcut(.cancelAction)
                        .buttonStyle(ActionStyle()).foregroundStyle(Color.accentInk).fixedSize().help("退出选择 (Esc)")
                } else {
                    Button { replaceSelection([]) } label:{ Label("选择",systemImage:"checkmark.circle") }
                        .buttonStyle(ActionStyle()).fixedSize().disabled(shown.isEmpty || m.busy || m.importWorking)
                }
                ImportButton(m:m)
            }.padding(.top,34).padding(.bottom,20)
            if let scope = m.smartScope {
                HStack(spacing:10) {
                    Button {
                        m.go(.smart)
                        if scope.storage { m.managing = true }
                    } label:{ Label(scope.storage ? "存储管理" : "智能整理",systemImage:"chevron.left") }
                        .foregroundStyle(Color.accentInk).fixedSize()
                    Text(scope.reason).font(.callout).foregroundStyle(Color.muted).lineLimit(2).help(scope.reason)
                    Spacer()
                    Button("新建项目…") { creatingFor = ProjectSelection(shown) }
                        .buttonStyle(ActionStyle()).fixedSize().disabled(shown.isEmpty || m.busy || m.importWorking)
                }.padding(.bottom,12)
            }
            if let project = m.activeProject {
                ProjectHeader(m:m,project:project).padding(.bottom,14)
            }
            HStack(spacing:4) {
                if m.section.isImageReview {
                    Button { m.go(.smart) } label:{ Label("智能整理",systemImage:"chevron.left") }
                        .foregroundStyle(Color.accentInk).fixedSize()
                    Divider().frame(height:14).padding(.horizontal,8)
                    Toggle("隐藏收藏",isOn:$m.hideFavorites).toggleStyle(.checkbox).fixedSize()
                } else {
                    ForEach(Kind.allCases,id:\.self) { k in
                        Button { m.kind = k; m.selected = nil } label: {
                            Text(k.rawValue).font(.system(size:13,weight:.medium))
                                .foregroundStyle(m.kind == k ? Color.accentInk : Color.muted)
                                .padding(.horizontal,13).frame(height:29)
                                .background(m.kind == k ? Color.accentInk.opacity(0.12) : Color.clear,in:Capsule())
                                .contentShape(Rectangle())
                        }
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
            if m.section.isImageReview {
                Text("包含自动识别和手动标记的图片。请核对后再选择，移入回收站会保留原件。")
                    .font(.caption).foregroundStyle(Color.muted).padding(.top,10)
            } else if m.section == .issues {
                HStack(spacing:8) {
                    Button { m.go(.smart) } label:{
                        Label("返回智能整理",systemImage:"chevron.left")
                    }.foregroundStyle(Color.accentInk).fixedSize()
                    if let asset = shown.first(where:{ $0.id == active }) {
                        Text(reviewHint(asset)).foregroundStyle(Color.muted).lineLimit(2)
                    }
                }.font(.callout).padding(.top,10)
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
                        ImportButton(m:m)
                    } else {
                        if m.section.isImageReview {
                            Button("返回智能整理") { m.go(.smart) }.buttonStyle(ActionStyle())
                        } else if m.section == .issues {
                            Button("清除筛选") { m.go(.issues) }.buttonStyle(ActionStyle()).disabled(m.busy)
                        } else {
                            Button("查看全部素材") { m.go(.all) }.buttonStyle(ActionStyle()).disabled(m.busy)
                        }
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
                    if m.job != nil { Button("取消") { m.job?.cancel() }.foregroundStyle(Color.accentInk) }
                } else if selecting {
                    Text("已选 \(selection.ids.count) 项").foregroundStyle(Color.accentInk)
                    Divider().frame(height:14).padding(.horizontal,5)
                    let allSelected = selection.ids.count == shown.count
                    Button(allSelected ? "取消全选" : "全选") {
                        replaceSelection(allSelected ? [] : Set(shown.map(\.id)))
                    }.help("全选当前筛选结果 (⌘A)").foregroundStyle(Color.primary)
                    Button("反选") {
                        replaceSelection(Set(shown.map(\.id)).subtracting(selection.ids))
                    }.foregroundStyle(Color.primary).padding(.leading,8)
                    Spacer()
                } else {
                    Image(systemName:m.demo ? "square.on.square" : "photo.stack")
                    Text(m.demo ? "演示数据" : "素材合计")
                    Text("·  "+sizeText(shown.reduce(0){ $0+$1.bytes }))
                    Spacer()
                    if !shown.isEmpty {
                        Text("拖动框选").help("从空白处拖动框选，⇧ 追加，⌘ 切换。可将选中的素材拖到左侧项目。")
                        Spacer()
                    }
                    Button { m.settingsPage = .previews } label:{
                        Label("离线预览",systemImage:"internaldrive")
                    }.foregroundStyle(Color.accentInk).help("查看本机缩略图和动态预览占用，按需补齐")

                }
                if m.grid && !shown.isEmpty {
                    Divider().frame(height:14).padding(.horizontal,3)
                    GalleryZoomBar(layout:layout,set:zoom) { delta in
                        zoom(max(1,layout.columns+delta))
                    }
                }
            }.font(.system(size:11)).foregroundStyle(Color.muted).frame(height:37)
        }.padding(.horizontal,24).background(Color.plane)
    }

    private func browser(_ shown:[Asset],active:String?,selection:ProjectSelection) -> some View {
        let days = m.smartScope?.bySize == true ? [GalleryDay(id:"size",title:"按体积从大到小",items:shown)] :
            GalleryDay.groups(shown,trash:m.section == .trash)
        let compact = m.grid && layout.compact
        let tracks = Array(repeating:GridItem(.flexible(),spacing:layout.gap),count:m.grid ? layout.columns : 1)
        return GeometryReader { size in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(days) { day in
                            let list = day.items
                            HStack(spacing:9) {
                                Text(day.title).font(.system(size:compact ? 13 : 16,weight:.semibold))
                                if m.section != .trash, let place = list.first?.place, !place.isEmpty {
                                    Text("·  "+place).font(.system(size:13)).foregroundStyle(Color.muted)
                                }
                                Spacer()
                                if m.section != .trash || days.count > 1 {
                                    Text("\(list.count) 项").font(.caption).foregroundStyle(Color.muted)
                                }
                                if selecting {
                                    let ids = Set(list.map(\.id))
                                    let complete = ids.isSubset(of:selection.ids)
                                    Button(complete ? "取消选择" : "全选") {
                                        replaceSelection(complete ? batch.subtracting(ids) : batch.union(ids))
                                    }.font(.caption).foregroundStyle(Color.accentInk)
                                        .help(complete ? "取消选择此组" : "选择此组全部素材")
                                        .anchorPreference(key:GalleryBounds.self,value:.bounds) { .init(controls:[$0]) }
                                }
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
                            if !m.busy && !m.importWorking {
                                GeometryReader { proxy in
                                    GalleryMarquee(viewport:viewport,cells:bounds.cells.mapValues { proxy[$0] },
                                                   controls:bounds.controls.map { proxy[$0] },
                                                   selected:!selecting && active == m.selected ? active : nil,batch:batch) { ids,finished in
                                        focused = false
                                        batch = ids
                                        if finished {
                                            rangeAnchor = shown.first(where:{ ids.contains($0.id) })?.id
                                            m.selected = rangeAnchor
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
                    .onChange(of:m.previewing) { _,showing in
                        // The overlay can temporarily clear the lazy grid's cell frames.
                        // Returning to the same visible photo should never recenter it.
                        if showing {
                            focused = false
                            viewport.surface?.stop()
                            previewAnchor = m.selected.flatMap { viewport.fullyVisible($0) ? $0 : nil }
                            return
                        }
                        let original = previewAnchor
                        previewAnchor = nil
                        guard let id = m.selected, id != original, !viewport.fullyVisible(id) else { return }
                        reader.scrollTo(id,anchor:.center)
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
        let selected = selecting ? checked : a.id == active
        let cell = Group {
            if m.grid { Tile(m:m,item:a,selected:selected,selecting:selecting,layout:layout) }
            else { line(a,selected) }
        }.contentShape(Rectangle())
            .overlay(alignment:.bottomLeading) {
                if selecting && m.grid {
                    Image(systemName:checked ? "checkmark.circle.fill" : "circle").font(.system(size:17,weight:.medium))
                        .foregroundStyle(checked ? Color.accentInk : Color.white,Color.onAccent)
                        .background(checked ? Color.onAccent : Color.black.opacity(0.48),in:Circle())
                        .padding(.leading,5).padding(.bottom,m.grid && !layout.compact ? 29 : 5).allowsHitTesting(false)
                }
            }
            .anchorPreference(key:GalleryBounds.self,value:.bounds) { .init(cells:[a.id:$0]) }
            .gesture(selecting ? nil : TapGesture(count:2).onEnded {
                if NSEvent.modifierFlags.intersection([.command,.shift]).isEmpty { preview(a) }
            })
            .simultaneousGesture(TapGesture().onEnded { select(a,active:active) })
            .contextMenu {
                actions(a,selection:selection,checked:checked)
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
    @ViewBuilder private func actions(_ a:Asset,selection:ProjectSelection,checked:Bool) -> some View {
        let ids:Set<String> = checked ? selection.ids : [a.id]
        let allStarred = ids.isSubset(of:m.all.lazy.filter(\.favorite).map(\.id))
        if checked { Text("已选 \(ids.count) 项") }
        Button("预览") { preview(a) }
        Button(checked ? "取消选择此项" : (selecting ? "加入选择" : "选择")) {
            replaceSelection(checked ? batch.subtracting([a.id]) : batch.union([a.id]))
        }.disabled(m.busy || m.importWorking)
        Divider()
        if a.deleted == nil {
            Button(allStarred ? "取消收藏" : "加入收藏") { m.setFavorite(!allStarred,for:ids) }
                .disabled(m.busy || m.importWorking)
            if checked {
                BatchProjectMenus(m:m,selection:selection) { creatingFor = selection }
            } else {
                ProjectActions(m:m,a:a) { creatingFor = ProjectSelection([a]) }
            }
            Divider()
            if m.all.contains(where:{ ids.contains($0.id) && $0.appleControlled }) {
                Text("外部图库原件请在 Apple「照片」中删除")
            } else {
                Button(role:.destructive) { m.mark(ids,restoring:false) } label:{
                    Label(ids.count > 1 ? "将 \(ids.count) 项移入回收站…" : "移入回收站…",systemImage:"trash")
                }.disabled(m.busy || m.importWorking)
            }
        } else {
            Button(ids.count > 1 ? "恢复 \(ids.count) 项素材" : "恢复素材") { m.mark(ids,restoring:true) }
                .disabled(m.busy || m.importWorking)
            Button(ids.count > 1 ? "彻底删除 \(ids.count) 项…" : "彻底删除…",role:.destructive) {
                m.reviewTrash(ids)
            }.disabled(m.busy || m.importWorking)
        }
    }

    private func finishSelection() {
        viewport.surface?.stop()
        selectionMode = false
        rangeAnchor = nil
        batch.removeAll()
    }
    private func replaceSelection(_ ids:Set<String>) {
        focused = false
        selectionMode = true
        batch = ids
        rangeAnchor = m.visible.first(where:{ ids.contains($0.id) })?.id
        m.selected = rangeAnchor
    }
    private func select(_ asset:Asset,active:String?) {
        focused = false
        let flags = NSEvent.modifierFlags
        guard !m.busy, !m.importWorking, selecting || flags.contains(.command) || flags.contains(.shift) else {
            finishSelection()
            m.selected = asset.id
            return
        }
        let anchor = rangeAnchor ?? (selecting ? nil : active)
        if flags.contains(.shift), let anchor {
            let ids = m.visible.map(\.id)
            if let start = ids.firstIndex(of:anchor), let end = ids.firstIndex(of:asset.id) {
                batch.formUnion(ids[min(start,end)...max(start,end)])
                rangeAnchor = anchor
                m.selected = asset.id
                return
            }
        }
        if !selecting, let active, active == m.selected { batch.insert(active) }
        rangeAnchor = asset.id
        if batch.insert(asset.id).inserted {
            m.selected = asset.id
        } else {
            batch.remove(asset.id)
            m.selected = m.visible.first(where:{ batch.contains($0.id) })?.id
        }
    }
    private func preview(_ asset:Asset) {
        m.selected = asset.id
        let order = batch.contains(asset.id) ? m.visible.compactMap { batch.contains($0.id) ? $0.id : nil } : nil
        m.panel = .preview(order)
    }
    private func reviewHint(_ asset:Asset) -> String {
        if asset.locations.isEmpty { return "只找到历史记录，请在存储管理中重新盘点原件位置。" }
        if asset.dateDisputed { return "请在素材详情中确认拍摄年份。" }
        if asset.conflict { return "请对照原件，核对版本和实况照片配对。" }
        for location in asset.locations {
            if let part = asset.missingComponent(at:location) {
                return "还没找到完整副本，请确认是否保留了配套的 "+part+" 文件。"
            }
        }
        return "请在素材详情中核对组成文件。"
    }
    func line(_ a:Asset,_ selected:Bool) -> some View {
        HStack(spacing:12) {
            if selecting {
                Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size:17)).foregroundStyle(selected ? Color.accentInk : Color.muted)
            }
            MediaFrame(asset:a,store:m.store,fit:m.section.showWholeImage,revision:m.previewRevision).frame(width:68,height:44).clipShape(RoundedRectangle(cornerRadius:5))
            Text(a.name).lineLimit(1)
            Spacer()
            Text(sizeText(a.bytes)).foregroundStyle(Color.muted)
            if m.section != .trash { Dots(item:a) }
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
                    Label(source.displayName,systemImage:source.symbol).tag(Optional(source.id))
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
