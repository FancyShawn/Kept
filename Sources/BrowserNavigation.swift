import SwiftUI

// Navigation is ephemeral and scoped to one window and one library. A history
// entry never stores Asset, source paths, or a multi-selection for an action.
@MainActor @Observable
final class BrowserNavigation {
    struct Route:Equatable {
        let library:UUID
        let workspace:UUID
        let demo:Bool
        let section:SectionID
        let page:SmartPage
        let project:UUID?
        let scope:UUID?
        let group:GroupID?
        let gap:BackupGap?
        let storage:Bool
        let organizing:Bool
        let picture:UUID?
        let year:Int
        let kind:Kind
        let source:String?
        let folder:String
        let search:String
        let selected:String?
        let hideFavorites:Bool
        let expanded:Set<String>

        @MainActor init(_ m:Model) {
            library = m.cat.current.id
            workspace = m.cat.workspaceID
            demo = m.demo
            section = m.section
            page = m.smartPage
            project = m.projectID
            scope = m.smartScope?.id
            group = m.groupFilter?.id
            gap = m.groupFilter?.gap
            storage = m.managing
            organizing = m.organizing
            picture = m.pictureQuery?.id
            year = m.year
            kind = m.kind
            source = m.sourceID
            folder = m.sourceFolder
            search = m.search
            selected = m.selected
            hideFavorites = m.hideFavorites
            expanded = m.expandedStacks
        }

        func samePage(as other:Self) -> Bool {
            section == other.section && page == other.page && project == other.project &&
            scope == other.scope && group == other.group && gap == other.gap &&
            storage == other.storage && organizing == other.organizing &&
            picture == other.picture && year == other.year
        }
    }

    private struct Entry {
        var route:Route
        let collection:SmartScope?
        let picture:PictureQuery?
    }
    private var current:Entry?
    private var back = [Entry]()
    private var forward = [Entry]()
    var canGoBack:Bool { !back.isEmpty }
    var canGoForward:Bool { !forward.isEmpty }
    var expandedSections = Set<String>()
    var discoveryAnchor:String?
    var tagSearch:String?

    func update(_ m:Model) {
        let route = Route(m)
        if tagSearch != route.search { tagSearch = nil }
        defer { current = Entry(route:route,collection:m.smartScope,picture:m.pictureQuery) }
        guard let previous = current else { return }
        let old = previous.route
        if old.workspace != route.workspace || old.library != route.library || old.demo != route.demo {
            back.removeAll()
            forward.removeAll()
            expandedSections.removeAll()
            discoveryAnchor = nil
            tagSearch = nil
        } else if !old.samePage(as:route) {
            back.append(previous)
            if back.count > 20 { back.removeFirst() }
            forward.removeAll()
        }
    }

    func move(_ m:Model,backward:Bool) {
        guard !m.busy, !m.importWorking, !m.previewing, let previous = current,
              let target = backward ? back.popLast() : forward.popLast() else { return }
        let route = target.route
        guard route.workspace == m.cat.workspaceID, route.library == m.cat.current.id,
              route.demo == m.demo else { return }
        guard route.project.map({ id in m.cat.projects.contains { $0.id == id } }) ?? true,
              route.group.map({ m.cat.group($0) != nil }) ?? true,
              route.source.map({ id in m.cat.sources.contains { $0.id == id } }) ?? true,
              target.picture?.assetID.map({ id in m.all.contains { $0.id == id && $0.deleted == nil } }) ?? true
        else { m.note("原来的位置或素材已移除"); return }
        if backward { forward.append(previous) } else { back.append(previous) }
        current = target
        m.go(route.section,source:route.source)
        m.sourceFolder = route.folder
        m.smartPage = route.page
        m.smartScope = target.collection
        m.pictureQuery = target.picture
        m.projectID = route.project
        m.managing = route.storage
        m.organizing = route.organizing
        if let group = route.group, let gap = route.gap { m.groupFilter = (group,gap) }
        m.search = route.search
        m.kind = route.kind
        m.year = route.year
        m.hideFavorites = route.hideFavorites
        m.expandedStacks = route.expanded
        if let id = route.selected, m.visible.contains(where:{ $0.id == id }) { m.selected = id }
    }
}

