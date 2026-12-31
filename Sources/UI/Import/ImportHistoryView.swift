import SwiftUI

struct ImportNoticeView:View {
    @ObservedObject var m:Model
    let notice:Model.ImportNotice

    var body:some View {
        HStack(spacing:14) {
            Text((m.demo ? "演示库 · " : "") + (notice.withdrawn ? "已隐藏 \(notice.count) 项，文件仍保留" :
                  (notice.restored ? "已恢复显示" : "已导入") + " \(notice.count) 项"))
                .monospacedDigit().font(KeptUI.body)
            if !notice.withdrawn, notice.count >= 3, let event = m.recentEvent(notice.batchID) {
                Button("查看事件 · \(event.items.count) 项") {
                    m.smartPage = .discover
                    m.showCollection(event)
                    m.dismissImportNotice()
                }.foregroundStyle(Color.accentInk).help(event.title+"，可在预览后建为相册")
            }
            Button(notice.withdrawn ? "恢复显示" : "撤回导入") { m.toggleImported(notice) }
                .fontWeight(.semibold).foregroundStyle(Color.accentInk)
                .help(notice.withdrawn ? "恢复本批素材在图库中的显示" : "从图库隐藏本批素材。文件仍保留，已迁移的旧原件不会移回。")
                .disabled(m.busy || m.importWorking)
            Button { m.dismissImportNotice() } label:{
                Image(systemName:"xmark").font(.system(size:11,weight:.semibold))
                    .foregroundStyle(.secondary).frame(width:22,height:22).contentShape(Rectangle())
            }.accessibilityLabel("关闭导入提示")
        }.buttonStyle(.plain).padding(.leading,18).padding(.trailing,10).padding(.vertical,10)
            .background(.regularMaterial,in:Capsule())
            .overlay { Capsule().strokeBorder(Color.edge).allowsHitTesting(false) }
            .shadow(color:.black.opacity(0.2),radius:8,y:3)
    }
}

struct BatchAction:View {
    @ObservedObject var m:Model
    let entry:BatchEntry
    @State private var confirming = false
    @State private var failure = ""
    var body:some View {
        let action = entry.withdrawn ? "恢复显示" : "撤回导入"
        Button(action+"…") { confirming = true }
            .buttonStyle(ActionStyle()).disabled(m.busy || m.importWorking)
            .alert(entry.withdrawn ? "恢复显示本批素材？" : "撤回这批导入？",isPresented:$confirming) {
                Button("取消",role:.cancel) {}
                Button(action) {
                    do {
                        try m.setBatch(entry.id,withdrawn:!entry.withdrawn)
                        if m.importNotice?.batchID == entry.id { m.dismissImportNotice() }
                    }
                    catch { failure = error.localizedDescription }
                }
            } message: {
                Text(entry.date+" · "+entry.input+"\n写入位置\n"+entry.target+"\n\n只更新本批 \(entry.fileCount) 个文件在图库中的显示状态。文件仍保留，已迁移的旧原件不会移回。")
            }
            .alert("无法更新导入记录",isPresented:Binding(get:{!failure.isEmpty},set:{ if !$0 { failure = "" } })) {
                Button("好") { failure = "" }
            } message: { Text(failure) }
    }
}

