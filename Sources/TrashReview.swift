import SwiftUI

struct TrashReview:View {
    @ObservedObject var m:Model
    let plan:TrashPlan
    @State private var acknowledged = false

    private var action:String {
        if plan.demo { return "模拟彻底删除" }
        return plan.count == 0 ? "从在册移除" : "彻底删除"
    }
    private var consequence:String {
        if plan.demo { return "只移除演示素材，不会删除磁盘文件。" }
        if plan.count == 0 { return "原件仍保留在外部位置。在册不会删除这些文件。" }
        return "以下原件将跳过系统废纸篓，管理快照也无法恢复。Apple 照片和其他外部位置的文件会保留。"
    }

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Image(systemName:plan.ids.isEmpty ? "exclamationmark.triangle" : "trash")
                    .font(.system(size:20,weight:.medium))
                    .foregroundStyle(plan.demo || plan.ids.isEmpty ? Color.muted : Color.dangerInk)
                    .frame(width:40,height:40).background(Color.surface,in:Circle())
                VStack(alignment:.leading,spacing:4) {
                    Text(plan.ids.isEmpty ? "这些素材暂时无法删除" : "\(action) \(plan.ids.count) 项素材？")
                        .font(.system(size:19,weight:.semibold))
                    if plan.count > 0 {
                        HStack(spacing:10) {
                            Text("\(plan.count) 个文件 · \(sizeText(plan.bytes))").foregroundStyle(Color.muted)
                            if plan.favorites > 0 {
                                Label("含 \(plan.favorites) 项收藏",systemImage:"heart.fill").foregroundStyle(Color.warn)
                            }
                        }.font(.callout)
                    }
                }
            }
            if !plan.ids.isEmpty { Text(consequence).fixedSize(horizontal:false,vertical:true).lineSpacing(3) }
            if plan.count > 0 {
                let atRisk = plan.items.filter { item in
                    !item.locations.contains { loc in
                        !loc.source.isManagedOriginals && loc.source.verifiedIndex &&
                        item.files.allSatisfy { part in loc.copy.files.contains { $0.hash == part.hash } }
                    }
                }.count
                if atRisk > 0 && !plan.demo {
                    Text("\(atRisk) 项未核实有完整的外部副本，可能删掉最后一份原件。")
                        .font(.callout).foregroundStyle(Color.dangerInk)
                }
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
            }
            if plan.skipped > 0 {
                Text("\(plan.skipped) 项因原件位置、管理权限或文件冲突无法确认，将留在回收站。")
                    .font(.callout).foregroundStyle(Color.warn)
            }
            if !plan.pending.isEmpty {
                Text("另有 \(plan.pending.count) 项需要核对外部副本，可稍后在「待清理」中处理。")
                    .font(.callout).foregroundStyle(Color.muted)
            }
            if !plan.demo && !plan.ids.isEmpty {
                Toggle("我已核对范围，知道此操作无法撤销",isOn:$acknowledged).toggleStyle(.checkbox)
            }
            Divider()
            HStack {
                if !plan.ids.isEmpty {
                    Text("再次导入相同内容时默认跳过").font(.caption).foregroundStyle(Color.muted)
                        .help("在册会保留内容指纹。处理完外部副本提醒后，移除对应文件名和缩略图。")
                }
                Spacer()
                Button(plan.ids.isEmpty ? "知道了" : "取消") { m.trashPlan = nil }.keyboardShortcut(.cancelAction)
                if !plan.ids.isEmpty {
                    Button(action,role:.destructive) { m.confirmPurge(plan) }
                        .disabled((!plan.demo && !acknowledged) || m.busy || m.importWorking)
                }
            }.buttonStyle(.bordered).controlSize(.large)
        }.fixedSize(horizontal:false,vertical:true).padding(24).frame(width:490).background(Color.plane)
    }
}

