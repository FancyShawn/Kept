import SwiftUI

struct HotProposalView:View {
    let proposal:HotProposal
    let proceed:(Bool)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var balance = true
    @State private var showingFiles = false
    private var allocation:HotDistribution { proposal.plan(balance) }
    private var session:HotSession { proposal.session }
    private var optimizing:Bool { session.optimizing }
    private var title:String { optimizing ? "优化存储空间" : "本次导入方案" }
    private var button:String {
        if optimizing { return "确认迁移" }
        return allocation.moveCount > 0 ? "确认迁移并导入" : "确认导入"
    }
    private var summary:String {
        if optimizing {
            let reserve = session.settings.reserveBytes
            return "Mac 预留 "+sizeText(reserve)+" · 只在低于预留时转移较早的素材"
        }
        return proposal.actions+" · "+sizeText(proposal.bytes)+" · 来源文件保留在原处"
    }

    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.system(size:23,weight:.bold))
                    Text(summary).font(.callout).foregroundStyle(Color.muted)
                }
                Spacer()
                Button(showingFiles ? "返回概览" : "文件明细") { showingFiles.toggle() }
                    .buttonStyle(ActionStyle())
            }
            if proposal.direct != nil {
                HStack(spacing:9) {
                    option(true,"智能均衡","腾出 Mac 空间，优先存近期原件")
                    option(false,"仅导入新素材","不移动旧文件，仅使用现有空间")
                }
            }
            ScrollView {
                if showingFiles { files } else { overview }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !allocation.unplaced.isEmpty {
                Text("有 \(allocation.unplaced.count) 项（"+sizeText(HotDistribution.bytes(allocation.unplaced))+"）放不下。请接入硬盘、调整选择或预留空间后重试。本次不会写入。")
                    .foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
            } else if allocation.moveCount > 0 {
                Label("先迁移 \(allocation.moveCount) 项（"+sizeText(allocation.moveBytes)+"）。逐项核验并登记副本后移除 Mac 原件，撤回导入不会移回这些原件。",systemImage:"arrow.right.arrow.left")
                    .foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack {
                Button("返回") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                if !optimizing || allocation.moveCount > 0 {
                    Button(button) { proceed(balance) }.buttonStyle(ActionStyle(primary:true))
                        .disabled(!allocation.unplaced.isEmpty)
                }
            }
        }.padding(24).frame(width:660,height:min(566,(NSScreen.main?.visibleFrame.height ?? 800)-90))
            .background(Color.shelf).tint(.accentInk).preferredColorScheme(.dark)
    }

    private func option(_ active:Bool,_ title:String,_ subtitle:String) -> some View {
        let selected = balance == active
        return Button { balance = active } label:{
            HStack(alignment:.top,spacing:9) {
                Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentInk : Color.muted)
                VStack(alignment:.leading,spacing:5) {
                    Text(title).fontWeight(.semibold)
                    Text(subtitle).foregroundStyle(Color.muted).font(.caption)
                }
            }.padding(13).frame(maxWidth:.infinity,alignment:.leading)
                .background(selected ? Color.accentInk.opacity(0.08) : Color.surface,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? Color.accentInk.opacity(0.75) : Color.clear))
        }.buttonStyle(.plain)
    }
    private var overview:some View {
        VStack(alignment:.leading,spacing:12) {
            if optimizing && allocation.moveCount == 0 {
                Label((session.mac?.volume.room ?? 0) >= 0 ? "Mac 已有足够预留空间。" :
                        "暂无可安全迁移的原件。请接入已配置的移动硬盘后再试。",systemImage:"info.circle")
                    .foregroundStyle(Color.accentInk).fixedSize(horizontal:false,vertical:true)
            }
            ForEach(session.targets,id:\.id) { target in capacity(target) }
            if let mac = session.mac, optimizing && mac.volume.room + allocation.moveBytes < 0 {
                Text("仍缺 "+sizeText(-mac.volume.room-allocation.moveBytes)+" 预留空间。固定保留的项目、日期或组件待核对的素材不会迁移。").foregroundStyle(Color.warn)
            }
            if !session.skipped.isEmpty {
                Text("本次未使用 · "+session.skipped.joined(separator:"；")).foregroundStyle(Color.muted)
            }
            if proposal.reviews > 0 {
                Text("有 \(proposal.reviews) 项由你手动选中，请确认日期和文件配对无误。").foregroundStyle(Color.warn)
            }
            if let project = session.plan.selectedProject {
                Text("实际写入的素材将归入「"+project.name+"」，替换原项目归属。").foregroundStyle(Color.muted)
            }
            Text("按完整素材分配。Mac 优先保留最近 \(session.settings.recentMonths) 个月的原件，移动硬盘预留 5%。实际可用空间将在写入前复核。")
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
        }.padding(.trailing,6)
    }
    private func movedYears(_ rows:[ImportRow]) -> String {
        let years = session.catalog.current.yearOverrides ?? [:]
        let values = Set(rows.compactMap { years[$0.incoming.id] ?? Int($0.incoming.day.prefix(4)) })
        guard let first = values.min(), let last = values.max() else { return "" }
        return (first == last ? String(first) : "\(first)–\(last)")+" 年 · "
    }
    private func capacity(_ target:HotTarget) -> some View {
        let isMac = target.id == session.settings.macID
        let added = allocation.incoming[target.id] ?? []
        let moves = allocation.moves[target.id] ?? []
        let imported = HotDistribution.bytes(added)
        let delta = isMac ? -allocation.moveBytes : HotDistribution.bytes(moves)
        let volume = target.volume
        let after = max(0,volume.free-imported-delta)
        let used = min(1,max(0,1-Double(after)/Double(max(1,volume.total))))
        return VStack(alignment:.leading,spacing:9) {
            HStack {
                Label(target.source.name,systemImage:isMac ? "internaldrive" : "externaldrive").fontWeight(.semibold)
                Spacer()
                Text("可用 "+sizeText(volume.free)+" → "+sizeText(after)).font(.caption).monospacedDigit()
            }
            GeometryReader { geo in
                Capsule().fill(Color.surface).overlay(alignment:.leading) {
                    Capsule().fill(Color.accentInk.opacity(0.8)).frame(width:geo.size.width*used)
                }
            }.frame(height:5)
            HStack {
                if delta != 0 { Text((isMac ? "迁出 " : movedYears(moves)+"从 Mac 迁入 ")+sizeText(abs(delta))).foregroundStyle(Color.warn) }
                if !added.isEmpty { Text("本次写入 "+sizeText(imported)).foregroundStyle(Color.accentInk) }
                if added.isEmpty && delta == 0 { Text("本次不写入") }
                Spacer()
                Text("预留 "+sizeText(volume.reserve))
            }.font(.caption).foregroundStyle(Color.muted)
        }.padding(12).background(Color.surface,in:RoundedRectangle(cornerRadius:9))
    }

    private var files:some View {
        LazyVStack(alignment:.leading,spacing:9) {
            ForEach(session.targets,id:\.id) { target in
                fileRows(allocation.moves[target.id] ?? [],title:"从 Mac 迁移到 "+target.source.name,move:true)
                fileRows(allocation.incoming[target.id] ?? [],title:"导入到 "+target.source.name,move:false)
            }
            fileRows(allocation.unplaced,title:"未分配",move:false)
        }
    }
    @ViewBuilder private func fileRows(_ rows:[ImportRow],title:String,move:Bool) -> some View {
        if !rows.isEmpty {
            Text(title+" · \(rows.count) 项").fontWeight(.semibold).foregroundStyle(move ? Color.warn : Color.accentInk)
            ForEach(rows) { row in
                VStack(alignment:.leading,spacing:4) {
                    Text(row.incoming.files[0].name+" · "+sizeText(row.bytes)).textSelection(.enabled)
                    ForEach(row.writes,id:\.relative) { part in
                        Text("→ "+part.output.name).foregroundStyle(Color.muted).textSelection(.enabled)
                    }
                }.font(.callout).padding(.bottom,4)
            }
        }
    }
}

