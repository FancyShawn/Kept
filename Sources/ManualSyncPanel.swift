import SwiftUI
import UniformTypeIdentifiers

struct ManualSyncPanel:View {
    @ObservedObject var m:Model
    let source:Source
    @Environment(\.dismiss) private var dismiss
    @State private var plan:ManualPlan?
    @State private var demoSource:Source?
    @State private var count = ""
    @State private var bytes = ""
    @State private var message = ""
    private enum Filter:String,CaseIterable { case missing = "待补传", misplaced = "目录待整理", review = "待核实与冲突", all = "全部" }
    @State private var filter = Filter.all
    @State private var editingLayout = false
    var initialYear:Int? = nil
    @State private var work:Task<Void,Never>?
    @State private var progress = ""
    private var current:Source {
        demoSource ?? m.cat.sources.first(where:{ $0.id == source.id }) ?? source
    }
    private var group:StorageGroup { m.cat.group(source.groupID) ?? m.cat.firstGroup }
    @State private var years = [Int]()
    private func availableYears() -> [Int] {
        let policy = group, now = m.current
        var values = Set(m.all.filter { asset in
            policy.applies(asset,now) || (asset.deleted != nil && asset.locations.contains { $0.source.id == source.id })
        }.map(\.year))
        for year in current.annualChecks?.keys ?? Dictionary<Int,ManualRun>().keys { values.insert(year) }
        return values.sorted(by:>)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:14) {
                Text("手动同步").font(.title2.bold())
                Text(source.name).foregroundStyle(Color.muted).lineLimit(1)
                if m.demo { Text("演示 · 关闭后重置").font(.caption).foregroundStyle(Color.warn) }
                Spacer()
                if let plan {
                    Picker("年份",selection:Binding(get:{ plan.year },set:{ load($0) })) {
                        ForEach(years,id:\.self) { year in
                            Text((year == 0 ? ArchiveRule.undated : String(year)+" 年")+(current.annualChecks?[year] == nil ? "" : " · 有记录")).tag(year)
                        }
                    }.labelsHidden().frame(width:145).disabled(work != nil)
                }
                Button("关闭") { work?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let plan {
                stats(plan)
                actions(plan).disabled(work != nil)
                if work != nil {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(progress).lineLimit(1)
                        Spacer()
                        Button("取消读取") { work?.cancel() }
                    }
                } else if !message.isEmpty {
                    Text(message).font(.callout).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
                }
                results(plan)
                Text("只列图库已有素材。清单匹配无法证明内容一致。请用客户端传输，保留原件，完成后重新盘点。")
                    .font(.callout).foregroundStyle(Color.muted)
            } else {
                ContentUnavailableView("尚无可按年核对的素材",systemImage:"calendar.badge.exclamationmark",
                    description:Text("请先导入素材，核对年份和目标组的备份规则。"))
                    .frame(height:210)
            }
        }.padding(22).frame(width:800).background(Color.shelf).tint(.accentInk)
        .sheet(isPresented:$editingLayout) {
            if let plan {
                UploadLayoutEditor(rule:m.cat.archiveRule(current),year:plan.year) { layout in
                    var value = current
                    value.uploadLayout = layout
                    try save(value)
                    load(plan.year)
                }
            }
        }
        .onAppear {
            years = availableYears()
            if let first = initialYear.flatMap({ years.contains($0) ? $0 : nil }) ?? current.latestManual ?? years.first { load(first) }
        }
        .onDisappear { work?.cancel() }
    }

    private func stats(_ p:ManualPlan) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("标准目录").foregroundStyle(Color.muted)
                Text(p.directory).font(.headline).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(p.directory)
                Spacer()
                if p.projectCount > 0 { Text("项目优先 · \(p.projectCount) 项").foregroundStyle(Color.accentInk) }
                Button("年度子目录…") { editingLayout = true }.disabled(work != nil)
            }
            HStack {
                Text(p.evidence == nil ? "补传数量待核实" : "待补传 \(p.uploads.count) 个文件 · "+sizeText(p.uploadBytes)).font(.headline)
                    .foregroundStyle(p.uploads.isEmpty ? Color.muted : Color.accentInk)
                Spacer()
                Text("计划 \(p.assets) 项 · \(p.files.count) 个文件 · "+sizeText(p.bytes))
                    .help("\(p.bytes) 字节").foregroundStyle(Color.muted)
            }.monospacedDigit()
            HStack {
                Text(p.evidence ?? "暂无本轮证据 · 待核实不代表缺失").foregroundStyle(Color.muted)
                Spacer()
                Text(p.status).foregroundStyle(p.aligned ? Color.accentInk : Color.warn)
            }.font(.callout)
        }.padding(12).background(Color.plane,in:RoundedRectangle(cornerRadius:10))
    }
    private func guidance(_ p:ManualPlan) -> String {
        if p.relativeFolder == nil && !p.needsWholePosition { return "当前盘点范围不含标准目录，已暂停补传建议。请核对资产库名称、介质根目录和接入位置。" }
        if !p.misplaced.isEmpty { return "「目录待整理」中的文件已经找到。请核对项目、年份和实际目录，勿重复上传。手动整理后重新盘点整个位置。" }
        if p.aligned { return "本次计划均有匹配。可在「全部」查看目标端的实际路径。请保留原件。" }
        if p.needsWholePosition {
            let folder = p.year == 0 ? ArchiveRule.undated : String(p.year)
            return "有项目的传到「项目 / 项目名」，其余传到「年度 / "+folder+"」。传完请重新盘点整个相册。"
        }
        if p.evidence != nil { return "按「资产库 / 年度 / 年份」补传。请先排除改名、漏扫和同名冲突。" }
        if p.stale { return "计划已变化。请重新生成计划，再导入目标清单或重新盘点整个位置。" }
        if p.step == 3 { return "请重新盘点目标位置或导入新清单。只能查看总数时可先记下文件数和精确字节数。" }
        return "请先盘点整个位置以检查错放文件。单独导入年份清单只能核对所选目录内的文件。"
    }
    @ViewBuilder private func actions(_ p:ManualPlan) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text(guidance(p)).fixedSize(horizontal:false,vertical:true).lineSpacing(3)
            HStack(spacing:10) {
                if p.step == 1 {
                    Button(p.run == nil ? "保存核对计划" : "重新生成计划") { update(.prepare) }
                        .buttonStyle(ActionStyle(primary:true)).disabled(p.assets == 0 && p.removed.isEmpty)
                } else {
                    if p.step == 2 || (p.step == 4 && !p.aligned) {
                        Button(p.step == 2 ? "已在客户端处理" : "已补传，重新核对") { update(.transfer) }
                            .buttonStyle(ActionStyle(primary:true))
                    }
                    if p.needsWholePosition {
                        Text("复核时请盘点整个相册").foregroundStyle(Color.muted)
                    } else if m.demo {
                        Button("模拟缺件") { simulate(p,missing:true) }.buttonStyle(ActionStyle())
                        Button("模拟回读") { simulate(p,missing:false) }.buttonStyle(ActionStyle())
                    } else {
                        Button("导入目标清单…") { select(p,recovered:false) }.buttonStyle(ActionStyle())
                        Button("校验回下载目录…") { select(p,recovered:true) }.buttonStyle(ActionStyle())
                    }
                }
                Spacer()
                if !m.demo && !p.needsWholePosition && (p.step != 4 || p.aligned) {
                    Button("另存清单工具…") { saveTool() }
                        .help("在能看到目标目录的电脑上打开这个离线网页，选择年份目录并保存 JSON。")
                }
                Button("导出核对单…") { export(p) }.buttonStyle(ActionStyle())
            }
            if p.step == 3 && !p.needsWholePosition {
                HStack {
                    Text("目标端合计")
                    TextField("文件数",text:$count).frame(width:95)
                    TextField("字节数（可留空）",text:$bytes).frame(width:170)
                    Button("记录总数") { saveTotals() }
                    Spacer()
                    Text("仅作人工记录").font(.callout).foregroundStyle(Color.muted)
                }
            }
        }
    }
    private func results(_ p:ManualPlan) -> some View {
        let visible:[ManualPlan.Row]
        switch filter {
        case .all: visible = p.rows
        case .missing: visible = p.uploads
        case .misplaced: visible = p.misplaced
        case .review: visible = p.rows.filter { !$0.state.ok && $0.state != .missing }
        }
        return VStack(spacing:6) {
            Picker("筛选",selection:$filter) {
                Text(p.evidence == nil ? "待补传 —" : "待补传 \(p.uploads.count)").tag(Filter.missing)
                Text("目录待整理 \(p.misplaced.count)").tag(Filter.misplaced)
                Text("待核实与冲突 \(p.issues-p.uploads.count)").tag(Filter.review)
                Text("全部 \(p.rows.count)").tag(Filter.all)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                LazyVStack(spacing:0) {
                    if visible.isEmpty { Text("此分类暂无文件").foregroundStyle(Color.muted).padding() }
                    ForEach(visible) { row in
                        HStack(spacing:12) {
                            Text(row.placement ?? row.state.rawValue).frame(width:80,alignment:.leading)
                                .foregroundStyle(row.placement != nil ? Color.warn : row.state.ok ? Color.accentInk : row.state == .pending ? Color.muted : Color.warn)
                            VStack(alignment:.leading,spacing:3) {
                                if let file = row.file, row.placement == nil {
                                    Text("从　"+(file.root.isEmpty ? "" : file.source+"　")+file.from).help(file.from)
                                }
                                Text((row.placement != nil ? "现存　" : row.destination != nil ? "到　" : row.file == nil ? "" : "目标　")+row.path)
                                    .foregroundStyle(row.state == .missing ? Color.accentInk : Color.primary).help(row.path)
                                if row.placement != nil, let folder = row.suggestedDirectory {
                                    Text("建议目录　"+folder).foregroundStyle(Color.accentInk).help(folder)
                                }
                                if row.state != .missing {
                                    Text(row.detail).font(.caption).foregroundStyle(Color.muted).help(row.detail)
                                }
                            }.lineLimit(1).truncationMode(.middle).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                            if row.placement != nil, let folder = row.suggestedDirectory {
                                Button("复制建议目录") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(folder,forType:.string)
                                }
                            } else if let part = row.file, !m.demo {
                                Button("定位来源") { reveal([part]) }.disabled(part.root.isEmpty)
                                if let batch = row.batch, let files = p.batches[batch], files.count > 1 {
                                    Button("同批 \(files.count) 个") { reveal(files) }
                                        .help("在访达选中同一来源目录、传到同一目标目录的待补传文件")
                                        .disabled(part.root.isEmpty)
                                }
                                if let path = row.destination {
                                    Button("复制目标目录") {
                                        let board = NSPasteboard.general
                                        board.clearContents()
                                        board.setString((path as NSString).deletingLastPathComponent,forType:.string)
                                    }
                                }
                            }
                        }.font(.callout).padding(.vertical,7)
                        Divider()
                    }
                }.padding(.trailing,8)
            }.id(String(p.year)+filter.rawValue).frame(height:178)
        }
    }
    private func reveal(_ parts:[ManualPlan.File]) {
        guard let part = parts.first else { return }
        guard let source = m.cat.sources.first(where:{ $0.id == part.sourceID && $0.path == part.root }),
              parts.allSatisfy({ $0.sourceID == source.id }) else { message = "来源记录已变化，请重新扫描。"; return }
        message = ""
        m.revealFiles(source:source,paths:parts.map(\.original)) { message = $0 }
    }
    private func save(_ value:Source) throws {
        if m.demo { demoSource = value; return }
        var catalog = m.cat
        guard let i = catalog.sources.firstIndex(where:{ $0.id == value.id }) else { throw CatalogError("位置已移除。") }
        catalog.sources[i] = value
        try m.commit(catalog)
    }
    private func load(_ year:Int) {
        plan = ManualPlan(source:current,group:group,year:year,now:m.current,all:m.all,rule:m.cat.archiveRule(current))
        let totals = plan?.run?.totals?.date == plan?.run?.observed ? plan?.run?.totals : nil
        count = totals.map { String($0.count) } ?? ""
        bytes = totals?.bytes.map(String.init) ?? ""
        if let plan {
            filter = !plan.uploads.isEmpty ? .missing : !plan.misplaced.isEmpty ? .misplaced : plan.issues > 0 ? .review : .all
        }
        message = ""
    }
    private func update(_ action:ManualPlan.Action) {
        guard let plan else { return }
        do {
            var value = current
            var runs = value.annualChecks ?? [:]
            runs[plan.year] = try plan.updating(action)
            value.annualChecks = runs
            try save(value)
            load(plan.year)
        } catch { message = error.localizedDescription }
    }
    private func saveTotals() {
        guard let n = Int(count), bytes.isEmpty || Int64(bytes) != nil else { message = "请填写整数，字节数未知可留空。"; return }
        update(.totals(n,Int64(bytes)))
    }
    private func simulate(_ p:ManualPlan,missing:Bool) {
        var entries = p.files.map { Inventory.Entry(path:$0.path,size:$0.size,sha256:$0.hash) }
        if missing, !entries.isEmpty { entries.remove(at:entries.firstIndex(where:{ $0.path.uppercased().hasSuffix(".MOV") }) ?? 0) }
        update(.receipt(Inventory(date:Date(),origin:"模拟回读",files:entries)))
    }
    private func select(_ p:ManualPlan,recovered:Bool) {
        let picker = NSOpenPanel()
        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        picker.canChooseDirectories = recovered
        picker.canChooseFiles = !recovered
        if !recovered { picker.allowedContentTypes = [.json] }
        picker.message = recovered ? "选择从目标独立回下载的年份目录。将读取全部支持的文件并计算 SHA-256。" :
            "选择离线工具生成的年度清单或目标年份目录的 rclone JSON。Path 相对年份目录，Size 为字节数。"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard m.confirm("复核 "+p.target+" · "+p.directory+"（"+String(p.year)+" 年）？",
          "请确认「"+url.lastPathComponent+"」来自该目标的完整年份目录，且是本次操作后重新取得的。在册无法自动确认来源。旧清单或本地原件会造成误判。","确认来源并读取") else { return }
        let catalog = m.cat
        progress = "正在复核…"
        message = ""
        let task = Task.detached(priority:.utility) {
            if !recovered { return try ManualEvidence.json(url,year:p.year,after:p.run?.transferred) }
            return try ManualEvidence.recovered(url,library:catalog) { text in
                Task { @MainActor in if work != nil { progress = text } }
            }
        }
        work = Task { @MainActor in
            defer { work = nil }
            do {
                let list = try await withTaskCancellationHandler(operation:{ try await task.value },onCancel:{ task.cancel() })
                try Task.checkCancellation()
                update(.receipt(list))
            } catch { message = Task.isCancelled ? "已取消，保留上次记录。" : error.localizedDescription }
        }
    }
    private func saveTool() {
        let picker = NSSavePanel()
        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        picker.allowedContentTypes = [.html]
        picker.nameFieldStringValue = "在册-离线清单工具.html"
        picker.message = "带到能看到目标目录的电脑上，用浏览器打开。工具只收集相对路径和大小，不上传数据。"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            guard let tool = Bundle.main.url(forResource:"AnnualInventory",withExtension:"html") else {
                throw CatalogError("应用中缺少清单工具。")
            }
            try Data(contentsOf:tool).write(to:url,options:.withoutOverwriting)
            message = "在目标端打开网页，选年份目录，保存 JSON 后带回这里导入。"
        } catch { message = error.localizedDescription }
    }
    private func export(_ p:ManualPlan) {
        let picker = NSSavePanel()
        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        picker.nameFieldStringValue = "在册-核对单-"+p.period+".txt"
        picker.allowedContentTypes = [.plainText]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try p.report().write(to:url,options:.withoutOverwriting)
            message = "已导出含来源和目标路径的文本核对单，请妥善保管。未复制原片。"
        } catch { message = error.localizedDescription }
    }
}

