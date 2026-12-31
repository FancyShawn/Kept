import SwiftUI

struct StorageInsightView:View {
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    @State private var automatic = false
    @State private var oldID = ""
    @State private var newID = ""

    private func files(_ title:String,_ list:[String]) -> some View {
        DisclosureGroup {
            LazyVStack(alignment:.leading,spacing:8) {
                ForEach(list.indices,id:\.self) { i in
                    Text(list[i]).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    if i+1 < list.count { Divider() }
                }
            }.padding(10)
        } label:{ HStack { Text(title); Spacer(); Text("\(list.count)").monospacedDigit() } }
            .padding(12).background(Color.surface,in:RoundedRectangle(cornerRadius:10))
    }
    private func link(_ row:SmartCollection) -> some View {
        Button {
            dismiss()
            m.showCollection(row,storage:true)
        } label:{
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text(row.title).fontWeight(.semibold)
                    Text(row.reason).font(.caption).foregroundStyle(Color.muted)
                }
                Spacer()
                Text("\(row.items.count) 项 · "+sizeText(row.bytes)).monospacedDigit().foregroundStyle(Color.muted)
                Image(systemName:"chevron.right").font(.caption)
            }.padding(13).background(Color.surface,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body:some View {
        let report = StorageInsights(m.cat,items:m.all)
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("存储检查").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            }
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Text("按最近一次索引核对。离线记录可能已过期，查看报告不会访问 NAS 或云盘。")
                        .foregroundStyle(Color.muted)
                    ForEach(report.categories) { row in link(row) }
                    if !report.stale.isEmpty { files("超过 90 天未核对或尚未盘点",report.stale) }
                    if !report.sameLocation.isEmpty { files("同一位置有多份相同文件",report.sameLocation) }
                    if !report.sidecars.isEmpty { files("清单中缺少同名照片的 XMP",report.sidecars) }
                    if !report.residuals.isEmpty {
                        files("外部位置仍匹配删除指纹",report.residuals)
                        Text("包括已确认保留的副本。这里只列出索引中的路径，不重新创建已处理的提醒。")
                            .font(.callout).foregroundStyle(Color.muted)
                    }
                    if !m.demo {
                        Divider().padding(.vertical,4)
                        HStack {
                            Text("校验受管理的原件").font(.headline)
                            Spacer()
                            if m.auditRunning {
                                ProgressView().controlSize(.small)
                                Button("停止") { m.auditJob?.cancel() }.buttonStyle(ActionStyle())
                            } else {
                                Button("立即检查") { m.startAudit(sample:false) }.buttonStyle(ActionStyle(primary:true))
                                    .disabled(m.busy || m.importWorking)
                            }
                        }
                        Text("手动检查会读取 Mac 和已接入移动硬盘的在册原件，比对 SHA-256，可能耗时较长。不会修改文件。")
                            .font(.callout).foregroundStyle(Color.muted)
                        Toggle("在册运行期间，每天轮流抽查最多 20 个 Mac 本机原件",isOn:$automatic)
                            .toggleStyle(.checkbox).onChange(of:automatic) { _,on in
                                m.defaults.set(on,forKey:m.auditKey)
                                if on { m.checkAuditSchedule() }
                            }
                        if let audit = m.auditReport {
                            Text((audit.sample ? "抽查" : "手动检查")+" · "+audit.date.formatted(date:.abbreviated,time:.shortened)+" · 检查 \(audit.checked) 个文件，跳过 \(audit.skipped) 个")
                                .font(.callout)
                            if !audit.issues.isEmpty { files("内容不一致、缺失或读取失败",audit.issues) }
                            else if audit.checked > 0 { Label("本次已检查文件内容一致",systemImage:"checkmark.circle").foregroundStyle(Color.accentInk) }
                        }
                        replacement
                    }
                }.padding(.bottom,16)
            }
        }.padding(24).frame(width:720,height:550).background(Color.shelf)
            .onAppear { automatic = m.defaults.bool(forKey:m.auditKey) }
    }
    @ViewBuilder private var replacement:some View {
        let sources = m.cat.sources.filter { $0.isManagedOriginals || ($0.medium == .network && $0.verifiedIndex) }
        if sources.count > 1 {
            Divider().padding(.vertical,4)
            Text("换盘前核对").font(.headline)
            HStack {
                Picker("原位置",selection:$oldID) {
                    Text("选择位置").tag("")
                    ForEach(sources) { Text($0.displayName).tag($0.id) }
                }
                Picker("新位置",selection:$newID) {
                    Text("选择位置").tag("")
                    ForEach(sources.filter { $0.id != oldID }) { Text($0.displayName).tag($0.id) }
                }
            }.onChange(of:oldID) { _,id in if newID == id { newID = "" } }
            if let from = sources.first(where:{ $0.id == oldID }),let to = sources.first(where:{ $0.id == newID }), from.id != to.id {
                let ids = Set(to.copies.flatMap { $0.files.map(\.hash) })
                let missing = from.copies.flatMap(\.files).filter { !ids.contains($0.hash) }.map(\.file)
                if from.sharesBackupStorage(with:to) { Text("这两个位置可能在同一介质上。").foregroundStyle(Color.warn) }
                if !missing.isEmpty { files("目标索引中未找到的文件",missing) }
                else { Text("已登记的组件均有匹配。请重新完整校验并试恢复后再处理旧盘。").foregroundStyle(Color.muted) }
            }
            Text("按索引核对照片、视频和配套文件，不能替代整盘校验。不会移动文件或停用原位置。")
                .font(.caption).foregroundStyle(Color.muted)
        }
    }
}
