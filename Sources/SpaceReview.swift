import SwiftUI

struct SpaceReview:View {
    @ObservedObject var m:Model
    @State private var detailYear:Int?
    @State private var manual:Source?

    var body:some View {
        let now = m.current
        let assets = m.all.filter { $0.deleted == nil }
        let years = Dictionary(grouping:assets,by:\.year)
        VStack(alignment:.leading,spacing:12) {
            if let year = detailYear, let items = years[year] {
                details(ReviewYear(year,items,now),now)
            } else {
                overview(assets,years.keys.sorted(by:>).map { ReviewYear($0,years[$0] ?? [],now) },now)
            }
            Divider()
            Label(m.demo ? "演示库 · 模拟释放只更新演示记录，可在素材详情撤销。" :
                "按本机索引估算。请先复核原件、独立备份和管理快照。这里不会移动或删除文件。",
                systemImage:m.demo ? "play.circle" : "lock")
                .font(.callout).foregroundStyle(m.demo ? Color.warn : Color.muted)
        }
        .frame(height:460)
        .sheet(item:$manual) { source in ManualSyncPanel(m:m,source:source,initialYear:detailYear) }
    }

    private func overview(_ assets:[Asset],_ years:[ReviewYear],_ now:Int) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text("备份覆盖 · \(assets.count) 项").font(.headline)
                    Spacer()
                    Text("只统计图库已有的素材。仅有文件清单的副本待核实。")
                        .font(.callout).foregroundStyle(Color.muted)
                }
                VStack(spacing:0) {
                    ForEach(m.cat.groups) { group in
                        if group.id != m.cat.groups.first?.id { Divider() }
                        coverage(group,GroupCoverage(group,assets:assets,year:now),now)
                    }
                }.background(Color.surface,in:RoundedRectangle(cornerRadius:12))
                if m.cat.groups.contains(where:{ $0.scope == .phone || $0.medium == .phone }),
                   m.cat.groups.contains(where:{ $0.medium == .network && $0.scope != .phone }) {
                    Label("手机备份与文件归档若在同一台 NAS 上，只算一处独立备份。",systemImage:"info.circle")
                        .font(.callout).foregroundStyle(Color.muted)
                }
                HStack {
                    Text("按年核对").font(.headline)
                    Spacer()
                    Text("预计可释放 "+sizeText(years.reduce(0){ $0+$1.bytes }))
                        .font(.headline).foregroundStyle(Color.accentInk)
                }.padding(.top,6)
                Text(m.cat.windowSummary).font(.callout).foregroundStyle(Color.muted)
                    .fixedSize(horizontal:false,vertical:true)
                if years.isEmpty {
                    Text("导入素材后，可按年份查看保留原因和空间估算。")
                        .frame(maxWidth:.infinity,minHeight:60).foregroundStyle(Color.muted)
                } else {
                    VStack(spacing:0) {
                        ForEach(years) { year in
                            if year.id != years.first?.id { Divider() }
                            HStack(spacing:12) {
                                Button(year.name) { locate(year.id) }.foregroundStyle(Color.accentInk)
                                    .frame(width:76,alignment:.leading).help("在图库中查看")
                                Text("\(year.items.count) 项").monospacedDigit().foregroundStyle(Color.muted)
                                Spacer()
                                Text(year.summary).lineLimit(1).help(year.summary)
                                Button { detailYear = year.id } label:{
                                    HStack(spacing:4) {
                                        Text("明细")
                                        Image(systemName:"chevron.right").font(.caption)
                                    }.foregroundStyle(Color.accentInk).frame(height:36).contentShape(Rectangle())
                                }
                            }.padding(.horizontal,12)
                        }
                    }.background(Color.surface,in:RoundedRectangle(cornerRadius:12))
                }
            }.padding(.trailing,6)
        }
    }

    private func coverage(_ group:StorageGroup,_ count:GroupCoverage,_ now:Int) -> some View {
        let sources = m.cat.sources.filter { $0.groupID == group.id }
        let remote = sources.filter(\.remote)
        let date = lastCheck(sources)
        let issues = [(BackupGap.missing,count.missing),(.unknown,count.unknown),(.listed,count.listed)]
        return HStack(spacing:12) {
            Image(systemName:group.medium.icon).foregroundStyle(group.tier.tint).frame(width:20)
            VStack(alignment:.leading,spacing:3) {
                Text(group.name).fontWeight(.medium)
                Text(group.summary(now)).font(.caption).foregroundStyle(Color.muted)
            }.frame(width:158,alignment:.leading).help(group.name+" · "+group.summary(now))
            VStack(alignment:.leading,spacing:5) {
                if let percent = count.verifiedPercent {
                    Text("\(percent)%  ·  \(count.complete)/\(count.total)").monospacedDigit()
                    GeometryReader { geo in
                        Capsule().fill(Color.edge).overlay(alignment:.leading) {
                            Capsule().fill(Color.accentInk).frame(width:geo.size.width*CGFloat(count.complete)/CGFloat(count.total))
                        }
                    }.frame(height:4)
                } else {
                    Text(group.scope == .optional ? "仅记录" : count.total == 0 ? "暂无适用素材" : "未核实")
                        .foregroundStyle(Color.muted)
                }
            }.frame(width:135,alignment:.leading)
            VStack(alignment:.leading,spacing:3) {
                Text(date).foregroundStyle(Color.muted).help(date)
                if count.total > count.complete {
                    HStack(spacing:7) {
                        ForEach(issues.indices,id:\.self) { index in
                            let (gap,n) = issues[index]
                            if n > 0 {
                                Button((gap == .listed ? "仅清单" : gap.rawValue)+" \(n)") {
                                    m.go(.needs)
                                    m.groupFilter = (group.id,gap)
                                    m.panel = nil
                                }.foregroundStyle(gap == .missing ? Color.warn : gap == .listed ? Color.cyan : Coverage.unknown.color)
                            }
                        }
                    }.minimumScaleFactor(0.8)
                }
            }.font(.caption).frame(maxWidth:.infinity,alignment:.leading)
            Group {
                if remote.count == 1, let source = remote.first {
                    Button(source.latestManual == nil ? "手动同步" : "继续核对") { manual = source }
                } else if !remote.isEmpty {
                    Menu("手动同步") {
                        ForEach(remote) { source in Button(source.name) { manual = source } }
                    }
                } else {
                    Button(sources.isEmpty ? "配置位置" : "管理位置") {
                        m.go(.all)
                        m.expandedGroups.insert(group.id)
                        m.managing = true
                        m.panel = nil
                    }
                }
            }.disabled(m.busy).foregroundStyle(Color.accentInk)
        }.lineLimit(1).frame(height:46).padding(.horizontal,12)
    }

    private func lastCheck(_ sources:[Source]) -> String {
        if m.demo { return "演示记录" }
        if sources.isEmpty { return "未接入" }
        let dates = sources.filter(\.verifiedIndex).compactMap(\.lastCheck)
        if let date = dates.min() {
            return (dates.count > 1 ? "最早校验 " : "上次校验 ")+date.formatted(date:.numeric,time:.omitted)
        }
        let lists = sources.flatMap { source in
            (source.annualChecks ?? [:]).keys.compactMap { source.activeManual($0)?.currentReceipt?.date }
        } + sources.compactMap { $0.inventory?.date }
        if let date = lists.max() { return "清单 "+date.formatted(date:.numeric,time:.omitted) }
        return sources.contains(where:{ $0.latestManual != nil }) ? "手动同步待复核" : "尚未盘点"
    }

    private func details(_ year:ReviewYear,_ now:Int) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Button { detailYear = nil } label:{ Label("返回",systemImage:"chevron.left") }
                    .foregroundStyle(Color.accentInk)
                Text(year.name+" · \(year.items.count) 项").font(.headline)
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
            }
            HStack {
                Text(year.summary)
                Spacer()
                Text("预计可释放 "+sizeText(year.bytes)).foregroundStyle(Color.accentInk)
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
        }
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
        m.panel = nil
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
