import SwiftUI

struct ProjectDraftPrompt:View {
    let projects:[MediaProject]
    let submit:(MediaProject)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var keep = true
    @State private var separate = false
    var body:some View {
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let duplicate = projects.contains { $0.name.lowercased() == title.lowercased() }
        VStack(alignment:.leading,spacing:16) {
            Text("新建相册").font(KeptUI.title)
            TextField("相册名称",text:$name).textFieldStyle(.roundedBorder).controlSize(.large)
            Toggle("将原片存入同名文件夹",isOn:$separate).toggleStyle(.checkbox)
            Toggle("保留相册使用的本地原件",isOn:$keep).toggleStyle(.checkbox)
            Text(duplicate ? "已有同名相册。" : "保存归属或完成导入后才会创建相册。名称最多 80 字，不能含斜线。")
                .foregroundStyle(duplicate ? Color.warn : Color.muted).font(.callout).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Button("选用相册") {
                    submit(MediaProject(name:title,keepLocal:keep,separateFolder:separate))
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary:true))
                    .disabled(duplicate || !Catalog.validateName(title) || (separate && !ArchiveRule.validProject(title)))
            }
        }.frame(width:372).padding(24).background(Color.plane).tint(.accentInk)
    }
}

struct FolderSetup:View {
    @ObservedObject var m:Model
    let source:Source
    @State private var draft:Source
    @State private var review:FolderReview?
    @State private var makePreviews = true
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
                    Text(source.name).font(KeptUI.section).lineLimit(1).truncationMode(.middle).help(source.name)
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
                        if review != nil { review = nil }
                        else {
                            m.proposed = nil
                            if source.inPlace == true || m.settingsPage == .storage { m.panel = nil }
                        }
                    }.buttonStyle(ActionStyle())
                    if let review {
                        Button(source.inPlace == true ? "确认更新索引" : "应用规则") {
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
            if source.inPlace == true && source.copies.isEmpty { return }
            let root = source
            let list = await Task.detached { Self.paths(in:root) }.value
            if !Task.isCancelled { paths = Set(paths + list).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        }
        .onDisappear { job?.cancel() }
    }

    @ViewBuilder private var rules:some View {
        Text("素材按拍摄年份显示。设置相册归属或排除子目录，原件位置不会改变。")
            .foregroundStyle(Color.muted)
        HStack {
            Label("整个目录",systemImage:"folder.fill").font(.headline)
            Spacer()
            chooser("")
        }.padding(12).background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
        HStack {
            Text("子目录").font(KeptUI.section)
            if exclusions > 0 { Text("排除 \(exclusions) 个").foregroundStyle(Color.warn) }
            Spacer()
            if paths.count > 5 {
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass")
                    TextField("查找子目录",text:$filter).textFieldStyle(.plain)
                    if !filter.isEmpty {
                        Button { filter = "" } label:{ Image(systemName:"xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("清除目录筛选")
                    }
                }.padding(.horizontal,10).frame(width:196,height:KeptUI.controlHeight)
                    .foregroundStyle(Color.muted).background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius))
            }
        }
        if !paths.isEmpty {
            KeptScrollView(gutter:.panel) {
                LazyVStack(spacing:0) {
                    if visiblePaths.isEmpty {
                        HStack {
                            Text("没有匹配的子目录").foregroundStyle(Color.muted)
                            Button("清除筛选") { filter = "" }.buttonStyle(.plain).foregroundStyle(Color.accentInk)
                        }.padding(16)
                    }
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
                .background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
        } else {
            Text("本机索引里没有可单独设置的子目录。")
                .foregroundStyle(Color.muted).font(.callout)
        }
        if source.inPlace == true {
            Toggle("生成本机离线预览",isOn:$makePreviews).toggleStyle(.checkbox)
        }
        Text(source.inPlace == true ? "预览会读取所选目录，确认前不会更新索引。扫描后可点「修改范围」排除子目录。" : "根据本机索引预览，不访问原件。重新纳入已跳过的目录后，需手动重扫补齐记录。")
            .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
    }
    private func title(_ rule:FolderRule) -> String {
        switch rule {
        case .year: return "按年份"
        case .skip: return "排除"
        case .project(let id): return projects.first { $0.id == id }?.name ?? "相册已移除"
        }
    }
    private func chooser(_ path:String) -> some View {
        let rule = draft.directoryRule(path)
        let blocked = !path.isEmpty && draft.excludesDirectory((path as NSString).deletingLastPathComponent)
        let inherits = !path.isEmpty && draft.folderRules?[path] == nil
        let value = blocked ? "上级已排除" : (inherits ? "跟随 · " : "")+title(rule)
        return ChoiceMenu(label:path.isEmpty ? "整个目录" : path,value:value,
                          tint:rule == .skip ? .warn : (inherits ? .muted : .accentInk)) {
            MenuChoices("目录规则",selection:Binding<FolderRule?>(get:{ inherits ? nil : rule },set:{ set($0,at:path) })) {
                if !path.isEmpty { Text("跟随上级").tag(nil as FolderRule?) }
                Text("按年份").tag(Optional(FolderRule.year))
                if !path.isEmpty { Text("排除这个子目录").tag(Optional(FolderRule.skip)) }
                ForEach(projects) { project in
                    Text("加入「"+project.name+"」").tag(Optional(FolderRule.project(project.id)))
                }
            }
            Divider()
            Button("新建相册…") { chosen = path; creating = true }
        }.frame(width:215,alignment:.trailing)
            .disabled(blocked)
    }
    private func set(_ rule:FolderRule?,at path:String) {
        var table = draft.folderRules ?? [:]
        table[path] = rule
        draft.folderRules = table.isEmpty ? nil : table
    }
    nonisolated static func paths(in source:Source) -> [String] {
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
        guard draft.inPlace == true || m.existingLocations.contains(where:{ $0.id == draft.id && $0.path == draft.path }) else {
            failure = "位置已变化，请返回存储管理。"
            return
        }
        let additions = pending.filter { draft.folderRules?.values.contains(.project($0.id)) == true }
        let library = m.cat, existing = m.all, cache = m.store.cache
        message = "正在预览变化…"
        let request = draft, generate = makePreviews
        job = Task {
            let work = Task.detached(priority:.userInitiated) {
                try await FolderReview.prepare(request,projects:additions,catalog:library,existing:existing,cache:cache,makePreviews:generate) { text in
                    Task { @MainActor in message = text }
                }
            }
            defer { job = nil }
            do {
                let result = try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                try Task.checkCancellation()
                if draft.inPlace == true { paths = Set(paths + Self.paths(in:result.source)).sorted() }
                review = result
            } catch is CancellationError { message = "" }
            catch { failure = error.localizedDescription }
        }
    }
    private func summary(_ value:FolderReview) -> some View {
        let assignments = projects.filter { draft.folderRules?.values.contains(.project($0.id)) == true }
        let years = value.years.map { $0 == 0 ? "待确认" : String($0) }.joined(separator:"、")
        return VStack(alignment:.leading,spacing:14) {
            Text(source.inPlace == true ? "只建立索引，原件保留在原目录" : "预览规则变化").font(KeptUI.section)
            if source.inPlace == true {
                let bytes = value.source.copies.flatMap(\.files).reduce(Int64(0)) { $0 + $1.size }
                let missing = Set(source.copies.map(\.id)).subtracting(value.source.copies.map(\.id)).count
                Text("原件 "+ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)+" · 新增预览 "+ByteCountFormatter.string(fromByteCount:value.previewBytes,countStyle:.file))
                Text("已有记录 \(value.matched) 项 · 目录内重复 \(value.duplicates) 项 · 原记录未找到 \(missing) 项")
            }
            HStack(spacing:12) {
                count("新增素材",value.added)
                count("相册归属变化",value.regrouped)
                count("从相册隐藏",value.hidden)
                count("疑似缺件",value.issues)
                count("日期待核对",value.dates)
            }
            Text("目录内共 \(value.total) 项唯一素材 · 排除 \(exclusions) 个子目录")
            if !years.isEmpty { Text("拍摄年份  "+years).lineLimit(2).help(years).foregroundStyle(Color.muted) }
            if !assignments.isEmpty {
                Text("关联相册  "+assignments.map { item in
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
            Text(String(value)).font(KeptUI.section).monospacedDigit()
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:10))
    }
}
