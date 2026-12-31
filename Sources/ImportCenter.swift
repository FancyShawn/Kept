import SwiftUI

struct ImportCenter:View {
    @ObservedObject var m:Model
    @StateObject var flow = ImportFlow()
    @State private var offeredPicker = false
    @State private var showGuide = false
    @State private var history = false
    @State private var creating = false
    @State private var settings = false
    @State private var showDistribution = false
    @State private var detail:ImportDetailRequest?

    private var batch:BatchEntry? {
        guard let id = flow.batchID else { return nil }
        return m.importHistory.first { $0.id == id }
    }
    private var migrating:Bool { flow.from?.isApplePhotos == true || m.appleMigrationID != nil }
    private var title:String {
        if migrating {
            if let result = flow.report {
                if result.cancelled { return "迁移已停止" }
                return result.errors.isEmpty && result.warning.isEmpty ? "迁移完成" : "请核对迁移结果"
            }
            return flow.busy && flow.plan != nil ? "正在迁移" : "迁移到在册"
        }
        if batch?.withdrawn == true { return "本批导入已隐藏" }
        if let report = flow.report {
            if report.cancelled { return "导入已停止" }
            if !report.errors.isEmpty || !report.warning.isEmpty { return "请核对导入结果" }
            return m.demo ? "模拟导入完成" : "导入完成"
        }
        if flow.busy { return flow.plan == nil ? "正在检查素材" : (flow.allocated.isEmpty ? "正在准备导入" : "正在导入") }
        if flow.resuming { return "继续导入" }
        return flow.plan == nil ? "导入素材" : "导入预览"
    }
    var body:some View {
        let summary = ImportSummary(rows:flow.busy ? [] : flow.rows,selected:flow.selected)
        VStack(alignment:.leading,spacing:0) {
            header.padding(.top,20)
            if flow.plan != nil {
                route.padding(.top,16)
                if migrating && flow.report == nil {
                    Text("将所选原件复制到在册，保留收藏和拍摄日期。Apple 照片中的原件会保留。")
                        .font(.callout).foregroundStyle(Color.muted).padding(.top,6)
                }
            }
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
                    Text(flow.allocated.isEmpty ? "正在计算各存储位置的可用空间" : (migrating ? "正在迁移，请保持硬盘连接" : "正在导入，请保持硬盘连接"))
                        .font(.headline)
                    Spacer()
                }.frame(maxWidth:.infinity)
            } else if flow.plan == nil { start } else { overview }
            if flow.busy || flow.plan != nil {
                Divider()
                footer(summary).frame(minHeight:76)
            }
        }.padding(.horizontal,26).background(Color.plane)
            .onAppear {
                if m.guidanceEnabled && !migrating && !m.defaults.bool(forKey:m.tipKey("import")) {
                    showGuide = true
                    m.defaults.set(true,forKey:m.tipKey("import"))
                }
                if m.demo {
                    if flow.plan == nil { flow.sample(m) }
                } else if m.importing && !offeredPicker && flow.from == nil {
                    offeredPicker = true
                    flow.loadPending(m)
                    if let id = m.appleMigrationID {
                        guard let source = m.cat.appleSources.first(where:{ $0.id == id }) else {
                            flow.notice = "该图库已解除关联。"
                            return
                        }
                        flow.from = source
                        flow.analyze(m)
                        return
                    }
                    guard flow.pending == nil else { return }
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
            .sheet(isPresented:$showDistribution) {
                if let choice = flow.allocation { HotProposalView(proposal:choice,balance:flow.balance) }
            }
            .sheet(item:$detail) { request in
                ImportItemReview(request:request,flow:flow,demo:m.demo,cache:m.store.cache)
            }
            .sheet(isPresented:$history) { ImportHistoryView(m:m) }
    }

    private var header:some View {
        HStack(spacing:13) {
            Text(title).font(KeptUI.title).foregroundStyle(Color.ink)
            if showGuide && flow.report == nil {
                Text("自动跳过重复项。确认前可查看存放位置，来源文件会保留。")
                    .font(KeptUI.caption).foregroundStyle(Color.muted).lineLimit(2)
            }
            if m.demo {
                Text("演示库").font(.system(size:12,weight:.medium)).foregroundStyle(Color.accentInk)
                    .padding(.vertical,4).padding(.horizontal,9).background(Color.accentInk.opacity(0.1),in:Capsule())
            }
            Spacer()
            Button { history = true } label: { Label("导入记录",systemImage:"clock.arrow.circlepath") }
                .buttonStyle(ActionStyle())
            Menu {
                if flow.plan != nil && !migrating { Button("更换来源…") { flow.pickSource(m) } }
                Button("存储设置") { settings = true }
                if flow.pending != nil && flow.plan == nil {
                    Button("清除未完成的任务") { flow.discardPending(m) }
                }
                if flow.plan != nil {
                    Divider()
                    Button(m.demo ? "重新检查示例" : "重新检查") { flow.analyze(m) }
                }
                if flow.report == nil && flow.plan != nil {
                    Button("恢复推荐选择") { flow.restoreSelection() }
                    Button("取消全部选择") { flow.selected = [] }
                }
            } label: { Image(systemName:"ellipsis") }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(IconActionStyle())
                .accessibilityLabel("更多导入操作").help("更多导入操作")
            Divider().frame(height:15)
            Button { m.importing = false } label: {
                Image(systemName:"xmark")
            }.buttonStyle(IconActionStyle()).keyboardShortcut(.cancelAction).help("关闭导入").accessibilityLabel("关闭导入")
        }.frame(height:34).foregroundStyle(Color.ink).disabled(flow.busy)
    }

    private var route:some View {
        HStack(spacing:14) {
            if let from = flow.from {
                Image(systemName:migrating ? from.symbol : "folder").font(.title2).foregroundStyle(Color.muted)
                VStack(alignment:.leading,spacing:4) {
                    Text("来源 · 只读 · \(flow.rows.count) 项").font(KeptUI.caption).foregroundStyle(Color.muted)
                    Text(from.name).lineLimit(1).truncationMode(.middle)
                        .fontWeight(.semibold).help(from.path.isEmpty ? from.name : from.path)
                }.frame(maxWidth:194,alignment:.leading)
            }
            Image(systemName:"arrow.right").foregroundStyle(Color.muted).padding(.trailing,6)
            Image(systemName:"photo.on.rectangle").font(.title2).foregroundStyle(Color.muted)
            VStack(alignment:.leading,spacing:2) {
                Text(m.cat.current.name).font(KeptUI.caption).foregroundStyle(Color.muted)
                    .lineLimit(1).truncationMode(.middle).help(m.cat.current.name)
                if flow.report == nil {
                    projectMenu.disabled(flow.resuming).padding(.leading,-6)
                } else {
                    Text(flow.plan?.selectedProject?.name ?? "不加入相册")
                        .lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                }
            }.frame(maxWidth:184,alignment:.leading)
            if flow.report == nil {
                VStack(alignment:.leading,spacing:2) {
                    Text("存入位置").font(KeptUI.caption).foregroundStyle(Color.muted)
                    destination.disabled(flow.resuming).frame(height:26)
                }
            }
            Spacer()
            if flow.report == nil, !flow.busy, let session = flow.allocation?.session,
               let target = session.mac ?? session.targets.first {
                let volume = target.volume
                VStack(alignment:.trailing,spacing:4) {
                    Text((target.id == session.settings.macID ? "本机" : "硬盘")+"预计还可存入")
                        .font(KeptUI.caption).foregroundStyle(Color.muted)
                    Text(capacityText(volume.room)).monospacedDigit().fontWeight(.medium)
                        .foregroundStyle(volume.room > 0 ? Color.ink : Color.warn)
                }.fixedSize().help("当前可用 "+sizeText(volume.free)+"，预留 "+capacityText(volume.reserve))
            } else if flow.moved > 0 {
                Text("已迁移 \(flow.moved) 项旧原件").foregroundStyle(Color.muted)
            }
        }.font(KeptUI.body).foregroundStyle(Color.ink).padding(.horizontal,18).frame(height:72)
            .background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius)).disabled(flow.busy)
    }

    private var projectMenu:some View {
        let name = flow.projects(m).first { $0.id == flow.projectID }?.name
        return ChoiceMenu(label:"加入相册",value:name ?? "不加入相册",tint:.accentInk) {
            MenuChoices("加入相册",selection:$flow.projectID) {
                Text("不加入相册").tag(nil as UUID?)
                ForEach(flow.projects(m)) { item in Label(item.name,systemImage:item.storesOriginals ? "folder" : "rectangle.stack").tag(Optional(item.id)) }
            }
            Divider()
            Button("新建相册…") { creating = true }
        }.frame(maxWidth:184,alignment:.leading)
            .help("带文件夹图标的相册会单独存放新原片。")
    }

    private var start:some View {
        VStack(spacing:15) {
            Spacer()
            if flow.busy {
                ProgressView().controlSize(.large)
                Text("正在检查重复的照片和视频").font(.title3.bold())
                Text("此时不会把原件写入图库。").foregroundStyle(Color.muted)
            } else if let saved = flow.pending, flow.from == nil {
                Image(systemName:"arrow.clockwise.circle").font(.system(size:40)).foregroundStyle(Color.accentInk)
                Text("上次导入尚未完成").font(.title2.bold())
                Text(saved.source.name+" · 待检查 \(saved.count) 项").lineLimit(1).foregroundStyle(Color.muted)
                HStack(spacing:12) {
                    Button("选择其他文件夹…") { flow.pickSource(m) }.buttonStyle(ActionStyle())
                    Button("继续导入") { flow.resume(m) }.buttonStyle(ActionStyle(primary:true))
                }
            } else {
                Image(systemName:flow.needsAccessConfirmation ? "externaldrive.badge.questionmark" : "photo.stack")
                    .font(.system(size:42,weight:.light)).foregroundStyle(Color.accentInk)
                Text(flow.from?.name ?? "选择照片和视频所在的文件夹")
                    .font(.system(size:21,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    .help(flow.from?.path ?? "")
                if flow.needsAccessConfirmation {
                    Text("这里可能包含在线文件。继续检查可能会下载原件或唤醒 NAS。")
                        .foregroundStyle(Color.muted)
                } else if flow.from == nil && !migrating {
                    Text("自动检查重复项，确认导入后才会复制。").foregroundStyle(Color.muted)
                }
                HStack(spacing:12) {
                    if !migrating {
                        Button(flow.from == nil ? "选择文件夹…" : "更换来源…") { flow.pickSource(m) }
                            .buttonStyle(ActionStyle(primary:flow.from == nil))
                    }
                    if flow.from != nil {
                        Button(flow.needsAccessConfirmation ? "继续检查" : "重试") {
                            flow.analyze(m,allowRemote:flow.needsAccessConfirmation)
                        }.buttonStyle(ActionStyle(primary:true)).disabled(m.cat.storagePreferences == nil)
                    }
                }.padding(.vertical,4)
            }
            Spacer()
        }.frame(maxWidth:.infinity)
    }

    @ViewBuilder private var destination:some View {
        let members = m.cat.storagePreferences?.memberIDs.compactMap { id in m.cat.sources.first { $0.id == id } } ?? []
        if members.count < 2 {
            let target = flow.to ?? members.first
            Label(target?.displayName ?? MacModel.current.rawValue,systemImage:target?.symbol ?? MacModel.current.symbol)
                .lineLimit(1).truncationMode(.middle).fontWeight(.medium)
        } else {
            ChoiceMenu(label:"导入位置",value:flow.to?.displayName ?? "自动分配",icon:flow.to?.symbol ?? "externaldrive") {
                MenuChoices("导入位置",selection:Binding<String?>(get:{ flow.to?.id },set:{ id in
                    if id != flow.to?.id { flow.chooseTarget(members.first { $0.id == id },model:m) }
                })) {
                    Text("自动分配").tag(nil as String?)
                    Section("本次只写入") {
                        ForEach(members) { source in Text(source.displayName).tag(Optional(source.id)) }
                    }
                }
            }.frame(maxWidth:200,alignment:.leading).padding(.leading,-6)
                .help("指定硬盘时不迁移旧素材。更改后自动重新检查。")
        }
    }

    private var overview:some View {
        let columns = [GridItem(.adaptive(minimum:200),spacing:14)]
        let staged = flow.previewFolder
        let editing = flow.report == nil
        let allocation = editing ? flow.allocation : nil
        let withdrawn = batch?.withdrawn == true
        return KeptScrollView {
            LazyVStack(alignment:.leading,spacing:20) {
                if let result = flow.report, !result.warning.isEmpty {
                    Text(result.warning).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
                }
                if let project = flow.plan?.selectedProject, editing {
                    Text(project.storesOriginals ? "新原片存入「项目/"+project.name+"」，补齐和恢复的素材留在原处。" : "加入「"+project.name+"」，不改变原片存放方式。")
                        .foregroundStyle(Color.warn).lineLimit(2)
                }
                ForEach(flow.sections.filter { !$0.isSkipped }) { section in
                    grid(section,columns:columns,editing:editing,withdrawn:withdrawn,allocation:allocation)
                }
                ForEach(flow.sections.filter(\.isSkipped)) { section in
                    ImportSkippedRow(section:section,demo:m.demo,staged:staged,cache:m.store.cache) { detail = $0 }
                }
            }.padding(.vertical,20)
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
    }

    private func grid(_ section:ImportSection,columns:[GridItem],editing:Bool,
                      withdrawn:Bool,allocation:HotProposal?) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) {
                Text(withdrawn && section.id == .completed ? "已隐藏" : (migrating && section.id == .suggested ? "可迁移" : section.heading))
                    .font(KeptUI.section)
                Text("\(section.rows.count) 项").monospacedDigit().foregroundStyle(Color.muted)
                Spacer()
                if editing && section.id == .suggested {
                    let all = section.rows.allSatisfy { flow.selected.contains($0.id) }
                    Button(all ? "取消全选" : "全选") { flow.toggleSuggested() }
                        .foregroundStyle(Color.accentInk)
                }
            }.frame(height:21)
            LazyVGrid(columns:columns,spacing:18) {
                ForEach(section.rows) { row in
                    let place = allocation?.placement(row.id,balance:flow.balance)
                    ImportTile(row:row,selected:flow.selected.contains(row.id),
                               editing:editing,demo:m.demo,staged:flow.previewFolder,cache:m.store.cache,
                               destination:place?.target.source.displayName, diskIndex:place?.index,
                               toggle:{ flow.toggle(row) }) {
                        if let i = section.rows.firstIndex(where:{ $0.id == row.id }) {
                            detail = ImportDetailRequest(section:section,first:i)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func selectionSummary(_ summary:ImportSummary) -> some View {
        let empty = summary.chosen.isEmpty
        let restoring = !empty && summary.restores == summary.chosen.count
        let allowed = flow.rows.contains(where:\.allowed)
        let choice = flow.allocation
        let distribution = flow.distribution
        let blocked = !(distribution?.unplaced.isEmpty ?? true)
        let moves = distribution?.moveCount ?? 0
        let calculating = !empty && choice == nil
        VStack(alignment:.leading,spacing:7) {
            if empty {
                Text(allowed ? "还没有选择素材" : (migrating ? "没有可迁移的原件" : "本次没有可导入的素材")).font(.headline)
                Text(allowed ? "点按缩略图即可选择。" : "点按缩略图可核对跳过的原因。")
                    .font(.callout).foregroundStyle(Color.muted)
            } else {
                HStack(spacing:10) {
                    Text(summary.actions).font(KeptUI.body.weight(.semibold))
                        .fixedSize(horizontal:false,vertical:true).monospacedDigit()
                    Text(restoring ? "无需重新复制" : "\(summary.files) 个文件 · "+sizeText(summary.bytes))
                        .foregroundStyle(Color.muted).monospacedDigit().fixedSize()
                    if choice != nil {
                        Button("分配明细") { showDistribution = true }
                            .font(.callout).foregroundStyle(Color.accentInk).fixedSize()
                            .accessibilityLabel("查看存储分配明细")
                    }
                }
                if let choice {
                    ImportDistribution(proposal:choice,balance:flow.balance)
                    if let distribution, blocked {
                        Text("空间不足，\(distribution.unplaced.count) 项放不下。本次不会写入或迁移，请减少选择或接入硬盘后重新检查。")
                            .font(KeptUI.body).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
                    }
                    if !flow.skipped.isEmpty {
                        Text("\(flow.skipped.count) 个位置未参与分配，请查看分配明细。")
                            .font(KeptUI.caption).foregroundStyle(Color.warn)
                            .help(flow.skipped.joined(separator:"\n"))
                    }
                } else {
                    Text("正在计算分配…").font(.callout).foregroundStyle(Color.muted)
                }
            }
        }.padding(.vertical,14)
        Spacer(minLength:0)
        if !allowed {
            if !migrating { Button("更换来源…") { flow.pickSource(m) }.buttonStyle(ActionStyle()) }
            Button("完成") { m.importing = false }.buttonStyle(ActionStyle(primary:true))
        } else if blocked {
            Button("调整存储设置…") { settings = true }.buttonStyle(ActionStyle())
            Button("重新检查") { flow.analyze(m) }.buttonStyle(ActionStyle(primary:true))
        } else {
            let verb = migrating ? "迁移" : "导入"
            let action = restoring ? "恢复显示 \(summary.restores) 项" : (empty ? verb : verb+" \(summary.chosen.count) 项")
            let prefix = moves > 0 ? "迁移 \(moves) 项旧原件并" : ""
            Button("取消") { m.importing = false }.buttonStyle(ActionStyle())
            Button {
                flow.run(m,confirmingMigration:moves > 0 ? choice?.id : nil)
            } label: {
                Text((m.demo ? "模拟" : "") + prefix + action)
            }.buttonStyle(ActionStyle(primary:true)).fixedSize()
                .accessibilityHint(moves > 0 ? "先按预览方案迁移旧原件，再导入所选素材。" : "")
                .disabled(empty || calculating)
        }
    }

    private func footer(_ summary:ImportSummary) -> some View {
        VStack(alignment:.leading,spacing:0) {
            if !flow.busy, flow.report == nil, let choice = flow.allocation, choice.direct != nil {
                ImportMigrationNotice(proposal:choice,balance:$flow.balance).padding(.top,12)
            }
            actions(summary).frame(minHeight:68)
        }
    }

    private func actions(_ summary:ImportSummary) -> some View {
        HStack(spacing:14) {
            if flow.busy {
                ProgressView().controlSize(.small)
                Text(flow.progress).lineLimit(1).truncationMode(.middle)
                Spacer()
                if flow.canCancel {
                    Button(flow.allocated.isEmpty ? "取消" : (migrating ? "停止迁移" : "停止导入")) { flow.cancel() }.buttonStyle(ActionStyle())
                }
            } else if let result = flow.report {
                VStack(alignment:.leading,spacing:4) {
                    Text(batch?.withdrawn == true ? "已隐藏 \(result.finished.count) 项，文件仍保留" : "已完成 \(result.finished.count) 项").font(.headline)
                    if flow.moved > 0 { Text("撤回导入不会移回已迁移的旧原件。").font(KeptUI.caption).foregroundStyle(Color.muted) }
                    if let pending = flow.pending {
                        Text("还有 \(pending.count) 项未完成，重新接入来源后可继续。").font(KeptUI.caption).foregroundStyle(Color.warn)
                    }
                }
                Spacer()
                if let entry = batch { BatchAction(m:m,entry:entry) }
                if flow.pending != nil {
                    Button("稍后继续") { m.importing = false }.buttonStyle(ActionStyle())
                    Button("重试未完成项") { flow.resume(m) }.buttonStyle(ActionStyle(primary:true))
                } else {
                    Button("完成") { m.go(.all) }.buttonStyle(ActionStyle(primary:true))
                }
            } else if flow.plan != nil {
                selectionSummary(summary)
            }
        }.frame(maxWidth:.infinity)
    }
}
