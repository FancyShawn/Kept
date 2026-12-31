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
                    .foregroundStyle(plan.ids.isEmpty ? Color.muted : Color.dangerInk)
                    .frame(width:40,height:40).background(Color.surface,in:Circle())
                VStack(alignment:.leading,spacing:4) {
                    Text(plan.ids.isEmpty ? "这些素材暂时无法删除" : "\(action) \(plan.ids.count) 项素材？")
                        .font(.system(size:20,weight:.semibold))
                    if plan.count > 0 {
                        HStack(spacing:10) {
                            Text("\(plan.count) 个受管文件 · \(sizeText(plan.bytes))").monospacedDigit().foregroundStyle(Color.muted)
                            if plan.favorites > 0 {
                                Label("含 \(plan.favorites) 项收藏",systemImage:"heart.fill").foregroundStyle(Color.warn)
                            }
                        }.font(KeptUI.caption)
                    }
                }
            }
            if !plan.ids.isEmpty { Text(consequence).fixedSize(horizontal:false,vertical:true).lineSpacing(3) }
            if plan.count > 0 {
                let atRisk = plan.items.filter { item in
                    item.locations.contains { $0.source.storesOriginals(inSample:plan.demo) } &&
                    !item.locations.contains { loc in
                        !loc.source.storesOriginals(inSample:plan.demo) && loc.source.verifiedIndex &&
                        item.files.allSatisfy { part in loc.copy.files.contains { $0.hash == part.hash } }
                    }
                }
                if !atRisk.isEmpty {
                    Label("\(atRisk.count) 项未核实有完整的外部副本，可能删掉最后一份原件。",systemImage:"exclamationmark.triangle")
                        .font(KeptUI.body.weight(.medium)).foregroundStyle(Color.dangerInk)
                }
                KeptScrollView(gutter:.panel) {
                    LazyVStack(alignment:.leading,spacing:8) {
                        if !atRisk.isEmpty {
                            Text(atRisk.map(\.name).joined(separator:"、")).font(KeptUI.caption)
                                .textSelection(.enabled).foregroundStyle(Color.warn)
                            Divider()
                        }
                        ForEach(plan.targets) { target in
                            HStack {
                                Text(target.source.displayName).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                                    .help(target.source.displayName)
                                Spacer()
                                Text("\(target.files.count) 个文件 · \(sizeText(target.bytes))")
                                    .monospacedDigit().fixedSize()
                            }
                            ForEach(target.files.indices,id:\.self) { index in
                                let part = target.files[index]
                                HStack {
                                    Text(part.file).lineLimit(1).truncationMode(.middle)
                                        .help(target.source.path+"/"+part.file)
                                    Spacer()
                                    Text(sizeText(part.size)).monospacedDigit()
                                }.font(KeptUI.caption).foregroundStyle(Color.muted)
                            }
                        }
                    }.padding(12)
                }.frame(height:min(172,CGFloat(plan.targets.count*28 + plan.count*24 + (atRisk.isEmpty ? 26 : 64))))
                    .background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
            }
            if plan.skipped > 0 {
                Text("\(plan.skipped) 项因原件位置、管理权限或文件冲突无法确认，将留在回收站。")
                    .font(.callout).foregroundStyle(Color.warn)
            }
            if !plan.pending.isEmpty {
                Text("\(plan.pending.count) 项有外部副本待核对，本次不会删除这些副本。")
                    .font(KeptUI.body).foregroundStyle(Color.muted)
            }
            if !plan.ids.isEmpty {
                Toggle("我已核对范围，知道此操作无法撤销",isOn:$acknowledged).toggleStyle(.checkbox)
            }
            Divider()
            HStack {
                if !plan.ids.isEmpty {
                    Text("再次导入相同内容时默认跳过").font(KeptUI.caption).foregroundStyle(Color.muted)
                        .help("在册会保留内容指纹。处理完外部副本提醒后，移除对应文件名和缩略图。")
                }
                Spacer()
                Button(plan.ids.isEmpty ? "知道了" : "取消") { m.trashPlan = nil }
                    .keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                if !plan.ids.isEmpty {
                    Button(action+" \(plan.ids.count) 项",role:.destructive) { m.confirmPurge(plan) }
                        .buttonStyle(ActionStyle(danger:true))
                        .disabled(!acknowledged || m.busy || m.importWorking)
                }
            }
        }.fixedSize(horizontal:false,vertical:true).padding(24).frame(width:532).background(Color.plane)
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
                TrashEmptyState(icon:"checkmark.circle",title:"没有待核对的外部副本",searching:!query.isEmpty,
                                detail:"彻底删除后，仍在其他位置的副本会显示在这里。") { query = "" }
            } else {
                KeptScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(matches,id:\.key) { hash,record in
                            entry(hash,record)
                            Divider().padding(.leading,74)
                        }
                    }.padding(.top,4)
                }
            }
            if m.busy {
                Divider()
                HStack(spacing:10) {
                    ProgressView().controlSize(.small)
                    Text(m.progress).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    if m.job != nil { Button("取消") { m.job?.cancel() }.foregroundStyle(Color.accentInk) }
                }.frame(height:56)
            }
        }.padding(.horizontal,KeptUI.margin).background(Color.plane)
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
                .accessibilityValue(open ? "已展开" : "已收起")
            if open {
                VStack(alignment:.leading,spacing:14) {
                    ForEach(entries,id:\.key) { key,location in
                        locationDetail(hash,key,location)
                    }
                }.padding(.leading,74).padding(.bottom,16)
            }
        }
    }

    private func locationDetail(_ hash:String,_ key:String,_ location:CleanupItem.Location) -> some View {
        let source = m.cat.sources.first { $0.id == key }
        let nas = source?.medium == .network && !location.apple
        let eligible = nas && (!m.demo || source?.connected == true) && !location.missing && !location.uncertain && source?.verifiedIndex == true
        return VStack(alignment:.leading,spacing:14) {
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    Label(location.name,systemImage:source?.symbol ?? "externaldrive")
                        .font(KeptUI.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        .help(location.name)
                    if location.apple { Text("外部图库仍有原件").foregroundStyle(Color.warn) }
                    else if location.missing { Text("上次检查缺失").foregroundStyle(Color.warn) }
                    else if location.uncertain { Text("仅名称和大小相同，请核对内容").foregroundStyle(Color.warn) }
                }
                Text(location.paths.joined(separator:"\n")).textSelection(.enabled).font(KeptUI.body)
                    .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:4) {
                    Text("关闭提醒").font(KeptUI.body.weight(.semibold))
                    Text("仅关闭这个位置的提醒，不更改外部文件。")
                        .font(KeptUI.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
                Button("保留副本…") { confirm(hash,key,location,keep:true) }
                    .buttonStyle(ActionStyle()).fixedSize()
                Button("已手动清理…") { confirm(hash,key,location,keep:false) }
                    .buttonStyle(ActionStyle()).fixedSize()
            }
            if nas {
                Divider()
                HStack(spacing:14) {
                    VStack(alignment:.leading,spacing:4) {
                        Text("从 NAS 删除").font(KeptUI.body.weight(.semibold))
                        if eligible {
                            Text(m.demo ? "仅模拟删除上述 \(location.paths.count) 个文件，演示记录无法撤销。" :
                                    "确认后将校验并删除上述 \(location.paths.count) 个文件，无法撤销。")
                                .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                        } else {
                            Text("请先接入 NAS，并在存储管理中完成「完整校验」。")
                                .font(KeptUI.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    Spacer()
                    Button { m.reviewNASCleanup(hash,sourceID:key) } label:{
                        Label(m.demo ? "模拟删除 NAS 副本…" : "删除 NAS 副本…",systemImage:"trash")
                    }.buttonStyle(ActionStyle(danger:true)).fixedSize().disabled(!eligible)
                        .help("核对文件内容后，确认是否从 SMB 共享删除这些文件")
                }
            }
        }.padding(18).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
            .disabled(m.busy || m.importWorking)
    }

    private func confirm(_ hash:String,_ key:String,_ location:CleanupItem.Location,keep:Bool) {
        let library = m.cat.current.id, revision = m.cat.current.revision
        guard m.confirm(keep ? "保留「\(location.name)」的副本并关闭提醒？" : "已在「\(location.name)」手动清理文件？",
            "将移除此位置的提醒，不会更改外部文件。所有位置处理完后，仅保留内容指纹。",
            "关闭提醒"), library == m.cat.current.id, revision == m.cat.current.revision else { return }
        m.resolveCleanup(key,for:hash)
        if m.cat.current.pendingCleanup?[hash]?.locations[key] == nil {
            m.note("已关闭提醒，未更改外部文件")
        }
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