struct ImportHistoryView:View {
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    @State private var expanded:UUID?
    var body:some View {
        let entries = m.importHistory
        let records = Dictionary(grouping:m.cat.sources.flatMap { source in
            (source.batches ?? []).map { (source:source,batch:$0) }
        },by:{ $0.batch.operation })
        // A history row needs at most three local posters. Avoid copying the
        // whole library into a second asset index whenever a row expands.
        let coverIDs = Set(records.values.flatMap { parts in
            parts.lazy.flatMap { $0.batch.files }.prefix(9).map(\.hash)
        })
        let assets = m.all.reduce(into:[String:Asset]()) { result,asset in
            if coverIDs.contains(asset.id) { result[asset.id] = asset }
        }
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("导入记录").font(KeptUI.title)
                Text(m.cat.current.name + (m.demo ? " · 演示库" : " · 个人库")).foregroundStyle(Color.muted)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            }
            if entries.isEmpty {
                VStack(spacing:10) {
                    Image(systemName:"clock.arrow.circlepath").font(.system(size:28))
                    Text("还没有可撤回的导入批次").font(.headline)
                    Text("导入完成后可以在这里撤回或恢复整批素材。")
                        .foregroundStyle(Color.muted)
                }.frame(maxWidth:.infinity,minHeight:142).background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            } else {
                Text("撤回会隐藏本批导入记录对应的素材，其他位置的副本仍可见。文件仍保留，已迁移的旧原件不会移回。")
                    .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                KeptScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(entries) { entry in
                            if entry.id != entries.first?.id { Divider() }
                            let parts = records[entry.id] ?? []
                            let covers = parts.lazy.flatMap { $0.batch.files }.prefix(9).compactMap { assets[$0.hash] }.prefix(3)
                            historyRow(entry,covers:Array(covers)).padding(.vertical,18)
                            if expanded == entry.id {
                                ForEach(parts,id:\.batch.id) { location in
                                    files(location.batch,at:location.source).padding(.bottom,14)
                                }
                            }
                        }
                    }
                }.frame(height:min(380,(NSScreen.main?.visibleFrame.height ?? 800)-260))
            }
        }.padding(24).frame(width:690).background(Color.plane).buttonStyle(.plain).tint(.accentInk)
    }
    private func historyRow(_ entry:BatchEntry,covers:[Asset]) -> some View {
        return HStack(spacing:16) {
            Button { toggle(entry) } label:{
                ZStack {
                    if covers.isEmpty {
                        Image(systemName:entry.withdrawn ? "eye.slash" : "photo.stack")
                            .font(.title2).foregroundStyle(Color.muted).frame(width:70,height:54)
                            .background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.photoRadius))
                    } else {
                        ForEach(covers.indices.reversed(),id:\.self) { index in
                            let shape = RoundedRectangle(cornerRadius:KeptUI.photoRadius)
                            MediaFrame(asset:covers[index],store:m.store,revision:m.previewRevision)
                                .frame(width:68,height:52).clipShape(shape)
                                .overlay { shape.strokeBorder(Color.plane,lineWidth:2) }
                                .offset(x:CGFloat(index-1)*5,y:CGFloat(1-index)*4)
                        }
                    }
                }.frame(width:80,height:64).contentShape(Rectangle())
            }.accessibilityLabel("查看 "+entry.input+" 的导入详情")
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text(entry.input).lineLimit(1).font(KeptUI.body.weight(.semibold)).truncationMode(.middle).help(entry.input)
                    Text(entry.date).font(KeptUI.caption).foregroundStyle(Color.muted).fixedSize()
                }
                Text(entry.summary).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(entry.target)
                HStack {
                    Text("完成 \(entry.completed) 项 · \(entry.fileCount) 个文件").monospacedDigit()
                    if let project = m.cat.projects.first(where:{ $0.id == entry.projectID }) {
                        Text(project.name).lineLimit(1).foregroundStyle(Color.accentInk)
                    }
                }.font(KeptUI.caption)
                if entry.incomplete || !entry.indexed {
                    Text([entry.incomplete ? "部分完成" : nil,!entry.indexed ? "导入时未重扫" : nil]
                        .compactMap { $0 }.joined(separator:" · ")).font(KeptUI.caption).foregroundStyle(Color.warn)
                }
                if entry.withdrawn {
                    Text("已隐藏 \(entry.completed) 项，文件仍保留").font(KeptUI.caption).foregroundStyle(Color.muted)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Button(expanded == entry.id ? "收起" : "详情") { toggle(entry) }
                .foregroundStyle(Color.accentInk).accessibilityValue(expanded == entry.id ? "已展开" : "已收起")
            BatchAction(m:m,entry:entry)
        }
    }
    private func toggle(_ entry:BatchEntry) {
        expanded = expanded == entry.id ? nil : entry.id
    }

    private func files(_ batch:ImportBatch,at source:Source) -> some View {
        LazyVStack(alignment:.leading,spacing:8) {
            Label(source.displayName,systemImage:source.symbol).fontWeight(.medium)
            Text(source.path.isEmpty ? "本批记录中的相对路径" : source.path)
                .foregroundStyle(Color.muted).textSelection(.enabled)
            ForEach(batch.files.indices,id:\.self) { index in
                Text(batch.files[index].file).font(KeptUI.caption)
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
            .padding(16).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
    }
}
