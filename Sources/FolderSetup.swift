import SwiftUI

struct ProjectDraftPrompt:View {
    let projects:[MediaProject]
    let submit:(MediaProject)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var keep = true
    var body:some View {
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let duplicate = projects.contains { $0.name.lowercased() == title.lowercased() }
        VStack(alignment:.leading,spacing:16) {
            Text("新建项目").font(.title2.bold())
            TextField("项目名称",text:$name).textFieldStyle(.roundedBorder).controlSize(.large)
            Toggle("保留项目使用的本地原件",isOn:$keep).toggleStyle(.checkbox)
            Text(duplicate ? "已有同名项目。" : "保存归属或完成导入后才会创建项目。名称最多 80 字，不能含斜线。")
                .foregroundStyle(duplicate ? Color.warn : Color.muted).font(.callout).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Button("选用项目") {
                    submit(MediaProject(name:title,keepLocal:keep))
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary:true))
                    .disabled(duplicate || !ArchiveRule.usableProject(title))
            }
        }.frame(width:356).padding(24).background(Color.shelf).tint(.accentInk)
    }
}

struct FolderSetup:View {
    @ObservedObject var m:Model
    let source:Source
    @State private var draft:Source
    @State private var review:FolderReview?
    @State private var paths = [String]()
    @State private var filter = ""
    @State private var pending = [MediaProject]()
    @State private var creating = false
    @State private var chosen = ""
    @State private var job:Task<Void,Never>?
    @State private var message = ""
    @State private var failure = ""

