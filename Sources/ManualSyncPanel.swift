import SwiftUI
import UniformTypeIdentifiers

struct ManualSyncPanel:View {
    @ObservedObject var m:Model
    let source:Source
    @Environment(\.dismiss) private var dismiss
    @State private var plan:ManualPlan?
    @State private var inventory:Source?
    @State private var message = ""
    private enum Filter:String,CaseIterable { case missing = "待补传", misplaced = "目录待整理", review = "待核对", all = "全部" }
    @State private var filter = Filter.all
    @State private var showingDetails = false
    var initialYear:Int? = nil
    @State private var work:Task<Void,Never>?
    @State private var progress = ""
    private var current:Source {
        m.cat.sources.first(where:{ $0.id == source.id }) ?? source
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
                Text("按年检查备份").font(KeptUI.title)
                Text(source.name).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle).help(source.name)
                if m.demo { Text("演示库").font(KeptUI.caption).foregroundStyle(Color.muted) }
                Spacer()
                if let plan {
                    ChoiceField("年份",selection:Binding(get:{ plan.year },set:{ load($0) }),options:
                        years.map { year in
                            Choice(year,(year == 0 ? ArchiveRule.undated : String(year)+" 年")+(current.annualChecks?[year] == nil ? "" : " · 有记录"))
                        }).frame(width:168).disabled(work != nil)
                }
                Button("完成") { work?.cancel(); dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            }
            if let plan {
                summary(plan)
                if m.busy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(m.progress).lineLimit(1)
                        Spacer()
                        Button("取消校验") { m.job?.cancel() }
                    }
                } else if work != nil {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(progress).lineLimit(1)
                        Spacer()
                        Button("取消读取") { work?.cancel() }
                    }
                } else if !message.isEmpty {
                    Text(message).font(.callout).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
                }
                if !plan.rows.isEmpty { results(plan).disabled(m.busy || work != nil) }
                Divider().padding(.top,4)
                actions(plan).disabled(work != nil || m.busy)
            } else {
                ContentUnavailableView("尚无可按年核对的素材",systemImage:"calendar.badge.exclamationmark",
                    description:Text("请先导入素材，或查看这层备份的范围。"))
                    .frame(height:210)
            }
        }.padding(22).frame(width:800).background(Color.shelf).tint(.accentInk)
        .sheet(item:$inventory) { location in InventoryEditor(m:m,source:location) }
        .onChange(of:m.cat.current.revision) { _,_ in
            if let year = plan?.year { load(year) }
        }
        .onAppear {
            years = availableYears()
            if let first = initialYear.flatMap({ years.contains($0) ? $0 : nil }) ?? current.latestManual ?? years.first { load(first) }
        }
        .onDisappear { work?.cancel() }
    }

    // Only recommend a transfer when comparison found a complete source
    // and the target was checked. A blocked source is not an empty upload.
    private func notice(_ p:ManualPlan) -> (title:String,hint:String) {
        if p.rows.isEmpty { return ("本年度没有需要核对的文件","可以切换到其他年份。") }
        if filter == .missing && !p.uploads.isEmpty {
            return ("\(p.uploads.count) 个文件待补传 · "+sizeText(p.uploadBytes),
                    "先确认备份中的文件没有改名。用访达或云盘客户端补传，保留原件，再重新校验。")
        }
        if filter == .misplaced {
            return ("\(p.misplaced.count) 个文件放在其他目录","这些文件已找到，无需重复上传。整理后请重新校验整个位置。")
        }
        if p.rows.contains(where:{ $0.state == .review && $0.file == nil }) {
            return ("有素材暂时无法核对","请在图库中核对原件和附件。只有找到一份完整来源，才能判断备份缺少哪些文件。")
        }
        if p.relativeFolder == nil && !p.needsWholePosition {
            return ("备份目录不在检查范围内","请核对位置和目录设置，再检查整个位置。")
        }
        if p.aligned {
            let hint = p.rows.contains { $0.state == .match }
                ? "文件名和大小相符，尚未验证全部文件的内容。" : "这批文件的内容已核对。"
            return (p.status,hint)
        }
        if p.evidence == nil {
            return (p.stale ? "素材或目录已变化" : "还没有可用的检查结果","请重新校验这个位置，或导入最新清单。")
        }
        if p.issues > p.uploads.count {
            return ("还有 \(p.issues-p.uploads.count) 项需要核对","请检查下方标记的文件，核对前保留两边的原件。")
        }
        return (p.status,"可按分类查看每个文件的检查结果。")
    }

    private func summary(_ p:ManualPlan) -> some View {
        let text = notice(p)
        return HStack(spacing:14) {
            Image(systemName:p.aligned && p.misplaced.isEmpty ? "checkmark.circle" : "info.circle")
                .font(.system(size:20)).foregroundStyle(p.aligned ? Color.muted : Color.warn)
            VStack(alignment:.leading,spacing:5) {
                Text(text.title).font(KeptUI.section)
                Text(text.hint).font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
            if p.rows.contains(where:{ $0.state == .review && $0.file == nil }) {
                Button("在图库查看") {
                    m.go(.all)
                    m.year = p.year == 0 ? -1 : p.year
                    dismiss()
                }.buttonStyle(ActionStyle()).disabled(m.busy || work != nil)
            }
        }.padding(14).background(Color.surface,in:RoundedRectangle(cornerRadius:11))
    }

    private func actions(_ p:ManualPlan) -> some View {
        HStack(spacing:14) {
            Button { showingDetails = true } label:{
                Label("检查详情",systemImage:"info.circle")
            }.buttonStyle(.plain).foregroundStyle(Color.muted)
                .popover(isPresented:$showingDetails) {
                    VStack(alignment:.leading,spacing:10) {
                        Text("备份目录").font(.headline)
                        Text(p.directory).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        if let evidence = p.evidence { Text(evidence).foregroundStyle(Color.muted) }
                        if !p.files.isEmpty {
                            Text("\(p.files.count) 个来源文件 · "+sizeText(p.bytes)).monospacedDigit()
                        }
                        Text(p.includesProjects ? "包含相册文件夹，请核对整个位置。" : "按拍摄年月存放。").foregroundStyle(Color.muted)
                    }.padding(18).frame(width:360,alignment:.leading)
                }
            Spacer()
            ChoiceMenu(label:"导出",value:"导出",presentation:.field) {
                Button("导出核对单…") { export(p) }
                if !p.needsWholePosition {
                    Button("另存离线年度清单工具…") { saveTool() }
                }
            }.fixedSize()
            if p.needsWholePosition || !p.misplaced.isEmpty || p.relativeFolder == nil {
                Button("重新校验…") { inventory = current }.buttonStyle(ActionStyle(primary:true))
            } else {
                ChoiceMenu(label:"重新校验",value:"重新校验",presentation:.field) {
                    Button("校验整个位置…") { inventory = current }
                    Divider()
                    Button("导入年度清单…") { select(p,recovered:false) }
                    Button("校验独立下载的年度目录…") { select(p,recovered:true) }
                }.fixedSize()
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
            let review = p.issues-p.uploads.count
            // If a single category already contains all rows, a filter
            // would simply repeat the result above.
            if [p.uploads.count,p.misplaced.count,review].contains(where:{ $0 > 0 && $0 < p.rows.count }) {
                ChoiceSegments("筛选",selection:$filter,options:[
                    p.uploads.isEmpty ? nil : Choice(Filter.missing,"待补传 \(p.uploads.count)"),
                    p.misplaced.isEmpty ? nil : Choice(Filter.misplaced,"目录待整理 \(p.misplaced.count)"),
                    review > 0 ? Choice(Filter.review,"待核对 \(review)") : nil,
                    Choice(Filter.all,"全部 \(p.rows.count)")
                ].compactMap { $0 })
            }
            KeptScrollView {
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
                                if row.state != .missing && !(row.state == .review && row.file == nil) {
                                    Text(row.detail).font(.caption).foregroundStyle(Color.muted).help(row.detail)
                                }
                            }.lineLimit(1).truncationMode(.middle).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                            if row.placement != nil, let folder = row.suggestedDirectory {
                                Button("复制建议目录") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(folder,forType:.string)
                                }
                            } else if let part = row.file {
                                Button("定位来源") { reveal([part]) }.disabled(!m.demo && part.root.isEmpty)
                                if let batch = row.batch, let files = p.batches[batch], files.count > 1 {
                                    Button("同批 \(files.count) 个") { reveal(files) }
                                        .help("在访达选中同一来源目录、传到同一目标目录的待补传文件")
                                        .disabled(!m.demo && part.root.isEmpty)
                                }
                                if let path = row.destination {
                                    Button("复制目标目录") {
                                        let board = NSPasteboard.general
                                        board.clearContents()
                                        board.setString((path as NSString).deletingLastPathComponent,forType:.string)
                                    }
                                }
                            }
                        }.font(.callout).padding(.vertical,10)
                        Divider()
                    }
                }.padding(.trailing,8)
            }.id(String(p.year)+filter.rawValue).frame(height:min(260,CGFloat(max(2,visible.count))*60))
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
        var catalog = m.cat
        guard let i = catalog.sources.firstIndex(where:{ $0.id == value.id }) else { throw CatalogError("位置已移除。") }
        catalog.sources[i] = value
        try m.commit(catalog)
    }
    private func load(_ year:Int) {
        plan = ManualPlan(source:current,group:group,year:year,now:m.current,all:m.all,rule:m.cat.archiveRule(current))
        if let plan {
            filter = !plan.uploads.isEmpty ? .missing : !plan.misplaced.isEmpty ? .misplaced : plan.issues > 0 ? .review : .all
        }
        message = ""
    }
    private func record(_ list:Inventory,for plan:ManualPlan) {
        do {
            var value = current
            var runs = value.annualChecks ?? [:]
            runs[plan.year] = try plan.updating(.receipt(list))
            value.annualChecks = runs
            try save(value)
            load(plan.year)
        } catch { message = error.localizedDescription }
    }
    private func select(_ p:ManualPlan,recovered:Bool) {
        if m.demo {
            do { record(try p.sampleReceipt(from:current,in:m.cat,recovered:recovered),for:p) }
            catch { message = error.localizedDescription }
            return
        }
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
        let after = [p.run?.observed,current.lastCheck].compactMap { $0 }.max()
        progress = "正在复核…"
        message = ""
        let task = Task.detached(priority:.utility) {
            if !recovered { return try ManualEvidence.json(url,year:p.year,after:after) }
            return try ManualEvidence.recovered(url,library:catalog) { text in
                Task { @MainActor in if work != nil { progress = text } }
            }
        }
        work = Task { @MainActor in
            defer { work = nil }
            do {
                let list = try await withTaskCancellationHandler(operation:{ try await task.value },onCancel:{ task.cancel() })
                try Task.checkCancellation()
                guard catalog.current.id == m.cat.current.id, catalog.current.revision == m.cat.current.revision,
                      plan?.fingerprint == p.fingerprint else {
                    message = "核对范围已变化，请重新校验。"
                    return
                }
                record(list,for:p)
            } catch { message = Task.isCancelled ? "已取消，保留上次记录。" : error.localizedDescription }
        }
    }
    private func saveTool() {
        if m.demo { message = "已模拟另存离线清单工具，未写入磁盘。"; return }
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
        if m.demo { message = "已模拟导出核对单 · "+sizeText(Int64(p.report().count)); return }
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
