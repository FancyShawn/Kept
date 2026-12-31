import SwiftUI

struct SmartCleanupView:View {
    @ObservedObject var m:Model
    let plan:CleanupPlan
    @State private var topic = CleanupTopic.similar
    @State private var filter:String?
    @State private var showingIgnored = false

    var body:some View {
        let all = plan.sections[topic] ?? []
        let rows = plan.rows(topic,filter:filter)
        let ignoredCount = plan.ignored.values.reduce(0) { $0 + $1.count }
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:5) {
                ForEach(CleanupTopic.allCases,id:\.self) { choice in
                    let on = topic == choice
                    Button { topic = choice; filter = nil } label:{
                        HStack(spacing:6) {
                            Text(choice.title).fontWeight(.semibold)
                            Text("\(plan.sections[choice]?.count ?? 0)").monospacedDigit().font(.callout)
                        }.foregroundStyle(on ? Color.accentInk : Color.muted)
                            .padding(.horizontal,10).frame(height:34)
                            .background(on ? Color.accentInk.opacity(0.1) : .clear,in:RoundedRectangle(cornerRadius:9))
                            .contentShape(Rectangle())
                    }.help(choice.compares ? "按组计数" : "按素材计数，同类只展示一次")
                }
                Spacer(minLength:0)
                Button { showingIgnored = true } label:{
                    Label("已忽略 \(ignoredCount)",systemImage:"eye.slash").font(.callout)
                }.foregroundStyle(Color.muted).disabled(ignoredCount == 0)
                    .popover(isPresented:$showingIgnored) { ignoredList }
            }.buttonStyle(.plain).padding(.top,13).padding(.bottom,8)
            if !all.isEmpty || filter != nil {
                filters(all).padding(.bottom,12)
            }
            CleanupReview(m:m,plan:plan,topic:topic,filter:filter,rows:rows)
                .id(topic.rawValue+"|"+(filter ?? ""))
        }
    }

    private func filters(_ entries:[CleanupEntry]) -> some View {
        let counts = Dictionary(grouping:entries.flatMap(\.tags),by:{ $0 }).mapValues(\.count)
        let order = ["连拍","疑似压缩副本","疑似编辑版本","尚未收藏","截图","表情包","大文件"]
        let other = counts.keys.filter { !order.contains($0) }.sorted()
        let names = order.filter { counts[$0] != nil } + other
        let unit = topic.compares ? "组" : "项"
        return HStack(spacing:14) {
            Button("全部 \(entries.count) "+unit) { filter = nil }
                .foregroundStyle(filter == nil ? Color.accentInk : Color.muted)
            ForEach(names.prefix(4),id:\.self) { name in
                Button(name+" \(counts[name] ?? 0)") { filter = name }
                    .foregroundStyle(filter == name ? Color.accentInk : Color.muted)
            }
            if names.count > 4 {
                Menu(filter.flatMap { names.dropFirst(4).contains($0) ? $0 : nil } ?? "更多") {
                    ForEach(names.dropFirst(4),id:\.self) { name in
                        Button(name+" \(counts[name] ?? 0)") { filter = name }
                    }
                }.menuStyle(.borderlessButton).fixedSize()
            }
            Spacer(minLength:0)
            if topic == .temporary, filter == "截图" || filter == "表情包" {
                Button("批量调整分类") { m.go(filter == "截图" ? .screenshots : .stickers) }
                    .foregroundStyle(Color.accentInk)
            }
        }.padding(.horizontal,9).frame(minHeight:24).font(.callout).buttonStyle(.plain)
    }

    private var ignoredList:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("已忽略的建议").font(.headline)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(CleanupTopic.allCases,id:\.self) { kind in
                        if let list = plan.ignored[kind], !list.isEmpty {
                            HStack {
                                Text(kind.title+" · \(list.count)").foregroundStyle(Color.muted)
                                Spacer()
                                Button("全部恢复") { restore(Set(list.flatMap(\.ids)),topic:kind) }
                            }
                            ForEach(list) { row in
                                HStack(spacing:12) {
                                    let item = row.items[0]
                                    MediaFrame(asset:item,store:m.store,fit:true,revision:m.previewRevision)
                                        .frame(width:56,height:40).clipShape(RoundedRectangle(cornerRadius:5))
                                    Text(item.name+(row.items.count > 1 ? " 等 \(row.items.count) 项" : ""))
                                        .lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("恢复") { restore(row.ids,topic:kind) }
                                }
                            }
                        }
                    }
                }
            }.frame(maxHeight:320)
        }.padding(18).frame(width:380).disabled(m.busy || m.importWorking)
    }
    private func restore(_ ids:Set<String>,topic kind:CleanupTopic) {
        showingIgnored = false
        m.setIgnored(ids,topic:kind,ignored:false)
        topic = kind
        filter = nil
    }
}

