import SwiftUI
import UniformTypeIdentifiers

func captureYearTitle(_ year:Int) -> String {
    switch year {
    case 0: return "全部年份"
    case -1: return "时间待确认"
    default: return "\(year) 年"
    }
}

struct CaptureYearFilter:View {
    @ObservedObject var m:Model
    var body:some View {
        let years = Set(m.all.lazy.map(\.year)).map { $0 == 0 ? -1 : $0 }
        ChoiceMenu(label:"拍摄年份",value:captureYearTitle(m.year),tint:m.year == 0 ? .ink : .accentInk) {
            MenuChoices("拍摄年份",selection:$m.year) {
                Text(captureYearTitle(0)).tag(0)
                ForEach(years.sorted(by:>),id:\.self) { year in
                    Text(captureYearTitle(year)).tag(year)
                }
            }
        }.fixedSize()
            .onChange(of:m.year) { _,_ in m.selected = nil }
    }
}

private struct SidebarCounts {
    var years:[Int:Int] = [:]
    var projects:[UUID:Int] = [:]
    init(_ assets:[Asset]) {
        for asset in assets where asset.deleted == nil {
            let year = asset.year
            years[year == 0 ? -1 : year,default:0] += 1
            for project in asset.projects { projects[project.id,default:0] += 1 }
        }
    }
}

struct ProjectNavigation:View {
    @ObservedObject var m:Model
    @State private var expanded = false
    @State private var creating = false
    @State private var editing:MediaProject?
    @State private var dropTarget:UUID?
    private var browsing:Bool {
        !m.managing && !m.organizing && m.section == .all && m.groupFilter == nil
    }
    var body:some View {
        let counts = SidebarCounts(m.all)
        let years = counts.years.keys.filter { $0 > 0 }.sorted(by:>)
        if !counts.years.isEmpty {
            HStack {
                Text("拍摄年份")
                Spacer()
                if years.count > 4 {
                    Button(expanded ? "收起" : "展开全部") { expanded.toggle() }
                        .foregroundStyle(Color.accentInk)
                }
            }.font(.caption).foregroundStyle(Color.muted)
                .padding(.horizontal,12).padding(.top,14).padding(.bottom,4)
            ForEach(years,id:\.self) { year in
                if expanded || years.prefix(4).contains(year) || (browsing && m.projectID == nil && year == m.year) {
                    yearRow(year,counts)
                }
            }
            if counts.years[-1] != nil { yearRow(-1,counts) }
        }
        HStack {
            Text("相册").font(.caption).foregroundStyle(Color.muted)
            Spacer()
            if !m.cat.projects.isEmpty {
                Button { creating = true } label:{
                    Image(systemName:"plus").foregroundStyle(Color.accentInk)
                        .frame(width:22,height:22).contentShape(Rectangle())
                }.disabled(m.busy).help("新建相册").accessibilityLabel("新建相册")
            }
        }.padding(.leading,12).padding(.trailing,7).padding(.top,12)
            .sheet(isPresented:$creating) { ProjectEditor(m:m) }
            .sheet(item:$editing) { project in ProjectEditor(m:m,project:project) }
        if m.cat.projects.isEmpty {
            SidebarRow(icon:"folder.badge.plus",title:"新建相册",selected:false) { creating = true }
                .disabled(m.busy)
        }
        ForEach(m.cat.projects) { project in
            SidebarRow(icon:project.storesOriginals ? "folder" : "rectangle.stack",title:project.name,selected:browsing && m.projectID == project.id,
                       extra:String(counts.projects[project.id,default:0])) { m.openProject(project.id) }
                .help(project.name + (project.storesOriginals ? " · 原片单独存放" : "") + (project.keepLocal ? " · 保留本地" : "") + "。可拖入素材。")
                .accessibilityHint(project.storesOriginals ? "原片单独存放" : "可加入多本相册")
                .contextMenu {
                    Button("管理相册…") { editing = project }.disabled(m.busy)
                }
                .overlay {
                    if dropTarget == project.id {
                        RoundedRectangle(cornerRadius:8).strokeBorder(Color.accentInk,lineWidth:1.5)
                            .allowsHitTesting(false)
                    }
                }
                .dropDestination(for:ProjectDrag.self) { drags,_ in
                    guard drags.count == 1, let drag = drags.first else { return false }
                    return drag.add(to:project.id,in:m)
                } isTargeted:{ hovering in
                    if hovering && !m.busy { dropTarget = project.id }
                    else if dropTarget == project.id { dropTarget = nil }
                }
        }
    }
    private func yearRow(_ year:Int,_ counts:SidebarCounts) -> some View {
        SidebarRow(icon:year == -1 ? "questionmark.circle" : "calendar",title:captureYearTitle(year),
                   selected:browsing && m.smartScope == nil && m.projectID == nil && m.year == year,
                   extra:String(counts.years[year,default:0])) {
            if !browsing || m.projectID != nil || m.smartScope != nil { m.go(.all) }
            m.panel = nil
            m.year = year
            m.selected = nil
        }
    }
}

