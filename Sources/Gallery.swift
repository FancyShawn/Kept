import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension StorageMarkTint {
    var color:Color {
        switch self {
        case .mint: return .accentInk
        case .violet: return .diskPurple
        case .blue: return .diskBlue
        case .gold: return .diskGold
        case .pink: return .diskPink
        case .cyan: return .infoInk
        case .lime: return .diskLime
        }
    }
}

extension Coverage {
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
            .padding(.horizontal,12).frame(height:32)
            .background(selected ? Color.accentInk.opacity(0.13) : (hover ? Color.surface : Color.clear),in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
        }.onHover { hover = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityLabel(title).accessibilityValue(extra)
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
                   extra:String(x == .trash ? m.trashCount : m.all.filter { m.matches($0,x) }.count)) { m.track(.gallery,.sidebar); m.go(x) }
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
            }.padding(.leading,8).padding(.top,32).padding(.bottom,9)
            Button { choosingLibrary.toggle() } label:{
                HStack(spacing:9) {
                    Image(systemName:m.cat.current.kind.symbol).font(.system(size:16)).frame(width:18)
                    VStack(alignment:.leading,spacing:2) {
                        Text(m.cat.current.name).font(.system(size:14,weight:.semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Text(m.demo ? "演示库" : "个人库").font(KeptUI.caption).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength:0)
                    Image(systemName:"chevron.up.chevron.down").font(.system(size:10,weight:.medium))
                        .foregroundStyle(Color.muted)
                }.padding(.horizontal,10).frame(height:49)
                    .background(choosingLibrary ? Color.surface : Color.clear,in:RoundedRectangle(cornerRadius:10))
                    .contentShape(Rectangle())
            }
            .buttonStyle(LibraryButtonStyle())
            .anchorPreference(key:LibraryButtonBounds.self,value:.bounds) { $0 }
            .accessibilityLabel("切换资产库，"+m.cat.current.name)
            .accessibilityValue(m.demo ? "演示库" : "个人库")
            .help("切换演示库、个人库或资产库 · "+m.cat.current.name)
            .padding(.bottom,9).disabled(m.busy)
            if m.cat.isMainLibrary {
                KeptScrollView(gutter:.panel) {
                    VStack(alignment:.leading,spacing:2) {
                        route(.all)
                        route(.favorites)
                        ForEach(SmartPage.allCases,id:\.self) { page in
                            let current = m.section == .smart || m.section == .issues || m.section.isImageReview || m.smartScope?.storage == false
                            SidebarRow(icon:page == .discover ? "safari" : "sparkles",title:page.rawValue,
                                       selected:!m.managing && !m.organizing && current && m.smartPage == page) {
                                m.go(.smart)
                                m.smartPage = page
                                m.track(page == .discover ? .discover : .cleanup,.sidebar)
                            }
                        }
                        route(.trash)
                        ProjectNavigation(m:m).id(m.cat.current.id)
                    }
                }.padding(.trailing,-8)
                Divider().padding(.vertical,10)
                SidebarRow(icon:"server.rack",title:"存储管理",selected:!m.organizing && (m.managing || m.groupFilter != nil)) {
                    m.panel = nil
                    m.organizing = false
                    m.track(.storage,.sidebar)
                    m.managing = true
                }
                HStack(spacing:2) {
                    SidebarRow(icon:"gearshape",title:"设置",selected:m.settingsPage != nil) {
                        m.settingsPage = m.settingsPages.first
                    }.disabled(m.busy || m.previewing).help("设置… (⌘,)")
                    SidebarUtilities(m:m)
                }.padding(.bottom,10)
            } else {
                Spacer()
            }
        }.padding(.horizontal,12).frame(width:KeptUI.sidebarWidth).background(Color.shelf)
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
        let key = (store.cache.path + (asset.sample ? "/sample/" : "/local/") + asset.id) as NSString
        if let pic = pictures.object(forKey:key) { return pic }
        let url = asset.sample ? Bundle.main.url(forResource:asset.id,withExtension:"jpg",subdirectory:"Samples") :
            LocalPreview.poster(asset.id,in:store.cache)
        guard let url, let pic = NSImage(contentsOf:url) else { return nil }
        pictures.countLimit = 85
        pictures.setObject(pic,forKey:key)
        return pic
    }
}
struct StorageMark:View {
    let tint:StorageMarkTint
    let coverage:Coverage?
    var size:CGFloat = 8