struct BrowserArrows:View {
    @ObservedObject var m:Model
    let navigation:BrowserNavigation
    var body:some View {
        HStack(spacing:4) {
            Button { navigation.move(m,backward:true) } label:{ Image(systemName:"chevron.left") }
                .buttonStyle(IconActionStyle()).keyboardShortcut("[").disabled(!navigation.canGoBack)
                .accessibilityLabel("后退").help("后退 (⌘[)")
            Button { navigation.move(m,backward:false) } label:{ Image(systemName:"chevron.right") }
                .buttonStyle(IconActionStyle()).keyboardShortcut("]").disabled(!navigation.canGoForward)
                .accessibilityLabel("前进").help("前进 (⌘])")
        }.disabled(m.busy || m.importWorking || m.previewing)
    }
}

struct BrowserSearch:View {
    @ObservedObject var m:Model
    var focus:FocusState<Bool>.Binding
    let width:CGFloat
    private var label:String {
        if width >= 258 { return "搜索照片、日期或标签" }
        return width >= 164 ? "搜索照片或标签" : "搜索"
    }

    var body:some View {
        HStack(spacing:width < 210 ? 5 : 8) {
            if m.search.isEmpty || width >= 210 {
                Image(systemName:"magnifyingglass").accessibilityHidden(true)
                    .onTapGesture { focus.wrappedValue = true }
            }
            TextField(label,text:$m.search)
                .textFieldStyle(.plain).focused(focus).foregroundStyle(Color.ink)
                .accessibilityLabel("搜索当前图库范围")
                .help("试试「今年的连拍」「没有备份的截图」或 2025 海滩。输入 #海滩 只匹配标签。")
                .onSubmit { focus.wrappedValue = false }
                .onExitCommand {
                    if !m.search.isEmpty { m.search = "" } else { focus.wrappedValue = false }
                }
            if !m.search.isEmpty {
                Button { m.search = "" } label:{ Image(systemName:"xmark.circle.fill") }
                    .accessibilityLabel("清除搜索").help("清除搜索")
            } else if !focus.wrappedValue && width >= 258 {
                Text("⌘ F").font(.system(size:11)).padding(.horizontal,5).padding(.vertical,2)
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:4)).accessibilityHidden(true)
            }
            PictureSearchButton(m:m)
        }.foregroundStyle(Color.muted).padding(.leading,11).padding(.trailing,5)
            .frame(width:width,height:KeptUI.controlHeight)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius))
            .overlay { if focus.wrappedValue { RoundedRectangle(cornerRadius:KeptUI.controlRadius).strokeBorder(Color.accentInk) } }
            .background { Button("") { focus.wrappedValue = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
    }
}

struct SidebarUtilities:View {
    @ObservedObject var m:Model
    @AppStorage(KeptAppearance.key) private var appearance = KeptAppearance.system
    @Environment(\.colorScheme) private var scheme

    var body:some View {
        HStack(spacing:0) {
            Button { appearance = scheme == .dark ? .light : .dark } label:{
                Image(systemName:scheme == .dark ? "sun.max" : "moon")
            }.buttonStyle(IconActionStyle())
                .accessibilityLabel(scheme == .dark ? "切换到日间" : "切换到夜间")
                .help("切换明暗外观，右键可选跟随系统")
                .contextMenu {
                    MenuChoices("外观",selection:$appearance) {
                        ForEach(KeptAppearance.allCases,id:\.self) { Text($0.title).tag($0) }
                    }
                }
            Button { m.settingsPage = .previews } label:{ Image(systemName:"internaldrive") }
                .buttonStyle(IconActionStyle()).disabled(m.busy || m.previewing)
                .accessibilityLabel("离线预览").help("离线预览 · 查看本机占用或补齐预览")
        }
    }
}