private struct CleanupReview:View {
    @ObservedObject var m:Model
    let plan:CleanupPlan
    let topic:CleanupTopic
    let filter:String?
    let rows:[CleanupEntry]
    @State private var selection = CleanupSelection()

    var body:some View {
        let selected = selection.selected(rows)
        VStack(alignment:.leading,spacing:0) {
            if rows.isEmpty {
                VStack(spacing:12) {
                    Image(systemName:"checkmark.circle").font(.largeTitle).foregroundStyle(Color.accentInk)
                    Text("暂无"+(filter ?? topic.title)+"建议").font(.headline)
                    if topic == .video && !m.insights.finished {
                        Text("点上方「深入分析」按时长和采样画面比较本机与硬盘上的视频。")
                    } else if filter != nil { Text("点「全部」查看其他建议。") }
                    else if plan.ignored[topic] != nil { Text("可从「已忽略」中恢复建议。") }
                }.foregroundStyle(Color.muted).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    if topic.compares {
                        LazyVStack(spacing:15) {
                            ForEach(rows) { row in comparison(row,selected:selected) }
                        }.padding(.bottom,16)
                    } else {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:218),spacing:14)],spacing:16) {
                            ForEach(rows) { row in
                                tile(row.items[0],row:row,selected:selected)
                                    .padding(11).background(Color.shelf,in:RoundedRectangle(cornerRadius:12))
                            }
                        }.padding(.bottom,16)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                Divider()
                actions(selected)
            }
        }.onChange(of:selected) { _,_ in selection.restrict(rows) }
    }

    private func comparison(_ row:CleanupEntry,selected:Set<String>) -> some View {
        let first = row.items[0]
        let label = row.tags.first(where:{ $0 != "尚未收藏" }) ?? topic.title
        return VStack(alignment:.leading,spacing:11) {
            HStack(spacing:9) {
                Text(label).fontWeight(.semibold)
                Text(first.day+" · \(row.items.count) 项").foregroundStyle(Color.muted)
                Text(row.reason).font(.callout).foregroundStyle(Color.muted).lineLimit(1).help(row.reason)
                Spacer()
                Button("忽略这组") { m.setIgnored(row.ids,topic:topic,ignored:true) }
                    .foregroundStyle(Color.muted).disabled(m.busy || m.importWorking)
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:min(row.items.count,3)),spacing:14) {
                ForEach(row.items) { item in tile(item,row:row,selected:selected) }
            }
        }.padding(15).background(Color.shelf,in:RoundedRectangle(cornerRadius:14))
    }

    private func tile(_ item:Asset,row:CleanupEntry,selected:Set<String>) -> some View {
        let keeper = selection.keeper(row) == item.id
        let checked = selected.contains(item.id)
        let protection = plan.protection[item.id]
        let candidates = row.candidates.contains(item.id)
        let title = row.keeper == item.id && !row.candidates.isEmpty ? "推荐保留" : "保留"
        return VStack(alignment:.leading,spacing:7) {
            ZStack(alignment:.topLeading) {
                Button {
                    m.selected = item.id
                    m.panel = .preview(topic.compares ? row.items.map(\.id) : rows.flatMap { $0.items.map(\.id) })
                } label:{
                    Color.photoMat.aspectRatio(row.items.count == 2 ? 2.08 : 1.48,contentMode:.fit)
                        .overlay { MediaFrame(asset:item,store:m.store,fit:true,revision:m.previewRevision) }
                        .clipShape(RoundedRectangle(cornerRadius:9))
                        .overlay {
                            RoundedRectangle(cornerRadius:9)
                                .strokeBorder(keeper ? Color.accentInk : checked ? Color.dangerInk : Color.edge,lineWidth:keeper || checked ? 2 : 1)
                        }.contentShape(Rectangle())
                }.help("放大查看 · "+item.name)
                if keeper {
                    Label(title,systemImage:"checkmark.shield.fill")
                        .font(.system(size:12,weight:.medium)).foregroundStyle(Color.onAccent)
                        .padding(.horizontal,9).padding(.vertical,5)
                        .background(Color.accentInk,in:Capsule()).padding(9).allowsHitTesting(false)
                } else if !item.appleControlled {
                    Button {
                        var next = selection
                        next.toggle(item)
                        if plan.preservesCopies(next.selected(rows)) { selection = next }
                        else { m.note("每组相似素材需要至少保留一项") }
                    } label:{
                        HStack(spacing:5) {
                            Image(systemName:checked ? "checkmark.circle.fill" : "circle").font(.system(size:16))
                            Text(checked ? "已选清理" : candidates ? "建议清理" : "选择").font(.system(size:12,weight:.medium))
                        }.foregroundStyle(.white).padding(.horizontal,9).frame(height:28)
                            .background(checked ? Color.dangerInk : Color.black.opacity(0.66),in:Capsule()).contentShape(Capsule())
                    }.padding(9).disabled(m.busy || m.importWorking)
                        .accessibilityLabel((checked ? "取消清理 " : "选择清理 ")+item.name)
                }
            }
            HStack(spacing:6) {
                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                Spacer(minLength:0)
                Text(sizeText(item.bytes)).foregroundStyle(Color.muted).font(.callout).fixedSize()
                Button { m.toggleStar(item) } label:{
                    Image(systemName:item.favorite ? "heart.fill" : "heart").foregroundStyle(item.favorite ? Color.red : Color.muted)
                }.help(item.favorite ? "取消收藏" : "加入收藏").disabled(m.busy || m.importWorking)
            }
            HStack(spacing:6) {
                if let protection {
                    Label(protection,systemImage:"shield").foregroundStyle(Color.warn).help("不会自动勾选 · "+protection)
                } else if !topic.compares {
                    Text(row.tags.joined(separator:" · ")).help(row.reason)
                } else if let metrics = m.photoIndex.photos[item.id] {
                    Text("清晰度 \(metrics.sharpness) · 过暗或过亮 \(metrics.clipping)%")
                        .help("按预览估计，仅适合同组比较。分数越高越清晰，极端明暗占比越低越好。")
                } else { Text(item.kind.rawValue) }
                Spacer(minLength:0)
                if topic.compares {
                    if !keeper {
                        Button("改留这项") { selection.keep(item.id,in:row) }
                            .foregroundStyle(Color.accentInk).fixedSize()
                            .help("取消勾选这项，原保留项可手动选择")
                    }
                } else {
                    Button("忽略") { m.setIgnored(row.ids,topic:topic,ignored:true) }
                        .foregroundStyle(Color.accentInk).fixedSize().disabled(m.busy || m.importWorking)
                }
            }.font(.caption).foregroundStyle(Color.muted).lineLimit(1)
        }.buttonStyle(.plain)
    }

    private func actions(_ ids:Set<String>) -> some View {
        let choices = Set(rows.flatMap(\.candidates))
        let selected = m.all.filter { ids.contains($0.id) }
        let estimate = CleanupEstimate(items:selected,demo:m.demo)
        let protected = ids.filter { plan.protection[$0] != nil }.count
        let detail = "Mac "+sizeText(estimate.macBytes)+" · 硬盘 "+sizeText(estimate.diskBytes)+"（需接入）\n仅估算受管原件，\(estimate.excluded) 项未计入。NAS 和云端副本另行处理。"
        return HStack(spacing:12) {
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text("已选 \(ids.count) 项").fontWeight(.semibold)
                    if protected > 0 { Text("含 \(protected) 项保护素材").foregroundStyle(Color.warn) }
                    else if !ids.isEmpty { Text(sizeText(selected.reduce(0) { $0+$1.bytes })).foregroundStyle(Color.muted) }
                }
                if ids.isEmpty {
                    Text(choices.isEmpty ? "这批素材需逐项确认" : "按推荐选择后，仍可逐项调整")
                        .foregroundStyle(Color.muted).font(.callout)
                } else {
                    Label("彻底删除预计释放 "+sizeText(estimate.bytes),systemImage:"info.circle")
                        .font(.callout).foregroundStyle(Color.muted).help(detail)
                }
            }
            Spacer(minLength:0)
            if !choices.isEmpty {
                Button("按推荐选择 \(choices.count) 项") { selection.recommend(rows) }
                    .buttonStyle(ActionStyle(primary:ids.isEmpty)).disabled(ids == choices)
                    .help("按推荐重新选择当前筛选范围，同时重置手动保留项")
            }
            Button("取消选择") { selection = CleanupSelection() }
                .buttonStyle(ActionStyle()).disabled(ids.isEmpty).opacity(ids.isEmpty ? 0.45 : 1)
            Button { m.trashCleanup(selection,topic:topic,filter:filter) } label:{
                Label("移入回收站…",systemImage:"trash")
            }.buttonStyle(ActionStyle(danger:true)).disabled(ids.isEmpty || !plan.preservesCopies(ids))
                .opacity(ids.isEmpty ? 0.45 : 1)
        }.padding(.vertical,15).disabled(m.busy || m.importWorking)
    }
}