    var body:some View {
        Group {
            switch coverage {
            case .full: Circle().background(Circle().fill(tint.color.opacity(0.16)).padding(-1))
            case .partial: Image(systemName:"circle.lefthalf.filled").resizable()
            case .absent: Circle().strokeBorder(lineWidth:1.3).opacity(0.75)
            case .listed: RoundedRectangle(cornerRadius:1).strokeBorder(lineWidth:1.3)
            case .unknown: Rectangle().strokeBorder(lineWidth:1.4).scaleEffect(0.82).rotationEffect(.degrees(45))
            case nil: Capsule().frame(height:1.5).foregroundStyle(Color.muted)
            }
        }.foregroundStyle(tint.color).frame(width:size,height:size).accessibilityHidden(true)
    }
}

private struct StorageMarks:View {
    let evidence:GalleryEvidence
    var compact = false
    var narrow = false

    var body:some View {
        let limit = narrow && evidence.markers.count > 4 ? 1 : (compact ? 4 : 7)
        let size:CGFloat = compact ? 5.5 : 8
        HStack(spacing:compact ? 3 : 5) {
            ForEach(evidence.markers.prefix(limit)) { mark in
                StorageMark(tint:mark.tint,coverage:mark.coverage,size:size)
            }
            if evidence.markers.count > limit {
                Text("+\(evidence.markers.count-limit)").font(.system(size:10,weight:.medium)).foregroundStyle(Color.ink)
            }
        }.fixedSize().accessibilityHidden(true)
    }
}

private struct Tile:View {
    @ObservedObject var m:Model
    let item:Asset
    let selected:Bool
    let selecting:Bool
    let layout:GalleryDensity
    let captions:Bool
    let evidence:GalleryEvidence
    let hasStack:Bool
    @State private var hover = false