private struct UploadLayoutEditor:View {
    let rule:ArchiveRule
    let year:Int
    let save:(UploadLayout)throws->Void
    @State private var draft:UploadLayout
    @State private var failure = ""
    @Environment(\.dismiss) private var dismiss
    init(rule:ArchiveRule,year:Int,save:@escaping (UploadLayout)throws->Void) {
        self.rule = rule
        self.year = year
        self.save = save
        _draft = State(initialValue:rule.template)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("年份下的子目录").font(.title2.bold())
            Text(rule.directory(year)).textSelection(.enabled).foregroundStyle(Color.accentInk)
            Text("只影响未归入项目的素材。项目素材直接归入「项目 / 项目名」，保留原子目录。")
                .font(.callout).foregroundStyle(Color.muted)
            Picker("子目录",selection:$draft.kind) {
                ForEach(UploadLayout.Kind.allCases,id:\.self) { kind in Text(kind.rawValue).tag(kind) }
            }
            Text("仅影响这个位置各年份的补传建议。已保存的计划可能需要更新。不会移动文件或限制整位置核对范围。")
                .font(.callout).foregroundStyle(Color.muted)
            if !failure.isEmpty { Text(failure).foregroundStyle(Color.warn) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    do {
                        try draft.validate()
                        try save(draft)
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:480)
    }
}