// Only catalog IDs cross the drag boundary. No file URL or text representation is offered.
struct ProjectDrag:Transferable,Codable {
    private static let session = UUID()
    private let token:UUID
    private let workspace:UUID
    private let library:UUID
    private let ids:Set<String>
    static var transferRepresentation:some TransferRepresentation {
        CodableRepresentation(contentType:UTType(exportedAs:"local.shawn.kept.project-selection",conformingTo:.data))
            .visibility(.ownProcess)
    }
    @MainActor init(m:Model,ids:Set<String>) {
        token = Self.session
        workspace = m.cat.workspaceID
        library = m.cat.current.id
        self.ids = ids
    }
    @MainActor func add(to id:UUID,in m:Model) -> Bool {
        guard token == Self.session, workspace == m.cat.workspaceID, library == m.cat.current.id,
              !m.busy, !m.importWorking, !ids.isEmpty,
              let project = m.cat.projects.first(where:{ $0.id == id }) else { return false }
        let current = m.visible.filter { ids.contains($0.id) && $0.deleted == nil }
        guard current.count == ids.count else { return false }
        let missing = Set(current.filter { !$0.belongs(to:id) }.map(\.id))
        if missing.isEmpty {
            m.note("所选素材已在「\(project.name)」中")
            return true
        }
        do {
            try m.assignProject(id,to:missing)
            m.note("已将 \(missing.count) 项加入「\(project.name)」，原件位置未变")
            return true
        } catch {
            m.note(error.localizedDescription)
            return false
        }
    }
}

struct ProjectSelection:Identifiable {
    let id = UUID()
    let ids:Set<String>
    let counts:[UUID:Int]
    let hasProjectFiles:Bool
    init(_ assets:[Asset]) {
        ids = Set(assets.map(\.id))
        counts = SidebarCounts(assets).projects
        hasProjectFiles = assets.contains { asset in
            asset.locations.contains { $0.source.storesOriginals(inSample:asset.sample) && $0.copy.primary.contains("/项目/") }
        }
    }
}

private struct ArchiveActions:View {
    @ObservedObject var m:Model
    let selection:ProjectSelection
    var body:some View {
        let common = m.cat.projects.filter { $0.storesOriginals && selection.counts[$0.id] == selection.ids.count }
        if !selection.ids.isEmpty && (!common.isEmpty || selection.hasProjectFiles) {
            Divider()
            Menu("原片归档") {
                Button("按拍摄年月…") { m.offerArchive(selection.ids,project:nil) }
                ForEach(common) { project in
                    Button("存入「\(project.name)」…") { m.offerArchive(selection.ids,project:project.id) }
                }
            }
        }
    }
}

struct BatchProjectItems:View {
    @ObservedObject var m:Model
    let selection:ProjectSelection
    let create:() -> Void
    var body:some View {
        ForEach(m.cat.projects) { project in
            let n = selection.counts[project.id,default:0]
            if n < selection.ids.count {
                Button("加入「\(project.name)」") {
                    m.perform { try m.assignProject(project.id,to:selection.ids) }
                }
            }
            if n > 0 {
                Button("从「\(project.name)」移出 \(n) 项") {
                    m.perform {
                        let included = Set(m.all.filter { selection.ids.contains($0.id) && $0.belongs(to:project.id) }.map(\.id))
                        try m.assignProject(project.id,to:included,removing:true)
                    }
                }
            }
        }
        Divider()
        Button("新建相册并加入…",action:create)
        ArchiveActions(m:m,selection:selection)
    }
}

