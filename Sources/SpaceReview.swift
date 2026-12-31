import SwiftUI

struct SpaceReview:View {
    @ObservedObject var m:Model
    let showDetail:(Int)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View { annualReview.disabled(m.busy || m.importWorking) }

    private var annualReview:some View {
        let now = m.current
        let grouped = Dictionary(grouping:m.all.filter { $0.deleted == nil },by:\.year)
        let years = grouped.keys.sorted(by:>).map { ReviewYear($0,grouped[$0] ?? [],now) }
        let bytes = years.reduce(0){ $0+$1.bytes }
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("按拍摄年份").font(.headline)
                Spacer()
                if bytes > 0 {
                    Text("预计可释放 "+sizeText(bytes))
                        .font(.headline).foregroundStyle(Color.accentInk)
                }
            }
            if years.isEmpty {
                Text("导入素材后，可按年份查看保留情况。").foregroundStyle(Color.muted)
            } else {
                VStack(spacing:0) {
                    ForEach(years) { year in
                        if year.id != years.first?.id { Divider() }
                        HStack(spacing:12) {
                            Button(year.name) {
                                if m.settingsPage != nil {
                                    dismiss()
                                    m.settingsPage = nil
                                }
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
                if years.contains(where:\.expired) {
                    Text("需先核实两份独立的完整备份，才能估算可释放空间。这里不会删除文件。")
                        .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                } else if !years.contains(where:{ $0.id == 0 || $0.items.contains(where:\.dateDisputed) }) {
                    Text("当前没有超出保留范围的原件。").font(.callout).foregroundStyle(Color.muted)
                }
            }
        }
    }
}

struct RetentionReview:View {
    @ObservedObject var m:Model
    @State private var year:Int?
    @Environment(\.dismiss) private var dismiss

    var body:some View {
        if let year {
            YearReviewDetails(m:m,detailYear:year,back:{ self.year = nil })
        } else {
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Text("原件保留情况").font(.title2.bold())
                    Spacer()
                    Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ScrollView { SpaceReview(m:m,showDetail:{ year = $0 }).buttonStyle(.plain) }
            }.padding(24).frame(width:718,height:440).background(Color.shelf).tint(.accentInk)
        }
    }
}

struct YearReviewDetails:View {
    @ObservedObject var m:Model
    let detailYear:Int
    var back:(() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body:some View {
        let now = m.current
        let year = ReviewYear(detailYear,m.all.filter { $0.deleted == nil && $0.year == detailYear },now)
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:12) {
                if let back {
                    Button(action:back) {
                        Image(systemName:"chevron.left").font(.system(size:15,weight:.semibold))
                            .frame(width:28,height:28).background(Color.surface,in:Circle())
                    }.help("返回年份列表").accessibilityLabel("返回年份列表")
                }
                Text(year.name+" · \(year.items.count) 项").font(.title2.bold())
                Spacer()
                Button("在图库查看") { locate(year.id) }.buttonStyle(ActionStyle())
                if m.demo && !year.candidates.isEmpty {
                    Button("模拟释放 \(year.candidates.count) 项") { m.release(year.candidates) }
                        .buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
                }
                Button { dismiss() } label:{
                    Image(systemName:"xmark.circle.fill").font(.system(size:19)).foregroundStyle(Color.muted)
                }.keyboardShortcut(.cancelAction).accessibilityLabel("关闭")
            }
            Text(year.summary).foregroundStyle(year.bytes > 0 ? Color.accentInk : Color.muted)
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
                                    if year.expired || asset.dateDisputed || asset.retainedBy != nil {
                                        Text(note).font(.callout).foregroundStyle(eligible ? Color.accentInk : Color.muted)
                                            .lineLimit(2).help(note)
                                    }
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
            if year.bytes > 0 {
                Label(m.demo ? "仅模拟释放，不会改动个人库。" : "空间为估算值，这里不会移动或删除文件。",
                      systemImage:m.demo ? "play.circle" : "lock")
                    .font(.callout).foregroundStyle(Color.muted)
            }
        }.padding(24).frame(width:718,height:440).background(Color.shelf)
            .buttonStyle(.plain).tint(.accentInk)
    }

    private func reason(_ asset:Asset,_ now:Int) -> String {
        if asset.appleControlled { return "原件由 Apple 照片管理" }
        if let name = asset.retainedBy { return "项目保留 · "+name }
        if asset.year == 0 { return "待确认拍摄年份" }
        if asset.dateDisputed { return "日期有冲突，请先核对年份" }
        if !asset.expired(now) { return "按保留规则继续保留" }
        if asset.conflict { return "素材组件或时间有冲突，需复核" }
        let expired = asset.groups.filter { $0.isHotWindow && !$0.applies(asset,now) }
        if !asset.locations.contains(where:{ loc in
            !asset.releasedIDs.contains(loc.source.id) && expired.contains { $0.id == loc.source.groupID }
        }) {
            return asset.released ? "已模拟释放" : "本机和移动硬盘上没有可释放的原件"
        }
        let gaps = asset.gaps(now)
        if !gaps.isEmpty {
            return gaps.map { group in
                let names = m.cat.sources.filter { $0.groupID == group.id }.map(\.name).joined(separator:" + ")
                return (names.isEmpty ? "备份" : names)+" · "+asset.status(group.id).label
            }.joined(separator:"，")
        }
        if !asset.hasSeparateArchives() { return "还需核实两份独立的完整备份" }
        if asset.incomplete { return "副本组件不全，需复核" }
        return "需复核原件与备份位置是否可用"
    }

    private func locate(_ year:Int,_ id:String? = nil) {
        dismiss()
        m.settingsPage = nil
        m.go(.all)
        m.year = year == 0 ? -1 : year
        m.selected = id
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
        if !expired { parts.append(id == 0 || items.contains(where:\.dateDisputed) ? "待确认年份" : "保留中") }
        else if candidates.isEmpty { parts.append("暂无可释放项") }
        else { parts.append("\(candidates.count) 项预计可释放 "+sizeText(bytes)) }
        return parts.joined(separator:"   ")
    }
}