    init(m:Model,source:Source) {
        self.m = m
        self.source = source
        _draft = State(initialValue:source)
    }
    private var projects:[MediaProject] { m.cat.projects + pending }
    private var exclusions:Int { draft.folderRules?.values.filter { $0 == .skip }.count ?? 0 }
    private var visiblePaths:[String] {
        filter.isEmpty ? paths : paths.filter { $0.localizedCaseInsensitiveContains(filter) }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                Image(systemName:draft.symbol).font(.title2).foregroundStyle(Color.accentInk)
                VStack(alignment:.leading,spacing:4) {
                    Text(source.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(m.demo ? "演示目录" : source.path).lineLimit(1).truncationMode(.middle)
                        .font(.callout).foregroundStyle(Color.muted).textSelection(.enabled).help(source.path)
                }
                Spacer()
            }
            if let review { summary(review) }
            else if let job {
                HStack(spacing:12) {
                    ProgressView().controlSize(.small)
                    Text(message).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("取消预览") { job.cancel() }.buttonStyle(ActionStyle())
                }.frame(height:150)
                Text("尚未写入相册。取消后将丢弃这次预览。").foregroundStyle(Color.muted)
            } else { rules }
            if !failure.isEmpty { Text(failure).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true) }
            if job == nil {
                HStack {
                    Spacer()
                    Button(review == nil ? "返回" : "修改范围") {
                        failure = ""
                        if review != nil { review = nil } else { m.proposed = nil }
                    }.buttonStyle(ActionStyle())
                    if let review {
                        Button("应用规则") {
                            do { try m.confirmFolder(review) } catch { failure = error.localizedDescription }
                        }.buttonStyle(ActionStyle(primary:true)).disabled(m.busy || m.importWorking)
                    } else {
                        Button("预览变化") { preview() }
                            .buttonStyle(ActionStyle(primary:true)).disabled(m.busy || m.importWorking)
                    }
                }
            }
        }
        .sheet(isPresented:$creating) {
            ProjectDraftPrompt(projects:projects) { project in
                pending.append(project)
                set(.project(project.id),at:chosen)
            }
        }
        .task {
            let root = source
            let list = await Task.detached { Self.paths(in:root) }.value
            if !Task.isCancelled { paths = Set(paths + list).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        }
        .onDisappear { job?.cancel() }
    }

    @ViewBuilder private var rules:some View {
        Text("素材始终按拍摄年份显示。每项可归入一个项目，也可以排除整个子目录。")
            .foregroundStyle(Color.muted)
        HStack {
            Label("整个目录",systemImage:"folder.fill").font(.headline)
            Spacer()
            chooser("")
        }.padding(12).background(Color.surface,in:RoundedRectangle(cornerRadius:10))
        HStack {
            Text("子目录").font(.headline)
            if exclusions > 0 { Text("排除 \(exclusions) 个").foregroundStyle(Color.warn) }
            Spacer()
            if paths.count > 5 { TextField("查找子目录",text:$filter).textFieldStyle(.roundedBorder).frame(width:165) }
        }
        if !paths.isEmpty {
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(visiblePaths,id:\.self) { path in
                        HStack {
                            Image(systemName:"folder").foregroundStyle(Color.muted)
                            Text(path).lineLimit(1).truncationMode(.middle).help(path)
                            Spacer()
                            chooser(path)
                        }.frame(height:37)
                    }
                }.padding(.horizontal,12)
            }.frame(height:min(CGFloat(paths.count)*37,170))
                .background(Color.surface,in:RoundedRectangle(cornerRadius:10))
        } else {
            Text("本机索引里没有可单独设置的子目录。")
                .foregroundStyle(Color.muted).font(.callout)
        }
        Text("根据本机索引预览，不访问原件。重新纳入已跳过的目录后，需手动重扫补齐记录。")
            .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
    }
    private func title(_ rule:FolderRule) -> String {
        switch rule {
        case .year: return "按年份"
        case .skip: return "排除"
        case .project(let id): return projects.first { $0.id == id }?.name ?? "项目已移除"
        }
    }
    private func chooser(_ path:String) -> some View {
        let rule = draft.directoryRule(path)
        let blocked = !path.isEmpty && draft.excludesDirectory((path as NSString).deletingLastPathComponent)
        let inherits = !path.isEmpty && draft.folderRules?[path] == nil
        return Menu {
            if !path.isEmpty { Button("跟随上级") { set(nil,at:path) } }
            Button("按年份") { set(.year,at:path) }
            if !path.isEmpty { Button("排除这个子目录") { set(.skip,at:path) } }
            Divider()
            ForEach(projects) { project in
                Button("加入「"+project.name+"」") { set(.project(project.id),at:path) }
            }
            Button("新建项目…") { chosen = path; creating = true }
        } label:{
            HStack {
                Text(blocked ? "上级已排除" : (inherits ? "跟随 · " : "")+title(rule)).lineLimit(1).truncationMode(.middle)
                Image(systemName:"chevron.down").font(.caption2)
            }.foregroundStyle(rule == .skip ? Color.warn : (inherits ? Color.muted : Color.accentInk))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(maxWidth:215,alignment:.trailing)
            .disabled(blocked)
    }
    private func set(_ rule:FolderRule?,at path:String) {
        var table = draft.folderRules ?? [:]
        table[path] = rule
        draft.folderRules = table.isEmpty ? nil : table
    }
    nonisolated private static func paths(in source:Source) -> [String] {
        var list = Set((source.folderRules ?? [:]).keys)
        list.remove("")
        for copy in source.copies + (source.previousCopies ?? []) {
            var current = ""
            for part in copy.primary.split(separator:"/").dropLast() {
                current += (current.isEmpty ? "" : "/")+part
                list.insert(current)
            }
        }
        return Array(list)
    }
    private func preview() {
        failure = ""
        guard m.existingLocations.contains(where:{ $0.id == draft.id && $0.path == draft.path }) else {
            failure = "位置已变化，请返回存储管理。"
            return
        }
        let additions = pending.filter { draft.folderRules?.values.contains(.project($0.id)) == true }
        let library = m.cat, existing = m.all, cache = m.store.cache
        message = "正在预览变化…"
        let request = draft
        job = Task {
            let work = Task.detached(priority:.userInitiated) {
                try await FolderReview.prepare(request,projects:additions,catalog:library,existing:existing,cache:cache) { text in
                    Task { @MainActor in message = text }
                }
            }
            defer { job = nil }
            do {
                let result = try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                try Task.checkCancellation()
                review = result
            } catch is CancellationError { message = "" }
            catch { failure = error.localizedDescription }
        }
    }
    private func summary(_ value:FolderReview) -> some View {
        let assignments = projects.filter { draft.folderRules?.values.contains(.project($0.id)) == true }
        let years = value.years.map { $0 == 0 ? "待确认" : String($0) }.joined(separator:"、")
        return VStack(alignment:.leading,spacing:14) {
            Text("预览规则变化").font(.headline)
            HStack(spacing:12) {
                count("新增素材",value.added)
                count("项目归属变化",value.regrouped)
                count("从相册隐藏",value.hidden)
                count("疑似缺件",value.issues)
                count("日期待核对",value.dates)
            }
            Text("目录内共 \(value.total) 项唯一素材 · 排除 \(exclusions) 个子目录")
            if !years.isEmpty { Text("拍摄年份  "+years).lineLimit(2).help(years).foregroundStyle(Color.muted) }
            if !assignments.isEmpty {
                Text("关联项目  "+assignments.map { item in
                    item.name + (value.projects.contains(where:{ $0.id == item.id }) ? "（新建）" : "")
                }.joined(separator:"、")).lineLimit(2).foregroundStyle(Color.accentInk)
            }
            Divider()
            Text("排除会隐藏对应记录，其他位置的副本仍保留。恢复范围后，可手动重扫。")
                .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
        }.padding(.vertical,6)
    }
    private func count(_ label:String,_ value:Int) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text(label).foregroundStyle(Color.muted).font(.callout)
            Text(String(value)).font(.title2.bold()).monospacedDigit()
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:10))
    }
}
