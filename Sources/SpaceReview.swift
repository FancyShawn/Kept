import SwiftUI

// The storage table already shows per-group coverage and links to missing files.
struct SpaceReview:View {
    @ObservedObject var m:Model
    let optimize:()->Void
    let showDetail:(Int)->Void
    @State private var macFree:Int?

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            if let settings = m.cat.hotSettings {
                HStack(spacing:12) {
                    if let macFree {
                        Text("Mac 可用 "+sizeText(Int64(macFree))).font(.headline).monospacedDigit()
                    }
                    if !settings.diskIDs.isEmpty {
                        Text("空间不足时，可将较早的原件迁到移动硬盘。").font(.callout).foregroundStyle(Color.muted)
                        Spacer()
                        Button("优化存储空间",action:optimize).buttonStyle(ActionStyle())
                    }
                }
                .task(id:m.cat.current.revision) {
                    // Only read the local app volume. Opening this view never probes backup targets.
                    macFree = try? m.store.root.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity
                }
            }
            if m.cat.hasBackupTarget {
                annualReview
            } else {
                Text("校验两份独立的全量备份后，可估算哪些过期副本能释放空间。")
                    .font(.callout).foregroundStyle(Color.muted).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.disabled(m.busy || m.importWorking)
    }

    private var annualReview:some View {
        let now = m.current
        let grouped = Dictionary(grouping:m.all.filter { $0.deleted == nil },by:\.year)
        let years = grouped.keys.sorted(by:>).map { ReviewYear($0,grouped[$0] ?? [],now) }
        let bytes = years.reduce(0){ $0+$1.bytes }
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("按年核对").font(.headline)
                Spacer()
                if bytes > 0 {
                    Text("预计可释放 "+sizeText(bytes))
                        .font(.headline).foregroundStyle(Color.accentInk)
                }
            }
            if years.isEmpty {
                Text("导入素材后，可按年份核对备份。").foregroundStyle(Color.muted)
            } else {
                VStack(spacing:0) {
                    ForEach(years) { year in
                        if year.id != years.first?.id { Divider() }
                        HStack(spacing:12) {
                            Button(year.name) {
                                m.go(.all)
                                m.year = year.id == 0 ? -1 : year.id
                            }.foregroundStyle(Color.accentInk).frame(width:86,alignment:.leading).help("在图库中查看")
                            Text("\(year.items.count) 项").monospacedDigit().foregroundStyle(Color.muted)
                            Spacer()
                            Text(year.summary).lineLimit(1).help(year.summary)
                            Button { showDetail(year.id) } label:{
                                HStack(spacing:4) {
                                    Text("明细")
                                    Image(systemName:"chevron.right").font(.caption)
                                }.foregroundStyle(Color.accentInk).frame(height:42).contentShape(Rectangle())
                            }.accessibilityLabel(year.name+"明细")
                        }.padding(.horizontal,18)
                    }
                }.background(Color.shelf,in:RoundedRectangle(cornerRadius:14))
                    .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.edge) }
                Text(m.cat.windowSummary).font(.callout).foregroundStyle(Color.muted)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if m.cat.sources.contains(where:{ $0.medium == .phone }),
               m.cat.sources.contains(where:{ $0.medium == .network }) {
                Label("手机备份与文件归档若在同一台 NAS 上，只算一处独立备份。",systemImage:"info.circle")
                    .font(.callout).foregroundStyle(Color.muted)
            }
        }
    }
}

struct YearReviewDetails:View {
    @ObservedObject var m:Model
    let detailYear:Int
    @State private var manual:Source?
    @Environment(\.dismiss) private var dismiss