struct PendingCleanupView:View {
    @ObservedObject var m:Model
    @Binding var pending:Bool
    @FocusState private var focused:Bool
    @State private var query = ""
    @State private var expanded:String?
    private var rows:[(key:String,value:CleanupItem)] {
        (m.cat.current.pendingCleanup ?? [:]).filter { _,record in
            query.isEmpty || record.name.localizedCaseInsensitiveContains(query) ||
                record.locations.values.contains { location in
                    location.name.localizedCaseInsensitiveContains(query) ||
                    location.paths.contains { $0.localizedCaseInsensitiveContains(query) }
                }
        }.sorted { ($0.value.name,$0.key) < ($1.value.name,$1.key) }
    }
    var body:some View {
        let matches = rows
        VStack(alignment:.leading,spacing:0) {
            TrashHeader(m:m,pending:$pending,query:$query,focus:$focused) { EmptyView() }
            if matches.isEmpty {
                TrashEmptyState(icon:"checkmark.circle",title:"没有待清理的副本",searching:!query.isEmpty,
                                detail:"彻底删除后，仍在其他位置的副本会显示在这里。") { query = "" }
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(matches,id:\.key) { hash,record in
                            entry(hash,record)
                            Divider().padding(.leading,74)
                        }
                    }.padding(.top,4)
                }
            }
        }.padding(.horizontal,28).background(Color.plane)
    }

    private func entry(_ hash:String,_ item:CleanupItem) -> some View {
        let open = expanded == hash
        let entries = item.locations.sorted { ($0.value.name,$0.key) < ($1.value.name,$1.key) }
        let locations = entries.map(\.value)
        let names = locations.map(\.name).joined(separator:"、")
        let symbol = m.cat.sources.first { $0.id == entries.first?.key }?.symbol ?? "externaldrive"
        return VStack(alignment:.leading,spacing:0) {
            Button { expanded = open ? nil : hash } label:{
                HStack(spacing:16) {
                    CleanupThumbnail(m:m,hash:hash)
                    VStack(alignment:.leading,spacing:6) {
                        Text(item.name).font(.system(size:15,weight:.semibold)).foregroundStyle(Color.ink)
                            .lineLimit(1).truncationMode(.middle)
                        HStack(spacing:6) {
                            Image(systemName:locations.count == 1 ? symbol : "square.stack")
                            Text(names).lineLimit(1).truncationMode(.middle)
                        }.font(.callout).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength:8)
                    if locations.contains(where:\.apple) {
                        Text("外部图库仍有原件").foregroundStyle(Color.warn)
                    } else if locations.contains(where:\.missing) {
                        Text("上次检查缺失").foregroundStyle(Color.warn)
                    } else if locations.contains(where:\.uncertain) {
                        Text("可能有副本").foregroundStyle(Color.warn)
                    } else if locations.count > 1 {
                        Text("\(locations.count) 个位置").foregroundStyle(Color.muted)
                    }
                    HStack(spacing:6) {
                        Text(open ? "收起" : "核对")
                        Image(systemName:open ? "chevron.up" : "chevron.down").font(.caption2)
                    }.foregroundStyle(Color.accentInk).padding(.trailing,6)
                }.padding(.vertical,16).contentShape(Rectangle())
            }.buttonStyle(.plain).help(open ? "收起位置详情" : "查看文件路径并核对副本")
            if open {
                VStack(alignment:.leading,spacing:14) {
                    ForEach(entries,id:\.key) { key,location in
                        locationDetail(hash,key,location,multiple:entries.count > 1)
                    }
                    Text("「确认保留」和「已清理」只移除提醒，不会删除外部文件。").font(.caption).foregroundStyle(Color.muted)
                }.padding(16).background(Color.shelf,in:RoundedRectangle(cornerRadius:10))
                    .padding(.leading,74).padding(.bottom,16).padding(.trailing,4)
            }
        }
    }

    private func locationDetail(_ hash:String,_ key:String,_ location:CleanupItem.Location,multiple:Bool) -> some View {
        let source = m.cat.sources.first { $0.id == key }
        let nas = !m.demo && source?.medium == .network && !location.apple
        let eligible = nas && !location.missing && !location.uncertain && source?.verifiedIndex == true
        return HStack(alignment:.center,spacing:14) {
            VStack(alignment:.leading,spacing:5) {
                if multiple {
                    HStack {
                        Image(systemName:m.cat.sources.first { $0.id == key }?.symbol ?? "externaldrive")
                        Text(location.name).fontWeight(.medium)
                        if location.apple { Text("外部图库仍有原件").foregroundStyle(Color.warn) }
                        else if location.missing { Text("上次检查缺失").foregroundStyle(Color.warn) }
                    }
                }
                if location.uncertain && !location.missing {
                    Text("仅名称和大小相同，请核对内容").foregroundStyle(Color.warn)
                }
                Text(location.paths.joined(separator:"\n")).textSelection(.enabled)
                    .foregroundStyle(Color.ink).fixedSize(horizontal:false,vertical:true)
                if nas && !eligible {
                    Text("请挂载 SMB 共享并完成「完整校验」后再删除。").font(.caption).foregroundStyle(Color.muted)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Button("确认保留") { confirm(hash,key,location,keep:true) }
                .buttonStyle(ActionStyle()).fixedSize()
            Button("已清理") { confirm(hash,key,location,keep:false) }
                .buttonStyle(ActionStyle()).fixedSize()
            if eligible {
                Button { m.reviewNASCleanup(hash,sourceID:key) } label:{
                    Label("删除 NAS 副本…",systemImage:"trash").foregroundStyle(Color.dangerInk)
                }.buttonStyle(ActionStyle()).fixedSize().help("核对文件内容后，确认是否从 SMB 共享删除这些文件")
            }
        }.disabled(m.busy || m.importWorking)
    }

    private func confirm(_ hash:String,_ key:String,_ location:CleanupItem.Location,keep:Bool) {
        let library = m.cat.current.id, revision = m.cat.current.revision
        guard m.confirm(keep ? "保留「\(location.name)」中的文件？" : "已在「\(location.name)」清理文件？",
            "将移除此位置的提醒，不会更改外部文件。所有位置处理完后，仅保留内容指纹。",
            keep ? "确认保留" : "确认已清理"), library == m.cat.current.id, revision == m.cat.current.revision else { return }
        m.resolveCleanup(key,for:hash)
    }
}

private struct CleanupThumbnail:View {
    let m:Model
    let hash:String
    @State private var image:NSImage?
    var body:some View {
        ZStack {
            Color.surface
            if let image {
                Image(nsImage:image).resizable().scaledToFill()
            } else {
                Image(systemName:"photo").font(.title2).foregroundStyle(Color.muted)
            }
        }.frame(width:58,height:58).clipShape(RoundedRectangle(cornerRadius:8))
            .task(id:hash) {
                let url = m.demo ? Bundle.main.url(forResource:hash,withExtension:"jpg",subdirectory:"Samples") :
                    LocalPreview.poster(hash,in:m.store.cache)
                if let url, LocalPreview.present(url) { image = NSImage(contentsOf:url) }
            }
    }
}
