import SwiftUI

struct StorageInsightView:View {
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    @State private var automatic = false

    enum Page:String,CaseIterable {
        case risks = "待处理", space = "空间建议", verify = "原件校验"
    }
    @State private var page = Page.risks

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("存储检查").font(KeptUI.title)
                Spacer()
                if m.auditRunning && page != .verify {
                    ProgressView().controlSize(.small)
                    Button("正在校验原件") { page = .verify }.buttonStyle(.plain).foregroundStyle(Color.accentInk)
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            }.frame(height:34)
            ChoiceSegments("检查任务",selection:$page,options:Page.allCases.map { Choice($0,$0.rawValue) })
                .frame(height:KeptUI.controlHeight)
            KeptScrollView {
                VStack(alignment:.leading,spacing:16) {
                    switch page {
                    case .risks, .space:
                        let safety = m.storageSafety
                        let report = StorageInsights(m.cat,items:m.all,safety:safety)
                        // StorageInsights emits the safety collection first, only
                        // when there are risks. Keep its original gallery scope.
                        if page == .risks {
                            risks(report,safety:safety)
                        } else {
                            space(Array(report.categories.dropFirst(safety.count > 0 ? 1 : 0)))
                        }
                    case .verify: verification
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,12)
            }.id(page)
        }.padding(24).frame(width:720,height:550)
            .font(KeptUI.body).foregroundStyle(Color.ink).background(Color.plane).tint(.accentInk)
            .onAppear { automatic = m.defaults.bool(forKey:m.auditKey) }
    }

    private func heading(_ title:String,_ hint:String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(KeptUI.section)
            Text(hint).font(KeptUI.caption).foregroundStyle(Color.muted)
                .fixedSize(horizontal:false,vertical:true)
        }
    }

    private func panel<Content:View>(@ViewBuilder _ content:()->Content) -> some View {
        VStack(alignment:.leading,spacing:0) { content() }
            .padding(.horizontal,16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
    }

    private func files(_ title:String,_ list:[String],unit:String = "个文件",hint:String) -> some View {
        DisclosureGroup {
            LazyVStack(alignment:.leading,spacing:8) {
                Text(hint).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                ForEach(list.indices,id:\.self) { i in
                    Divider()
                    Text(list[i]).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }
            }.font(KeptUI.caption).padding(.vertical,12)
        } label:{
            HStack {
                Text(title)
                Spacer()
                Text("\(list.count) "+unit).monospacedDigit().foregroundStyle(Color.muted)
            }.frame(minHeight:42).contentShape(Rectangle())
        }
    }

    private func show(_ row:SmartCollection) {
        dismiss()
        m.settingsPage = nil
        m.showCollection(row,storage:true)
    }

    private func guidance(_ risk:StorageSafety.Risk) -> String {
        switch risk {
        case .missing: return "先在拍摄设备或备份中找回原件和配套文件。"
        case .local: return "先保留本地原件，在独立设备上另存一份并核对。"
        case .backup: return "先从备份取回完整原件，再导入在册。"
        case .review: return "核对文件内容，并确认两份副本存放在不同设备上。"
        }
    }

    @ViewBuilder private func risks(_ report:StorageInsights,safety:StorageSafety) -> some View {
        heading("原件与副本","依据上次记录，离线位置可能有变化。查看此页不会访问 NAS 或网盘。")
        if safety.count > 0, let row = report.categories.first {
            panel {
                HStack {
                    Label("\(safety.count) 项需要核对",systemImage:"exclamationmark.shield")
                        .font(KeptUI.section).foregroundStyle(Color.warn)
                    Text(sizeText(row.bytes)).font(KeptUI.caption).foregroundStyle(Color.muted)
                    Spacer()
                    Button("在图库查看") { show(row) }.buttonStyle(ActionStyle())
                }.frame(minHeight:60)
                ForEach(safety.risks,id:\.self) { risk in
                    let items = safety.groups[risk] ?? []
                    Divider()
                    Button {
                        show(SmartCollection(section:"存储管理",title:risk.rawValue,reason:guidance(risk),items:items))
                    } label:{
                        HStack(spacing:14) {
                            Text(risk.rawValue).fontWeight(.medium).frame(width:68,alignment:.leading)
                            Text(guidance(risk)).font(KeptUI.caption).foregroundStyle(Color.muted)
                            Spacer()
                            Text("\(items.count) 项").monospacedDigit()
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)
                        }.frame(minHeight:48).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        } else {
            panel {
                Label(safety.total == 0 ? "暂无素材，导入后可查看副本状态。" :
                      "上次记录中，\(safety.total) 项素材均有独立副本。",
                      systemImage:safety.total == 0 ? "photo" : "checkmark.circle")
                    .frame(minHeight:60)
            }
        }
        if !report.stale.isEmpty || !report.sameLocation.isEmpty || !report.sidecars.isEmpty || !report.residuals.isEmpty {
            Text("位置与文件记录").font(KeptUI.section)
            panel {
                if !report.stale.isEmpty {
                    files("未盘点或超过 90 天未核对",report.stale,unit:"个位置",hint:"在存储管理中选择对应位置，更新清单或重新校验。")
                }
                if !report.sameLocation.isEmpty {
                    files("同一位置有重复文件",report.sameLocation,unit:"组",hint:"先核对各个路径。同一设备上的重复文件不能作为独立备份。")
                }
                if !report.sidecars.isEmpty {
                    files("没有同名照片的 XMP 文件",report.sidecars,hint:"清单中没有对应照片，请先确认照片是否已改名或移动。")
                }
                if !report.residuals.isEmpty {
                    files("外部位置仍有已删除素材的记录",report.residuals,unit:"条",hint:"包括已确认保留的副本。这里只列出索引中匹配删除指纹的路径，不会重新创建提醒。")
                }
            }
        }
    }

    @ViewBuilder private func space(_ rows:[SmartCollection]) -> some View {
        heading("为 Mac 腾出空间","点击建议可先在图库选片。容量按素材统计，实际能释放多少空间以保留明细为准。")
        if rows.isEmpty {
            panel {
                Label("按当前记录，暂无适合迁移或释放空间的素材。",systemImage:"internaldrive")
                    .frame(minHeight:68)
            }
        } else {
            panel {
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider() }
                    Button { show(row) } label:{
                        HStack(spacing:14) {
                            VStack(alignment:.leading,spacing:5) {
                                Text(row.title).fontWeight(.semibold)
                                Text(row.reason).font(KeptUI.caption).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Text("\(row.items.count) 项 · "+sizeText(row.bytes)).monospacedDigit()
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)
                        }.frame(minHeight:76).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        if m.settingsPages.contains(.storage) {
            HStack {
                Text("在存储设置中调整预留空间、添加硬盘或预览迁移。")
                    .font(KeptUI.caption).foregroundStyle(Color.muted)
                Spacer()
                Button("存储设置") {
                    dismiss()
                    m.settingsPage = .storage
                }.buttonStyle(ActionStyle()).disabled(m.busy || m.importWorking)
            }
        }
    }

    @ViewBuilder private var verification:some View {
        heading("校验在册管理的原件",m.demo ? "演示库只核对模拟记录，不会读取真实文件。" :
            "读取 Mac 和已接入移动硬盘上的原件并比对 SHA-256。可能耗时较长，文件不会改动。")
        panel {
            HStack {
                Label(m.auditRunning ? "正在校验原件…" : "手动检查所有可用原件",systemImage:"checkmark.shield")
                    .fontWeight(.medium)
                Spacer()
                if m.auditRunning {
                    ProgressView().controlSize(.small)
                    Button("停止") { m.auditJob?.cancel() }.buttonStyle(ActionStyle())
                } else {
                    Button((m.auditReport?.skipped ?? 0) > 0 ? "重新检查" : "立即检查") { m.startAudit(sample:false) }
                        .buttonStyle(ActionStyle(primary:true)).disabled(m.busy || m.importWorking)
                }
            }.frame(minHeight:62)
            Divider()
            // Loading the saved state must not act like a click.
            Toggle(isOn:Binding(
                get:{ automatic },
                set:{ on in
                    automatic = on
                    m.defaults.set(on,forKey:m.auditKey)
                    if on { m.checkAuditSchedule() }
                }
            )) {
                VStack(alignment:.leading,spacing:4) {
                    Text("每天自动抽查")
                    Text("在册运行期间，每天轮流抽查最多 20 个 Mac 本机原件。")
                        .font(KeptUI.caption).foregroundStyle(Color.muted)
                }
            }.toggleStyle(.checkbox).frame(minHeight:66)
        }
        if let audit = m.auditReport {
            heading(audit.sample ? "上次抽查" : "上次手动检查",
                audit.date.formatted(date:.abbreviated,time:.shortened)+" · 已检查 \(audit.checked) 个文件，跳过 \(audit.skipped) 个")
            if !audit.issues.isEmpty {
                panel {
                    files("内容不一致、缺失或读取失败",audit.issues,hint:"包含尚未复核的历史异常。保留现有文件，核对设备连接与权限后重新检查。")
                }
            } else if audit.checked > 0 {
                Label("已检查的文件未发现异常",systemImage:"checkmark.circle").foregroundStyle(Color.muted)
            }
            if audit.skipped > 0 {
                Label("跳过的文件尚未核实。请接入硬盘并确认访问权限后重试。",systemImage:"exclamationmark.circle")
                    .foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
            }
        } else if !m.auditRunning {
            Text("本次打开图库后还没有校验记录。").font(KeptUI.caption).foregroundStyle(Color.muted)
        }
    }
}