    var body:some View {
        let now = m.current
        let year = ReviewYear(detailYear,m.all.filter { $0.deleted == nil && $0.year == detailYear },now)
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(year.name+" · \(year.items.count) 项").font(.title2.bold())
                Spacer()
                Group {
                    let targets = m.cat.sources.filter { source in
                        guard source.remote, let group = m.cat.group(source.groupID) else { return false }
                        return year.items.contains { group.applies($0,now) }
                    }
                    if !targets.isEmpty {
                        Menu("查看补传清单") {
                            ForEach(targets) { target in
                                Button(target.name) { manual = target }
                            }
                        }.fixedSize().disabled(m.busy)
                    }
                }
                Button("在图库查看") { locate(year.id) }.buttonStyle(ActionStyle())
                if m.demo && !year.candidates.isEmpty {
                    Button("模拟释放 \(year.candidates.count) 项") { m.release(year.candidates) }
                        .buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
                }
                Button { dismiss() } label:{
                    Image(systemName:"xmark.circle.fill").font(.system(size:19)).foregroundStyle(Color.muted)
                }.keyboardShortcut(.cancelAction).accessibilityLabel("关闭")
            }
            HStack {
                Text(year.summary)
                Spacer()
                if year.bytes > 0 {
                    Text("预计可释放 "+sizeText(year.bytes)).foregroundStyle(Color.accentInk)
                }
            }
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(year.items) { asset in
                        let eligible = year.candidates.contains(asset.id)
                        let note = eligible ? "预计可释放 "+sizeText(asset.releaseBytes(now)) : reason(asset,now)
                        Button { locate(year.id,asset.id) } label:{
                            HStack(spacing:12) {
                                Image(systemName:asset.kind == .video ? "film" : asset.kind == .live ? "livephoto" : "photo")
                                    .frame(width:21).foregroundStyle(Color.muted)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(asset.name).lineLimit(1).truncationMode(.middle)
                                    Text(note).font(.callout).foregroundStyle(eligible ? Color.accentInk : Color.muted)
                                        .lineLimit(2).help(note)
                                }
                                Spacer()
                                Text(sizeText(asset.bytes)).foregroundStyle(Color.muted)
                                Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.accentInk)
                            }.padding(.vertical,9).contentShape(Rectangle())
                        }.help("在图库中定位")
                        Divider()
                    }
                }.padding(.horizontal,10)
            }.background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            Label(m.demo ? "仅模拟释放，不会改动个人库。" : "空间估算仅供参考。请先复核原件和独立备份，这里不会移动或删除文件。",
                  systemImage:m.demo ? "play.circle" : "lock")
                .font(.callout).foregroundStyle(Color.muted)
        }.padding(24).frame(width:718,height:510).background(Color.shelf)
            .buttonStyle(.plain).tint(.accentInk)
            .sheet(item:$manual) { source in ManualSyncPanel(m:m,source:source,initialYear:detailYear) }
    }

    private func reason(_ asset:Asset,_ now:Int) -> String {
        if let name = asset.retainedBy { return "项目保留 · "+name }
        if asset.year == 0 { return "待确认拍摄年份" }
        if asset.dateDisputed { return "日期有冲突，请先核对年份" }
        if !asset.expired(now) { return "按保留规则继续保留" }
        if asset.conflict { return "素材组件或时间有冲突，需复核" }
        let expired = asset.groups.filter { $0.scope == .recent && !$0.applies(asset,now) }
        if !asset.locations.contains(where:{ loc in
            !asset.releasedIDs.contains(loc.source.id) && expired.contains { $0.id == loc.source.groupID }
        }) {
            return asset.released ? "已模拟释放" : "近年存储组没有可释放的副本"
        }
        let gaps = asset.gaps(now)
        if !gaps.isEmpty {
            return gaps.map { $0.name+" · "+asset.status($0.id).label }.joined(separator:"，")
        }
        if !asset.hasSeparateArchives() { return "需复核独立的全量冷备和容灾副本（含附件）" }
        if asset.incomplete { return "副本组件不全，需复核" }
        return "需复核原件与备份位置是否可用"
    }

    private func locate(_ year:Int,_ id:String? = nil) {
        m.go(.all)
        m.year = year == 0 ? -1 : year
        m.selected = id
        dismiss()
    }
}

private struct ReviewYear:Identifiable {
    let id:Int
    let items:[Asset]
    var candidates = Set<String>()
    var bytes:Int64 = 0
    var retained = 0
    var expired = false

    init(_ year:Int,_ items:[Asset],_ now:Int) {
        id = year
        self.items = items
        for item in items {
            if item.retainedBy != nil { retained += 1 }
            guard item.expired(now) else { continue }
            expired = true
            guard item.candidate(now) else { continue }
            candidates.insert(item.id)
            bytes += item.releaseBytes(now)
        }
    }
    var name:String { id == 0 ? "年份待确认" : String(id)+" 年" }
    var summary:String {
        var parts = [String]()
        if retained > 0 { parts.append("项目保留 \(retained) 项") }
        if !expired { parts.append(id == 0 ? "等待确认年份" : "按规则保留") }
        else if candidates.isEmpty { parts.append("暂无可释放项") }
        else { parts.append("\(candidates.count) 项可释放 · "+sizeText(bytes)) }
        return parts.joined(separator:"   ")
    }
}
