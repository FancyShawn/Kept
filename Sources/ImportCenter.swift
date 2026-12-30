import SwiftUI

struct ImportCenter:View {
    @ObservedObject var m:Model
    @StateObject var flow = ImportFlow()
    @State private var offeredPicker = false
    @State private var history = false
    @State private var creating = false
    @State private var settings = false
    @State private var detail:ImportDetailRequest?

    private var batch:BatchEntry? {
        guard let id = flow.batchID else { return nil }
        return m.importHistory.first { $0.id == id }
    }
    private var title:String {
        if batch?.withdrawn == true { return "已撤回本批导入" }
        if let report = flow.report {
            if report.cancelled { return "导入已停止" }
            if !report.errors.isEmpty || !report.warning.isEmpty { return "请核对导入结果" }
            return m.demo ? "模拟导入完成" : "导入完成"
        }
        if flow.busy { return flow.plan == nil ? "正在检查素材" : (flow.allocated.isEmpty ? "正在准备导入" : "正在导入") }
        return flow.plan == nil ? "导入素材" : "导入预览"
    }
    var body:some View {
        let summary = ImportSummary(rows:flow.busy ? [] : flow.rows,selected:flow.selected)
        VStack(alignment:.leading,spacing:0) {
            header.padding(.top,21)
            if flow.plan != nil { route.padding(.top,12) }
            if !flow.notice.isEmpty {
                HStack {
                    Text(flow.notice).foregroundStyle(Color.warn)
                    if flow.plan != nil && flow.report == nil && !flow.busy {
                        Button("重新检查") { flow.analyze(m) }.foregroundStyle(Color.accentInk)
                    }
                }.padding(.top,12)
            }
            if flow.busy && flow.plan != nil {
                VStack(spacing:14) {
                    Spacer()
                    ProgressView().controlSize(.large)
                    Text(flow.allocated.isEmpty ? "正在计算各存储位置的可用空间" : "正在导入，请保持硬盘连接")
                        .font(.headline)
                    Spacer()
                }.frame(maxWidth:.infinity)
            } else if flow.plan == nil { start } else { overview }
            if flow.busy || flow.plan != nil {
                Divider()
                footer(summary).frame(height:76)
            }
        }.padding(.horizontal,26).background(Color.plane)
            .onAppear {
                if m.demo {
                    if flow.plan == nil { flow.sample(m) }
                } else if m.importing && !offeredPicker && flow.from == nil {
                    offeredPicker = true
                    // Present Finder once, after SwiftUI has attached the sheet.
                    DispatchQueue.main.async {
                        if m.importing && !m.demo && flow.from == nil && !flow.busy { flow.pickSource(m) }
                    }
                }
            }
            .interactiveDismissDisabled(flow.busy)
            .onChange(of:flow.projectID) { _,_ in flow.projectChanged(m) }
            .sheet(isPresented:$creating) {
                ProjectDraftPrompt(projects:m.cat.projects) { new in
                    flow.draftProject = new
                    flow.projectID = new.id
                }
            }
            .sheet(isPresented:$settings) { HotSettingsView(m:m,onSave:{ flow.chooseTarget(nil,model:m) }) }
            .sheet(item:$flow.proposal) { choice in
                HotProposalView(proposal:choice) { balance in flow.execute(choice,balance:balance,model:m) }
            }
            .sheet(item:$detail) { request in
                ImportItemReview(request:request,flow:flow,demo:m.demo,cache:m.store.cache)
            }
            .sheet(isPresented:$history) { ImportHistoryView(m:m) }
    }

