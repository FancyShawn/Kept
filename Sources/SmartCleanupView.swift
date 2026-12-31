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
            HStack(spacing:12) {
                ChoiceSegments("清理建议",selection:$showingIgnored,options:[
                    Choice(false,topic.title+" \(all.count)"),Choice(true,"已忽略 \(ignoredCount)")
                ]).frame(width:230)
                if !showingIgnored {
                    ChoiceMenu(label:"清理类型",value:"切换类型",icon:"square.grid.2x2",tint:.muted) {
                        MenuChoices("清理类型",selection:$topic) {
                            ForEach(CleanupTopic.allCases,id:\.self) { kind in
                                let count = plan.sections[kind]?.count ?? 0
                                Text(kind.title+" · \(count) "+(kind.compares ? "组" : "项")).tag(kind)
                            }
                        }
                    }.fixedSize()
                    Spacer(minLength:0)
                    if (!all.isEmpty || filter != nil) && topic != .video { filters(all) }
                }
            }.padding(.vertical,14)
            // Opening the ignored list must not discard a batch, a deferred
            // group, or the user's choice of which version to keep.
            CleanupReview(m:m,plan:plan,topic:topic,filter:filter,results:rows,
                          reset:{ filter = nil },showIgnored:{ showingIgnored = true })
                .id(topic.rawValue+"|"+(filter ?? ""))
                .disabled(showingIgnored).accessibilityHidden(showingIgnored)
                .allowsHitTesting(!showingIgnored).opacity(showingIgnored ? 0 : 1)
                .overlay { if showingIgnored { ignoredList } }
        }.onChange(of:topic) { _,_ in filter = nil }
        .onAppear { m.showFirstTip("cleanup","移入回收站仍保留原件。彻底删除前，请先核对要保留的副本。") }
    }

    private func filters(_ entries:[CleanupEntry]) -> some View {
        let counts = Dictionary(grouping:entries.flatMap(\.tags),by:{ $0 }).mapValues(\.count)
        let order = ["连拍","疑似压缩副本","疑似编辑版本","尚未收藏","截图","表情包","大文件"]
        let names = order.filter { counts[$0] != nil } + counts.keys.filter { !order.contains($0) }.sorted()
        let unit = topic.compares ? "组" : "项"
        return HStack(spacing:10) {
            if topic == .temporary, filter == "截图" || filter == "表情包" {
                Button("批量调整分类") { m.go(filter == "截图" ? .screenshots : .stickers) }
                    .foregroundStyle(Color.accentInk)
            }
            if !names.isEmpty || filter != nil {
                ChoiceMenu(label:"筛选建议",value:filter ?? "全部建议",icon:"line.3.horizontal.decrease",
                           tint:filter == nil ? .muted : .accentInk) {
                    MenuChoices("筛选建议",selection:$filter) {
                        Text("全部 \(entries.count) "+unit).tag(nil as String?)
                        ForEach(names,id:\.self) { name in
                            Text(name+" \(counts[name] ?? 0) "+unit).tag(Optional(name))
                        }
                    }
                }.fixedSize()
            }
        }
    }

    @ViewBuilder private var ignoredList:some View {
        if plan.ignored.isEmpty {
            ContentUnavailableView("没有已忽略的建议",systemImage:"eye.slash",
                                   description:Text("忽略建议会保留所有素材，之后也可以恢复建议。"))
        } else {
            KeptScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    Text("已保留这些素材。恢复建议后可以重新比较。").font(KeptUI.caption).foregroundStyle(Color.muted)
                    ForEach(CleanupTopic.allCases,id:\.self) { kind in
                        if let list = plan.ignored[kind], !list.isEmpty {
                            HStack {
                                Text(kind.title+" · \(list.count)").font(KeptUI.section)
                                Spacer()
                                Button("全部恢复") { restore(Set(list.flatMap(\.ids)),topic:kind) }
                                    .foregroundStyle(Color.accentInk)
                            }.padding(.top,10)
                            ForEach(list) { row in
                                HStack(spacing:12) {
                                    ForEach(row.items.prefix(2)) { item in
                                        MediaFrame(asset:item,store:m.store,fit:true,revision:m.previewRevision)
                                            .frame(width:70,height:50).clipShape(RoundedRectangle(cornerRadius:KeptUI.photoRadius))
                                    }
                                    Text(row.items[0].name+(row.items.count > 1 ? " 等 \(row.items.count) 项" : ""))
                                        .lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("恢复建议") { restore(row.ids,topic:kind) }.buttonStyle(ActionStyle())
                                }.padding(12).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
                            }
                        }
                    }
                }.padding(.bottom,16)
            }.disabled(m.busy || m.importWorking)
        }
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
    let results:[CleanupEntry]
    let reset:()->Void
    let showIgnored:()->Void
    @State private var selection = CleanupSelection()
    @State private var round = CleanupRound()
    @State private var batch = false
    private var rows:[CleanupEntry] { round.pending(results) }
    private var guided:Bool { topic.compares && !batch }

    var body:some View {
        let pending = rows
        let selected = selection.selected(pending)
        VStack(alignment:.leading,spacing:0) {
            if pending.isEmpty {
                if !results.isEmpty {
                    VStack(spacing:12) {
                        Label("还有 \(results.count) 组稍后处理",systemImage:"clock").font(KeptUI.section)
                        Button("继续选片") { round.resume(); round.refresh(results) }.buttonStyle(ActionStyle(primary:true))
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    CleanupEmptyView(m:m,progress:m.analysisProgress,insights:m.insightProgress,
                                     topic:topic,filter:filter,finished:round.finished.count,
                                     ignored:plan.ignored[topic]?.count ?? 0,reset:reset,showIgnored:showIgnored)
                }
            } else if guided {
                let index = round.position(in:pending)
                let row = pending[index]
                ComparisonDeck(m:m,row:row,topic:topic,protection:plan.protection,selection:$selection,
                               position:index,count:pending.count,step:{ round.move($0,in:pending) })
                    .id(row.id)
                Divider()
                decision(row,in:pending)
            } else {
                if batch {
                    HStack {
                        Text("按推荐选择会跳过收藏、相册和缺少独立备份的素材。").foregroundStyle(Color.muted)
                        Spacer()
                        Button("返回逐组查看") { selection.clear(); batch = false }
                            .foregroundStyle(Color.accentInk)
                    }.font(.callout).padding(.bottom,10)
                }
                KeptScrollView {
                    if topic.compares {
                        LazyVStack(spacing:15) {
                            ForEach(pending) { row in comparison(row,selected:selected) }
                        }.padding(.bottom,16)
                    } else {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:218),spacing:14)],spacing:16) {
                            ForEach(pending) { row in
                                tile(row.items[0],row:row,selected:selected)
                                    .padding(11).background(Color.shelf,in:RoundedRectangle(cornerRadius:12))
                            }
                        }.padding(.bottom,16)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                Divider()
                actions(selected)
            }
        }
        .onChange(of:results.map(\.id),initial:true) { _,_ in
            round.refresh(results)
            selection.restrict(results)
            if rows.isEmpty { batch = false }
        }
        .onChange(of:selected) { _,_ in selection.restrict(results) }
    }

    private func ignore(_ row:CleanupEntry,in pending:[CleanupEntry]) {
        m.setIgnored(row.ids,topic:topic,ignored:true)
        if row.ids.isSubset(of:m.cat.current.ignoredCleanup?[topic.rawValue] ?? []) {
            round.advance(in:pending,later:false)
        }
    }

    private func decision(_ row:CleanupEntry,in pending:[CleanupEntry]) -> some View {
        let keeper = row.items.first { $0.id == selection.keeper(row) } ?? row.items[0]
        let others = row.items.filter { $0.id != keeper.id }
        let protected = others.filter { plan.protection[$0.id] != nil }.count
        let blocked = selection.keepingOne(in:row) == nil
        let missingLive = keeper.kind != .live && others.contains { $0.kind == .live }
        let caution = missingLive ? "所选版本不含实况视频。" : row.compressed.contains(keeper.id) ? "所选版本疑似压缩。" : ""
        return HStack(spacing:12) {
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text("保留 "+keeper.name).lineLimit(1).truncationMode(.middle).fontWeight(.semibold)
                        .help(keeper.name)
                    if protected > 0 {
                        Text("含 \(protected) 项保护素材").foregroundStyle(Color.warn).font(KeptUI.caption).fixedSize()
                    }
                }
                if blocked {
                    Text("请保留由 Apple 照片管理或在其他组指定保留的素材").foregroundStyle(Color.warn).font(KeptUI.caption)
                } else {
                    Text(caution+"其余 \(others.count) 项可恢复，本次不释放空间。")
                        .foregroundStyle(caution.isEmpty ? Color.muted : Color.warn).font(KeptUI.caption)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            Spacer(minLength:0)
            Button("批量选择") { batch = true }.foregroundStyle(Color.muted).fixedSize()
            ChoiceMenu(label:"本组更多操作",value:"更多",tint:.muted) {
                Button("全部保留") { ignore(row,in:pending) }.help("忽略这组，可在「已忽略」中恢复")
                Button("稍后处理") { round.advance(in:pending,later:true) }
            }.fixedSize()
            Button("忽略这组") { ignore(row,in:pending) }.buttonStyle(ActionStyle())
                .fixedSize().help("全部保留，可在「已忽略」中恢复建议")
            Button("将其余 \(others.count) 项移入回收站…") {
                if m.finishComparison(row,selection:selection,topic:topic,filter:filter) {
                    round.advance(in:pending,later:false)
                }
            }.buttonStyle(ActionStyle(primary:true)).fixedSize().disabled(blocked)
        }.padding(.vertical,15).disabled(m.busy || m.importWorking)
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
        }.padding(15).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
    }

    private func tile(_ item:Asset,row:CleanupEntry,selected:Set<String>) -> some View {
        let keeper = selection.keeper(row) == item.id
        let checked = selected.contains(item.id)
        let protection = plan.protection[item.id]
        let candidates = row.candidates.contains(item.id)
        let title = row.keeper == item.id && !row.candidates.isEmpty ? "推荐保留" : "已选保留"
        return VStack(alignment:.leading,spacing:7) {
            ZStack(alignment:.topLeading) {
                Button {
                    m.selected = item.id
                    m.panel = .preview(topic.compares ? row.items.map(\.id) : rows.flatMap { $0.items.map(\.id) })
                } label:{
                    Color.photoMat.aspectRatio(row.items.count == 2 ? 2.08 : 1.48,contentMode:.fit)
                        .overlay { MediaFrame(asset:item,store:m.store,fit:true,revision:m.previewRevision) }
                        .clipShape(RoundedRectangle(cornerRadius:KeptUI.photoRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius:KeptUI.photoRadius)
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
                        }.foregroundStyle(checked ? Color.onAccent : Color.white).padding(.horizontal,9).frame(height:28)
                            .background(checked ? Color.dangerInk : Color.black.opacity(0.66),in:Capsule()).contentShape(Capsule())
                    }.padding(9).disabled(m.busy || m.importWorking)
                        .accessibilityLabel((checked ? "取消清理 " : "选择清理 ")+item.name)
                }
            }
            HStack(spacing:6) {
                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                Spacer(minLength:0)
                if row.compressed.contains(item.id) {
                    Image(systemName:"arrow.down.right.and.arrow.up.left").foregroundStyle(Color.warn)
                        .help("疑似压缩副本 · 文件大小不超过原推荐照片的三分之一，预览清晰度也更低")
                }
                Text(sizeText(item.bytes)).foregroundStyle(Color.muted).font(.callout).fixedSize()
                Button { m.toggleStar(item) } label:{
                    Image(systemName:item.favorite ? "heart.fill" : "heart").foregroundStyle(item.favorite ? Color.dangerInk : Color.muted)
                }.help(item.favorite ? "取消收藏" : "加入收藏").disabled(m.busy || m.importWorking)
            }
            HStack(spacing:6) {
                if let protection {
                    Label(protection,systemImage:"shield").foregroundStyle(Color.warn).help("不会自动勾选 · "+protection)
                    if !topic.compares && !row.tags.contains(protection) {
                        Text(row.tags.first ?? "").help(row.reason)
                    }
                } else if !topic.compares {
                    Text(row.tags.joined(separator:" · ")).help(row.reason)
                } else if let metrics = m.photoIndex.photos[item.id] {
                    Text(row.compressed.contains(item.id) ? "疑似压缩副本" : "同组预览 · "+item.kind.rawValue)
                        .help("清晰度 \(metrics.sharpness) · 过暗或过亮 \(metrics.clipping)% · 仅适合同组比较。")
                } else { Text(item.kind.rawValue) }
                Spacer(minLength:0)
                if topic.compares {
                    if !keeper {
                        Button(topic == .similar ? "改留这张" : "改留这段") { selection.keep(item.id,in:row) }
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
        let choices = selection.recommendations(rows)
        let scope = ids.isEmpty ? choices : ids
        let selected = m.all.filter { scope.contains($0.id) }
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
                if ids.isEmpty && choices.isEmpty {
                    Text("这批素材需逐项确认")
                        .foregroundStyle(Color.muted).font(.callout)
                } else {
                    Label("可恢复，本次不释放空间。",systemImage:"info.circle")
                        .font(KeptUI.caption).foregroundStyle(Color.muted)
                        .help((ids.isEmpty ? "按推荐彻底删除预计释放 " : "彻底删除预计释放 ")+sizeText(estimate.bytes)+"\n"+detail)
                }
            }
            Spacer(minLength:0)
            if !choices.isEmpty {
                Button("按推荐选择 \(choices.count) 项") { selection.recommend(rows) }
                    .buttonStyle(ActionStyle(primary:ids.isEmpty)).disabled(ids == choices)
                    .help("只勾选当前筛选范围内的建议，保留你指定的素材")
            }
            Button("取消选择") { selection.clear() }
                .buttonStyle(ActionStyle()).disabled(ids.isEmpty).opacity(ids.isEmpty ? 0.45 : 1)
            Button { m.trashCleanup(selection,topic:topic,filter:filter) } label:{
                Label("移入回收站…",systemImage:"trash")
            }.buttonStyle(ActionStyle(danger:true)).disabled(ids.isEmpty || !plan.preservesCopies(ids))
                .opacity(ids.isEmpty ? 0.45 : 1)
        }.padding(.vertical,15).disabled(m.busy || m.importWorking)
    }
}