struct HotOptimizationView:View {
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    @State private var proposal:HotProposal?
    @State private var task:Task<Void,Never>?
    @State private var progress = ""
    @State private var summary = ""
    var body:some View {
        Group {
            if let proposal, task == nil {
                HotProposalView(proposal:proposal) { _ in run(proposal) }
            } else {
                VStack(alignment:.leading,spacing:16) {
                    Text("优化存储空间").font(.title2.bold())
                    if task != nil {
                        HStack { ProgressView().controlSize(.small); Text(progress).lineLimit(2) }
                        Button("停止") { task?.cancel() }.buttonStyle(ActionStyle())
                    } else {
                        Text(summary).fixedSize(horizontal:false,vertical:true)
                        Button("完成") { dismiss() }.buttonStyle(ActionStyle(primary:true))
                    }
                }.padding(25).frame(width:500,alignment:.leading).background(Color.shelf)
            }
        }.interactiveDismissDisabled(task != nil)
            .onAppear { if summary.isEmpty && proposal == nil && task == nil { run(nil) } }
    }
    private func run(_ plan:HotProposal?) {
        let cat = m.cat,cache = m.store.cache
        m.importWorking = true
        progress = "正在核对热存储…"
        task = Task {
            defer { task = nil; m.importWorking = false }
            let update:@Sendable (String)->Void = { message in
                Task { @MainActor in progress = message }
            }
            if let plan {
                proposal = nil
                let result = await HotExecution(session:plan.session,distribution:plan.smart).execute(model:m,progress:update)
                summary = (result.report.cancelled ? "已停止。" : "")+"已迁移 \(result.moved) 项 · "+sizeText(result.movedBytes)+"。"+result.report.warning
            } else {
                do {
                    let session = try await HotSession.preview(from:nil,library:cat,cache:cache,progress:update)
                    try Task.checkCancellation()
                    proposal = HotProposal(session:session,ids:[])
                } catch { summary = error is CancellationError ? "已取消，文件未移动。" : error.localizedDescription }
            }
        }
    }
}