    private var header:some View {
        HStack(spacing:13) {
            Text(title).font(.system(size:23,weight:.semibold)).foregroundStyle(.white)
            if m.demo {
                Text("演示库").font(.system(size:12,weight:.medium)).foregroundStyle(Color.accentInk)
                    .padding(.vertical,4).padding(.horizontal,9).background(Color.accentInk.opacity(0.1),in:Capsule())
            }
            Spacer()
            Button { history = true } label: { Label("导入记录",systemImage:"clock.arrow.circlepath") }
            Menu {
                if m.demo {
                    Button("切换到个人库") {
                        m.perform { try m.openLibrary(false); m.importing = !m.hotSetupRequired }
                    }
                } else {
                    if flow.plan != nil { Button("更换来源…") { flow.pickSource(m) } }
                    Button("热存储设置") { settings = true }
                }
                if flow.plan != nil {
                    Divider()
                    Button(m.demo ? "重新检查示例" : "重新检查") { flow.analyze(m) }
                }
                if flow.report == nil && flow.plan != nil {
                    Button("恢复推荐选择") { flow.restoreSelection() }
                    Button("取消全部选择") { flow.selected = [] }
                }
            } label: { Image(systemName:"ellipsis.circle").font(.system(size:17)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多导入操作")
            Divider().frame(height:15)
            Button { m.importing = false } label: {
                Image(systemName:"xmark").font(.system(size:13,weight:.semibold)).frame(width:25,height:25)
                    .background(Color.surface,in:Circle())
            }.keyboardShortcut(.cancelAction).help("关闭导入").accessibilityLabel("关闭导入")
        }.frame(height:34).foregroundStyle(Color(white:0.83)).disabled(flow.busy)
    }

    private var route:some View {
        HStack(spacing:10) {
            if let from = flow.from {
                Label(from.name,systemImage:"folder").lineLimit(1).truncationMode(.middle)
                    .help(m.demo ? from.name : from.path)
            }
            Text("共 \(flow.rows.count) 项").foregroundStyle(Color.muted)
            Image(systemName:"arrow.right").foregroundStyle(Color.muted).padding(.horizontal,2)
            Label(m.cat.current.name,systemImage:"photo.on.rectangle").lineLimit(1).truncationMode(.middle)
            if flow.report == nil {
                Text("/").foregroundStyle(Color.muted)
                projectMenu
            } else if let project = flow.plan?.selectedProject {
                Text("/ "+project.name).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if flow.report == nil {
                destination
            } else if flow.moved > 0 {
                Text("已迁移 \(flow.moved) 项旧素材").foregroundStyle(Color.muted)
            }
        }.font(.system(size:13)).foregroundStyle(Color(white:0.84)).frame(height:26).disabled(flow.busy)
    }

    private var projectMenu:some View {
        let name = flow.projects(m).first { $0.id == flow.projectID }?.name
        return Menu {
            Picker("归属",selection:$flow.projectID) {
                Text("按拍摄年份").tag(nil as UUID?)
                ForEach(flow.projects(m)) { item in Text(item.name).tag(Optional(item.id)) }
            }.labelsHidden().pickerStyle(.inline)
            Divider()
            Button("新建项目…") { creating = true }
        } label:{
            HStack(spacing:4) {
                Text(name ?? "按拍摄年份").lineLimit(1).truncationMode(.middle)
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
            }.foregroundStyle(Color.accentInk)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(maxWidth:184,alignment:.leading)
            .help("选择项目后，本次实际写入的素材都将改归该项目。")
    }

    private var start:some View {
        VStack(spacing:15) {
            Spacer()
            if flow.busy {
                ProgressView().controlSize(.large)
                Text("正在检查重复的照片和视频").font(.title3.bold())
                Text("此时不会把原件写入图库。").foregroundStyle(Color.muted)
            } else if m.demo {
                Text("演示库没有可用的存储位置。")
                Button("打开存储管理") { m.importing = false; m.managing = true }.buttonStyle(ActionStyle())
            } else {
                Image(systemName:flow.needsAccessConfirmation ? "externaldrive.badge.questionmark" : "photo.stack")
                    .font(.system(size:42,weight:.light)).foregroundStyle(Color.accentInk)
                Text(flow.from?.name ?? "选择照片和视频所在的文件夹")
                    .font(.system(size:21,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    .help(flow.from?.path ?? "")
                if flow.needsAccessConfirmation {
                    Text("这里可能包含在线文件。继续检查可能会下载原件或唤醒 NAS。")
                        .foregroundStyle(Color.muted)
                } else if flow.from == nil {
                    Text("自动检查重复项，确认导入后才会复制。").foregroundStyle(Color.muted)
                }
                HStack(spacing:12) {
                    Button(flow.from == nil ? "选择文件夹…" : "更换来源…") { flow.pickSource(m) }
                        .buttonStyle(ActionStyle(primary:flow.from == nil))
                    if flow.from != nil {
                        Button(flow.needsAccessConfirmation ? "继续检查" : "重试") {
                            flow.analyze(m,allowRemote:flow.needsAccessConfirmation)
                        }.buttonStyle(ActionStyle(primary:true)).disabled(m.cat.hotSettings == nil)
                    }
                }.padding(.vertical,4)
            }
            Spacer()
        }.frame(maxWidth:.infinity)
    }

    @ViewBuilder private var destination:some View {
        let members = m.cat.hotSettings?.memberIDs.compactMap { id in m.cat.sources.first { $0.id == id } } ?? []
        if m.demo || members.count < 2 {
            Label(flow.to?.name ?? members.first?.name ?? "Mac 本机",systemImage:flow.to?.medium == .disk ? "externaldrive" : "desktopcomputer")
                .lineLimit(1).foregroundStyle(Color.muted)
        } else {
            Menu {
                Button("自动分配") { if flow.to != nil { flow.chooseTarget(nil,model:m) } }
                Divider()
                Section("本次只写入") {
                    ForEach(members) { source in
                        Button(source.name) { if flow.to?.id != source.id { flow.chooseTarget(source,model:m) } }
                    }
                }
            } label: {
                Label(flow.to?.name ?? "自动分配",systemImage:"externaldrive").lineLimit(1).truncationMode(.middle)
            }.menuStyle(.borderlessButton).fixedSize()
                .help("指定硬盘时不迁移旧素材。更改后自动重新检查。")
        }
    }

    private var overview:some View {
        let sections = ImportSection.make(flow.rows,selected:flow.selected,report:flow.report)
        let withdrawn = batch?.withdrawn == true
        return ScrollView {
            VStack(alignment:.leading,spacing:20) {
                if let result = flow.report, !result.warning.isEmpty {
                    Text(result.warning).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
                }
                if let project = flow.plan?.selectedProject, flow.report == nil {
                    Text("本次写入的素材将改归「"+project.name+"」，包括补全文件的已有素材。")
                        .foregroundStyle(Color.warn).lineLimit(2)
                }
                ForEach(sections) { section in
                    VStack(alignment:.leading,spacing:10) {
                        HStack(spacing:8) {
                            Text(withdrawn && section.id == .completed ? "已撤回" : section.id.heading)
                                .font(.system(size:14,weight:.semibold))
                            Text("\(section.count) 项").monospacedDigit().foregroundStyle(Color.muted)
                            Spacer()
                            if section.id == sections.first?.id && flow.report == nil &&
                                flow.rows.contains(where:{ $0.recommended != flow.selected.contains($0.id) }) {
                                Button("恢复推荐选择") { flow.restoreSelection() }
                                    .font(.callout).foregroundStyle(Color.accentInk)
                            }
                        }
                        VStack(spacing:0) {
                            ForEach(section.groups) { group in
                                if group.id != section.groups.first?.id { Divider().padding(.horizontal,18) }
                                ImportOverviewRow(group:group,project:flow.plan?.selectedProject,demo:m.demo,
                                                  staged:flow.previewFolder,cache:m.store.cache,canSelect:flow.report == nil) { row in
                                    detail = ImportDetailRequest(group,focus:row,flowRows:flow.rows,finished:flow.report != nil)
                                }
                            }
                        }.background(Color.shelf,in:RoundedRectangle(cornerRadius:13))
                            .clipShape(RoundedRectangle(cornerRadius:13))
                            .overlay { RoundedRectangle(cornerRadius:13).strokeBorder(Color.edge) }
                    }
                }
            }.padding(.vertical,20).padding(.trailing,2)
        }.disabled(flow.busy).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
    }

    private func demoCount(_ summary:ImportSummary) -> String {
        let current = m.all.filter { $0.deleted == nil }.count
        if let before = flow.demoBefore {
            if batch?.withdrawn == true { return "演示库现有 \(current) 项" }
            return before == current ? "演示库仍有 \(current) 项" : "演示库从 \(before) 项变为 \(current) 项"
        }
        guard let plan = flow.plan else { return "" }
        var simulated = m.cat
        simulated.updateSource(plan.simulatedResult(Set(summary.chosen.map(\.id))))
        let after = simulated.assets().filter { $0.deleted == nil }.count
        return current == after ? "演示库仍有 \(current) 项" : "演示库将从 \(current) 项变为 \(after) 项"
    }

    private var importButton:String {
        if m.demo { return "模拟导入" }
        guard let choice = flow.allocation, choice.needsReview else { return "导入" }
        return choice.smart.unplaced.isEmpty ? "查看迁移方案" : "查看空间不足原因"
    }

    private func copyHint(_ summary:ImportSummary) -> String {
        if let choice = flow.allocation {
            if !choice.smart.unplaced.isEmpty { return "空间不足，还有 \(choice.smart.unplaced.count) 项放不下。" }
            if choice.smart.moveCount > 0 { return "建议先迁移 \(choice.smart.moveCount) 项旧素材，确认后才会移动。" }
            return choice.destinations+" · 保留来源文件"
        }
        return "预计写入 "+sizeText(summary.bytes)+" · 保留来源文件"
    }

    private func footer(_ summary:ImportSummary) -> some View {
        HStack(spacing:14) {
            if flow.busy {
                ProgressView().controlSize(.small)
                Text(flow.progress).lineLimit(1).truncationMode(.middle)
                Spacer()
                if flow.canCancel { Button("取消") { flow.cancel() }.buttonStyle(ActionStyle()) }
            } else if let result = flow.report {
                VStack(alignment:.leading,spacing:5) {
                    if batch?.withdrawn == true {
                        Text("本批已从图库隐藏，原件仍在原处。")
                    } else {
                        Text(m.demo && result.warning.isEmpty ? demoCount(summary) : "完成 \(result.finished.count) 项，失败 \(result.errors.count) 项")
                            .font(.headline)
                        Text(m.demo ? "个人图库和原文件均未改动。" : "写入 \(result.files) 个文件 · "+sizeText(result.bytes)+" · 来源文件保留在原处")
                            .font(.callout).foregroundStyle(Color.muted)
                    }
                }
                Spacer()
                if let entry = batch { BatchAction(m:m,entry:entry) }
                Button("再次核对") { flow.analyze(m) }.buttonStyle(ActionStyle())
                Button("查看图库") { m.go(.all) }.buttonStyle(ActionStyle(primary:true))
            } else if flow.plan != nil {
                let empty = summary.chosen.isEmpty
                let allowed = flow.rows.contains(where:\.allowed)
                VStack(alignment:.leading,spacing:5) {
                    Text(empty ? (allowed ? "还没有选择素材" : "本次没有可导入的素材") :
                         (m.demo ? demoCount(summary) : summary.actions))
                        .font(.system(size:15,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(empty ? (allowed ? "点「调整」选择想导入的素材。" :
                            (m.demo ? "可在「导入记录」查看或恢复之前的批次。" : "可以点「查看」核对跳过的原因。")) :
                            (m.demo ? "只更新演示库，个人图库和原文件不受影响。" :
                            copyHint(summary)))
                        .font(.callout).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if !flow.skipped.isEmpty {
                    Text("\(flow.skipped.count) 个位置未参与").font(.callout).foregroundStyle(Color.warn)
                        .help(flow.skipped.joined(separator:"\n"))
                }
                if !allowed {
                    if !m.demo { Button("更换来源…") { flow.pickSource(m) }.buttonStyle(ActionStyle()) }
                    Button("完成") { m.importing = false }.buttonStyle(ActionStyle(primary:true))
                } else {
                    Button { flow.run(m) } label: {
                        Label(importButton,systemImage:flow.allocation?.needsReview == true ? "arrow.right.circle" : "square.and.arrow.down")
                    }.buttonStyle(ActionStyle(primary:true)).disabled(empty).opacity(empty ? 0.45 : 1)
                }
            }
        }.frame(maxWidth:.infinity)
    }
}