private struct CleanupEmptyView:View {
    @ObservedObject var m:Model
    @ObservedObject var progress:AnalysisProgress
    @ObservedObject var insights:AnalysisProgress
    let topic:CleanupTopic
    let filter:String?
    let finished:Int
    let ignored:Int
    let reset:()->Void
    let showIgnored:()->Void

    var body:some View {
        let waiting = topic == .video ? insights.done != nil :
            (progress.done != nil || (insights.done != nil && topic != .temporary))
        let incomplete = max(0,m.photoIDs.count - m.photoIndex.photos.count)
        let photos = topic != .video && topic != .space && !m.photoIDs.isEmpty
        VStack(spacing:12) {
            if let filter {
                Label("没有符合「"+filter+"」的建议",systemImage:"line.3.horizontal.decrease").font(KeptUI.section)
                Button("清除筛选",action:reset).buttonStyle(ActionStyle())
            } else if photos && m.analysisPaused {
                Label("分析已暂停",systemImage:"pause.circle").font(KeptUI.section)
                Button("继续分析") { m.analysisPaused = false }.buttonStyle(ActionStyle())
            } else if waiting {
                ProgressView().controlSize(.small)
                Text("正在查找"+topic.title).font(KeptUI.section)
                Text("有结果后会显示在这里。").foregroundStyle(Color.muted)
            } else if photos && (m.busy || m.importWorking) {
                Label("当前任务结束后继续分析",systemImage:"clock").font(KeptUI.section)
            } else if photos && (incomplete > 0 || m.photoIndex.missing > 0 || m.photoIndex.failed > 0) {
                let missing = max(incomplete,m.photoIndex.missing)
                Label(missing > 0 ? "还有 \(missing) 张照片未完成分析" : "有 \(m.photoIndex.failed) 张照片未能生成标签",
                      systemImage:"exclamationmark.circle").font(KeptUI.section)
                if m.photoIndex.missing > 0 {
                    Button("补齐离线预览…") { m.settingsPage = .previews }.buttonStyle(ActionStyle())
                } else {
                    Button("重试分析") { m.analysisRetry += 1 }.buttonStyle(ActionStyle())
                }
            } else if ignored > 0 {
                Label("已忽略 \(ignored) "+(topic.compares ? "组" : "项")+"建议",systemImage:"eye.slash").font(KeptUI.section)
                Button("查看已忽略",action:showIgnored).buttonStyle(ActionStyle())
            } else if finished > 0 {
                Label("本轮已处理 \(finished) 组",systemImage:"checkmark.circle").font(KeptUI.section)
                Button("查看回收站") { m.go(.trash) }.buttonStyle(ActionStyle())
            } else if topic == .video && !m.insights.finished {
                Label("还未检查重复视频",systemImage:"film.stack").font(KeptUI.section)
                Text("选择上方「深入分析」按时长和采样画面比较本机与硬盘上的视频。").foregroundStyle(Color.muted)
            } else {
                Label("当前没有"+topic.title+"建议",systemImage:"rectangle.stack").font(KeptUI.section)
                if m.insights.finished && m.insights.unavailable > 0 {
                    Text("深入分析时有 \(m.insights.unavailable) 项不可用。").foregroundStyle(Color.muted)
                }
                Button("返回发现") { m.smartPage = .discover }.buttonStyle(ActionStyle())
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

private struct ComparisonDeck:View {
    @ObservedObject var m:Model
    let row:CleanupEntry
    let topic:CleanupTopic
    let protection:[String:String]
    @Binding var selection:CleanupSelection
    let position:Int
    let count:Int
    let step:(Int)->Void
    @StateObject private var zoom = PreviewZoom()
    @State private var showingReason = false

    var body:some View {
        let first = row.items[0]
        let columns = min(row.items.count,3)
        VStack(spacing:12) {
            HStack(spacing:12) {
                Text(first.place.isEmpty ? row.tags.first ?? topic.title : first.place)
                    .font(KeptUI.section).lineLimit(1)
                Text(chineseDate(first.day)+" · \(row.items.count) 项").font(KeptUI.caption)
                    .foregroundStyle(Color.muted).fixedSize()
                Spacer(minLength:0)
                Button { showingReason = true } label:{ Label("推荐依据",systemImage:"info.circle") }
                    .foregroundStyle(Color.muted).fixedSize().popover(isPresented:$showingReason) { explanation }
                Divider().frame(height:15)
                Text("同步缩放").font(KeptUI.caption).foregroundStyle(Color.muted)
                PreviewZoomBar(zoom:zoom,compact:true,synchronized:true)
            }
            GeometryReader { geo in
                let multiRow = row.items.count > columns
                let height = multiRow ? max(165,geo.size.width/CGFloat(columns)*0.66) : max(132,geo.size.height-66)
                if multiRow {
                    KeptScrollView {
                        grid(columns:columns,height:height).padding(.bottom,8)
                    }
                } else { grid(columns:columns,height:height) }
            }
            HStack(spacing:10) {
                arrow(-1,disabled:position == 0)
                Text("\(position+1) / \(count) 组").font(KeptUI.caption).monospacedDigit().foregroundStyle(Color.muted)
                arrow(1,disabled:position+1 == count)
            }
        }.padding(.bottom,12)
    }

    private func arrow(_ delta:Int,disabled:Bool) -> some View {
        let label = delta < 0 ? "上一组" : "下一组"
        return Button { step(delta) } label:{ Image(systemName:delta < 0 ? "chevron.left" : "chevron.right") }
            .buttonStyle(IconActionStyle()).accessibilityLabel(label).help(label)
            .keyboardShortcut(delta < 0 ? .leftArrow : .rightArrow,modifiers:[])
            .disabled(disabled || m.previewing)
    }

    private func grid(columns:Int,height:CGFloat) -> some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:columns),spacing:18) {
            ForEach(Array(row.items.enumerated()),id:\.element.id) { index,item in
                card(item,index:index,height:height)
            }
        }
    }

    private func detail(_ item:Asset) -> String {
        if row.compressed.contains(item.id) { return "疑似压缩副本" }
        if topic == .video { return "视频封面" }
        if row.keeper == item.id, let score = m.photoIndex.photos[item.id]?.sharpness,
           row.items.dropFirst().allSatisfy({ (m.photoIndex.photos[$0.id]?.sharpness ?? score) < score }) {
            return "同组预览更清晰"
        }
        if row.keeper == item.id && !row.candidates.isEmpty { return "推荐保留" }
        return row.tags.first(where:{ $0 != "尚未收藏" }) ?? "相似照片"
    }

    private func card(_ item:Asset,index:Int,height:CGFloat) -> some View {
        let keeper = selection.keeper(row) == item.id
        let reason = detail(item)
        let action = keeper ? "已选保留" : topic == .video ? "改留这段" : "改留这张"
        let badge = protection[item.id]
        return VStack(alignment:.leading,spacing:8) {
            ComparisonPhoto(m:m,item:item,zoom:zoom,scrollToZoom:row.items.count <= 3).frame(height:height)
                .clipShape(RoundedRectangle(cornerRadius:KeptUI.photoRadius))
                .overlay {
                    if keeper {
                        RoundedRectangle(cornerRadius:KeptUI.photoRadius).strokeBorder(Color.accentInk,lineWidth:2)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment:.topTrailing) {
                    Button {
                        m.selected = item.id
                        m.panel = .preview(row.items.map(\.id))
                    } label:{
                        Image(systemName:"arrow.up.left.and.arrow.down.right").foregroundStyle(.white)
                            .frame(width:30,height:30).background(Color.black.opacity(0.55),in:RoundedRectangle(cornerRadius:8))
                    }.buttonStyle(.plain).accessibilityLabel("单独预览 "+item.name).help("单独预览 "+item.name).padding(9)
                }
            HStack(spacing:8) {
                VStack(alignment:.leading,spacing:2) {
                    HStack(spacing:5) {
                        Text(item.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(item.name)
                        Button { m.toggleStar(item) } label:{
                            Image(systemName:item.favorite ? "heart.fill" : "heart")
                                .foregroundStyle(item.favorite ? Color.dangerInk : .muted)
                                .frame(width:23,height:23).contentShape(Rectangle())
                        }.disabled(m.busy || m.importWorking)
                            .help(item.favorite ? "取消收藏" : "加入收藏")
                            .accessibilityLabel((item.favorite ? "取消收藏 " : "加入收藏 ")+item.name)
                    }
                    HStack(spacing:5) {
                        Text(reason).lineLimit(1).help(reason)
                        Text("· "+sizeText(item.bytes)).monospacedDigit().fixedSize()
                    }.font(KeptUI.caption).foregroundStyle(Color.muted)
                }
                Spacer(minLength:0)
                Button { selection.keep(item.id,in:row) } label:{
                    HStack(spacing:4) {
                        Image(systemName:keeper ? "checkmark" : "circle")
                        Text(action).fontWeight(keeper ? .semibold : .medium)
                    }.font(KeptUI.caption).foregroundStyle(keeper ? Color.accentInk : .ink)
                        .padding(.horizontal,10).frame(height:KeptUI.controlHeight)
                        .background(keeper ? KeptUI.selection : Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius))
                }.fixedSize().accessibilityLabel(action+" "+item.name).accessibilityAddTraits(keeper ? .isSelected : [])
                    .help(index < 9 ? "按 \(index+1) 保留 "+item.name : "保留 "+item.name)
                    .keyboardShortcut(index < 9 ? KeyboardShortcut(KeyEquivalent(Character(String(index+1))),modifiers:[]) : nil)
                    .disabled(m.busy || m.importWorking)
            }.frame(height:48)
        }.overlay(alignment:.topLeading) {
            if let badge {
                Label(badge,systemImage:"shield").font(KeptUI.caption).foregroundStyle(.white)
                    .padding(.horizontal,9).padding(.vertical,6).background(Color.black.opacity(0.58),in:Capsule()).padding(9)
                    .allowsHitTesting(false).accessibilityLabel("不会自动勾选 · "+badge)
            }
        }
    }

    private var explanation:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("推荐依据").font(KeptUI.section)
            Text(row.reason)
            KeptScrollView {
                VStack(alignment:.leading,spacing:10) {
                    ForEach(row.items) { item in
                        HStack(spacing:12) {
                            MediaFrame(asset:item,store:m.store,fit:true,revision:m.previewRevision)
                                .frame(width:56,height:42).clipShape(RoundedRectangle(cornerRadius:6))
                            VStack(alignment:.leading,spacing:4) {
                                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                                if let info = m.photoIndex.photos[item.id] {
                                    Text("清晰度 \(info.sharpness) · 过暗或过亮 \(info.clipping)%").monospacedDigit()
                                        .font(KeptUI.caption).foregroundStyle(Color.muted)
                                }
                            }
                            Spacer()
                            Text(sizeText(item.bytes)).font(KeptUI.caption).monospacedDigit()
                        }
                    }
                }
            }.frame(height:min(248,CGFloat(row.items.count)*52))
            if topic == .similar {
                Text("仅比较同组预览。文件大小含配套文件，不能单独用于判断画质。")
                    .font(KeptUI.caption).foregroundStyle(Color.muted)
            }
            Text("双击放大，拖动或按 Shift 和方向键同步查看细节。按数字键选择保留项。")
                .font(KeptUI.caption).foregroundStyle(Color.muted)
        }.fixedSize(horizontal:false,vertical:true).padding(20).frame(width:400)
    }
}

/// Compare the same cached previews used for the recommendation. Open the
/// standalone viewer explicitly when the user wants to inspect an original.
struct ComparisonPhoto:View {
    @ObservedObject var m:Model
    let item:Asset
    let zoom:PreviewZoom
    var scrollToZoom = true
    @State private var image:NSImage?
    var body:some View {
        ZStack {
            Color.photoMat
            if let image {
                PreviewPhoto(image:image,zoom:zoom,scrollToZoom:scrollToZoom)
                    .accessibilityLabel(item.name+"，同步预览")
                    .help("同步预览 · 双击或双指缩放，拖动查看同一处细节")
            } else {
                Label("没有可用预览",systemImage:"photo.badge.exclamationmark").foregroundStyle(Color.muted)
            }
        }.clipped().task(id:item.id+"-\(m.previewRevision)") {
            image = MediaFrame.poster(item,store:m.store)
        }
    }
}
