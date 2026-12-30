import SwiftUI

struct PurgeButton:View {
    @ObservedObject var m:Model
    let ids:Set<String>
    var body:some View {
        Button(role:.destructive) { m.reviewTrash(ids) } label:{
            Label(m.demo ? "模拟彻底删除…" : "彻底删除…",systemImage:"trash.slash")
                .frame(maxWidth:.infinity)
        }.buttonStyle(ActionStyle(danger:true)).disabled(m.busy || m.importWorking)
    }
}

struct TrashReview:View {
    @ObservedObject var m:Model
    let plan:TrashPlan
    @State private var acknowledged = false

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Image(systemName:"exclamationmark.triangle.fill").font(.title).foregroundStyle(Color.warn)
                VStack(alignment:.leading,spacing:5) {
                    Text(plan.ids.isEmpty ? "没有可清理的素材" :
                         (plan.demo ? "模拟彻底删除 \(plan.ids.count) 项素材？" :
                            (plan.count == 0 ? "仅清理 \(plan.ids.count) 项本机预览？" : "彻底删除 \(plan.ids.count) 项素材？")))
                        .font(.title2.bold())
                    if plan.count > 0 {
                        Text("\(plan.count) 个文件 · \(sizeText(plan.bytes))"+(plan.favorites > 0 ? " · 含 \(plan.favorites) 项收藏" : ""))
                            .foregroundStyle(plan.favorites > 0 ? Color.warn : Color.muted)
                    }
                }
            }
            if plan.count > 0 {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:8) {
                        ForEach(plan.targets) { target in
                            HStack {
                                Text(target.source.name).fontWeight(.semibold)
                                Spacer()
                                Text("\(target.files.count) 个文件 · \(sizeText(target.bytes))")
                            }
                            ForEach(target.files.indices,id:\.self) { index in
                                let part = target.files[index]
                                HStack {
                                    Text(part.file).lineLimit(1).truncationMode(.middle)
                                        .help(target.source.path+"/"+part.file)
                                    Spacer()
                                    Text(sizeText(part.size)).monospacedDigit()
                                }.font(.caption).foregroundStyle(Color.muted)
                            }
                        }
                    }.padding(12)
                }.frame(height:min(182,CGFloat(plan.targets.count*28 + plan.count*24 + 26)))
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:9))
                if plan.demo {
                    Text("仅移除演示库记录，不会删除磁盘文件或释放空间。重置演示库可找回示例。")
                } else {
                    Text("将直接删除上列原件及配套文件，跳过系统废纸篓。管理快照无法还原原件。实际释放空间以磁盘为准。")
                    Text("导入来源、Apple 照片、普通扫描目录、NAS 和云盘不会同步删除。").foregroundStyle(Color.muted)
                }
            }
            if !plan.ids.isEmpty {
                Text("清理不再共用的缩略图和视频预览，留下文字记录。再次导入相同内容时默认跳过。")
            }
            if plan.skipped > 0 {
                Text("\(plan.skipped) 项只有历史记录或组件存在冲突，将留在回收站。").foregroundStyle(Color.warn)
            }
            if !plan.retained.isEmpty {
                Text("\(plan.retained.count) 项涉及其他位置。请在「删除记录」核对仍保留的副本。").foregroundStyle(Color.warn)
            }
            if !plan.demo && !plan.ids.isEmpty {
                Toggle("我已核对删除范围，知道此操作无法撤销",isOn:$acknowledged).toggleStyle(.checkbox)
            }
            HStack {
                Spacer()
                Button(plan.ids.isEmpty ? "知道了" : "取消") { m.trashPlan = nil }.keyboardShortcut(.cancelAction)
                if !plan.ids.isEmpty {
                    Button(plan.demo ? "模拟彻底删除" : (plan.count == 0 ? "清理预览并记录" : "彻底删除"),role:.destructive) { m.confirmPurge(plan) }
                        .disabled((!plan.demo && !acknowledged) || m.busy || m.importWorking)
                }
            }.buttonStyle(.bordered).controlSize(.large)
        }.fixedSize(horizontal:false,vertical:true).padding(24).frame(width:490).background(Color.plane)
    }
}

struct PurgeHistoryView:View {
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var pendingOnly = false
    private var rows:[(key:String,value:PurgeRecord)] {
        (m.cat.current.purgeHistory ?? [:]).filter { key,record in
            (!pendingOnly || record.pending) && (query.isEmpty || record.name.localizedCaseInsensitiveContains(query) ||
                String(record.year).contains(query) || record.locations.values.contains { location in
                    location.name.localizedCaseInsensitiveContains(query) ||
                    location.paths.contains { $0.localizedCaseInsensitiveContains(query) }
                })
        }.sorted { ($0.value.date,$0.key) > ($1.value.date,$1.key) }
    }
    var body:some View {
        let matches = rows
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("删除记录").font(.title2.bold())
                Text("\(matches.count) 项").foregroundStyle(Color.muted)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle(primary:true))
            }
            Text("每项保留最近一次记录，不保存缩略图。请在云盘或 NAS 中核对原件和配套文件。勾选只记录核对结果，不会删除远端文件。")
                .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:14) {
                TextField("搜索文件名、拍摄年份、位置或路径",text:$query).textFieldStyle(.roundedBorder)
                Toggle("只看待核对",isOn:$pendingOnly).toggleStyle(.checkbox)
            }
            Divider()
            if matches.isEmpty {
                Text(query.isEmpty && !pendingOnly ? "还没有彻底删除记录" : "没有符合条件的记录")
                    .foregroundStyle(Color.muted).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:13) {
                        ForEach(matches,id:\.key) { hash,record in
                            entry(hash,record)
                            Divider()
                        }
                    }.padding(.trailing,10)
                }
            }
        }.padding(24).frame(width:670,height:500).background(Color.plane).tint(.accentInk)
    }

    private func summary(_ record:PurgeRecord) -> String {
        var parts = ["删除于 "+record.date.formatted(date:.numeric,time:.shortened),"主文件 "+sizeText(record.size)]
        if record.year > 0 { parts.append("\(record.year) 年") }
        if record.motion != nil { parts.append("实况") }
        return parts.joined(separator:"  ·  ")
    }

    private func entry(_ hash:String,_ record:PurgeRecord) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(record.name).font(.headline).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                if let date = record.reimported {
                    Text("已重新导入 · "+date.formatted(date:.numeric,time:.omitted)).foregroundStyle(Color.accentInk)
                } else if record.pending {
                    Text("副本待核对").foregroundStyle(Color.warn)
                } else if !record.locations.isEmpty {
                    Text("已人工核对").foregroundStyle(Color.accentInk)
                } else { Text("无其他位置记录").foregroundStyle(Color.muted) }
            }
            Text(summary(record))
                .font(.callout).foregroundStyle(Color.muted)
            if record.reimported == nil {
                ForEach(record.locations.keys.sorted(),id:\.self) { source in
                    if let location = record.locations[source] {
                        HStack(alignment:.top,spacing:12) {
                            Text(location.name).fontWeight(.medium).frame(width:96,alignment:.leading)
                            Text(location.paths.isEmpty ? "位置已登记，暂无匹配路径" : location.paths.joined(separator:"\n"))
                                .textSelection(.enabled).foregroundStyle(Color.muted).frame(maxWidth:.infinity,alignment:.leading)
                            Toggle("已核对",isOn:Binding(get:{ location.checked != nil },set:{ _ in
                                m.checkPurgeLocation(source,for:hash)
                            })).toggleStyle(.checkbox).fixedSize()
                        }.font(.callout)
                    }
                }
            }
        }.padding(.vertical,3)
    }
}