struct ProjectHeader:View {
    @ObservedObject var m:Model
    let project:MediaProject
    @State private var editing = false
    var body:some View {
        HStack(spacing:12) {
            Toggle("保留本地",isOn:Binding(get:{ project.keepLocal },set:{ keep in
                var updated = project
                updated.keepLocal = keep
                m.perform { try m.saveProject(updated) }
            })).toggleStyle(.switch).controlSize(.small)
                .help("任一相册要求保留，原件就不会列入可释放清单。")
            Spacer(minLength:4)
            Button { m.openExport([],project:project.id) } label:{
                Label("导出相册…",systemImage:"square.and.arrow.up")
            }.buttonStyle(ActionStyle())
                .disabled(m.importWorking || !m.all.contains { $0.deleted == nil && $0.belongs(to:project.id) })
                .help("导出整本相册，包括筛选外和折叠的素材")
            Button { editing = true } label:{
                Label("管理相册",systemImage:"slider.horizontal.3")
            }.foregroundStyle(Color.accentInk).fixedSize()
        }.disabled(m.busy)
            .sheet(isPresented:$editing) { ProjectEditor(m:m,project:project) }
    }
}

struct EmptyProjectView:View {
    @ObservedObject var m:Model
    let project:MediaProject
    var body:some View {
        let filtered = m.all.contains { $0.deleted == nil && $0.belongs(to:project.id) }
        VStack(spacing:14) {
            Image(systemName:filtered ? "rectangle.and.text.magnifyingglass" : "folder")
                .font(.system(size:38))
            Text(filtered ? "没有符合条件的素材" : "相册里还没有素材")
            if !filtered {
                Text("在素材详情的「所属相册」中选择这本相册。不同年份和位置的素材都可以加入。")
                    .font(.callout).multilineTextAlignment(.center).frame(maxWidth:350)
            }
            Button(filtered ? "清除筛选" : "浏览全部素材") {
                if filtered { m.openProject(project.id) } else { m.go(.all) }
            }.buttonStyle(ActionStyle())
        }.frame(maxWidth:.infinity,maxHeight:.infinity).foregroundStyle(Color.muted)
    }
}

private struct ProjectPicker:View {
    @ObservedObject var m:Model
    let a:Asset
    var body:some View {
        ForEach(m.cat.projects) { project in
            Toggle(project.name,isOn:Binding(get:{ a.belongs(to:project.id) },set:{ included in
                m.perform { try m.assignProject(project.id,to:[a.id],removing:!included) }
            }))
        }
    }
}

struct ProjectActions:View {
    @ObservedObject var m:Model
    let a:Asset
    let create:() -> Void
    var body:some View {
        Menu("所属相册") {
            ProjectPicker(m:m,a:a)
            Divider()
            Button("新建相册并加入…",action:create)
            ArchiveActions(m:m,selection:ProjectSelection([a]))
        }.disabled(m.busy || m.importWorking || a.deleted != nil)
    }
}

struct ProjectMembershipView:View {
    @ObservedObject var m:Model
    let a:Asset
    @State private var creating = false
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("所属相册").fontWeight(.semibold).fixedSize()
                Spacer()
                ChoiceMenu(label:"所属相册",value:a.projects.isEmpty ? "未加入" : "\(a.projects.count) 本相册",tint:.accentInk) {
                    ProjectPicker(m:m,a:a)
                    Divider()
                    Button("新建相册并加入…") { creating = true }
                    ArchiveActions(m:m,selection:ProjectSelection([a]))
                }
                    .disabled(m.busy || m.importWorking || a.deleted != nil)
                    .help("勾选加入或取消勾选移出，可加入多本相册")
            }
            ForEach(a.projects,id:\.id) { project in
                Button { m.openProject(project.id) } label:{
                    Label(project.name+(a.archiveProject == project.name ? " · 原片" : ""),systemImage:project.keepLocal ? "pin" : "folder")
                        .lineLimit(1).truncationMode(.middle)
                }.help(project.name + (project.keepLocal ? " · 保留本地" : ""))
            }
            if a.retainedBy != nil {
                Text("带图钉的相册要求保留本地").font(KeptUI.caption).foregroundStyle(Color.muted)
            }
        }.font(.system(size:12))
            .sheet(isPresented:$creating) { ProjectEditor(m:m,adding:[a.id]) }
    }
}

