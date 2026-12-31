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
        Menu {
            Picker("拍摄年份",selection:$m.year) {
                Text(captureYearTitle(0)).tag(0)
                ForEach(years.sorted(by:>),id:\.self) { year in
                    Text(captureYearTitle(year)).tag(year)
                }
            }.pickerStyle(.inline).labelsHidden()
        } label:{
            HStack(spacing:5) {
                Text(captureYearTitle(m.year))
                Image(systemName:"chevron.down").font(.caption2)
            }.foregroundStyle(m.year == 0 ? Color.primary : .accentInk)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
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
            if let id = asset.project?.id { projects[id,default:0] += 1 }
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
            Text("项目").font(.caption).foregroundStyle(Color.muted)
            Spacer()
            if !m.cat.projects.isEmpty {
                Button { creating = true } label:{
                    Image(systemName:"plus").foregroundStyle(Color.accentInk)
                        .frame(width:22,height:22).contentShape(Rectangle())
                }.disabled(m.busy).help("新建项目").accessibilityLabel("新建项目")
            }
        }.padding(.leading,12).padding(.trailing,7).padding(.top,12)
            .sheet(isPresented:$creating) { ProjectEditor(m:m) }
            .sheet(item:$editing) { project in ProjectEditor(m:m,project:project) }
        if m.cat.projects.isEmpty {
            SidebarRow(icon:"folder.badge.plus",title:"新建项目",selected:false) { creating = true }
                .disabled(m.busy)
        }
        ForEach(m.cat.projects) { project in
            SidebarRow(icon:"folder",title:project.name,selected:browsing && m.projectID == project.id,
                       extra:String(counts.projects[project.id,default:0])) { m.openProject(project.id) }
                .help(project.name + (project.keepLocal ? " · 保留本地" : "") + "。可拖入素材。")
                .contextMenu {
                    Button("管理项目…") { editing = project }.disabled(m.busy)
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
        let missing = Set(current.filter { $0.project?.id != id }.map(\.id))
        if missing.isEmpty {
            m.note("所选素材已在「\(project.name)」中")
            return true
        }
        do {
            try m.assignProject(id,to:missing)
            m.note("已将 \(missing.count) 项加入「\(project.name)」")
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
    let assigned:Set<String>
    init(_ assets:[Asset]) {
        ids = Set(assets.map(\.id))
        assigned = Set(assets.filter { $0.project != nil }.map(\.id))
    }
}

struct BatchProjectMenus:View {
    @ObservedObject var m:Model
    let selection:ProjectSelection
    let create:() -> Void
    var body:some View {
        Menu("设置项目") {
            Button("仅按年度") {
                m.perform { try m.assignProject(nil,to:selection.assigned) }
            }.disabled(selection.assigned.isEmpty)
            Divider()
            ForEach(m.cat.projects) { project in
                Button(project.name) {
                    m.perform {
                        try m.assignProject(project.id,to:selection.ids)
                        m.note("已将 \(selection.ids.count) 项归入「\(project.name)」")
                    }
                }
            }
            Divider()
            Button("新建项目并归入…",action:create)
        }.disabled(m.busy || m.importWorking)
            .help("选定项目会替换原项目归属，拍摄年度不变")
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
            Text(project.keepLocal ? "项目原件不会列入可释放清单" : "按年度保留规则处理原件")
                .font(.caption).foregroundStyle(Color.muted)
            Spacer(minLength:4)
            Button { editing = true } label:{
                Label("管理项目",systemImage:"slider.horizontal.3")
            }.foregroundStyle(Color.accentInk).fixedSize()
        }.disabled(m.busy)
            .sheet(isPresented:$editing) { ProjectEditor(m:m,project:project) }
    }
}

struct EmptyProjectView:View {
    @ObservedObject var m:Model
    let project:MediaProject
    var body:some View {
        let filtered = m.all.contains { $0.deleted == nil && $0.project?.id == project.id }
        VStack(spacing:14) {
            Image(systemName:filtered ? "rectangle.and.text.magnifyingglass" : "folder")
                .font(.system(size:38))
            Text(filtered ? "没有符合条件的素材" : "项目里还没有素材")
            if !filtered {
                Text("在素材详情的「所属项目」中选择这个项目。不同年份和位置的素材都可以加入。")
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
        Picker("所属项目",selection:Binding<UUID?>(get:{ a.project?.id },set:{ id in
            guard id != a.project?.id else { return }
            m.perform { try m.assignProject(id,to:[a.id]) }
        })) {
            Text("仅按年度").tag(nil as UUID?)
            ForEach(m.cat.projects) { project in Text(project.name).tag(Optional(project.id)) }
        }.labelsHidden().pickerStyle(.inline)
    }
}

struct ProjectActions:View {
    @ObservedObject var m:Model
    let a:Asset
    let create:() -> Void
    var body:some View {
        Menu("所属项目") {
            ProjectPicker(m:m,a:a)
            Divider()
            Button("新建项目并归入…",action:create)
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
                Text("所属项目").fontWeight(.semibold).fixedSize()
                Spacer()
                Menu {
                    ProjectPicker(m:m,a:a)
                    Divider()
                    Button("新建项目并归入…") { creating = true }
                } label:{
                    HStack(spacing:5) {
                        Text(a.project?.name ?? "仅按年度").lineLimit(1).truncationMode(.middle)
                        Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
                    }.foregroundStyle(Color.accentInk)
                }.menuIndicator(.hidden).fixedSize(horizontal:false,vertical:true)
                    .disabled(m.busy || m.importWorking || a.deleted != nil)
                    .help("每项素材只能归入一个项目，拍摄年度不变")
            }
            if let project = a.project {
                Button { m.openProject(project.id) } label:{
                    Label("查看项目",systemImage:"folder")
                }.help(project.name)
                if project.keepLocal {
                    Label("项目使用中 · 保留本地",systemImage:"pin")
                        .font(.caption).foregroundStyle(Color.accentInk)
                }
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
        _draft = State(initialValue:project ?? MediaProject(name:""))
    }
    private var name:String { draft.name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var validation:String? {
        if !name.isEmpty && !ArchiveRule.usableProject(name) {
            return "项目名须适合作为普通文件夹名称，不能以点开头或含斜线。"
        }
        if m.cat.projects.contains(where:{ $0.id != draft.id && $0.name.lowercased() == name.lowercased() }) {
            return "已有同名项目，请换一个名称。"
        }
        return nil
    }
    private var valid:Bool { !m.busy && !m.importWorking && !name.isEmpty && validation == nil }
    private var saveTitle:String {
        if project != nil { return "保存" }
        return adding.isEmpty ? "创建项目" : "创建并加入"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(project == nil ? "新建项目" : "管理项目").font(.title2.bold())
            Text("每项素材只能归入一个项目。改选会替换原项目归属，拍摄年度不变，已有文件不搬动。")
                .foregroundStyle(Color.muted).font(.callout).fixedSize(horizontal:false,vertical:true)
            TextField("项目名称",text:$draft.name).textFieldStyle(.roundedBorder)
                .controlSize(.large).focused($focused).onChange(of:draft.name) { _,_ in error = "" }
            if let validation {
                Text(validation).font(.caption).foregroundStyle(Color.warn)
            }
            VStack(alignment:.leading,spacing:6) {
                Toggle("保留项目使用的本地原件",isOn:$draft.keepLocal).toggleStyle(.checkbox)
                Text("开启后，这些原件不会列入可释放清单。关闭不会立即删除文件。")
                    .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            }
            if !error.isEmpty { Text(error).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true) }
            HStack {
                if project != nil {
                    Button("删除项目…") { confirming = true }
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
                Button("删除项目",role:.destructive) {
                    do {
                        try m.deleteProject(draft.id)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
            } message:{
                Text("将解除相关目录和导入批次与此项目的关联，移除此项目的本地保留设置。原文件、年份归类和其他项目都不受影响。")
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