    var body:some View {
        let shape = RoundedRectangle(cornerRadius:KeptUI.photoRadius,style:.continuous)
        VStack(spacing:6) {
            Color.clear.aspectRatio(m.section.showWholeImage ? 1 : 1.5,contentMode:.fit)
                .overlay { GalleryThumbnail(m:m,item:item,selecting:selecting) }
                .clipShape(shape)
                .overlay(alignment:.topLeading) {
                    if item.kind != .photo {
                        Image(systemName:item.kind == .live ? "livephoto" : "play.fill")
                            .font(.system(size:14,weight:.medium)).foregroundStyle(.white)
                            .shadow(color:.black.opacity(0.9),radius:2,y:1).padding(layout.compact ? 6 : 10)
                    }
                }
                .overlay(alignment:.topTrailing) { corner.padding(layout.compact ? 3 : 6) }
                .overlay(alignment:.bottomTrailing) {
                    if m.section != .trash, item.kind != .video || !hover || selecting,
                       evidence.warning != nil || !evidence.markers.isEmpty {
                        storageBadge.padding(layout.compact ? 4 : 7)
                    }
                }
                .overlay {
                    shape.strokeBorder(hover ? Color.white.opacity(0.5) : Color.edge,lineWidth:hover ? 2 : 1)
                    if selected {
                        shape.stroke(Color.plane,lineWidth:2)
                        shape.inset(by:-2).stroke(Color.accentInk,lineWidth:2)
                    }
                }
            if captions {
                HStack(spacing:4) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(selected ? Color.accentInk : Color.ink)
                    Spacer(minLength:0)
                    if !layout.small {
                        Text(sizeText(item.bytes)).monospacedDigit().foregroundStyle(Color.muted)
                    }
                }.font(KeptUI.caption).padding(.horizontal,2).frame(height:16)
            }
        }.onHover { hover = $0 }
    }

    private var storageBadge:some View {
        let compact = layout.compact
        let space = layout.tileWidth - (compact ? 8 : 14) - (hasStack ? (compact ? 30 : 62) : 0)
        let symbol = item.locations.isEmpty ? "clock" : "exclamationmark.circle"
        return ViewThatFits(in:.horizontal) {
            if let problem = evidence.warning {
                HStack(spacing:7) {
                    Label(problem,systemImage:symbol)
                    StorageMarks(evidence:evidence,compact:compact)
                }.fixedSize()
                HStack(spacing:5) {
                    Image(systemName:symbol)
                    StorageMarks(evidence:evidence,compact:true)
                }.fixedSize()
                if evidence.markers.prefix(4).contains(where:{ $0.coverage == .partial }) {
                    StorageMarks(evidence:evidence,compact:true)
                }
                Image(systemName:symbol)
            } else {
                StorageMarks(evidence:evidence,compact:compact)
                StorageMarks(evidence:evidence,compact:true,narrow:space < 65)
            }
        }.font(.system(size:11,weight:.medium)).foregroundStyle(.white)
            .padding(.horizontal,compact ? 5 : 7).frame(height:compact ? 16 : evidence.warning == nil ? 19 : 23)
            .background(Color.black.opacity(0.68),in:Capsule())
            .environment(\.colorScheme,.dark)
            .help([evidence.warning,evidence.detail].compactMap { $0 }.joined(separator:"\n"))
            .frame(maxWidth:max(24,space),alignment:.trailing)
    }

    @ViewBuilder private var corner:some View {
        if selecting {
            Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size:18,weight:.semibold))
                .foregroundStyle(selected ? Color.accentInk : .white,Color.onAccent)
                .background(selected ? Color.onAccent : Color.black.opacity(0.45),in:Circle())
                .padding(3).allowsHitTesting(false)
        } else if m.section != .trash && (item.favorite || hover) {
            Button { m.toggleStar(item) } label:{
                Image(systemName:item.favorite ? "heart.fill" : "heart")
                    .font(.system(size:15)).foregroundStyle(.white)
                    .shadow(color:.black.opacity(0.85),radius:2,y:1)
                    .frame(width:24,height:24).contentShape(Circle())
            }.accessibilityLabel(item.favorite ? "取消收藏" : "加入收藏")
        } else if item.favorite {
            Image(systemName:"heart.fill").foregroundStyle(.white).shadow(radius:2).padding(4)
        }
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
    let picture:UUID?
    let folding:Bool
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
        picture = m.pictureQuery?.id
        folding = m.foldSimilar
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
    let navigation:BrowserNavigation
    @AppStorage("galleryInspector") private var showsInspector = true
    @AppStorage("galleryFileInfo") private var showsFileInfo = false
    @FocusState private var galleryFocused:Bool
    private var captions:Bool { showsFileInfo || m.section == .trash }
    @FocusState var focused:Bool
    @State private var creatingFor:ProjectSelection?
    @State private var pendingTab = false
    @State private var acceptingImage = false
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
        let results = pending ? GalleryResults([]) : m.galleryResults
        let shown = results.items
        let active = shown.first(where:{ $0.id == m.selected }) ?? (m.section == .trash ? nil : shown.first)
        let items = batch.isEmpty ? [] : shown.filter { batch.contains($0.id) }
        let selection = ProjectSelection(items)
        HStack(spacing:0) {
            if pending {
                PendingCleanupView(m:m,pending:$pendingTab)
            } else if m.section == .trash {
                trash(shown,active:active,selection:selection,items:items)
            } else {
                content(results,active:active?.id,selection:selection)
                    .onDrop(of:[.fileURL,.image],isTargeted:$acceptingImage) { m.acceptPicture($0) }
                    .overlay {
                        if acceptingImage {
                            RoundedRectangle(cornerRadius:14).fill(Color.plane.opacity(0.89))
                                .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.accentInk,style:StrokeStyle(lineWidth:2,dash:[7])) }
                                .overlay { Label("松开以图搜图，不导入图片",systemImage:"photo.on.rectangle").font(.title3).foregroundStyle(Color.accentInk) }
                                .padding(16).allowsHitTesting(false)
                        }
                    }
            }
            if let active, m.section != .trash, showsInspector || selecting {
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
        .onChange(of:results.stacks.mapValues(\.key)) { _,keys in
            if selecting { finishSelection() }
            // Finishing background analysis must not replace a user's active image.
            if let id = m.selected, !shown.contains(where:{ $0.id == id }),
               let key = keys.values.first(where:{ $0.split(separator:",").contains(Substring(id)) }) {
                m.expandedStacks.insert(key)
            }
        }
        .onChange(of:m.cat.current.revision) { _,_ in
            if case .preview = m.panel, selecting {
                batch.formIntersection(m.visible.map(\.id))
                if batch.isEmpty { finishSelection() }
            } else { finishSelection() }
        }
        .sheet(item:$m.exportRequest) { request in
            OriginalExportPanel(m:m,request:request)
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
                m.settingsPage == nil && !m.importing && creatingFor == nil && m.exportRequest == nil {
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
                        let files = shown.reduce(0) { $0 + $1.files.count }
                        Text("在册 \(shown.count) 项 · \(files) 个文件 · "+bytes).monospacedDigit()
                        Spacer()
                        let all = shown.count == m.trashCount - m.appleTrash.count
                        Button(all ? "清空回收站…" : "删除筛选结果…") {
                            m.reviewTrash(Set(shown.map(\.id)))
                        }.buttonStyle(ActionStyle(danger:true)).disabled(m.busy || m.importWorking)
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

    private var hasFilters:Bool {
        !m.search.isEmpty || m.year != 0 || m.sourceID != nil || m.kind != .all || m.pictureQuery != nil || m.hideFavorites
    }

    private func clearFilters() {
        m.search = ""
        m.kind = .all
        m.year = 0
        m.hideFavorites = false
        m.sourceID = nil
        m.pictureQuery = nil
        m.selected = nil
    }

    private var galleryTools:some View {
        HStack(spacing:5) {
            if m.section.isImageReview {
                Button { m.go(.smart) } label:{ Label("返回"+m.smartPage.rawValue,systemImage:"chevron.left") }
                    .foregroundStyle(Color.accentInk).fixedSize()
                Toggle("隐藏收藏",isOn:$m.hideFavorites).toggleStyle(.checkbox).fixedSize()
            } else {
                ChoiceSegments("素材类型",selection:Binding(get:{ m.kind },set:{ m.kind = $0; m.track(.filter,.gallery); m.selected = nil }),
                               options:Kind.allCases.map { Choice($0,$0.rawValue) }).frame(width:196)
            }
            Spacer(minLength:0)
            if !m.cat.sources.isEmpty { LocationFilter(m:m) }
            if galleryWidth > 575 { CaptureYearFilter(m:m) }
            Divider().frame(height:14).padding(.horizontal,4)
            ChoiceSegments("显示方式",selection:$m.grid,options:[
                Choice(true,"网格视图",icon:"square.grid.2x2"),Choice(false,"列表视图",icon:"list.bullet")
            ]).frame(width:73)
            Menu {
                if galleryWidth <= 575 {
                    MenuChoices("拍摄年份",selection:$m.year,nested:true) {
                        Text("全部年份").tag(0)
                        ForEach(Set(m.all.map { $0.year == 0 ? -1 : $0.year }).sorted(by:>),id:\.self) { year in
                            Text(captureYearTitle(year)).tag(year)
                        }
                    }
                    Divider()
                }
                Toggle("显示文件信息",isOn:$showsFileInfo).disabled(!m.grid)
                Toggle("折叠相似照片",isOn:Binding(get:{ m.foldSimilar },set:{ if $0 != m.foldSimilar { m.toggleStacks() } }))
                    .disabled(!m.canStack)
                Button("恢复默认缩略图大小") { zoom(0) }.disabled(!m.grid)
            } label:{ Image(systemName:"slider.horizontal.3") }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(IconActionStyle())
                .accessibilityLabel("显示选项和年份筛选").help("显示选项和年份筛选")
            Button { showsInspector.toggle() } label:{ Image(systemName:"sidebar.right") }
                .buttonStyle(IconActionStyle(selected:showsInspector || selecting))
                .disabled(selecting).accessibilityLabel("素材详情")
                .accessibilityValue(showsInspector || selecting ? "显示" : "隐藏")
                .help(selecting ? "选择时显示批量操作" : "显示或隐藏素材详情")
        }
    }

    private func titleBar(count:Int,empty:Bool) -> some View {
        GeometryReader { bounds in
            // Only the gallery column determines the search width. The detail
            // panel and its actions always have their own full-height column.
            let width = bounds.size.width
            let compact = width < 606
            let minimum:CGFloat = compact && (m.search.isEmpty || selecting) ? 134 : 164
            let searchWidth = min(308,max(minimum,width-444))
            HStack(spacing:compact ? 6 : 10) {
                Text(m.pictureQuery == nil ? title : "以图搜图")
                    .font(KeptUI.title).lineLimit(1).minimumScaleFactor(0.8).help(title)
                Text("\(count)").foregroundStyle(Color.muted).font(.system(size:15,weight:.medium))
                    .monospacedDigit().fixedSize()
                BrowserArrows(m:m,navigation:navigation).fixedSize()
                Spacer(minLength:0)
                BrowserSearch(m:m,focus:$focused,width:searchWidth)
                if selecting {
                    Button("完成",action:finishSelection).keyboardShortcut(.cancelAction)
                        .buttonStyle(ActionStyle()).fixedSize().help("退出选择 (Esc)")
                } else {
                    Button {
                        // The inspected item remains the cursor, never an implicit
                        // member of the batch. Esc can return to it without a jump.
                        focused = false
                        selectionMode = true
                        rangeAnchor = nil
                    } label:{
                        if compact { Image(systemName:"checkmark.circle") }
                        else { Label("选择",systemImage:"checkmark.circle") }
                    }
                    .buttonStyle(ActionStyle()).fixedSize()
                    .disabled(empty || m.busy || m.importWorking)
                    .accessibilityLabel("选择").help("选择多项素材")
                }
                ImportButton(m:m).opacity(selecting ? 0.55 : 1)
            }.frame(height:KeptUI.controlHeight)
        }.frame(height:KeptUI.controlHeight)
            .padding(.top,KeptUI.browserTop).padding(.bottom,14)
    }

    private func content(_ results:GalleryResults,active:String?,selection:ProjectSelection) -> some View {
        let shown = results.items
        return VStack(alignment:.leading,spacing:0) {
            titleBar(count:results.count,empty:shown.isEmpty)
            GallerySearchContext(m:m,summary:results.summary)
            if navigation.tagSearch == m.search {
                Button { m.go(.smart); m.smartPage = .discover } label:{
                    Label("返回发现",systemImage:"chevron.left")
                }.foregroundStyle(Color.accentInk).padding(.bottom,12)
            }
            if let scope = m.smartScope {
                HStack(spacing:10) {
                    Button {
                        m.go(.smart)
                        if scope.storage { m.managing = true }
                    } label:{ Label(scope.storage ? "返回存储管理" : "返回发现",systemImage:"chevron.left") }
                        .foregroundStyle(Color.accentInk).fixedSize()
                    Text(scope.reason).font(.callout).foregroundStyle(Color.muted).lineLimit(2).help(scope.reason)
                    Spacer()
                    Button("新建相册…") { creatingFor = ProjectSelection(shown) }
                        .buttonStyle(ActionStyle()).fixedSize().disabled(shown.isEmpty || m.busy || m.importWorking)
                }.padding(.bottom,12)
            }
            if let project = m.activeProject {
                ProjectHeader(m:m,project:project).padding(.bottom,14)
            }
            galleryTools.padding(.bottom,14)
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
            if m.source != nil || m.year != 0 || m.kind != .all {
                GalleryFilterChips(m:m)
            }
            if m.section.isImageReview {
                Text("包含自动识别和手动标记的图片。请核对后再选择，移入回收站会保留原件。")
                    .font(.caption).foregroundStyle(Color.muted).padding(.top,10)
            } else if m.section == .issues {
                HStack(spacing:8) {
                    Button { m.go(.smart) } label:{
                        Label("返回发现",systemImage:"chevron.left")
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
                    Text(m.all.isEmpty ? "导入照片和视频，建立个人图库" : m.pictureQuery == nil ? "没有符合条件的素材" : "已分析的预览中没有相近画面")
                    if m.pictureQuery != nil && m.photoIndex.photos.count < m.photoIDs.count {
                        Text("部分照片尚未完成分析或缺少预览。").font(.callout)
                    }
                    if m.all.isEmpty {
                        Text(m.demo ? "可先用示例素材体验导入。" : "选择来源后，在册会检查重复项，按拍摄年月归档。")
                            .font(.callout)
                        ImportButton(m:m)
                        HStack(spacing:18) {
                            Button("接入 Apple 照片") { m.begin(.photos) }
                            Button("接入已有备份") { m.begin(.backup) }
                        }.foregroundStyle(Color.accentInk).disabled(m.updateBlocked)
                    } else if hasFilters {
                        Button("清除筛选",action:clearFilters).buttonStyle(ActionStyle())
                    } else {
                        if m.section.isImageReview {
                            Button("返回"+m.smartPage.rawValue) { m.go(.smart) }.buttonStyle(ActionStyle())
                        } else if m.section == .issues {
                            Button("清除筛选") { m.go(.issues) }.buttonStyle(ActionStyle()).disabled(m.busy)
                        } else {
                            Button("查看全部素材") { m.go(.all) }.buttonStyle(ActionStyle()).disabled(m.busy)
                        }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).foregroundStyle(Color.muted)
            } else {
                browser(shown,active:active,selection:selection,stacks:results.stacks)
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
                    Button(allSelected ? "取消全选" : (shown.count < results.count ? "全选可见项" : "全选")) {
                        replaceSelection(allSelected ? [] : Set(shown.map(\.id)))
                    }.help("全选当前可见素材，不含折叠隐藏的照片 (⌘A)").foregroundStyle(Color.primary)
                    Button("反选") {
                        replaceSelection(Set(shown.map(\.id)).subtracting(selection.ids))
                    }.foregroundStyle(Color.primary).padding(.leading,8)
                    Spacer()
                } else {
                    Text("\(shown.count) 项可见").monospacedDigit().help("全部结果 \(results.count) 项 · "+sizeText(results.bytes))
                    if shown.count == results.count { Text("·  "+sizeText(results.bytes)).monospacedDigit() }
                    Spacer(minLength:0)
                    if m.canStack && !shown.isEmpty && (!results.stacks.isEmpty || (!m.foldSimilar && !m.relations.folded.isEmpty)) {
                        let collapsed = results.stacks.values.filter { !$0.expanded }.count
                        Button {
                            if m.foldSimilar && collapsed == 0 {
                                m.expandedStacks.removeAll()
                                m.selected = nil
                            }
                            else { m.toggleStacks() }
                        } label:{
                            Label(collapsed > 0 ? "已折叠 \(collapsed) 组" : "折叠相似照片",
                                  systemImage:collapsed > 0 ? "square.stack.fill" : "square.stack")
                        }.fixedSize().foregroundStyle(Color.accentInk)
                            .help(collapsed > 0 ? "展开全部相似照片，保留所有原件" : "自动叠放同一天的相似照片")
                        Spacer()
                    }
                }
                if m.grid && !shown.isEmpty {
                    Divider().frame(height:14).padding(.horizontal,3)
                    GalleryZoomBar(layout:layout,set:zoom) { delta in
                        zoom(max(1,layout.columns+delta))
                    }
                }
            }.font(KeptUI.caption).foregroundStyle(Color.muted).frame(height:46)
        }.padding(.horizontal,24).background(Color.plane)
    }

    private func browser(_ shown:[Asset],active:String?,selection:ProjectSelection,stacks:[String:GalleryResults.Stack] = [:]) -> some View {
        let days = m.pictureQuery != nil ? [GalleryDay(id:"picture",title:"相似画面",items:shown)] :
            m.smartScope?.bySize == true ? [GalleryDay(id:"size",title:"按体积从大到小",items:shown)] :
            GalleryDay.groups(shown,trash:m.section == .trash)
        let compact = m.grid && layout.compact
        let titles = Dictionary(uniqueKeysWithValues:m.cat.groups.map { ($0.id,m.cat.storageTitle($0)) })
        let palette = StorageMarkTint.palette(m.cat.groups)
        let tracks = Array(repeating:GridItem(.flexible(),spacing:layout.gap),count:m.grid ? layout.columns : 1)
        return GeometryReader { size in
            ScrollViewReader { reader in
                KeptScrollView(gutter:.padded) {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(days) { day in
                            let list = day.items
                            HStack(spacing:9) {
                                Text(day.title).font(.system(size:compact ? 13 : 14,weight:.semibold))
                                if m.section != .trash, m.pictureQuery == nil, let place = list.first?.place, !place.isEmpty, list.allSatisfy({ $0.place == place }) {
                                    Label(place,systemImage:"mappin").font(KeptUI.caption).foregroundStyle(Color.muted)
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
                            }.lineLimit(1).padding(.top,compact ? 12 : 20).padding(.bottom,compact ? 8 : 12)
                            LazyVGrid(columns:tracks,spacing:m.grid ? (compact ? 7 : captions ? 16 : 11) : 5) {
                                ForEach(list) { a in
                                    item(a,active:active,selection:selection,stack:stacks[a.id],titles:titles,palette:palette)
                                }
                            }
                        }
                    }
                        // A system scroller can briefly report its legacy width
                        // while the settings overlay changes focus. Keep row
                        // heights and marquee coordinates tied to the viewport.
                        .frame(width:size.size.width)
                        .padding(.bottom,24).padding(.horizontal,18)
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
                }.padding(.horizontal,-18).id(GalleryScope(m))
                    .focusable().focused($galleryFocused).focusEffectDisabled()
                    .onKeyPress(keys:[.leftArrow,.rightArrow,.upArrow,.downArrow,.space,.return]) { event in
                        guard galleryFocused, !focused, !m.busy, !m.importWorking, m.panel == nil,
                              m.settingsPage == nil, event.modifiers.intersection([.command,.option,.control,.shift]).isEmpty
                        else { return .ignored }
                        return handleKey(event.key,shown:shown,active:active,reader:reader)
                    }
                    .onChange(of:size.size.width,initial:true) { _,width in
                        galleryWidth = width
                    }
                    .onChange(of:showsInspector) { _,_ in
                        if let active, viewport.fullyVisible(active) {
                            DispatchQueue.main.async { reader.scrollTo(active,anchor:.center) }
                        }
                    }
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
                        galleryFocused = true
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

    @ViewBuilder private func item(_ a:Asset,active:String?,selection:ProjectSelection,stack:GalleryResults.Stack?,titles:[GroupID:String],palette:[GroupID:StorageMarkTint]) -> some View {
        let checked = selection.ids.contains(a.id)
        let selected = selecting ? checked : a.id == active
        let evidence = GalleryEvidence(a,year:m.current,titles:titles,palette:palette)
        let badge = selecting ? nil : stack
        let spoken:String = m.section == .trash ? "可恢复" : evidence.status+"，"+evidence.detail
        let content = Group {
            if m.grid { Tile(m:m,item:a,selected:selected,selecting:selecting,layout:layout,captions:captions,evidence:evidence,hasStack:badge != nil) }
            else { line(a,selected,evidence) }
        }.contentShape(Rectangle())
            .overlay(alignment:.bottomLeading) {
                if let stack = badge {
                    StackBadge(stack:stack,compact:m.grid && layout.compact) { m.toggleStack(stack,cover:a.id) }
                        .padding(.leading,m.grid ? 6 : 9)
                        .padding(.bottom,m.grid && captions ? 28 : 6)
                }
            }
        let cell = content.accessibilityElement(children:.contain)
            .accessibilityLabel(a.name+"，"+a.kind.rawValue)
            .accessibilityValue(spoken)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction(named:"预览") { preview(a) }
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
        if !checked, a.deleted == nil, a.kind != .video {
            Button("以图搜图") { m.findVersions(a) }.disabled(m.busy || m.importWorking)
        }
        Button(checked ? "取消选择此项" : (selecting ? "加入选择" : "选择")) {
            replaceSelection(checked ? batch.subtracting([a.id]) : batch.union([a.id]))
        }.disabled(m.busy || m.importWorking)
        Divider()
        if a.deleted == nil {
            Button(allStarred ? "取消收藏" : "加入收藏") { m.setFavorite(!allStarred,for:ids) }
                .disabled(m.busy || m.importWorking)
            Button(ids.count > 1 ? "导出所选原片…" : "导出原片…") { m.openExport(ids) }
                .disabled(m.busy || m.importWorking)
            if checked {
                Menu("设置相册") {
                    BatchProjectItems(m:m,selection:selection) { creatingFor = selection }
                }.disabled(m.busy || m.importWorking)
                    .help("可加入多本相册，移出只影响所选相册")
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
    private func handleKey(_ key:KeyEquivalent,shown:[Asset],active:String?,reader:ScrollViewProxy) -> KeyPress.Result {
        guard let item = shown.first(where:{ $0.id == active }) ?? shown.first else { return .ignored }
        if key == .space || key == .return {
            if selecting && !batch.contains(item.id) { return .ignored }
            preview(item)
            return .handled
        }
        guard !selecting, let here = shown.firstIndex(where:{ $0.id == item.id }) else { return .ignored }
        let stride = m.grid ? layout.columns : 1
        let offset = key == .upArrow ? -stride : key == .downArrow ? stride : key == .leftArrow ? -1 : 1
        let next = max(0,min(shown.count-1,here+offset))
        let id = shown[next].id
        m.selected = id
        if !viewport.fullyVisible(id) { reader.scrollTo(id,anchor:.center) }
        return .handled
    }

    private func select(_ asset:Asset,active:String?) {
        focused = false
        galleryFocused = true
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
    private func line(_ a:Asset,_ selected:Bool,_ evidence:GalleryEvidence) -> some View {
        HStack(spacing:12) {
            if selecting {
                Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size:17)).foregroundStyle(selected ? Color.accentInk : Color.muted)
            }
            GalleryThumbnail(m:m,item:a,selecting:selecting)
                .frame(width:66,height:44).clipShape(RoundedRectangle(cornerRadius:5))
            VStack(alignment:.leading,spacing:3) {
                Text(a.name).lineLimit(1).truncationMode(.middle).help(a.name)
                Text(a.kind.rawValue + " · \(a.files.count) 个文件").font(KeptUI.caption).foregroundStyle(Color.muted)
            }
            Spacer(minLength:0)
            Text(sizeText(a.bytes)).monospacedDigit().foregroundStyle(Color.muted).frame(width:76,alignment:.trailing)
            if m.section != .trash {
                if !evidence.markers.isEmpty {
                    StorageMarks(evidence:evidence,compact:galleryWidth < 625).help(evidence.detail)
                }
                Text(evidence.status).font(KeptUI.caption).lineLimit(1).frame(width:104,alignment:.trailing)
                    .foregroundStyle(evidence.warning == nil ? Color.muted : .warn).help(evidence.detail)
            }
        }.padding(7).background(selected ? KeptUI.selection : Color.clear,in:RoundedRectangle(cornerRadius:8))
            .overlay { if selected { RoundedRectangle(cornerRadius:8).strokeBorder(Color.accentInk.opacity(0.5)) } }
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
        ChoiceMenu(label:"位置",value:m.source?.name ?? "全部位置",tint:m.sourceID == nil ? .ink : .accentInk) {
            MenuChoices("位置",selection:$m.sourceID) {
                Text("全部位置").tag(nil as String?)
                ForEach(m.cat.sources) { source in
                    Label(source.displayName,systemImage:source.symbol).tag(Optional(source.id))
                }
            }
        }.frame(maxWidth:104)
            .onChange(of:m.sourceID) { _,_ in m.selected = nil }
            .help("只筛选 Mac 上的历史记录，不连接设备")
    }
}