struct ProjectEditor:View {
    @ObservedObject var m:Model
    let project:MediaProject?
    let adding:Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var draft:MediaProject
    @State private var confirming = false
    @State private var error = ""
    @FocusState private var focused:Bool

    init(m:Model,project:MediaProject? = nil,adding:Set<String> = []) {
        self.m = m
        self.project = project
        self.adding = adding
        _draft = State(initialValue:project ?? MediaProject(name:"",separateFolder:false))
    }
    private var name:String { draft.name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var validation:String? {
        if draft.storesOriginals && !name.isEmpty && !ArchiveRule.validProject(name) { return "此名称不能用作文件夹名。" }
        if !name.isEmpty && !Catalog.validateName(name) {
            return "相册名最多 80 字，不能含斜线或控制字符。"
        }
        if m.cat.projects.contains(where:{ $0.id != draft.id && $0.name.lowercased() == name.lowercased() }) {
            return "已有同名相册，请换一个名称。"
        }
        return nil
    }
    private var valid:Bool { !m.busy && !m.importWorking && !name.isEmpty && validation == nil }
    private var saveTitle:String {
        if project != nil { return "保存" }
        return adding.isEmpty ? "创建相册" : "创建并加入"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(project == nil ? "新建相册" : "管理相册").font(.title2.bold())
            Text("同一素材可加入多本相册。加入或移出相册不会复制、移动或删除原件。")
                .foregroundStyle(Color.muted).font(.callout).fixedSize(horizontal:false,vertical:true)
            TextField("相册名称",text:$draft.name).textFieldStyle(.roundedBorder)
                .controlSize(.large).focused($focused).onChange(of:draft.name) { _,_ in error = "" }
            if let validation {
                Text(validation).font(.caption).foregroundStyle(Color.warn)
            }
            VStack(alignment:.leading,spacing:6) {
                if project == nil || (project?.archiveIDs ?? []).isEmpty {
                    Toggle("将原片存入同名文件夹",isOn:Binding(get:{ draft.storesOriginals },set:{ draft.separateFolder = $0 })).toggleStyle(.checkbox)
                }
                Toggle("保留相册使用的本地原件",isOn:$draft.keepLocal).toggleStyle(.checkbox)
                Text("任一相册开启时，相关原件都不会列入可释放清单。关闭不会删除文件。")
                    .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            }
            if !error.isEmpty { Text(error).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true) }
            HStack {
                if project != nil {
                    Button("删除相册…") { confirming = true }
                        .buttonStyle(ActionStyle(danger:true)).disabled(m.busy)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Button(saveTitle,action:save).keyboardShortcut(.defaultAction)
                    .buttonStyle(ActionStyle(primary:true)).disabled(!valid).opacity(valid ? 1 : 0.46)
            }.padding(.top,8)
        }.padding(24).frame(width:426).background(Color.shelf).tint(Color.accentInk)
            .onAppear { focused = true }
            .alert("删除「\(project?.name ?? "")」？",isPresented:$confirming) {
                Button("取消",role:.cancel) {}
                Button("删除相册",role:.destructive) {
                    do {
                        try m.deleteProject(draft.id)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
            } message:{
                Text("将解除相关目录和导入批次与此相册的关联，移除此相册的本地保留设置。原文件、年份归类和其他相册都不受影响。")
            }
    }
    private func save() {
        guard valid else { return }
        do {
            var value = draft
            value.name = name
            try m.saveProject(value,adding:adding)
            if project == nil && adding.isEmpty { m.openProject(value.id) }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
