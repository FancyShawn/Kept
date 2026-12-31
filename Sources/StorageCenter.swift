import SwiftUI
import UniformTypeIdentifiers

private extension Medium {
    var isBackupLocation:Bool { self == .network || self == .cloud || self == .phone }
}

extension Tier {
    var tint:Color {
        switch self {
        case .hot: return .warn
        case .cold: return .diskBlue
        case .disaster: return .diskPurple
        case .other: return .accentInk
        }
    }
}

private enum StorageSheet:Identifiable {
    case group(StorageGroup), backup(GroupID?), medium(Source), inventory(Source), manual(Source), audit(Source)
    case health, year(Int)
    var id:String {
        switch self {
        case .backup(let value): return "backup:"+(value?.rawValue ?? "new")
        case .group(let value): return "group:"+value.id.rawValue
        case .medium(let value): return "medium:"+value.id
        case .manual(let value): return "manual:"+value.id
        case .audit(let value): return "audit:"+value.id
        case .inventory(let value): return "inventory:"+value.id
        case .health: return "health"
        case .year(let year): return "year:"+String(year)
        }
    }
}
struct StorageCenter:View {
    @ObservedObject var m:Model
    @State private var editor:StorageSheet?
    @State private var hovered:GroupID?
    @State private var showingSpace = false
    @State private var compactHot = false
    @State private var disabling:Source?
    @State private var managingBackup:GroupID?
    @State private var details:(group:GroupID,gap:BackupGap)?
    private var allOpen:Bool { m.cat.groups.allSatisfy { m.expandedGroups.contains($0.id) } }
    private var showsCoverage:Bool { !m.cat.photoLibrary || m.cat.hasBackupTarget }
    private var localOnly:Bool { m.cat.localStorageOnly && m.cat.groups.count == 1 && m.cat.hotSettings != nil }
    private var canViewSpace:Bool { m.cat.hasBackupTarget || m.cat.hotSettings != nil }

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            if let settings = m.cat.hotSettings,
               let mac = m.cat.sources.first(where:{ $0.id == settings.macID }),
               let local = m.cat.group(mac.groupID) {
                devicePage(local,settings:settings)
            } else {
                legacyPage
            }
            if m.busy || m.demo || !m.cat.photoLibrary {
                Divider()
                footer.frame(minHeight:58)
            }
        }.padding(.horizontal,26).background(Color.plane)
            .onAppear { m.refreshDisks() }
            .onChange(of:m.cat.current.id) { _,_ in details = nil; managingBackup = nil; compactHot = false }
            .onChange(of:m.cat.current.revision) { _,_ in
                if let selection = details, let group = m.cat.group(selection.group),
                   !m.all.contains(where:{ BackupGap($0,in:group,year:m.current) == selection.gap }) {
                    details = nil
                }
            }
            .alert("移除这个备份位置？",isPresented:Binding(get:{ disabling != nil },set:{ if !$0 { disabling = nil } }),presenting:disabling) { source in
                Button("取消",role:.cancel) {}
                Button("移除",role:.destructive) { m.perform { try m.withdrawDirectory(source.id) } }
            } message:{ source in
                let count = m.disappearingAfterWithdrawal(source.id).count
                Text("在册将停止核对「"+source.name+"」。"+(count > 0 ? "仅在此处的 \(count) 项将不再显示在图库中。" : "")+"原文件保留在原处。")
            }
            .sheet(item:$editor) { item in
                switch item {
                case .backup(let id): BackupSetup(m:m,joining:id)
                case .group(let g): GroupEditor(m:m,draft:g)
                case .medium(let s): MediumEditor(m:m,draft:s)
                case .manual(let s): ManualSyncPanel(m:m,source:s)
                case .audit(let s): DirectoryAuditPanel(m:m,source:s)
                case .inventory(let s): InventoryEditor(m:m,source:s)
                case .health: StorageInsightView(m:m)
                case .year(let year): YearReviewDetails(m:m,detailYear:year)
                }
            }
    }

    private var healthButton:some View {
        Button { editor = .health } label:{
            let issues = m.auditReport?.issues.count ?? 0
            Label(issues > 0 ? "存储检查 · \(issues)" : "存储检查",systemImage:"checkmark.shield")
                .foregroundStyle(issues > 0 ? Color.warn : Color.accentInk)
        }.buttonStyle(ActionStyle()).help("查看副本、残留文件和原件校验结果")
    }

    @ViewBuilder private var legacyPage:some View {
            HStack(spacing:12) {
                Text("存储管理").font(.system(size:24,weight:.bold))
                if m.cat.isMainLibrary { healthButton }
                if m.cat.hasBackupTarget {
                    Label("按需访问",systemImage:"moon.zzz").font(.callout).foregroundStyle(Color.accentInk)
                        .padding(.vertical,5).padding(.horizontal,9).background(Color.accentInk.opacity(0.10),in:Capsule())
                        .help("浏览和统计仅读取 Mac 本地记录，不会自动探测 NAS。")
                }
                Spacer()
                if !m.demo && (!m.existingLocations.isEmpty || m.undoDirectory != nil) {
                    Button("已有位置") { m.proposed = nil; m.panel = .folder }.buttonStyle(ActionStyle())
                        .help("查看已登记的目录，核对硬盘或调整归属")
                }
                if !m.cat.photoLibrary {
                    Button("新建存储组") { editor = .group(StorageGroup()) }.buttonStyle(ActionStyle())
                }
                if !m.cat.photoLibrary {
                    Button { addLocation(m.cat.firstGroup) } label:{ Label("添加文件位置",systemImage:"plus") }
                        .buttonStyle(ActionStyle(primary:true))
                }
            }.disabled(m.busy).padding(.top,35)
            ScrollView {
                HStack(spacing:16) {
                    if localOnly, let settings = m.cat.hotSettings {
                        Text(hotSummary(settings)).monospacedDigit()
                    } else { Text(summary).monospacedDigit() }
                    Spacer()
                    if canViewSpace {
                        Button { showingSpace.toggle() } label:{
                            Label(showingSpace ? "收起空间" : "查看空间",systemImage:"internaldrive")
                        }.foregroundStyle(Color.accentInk)
                    }
                    if !localOnly {
                        Button {
                            m.expandedGroups = allOpen ? [] : Set(m.cat.groups.map(\.id))
                        } label:{
                            Label(allOpen ? "全部收起" : "全部展开",systemImage:allOpen ? "chevron.up" : "chevron.down")
                        }
                    }
                }.font(.system(size:13)).foregroundStyle(Color.muted).padding(.top,22).padding(.bottom,14)
                if showingSpace && canViewSpace {
                    SpaceReview(m:m,showDetail:{ editor = .year($0) })
                        .padding(.bottom,18)
                }
                VStack(alignment:.leading,spacing:0) {
                    if !localOnly {
                        HStack(spacing:16) {
                            Text("存储组与位置").padding(.leading,25).frame(maxWidth:.infinity,alignment:.leading)
                            Text(showsCoverage ? "备份范围" : "存储范围").frame(maxWidth:.infinity,alignment:.leading)
                            if showsCoverage {
                                Text(m.cat.photoLibrary ? "上次校验覆盖率" : "上次清单").frame(width:122,alignment:.leading)
                            }
                            if !m.cat.localStorageOnly { Text(showsCoverage ? "状态" : "位置").frame(width:108) }
                            Text("规则").frame(width:58)
                        }.font(.system(size:12,weight:.medium)).foregroundStyle(Color.muted)
                            .padding(.horizontal,18).frame(height:41).background(Color.surface.opacity(0.55))
                    }
                    ForEach(m.cat.groups) { group in
                        if !localOnly { Divider() }
                        groupRow(group)
                    }
                }.background(Color.shelf).clipShape(RoundedRectangle(cornerRadius:14))
                    .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.edge) }
                if !m.cat.photoLibrary {
                    Text("文件库仅按位置盘点文件名和大小，备份范围为规划，不计算已验证覆盖率。")
                        .font(.callout).foregroundStyle(Color.muted).frame(maxWidth:.infinity,alignment:.leading).padding(.top,9)
                }
            }.padding(.bottom,12)
    }

    private func devicePage(_ local:StorageGroup,settings:HotSettings) -> some View {
        let devices = StorageDeviceSection.sections(in:m.cat,disks:m.disks,group:local.id)
        let folders = m.cat.sources.filter { $0.groupID == local.id && !$0.isManagedOriginals && !$0.isApplePhotos }
        let backups = m.cat.visibleBackups
        let backupIDs = Set(backups.map(\.id))
        let others = m.cat.groups.filter { group in
            group.id != local.id && !backupIDs.contains(group.id) && m.cat.sources.contains { $0.groupID == group.id }
        }
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                Text("存储管理").font(.system(size:25,weight:.bold))
                Spacer()
                healthButton
                if !m.existingLocations.isEmpty || m.undoDirectory != nil {
                    Button("已有位置") { m.proposed = nil; m.panel = .folder }
                        .foregroundStyle(Color.muted).help("查看路径或恢复上次移除的位置")
                }
                Button { m.settingsPage = .storage } label:{
                    Label("存储设置",systemImage:"slider.horizontal.3")
                }.buttonStyle(ActionStyle()).help("添加移动硬盘、调整 Mac 预留空间和原件保留范围")
            }.padding(.top,29).padding(.bottom,20)
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    hotHeading(local)
                    if let details, details.group == local.id {
                        OriginalGaps(m:m,group:local,gap:details.gap)
                    }
                    if !compactHot {
                        ForEach(devices) { device in
                            DeviceStorageCard(m:m,device:device,settings:settings)
                        }
                        ForEach(folders) { source in location(source) }
                    }
                    backupsSection(backups)
                    if !others.isEmpty {
                        Text("其他已接入位置").font(.headline).foregroundStyle(Color.muted).padding(.top,8)
                        ForEach(others) { group in
                            groupRow(group)
                        }
                    }
                }.padding(.bottom,22).padding(.trailing,2)
            }
        }.disabled(m.busy || m.importWorking)
    }

    private func scopeTag(_ group:StorageGroup) -> some View {
        Text(group.rangeLabel).font(.system(size:12,weight:.medium)).foregroundStyle(Color.muted)
            .lineLimit(1).padding(.horizontal,8).padding(.vertical,3).background(Color.surface,in:Capsule())
            .help(group.summary(m.current))
    }

    private func hotHeading(_ group:StorageGroup) -> some View {
        let coverage = GroupCoverage(group,assets:m.all,year:m.current)
        return HStack(spacing:12) {
            Button {
                withAnimation(.easeInOut(duration:0.16)) { compactHot.toggle() }
            } label:{
                HStack(spacing:9) {
                    Text("原件").font(.system(size:17,weight:.semibold))
                    scopeTag(group)
                    Image(systemName:compactHot ? "chevron.right" : "chevron.down").font(.caption).foregroundStyle(Color.muted)
                }.contentShape(Rectangle())
            }.accessibilityLabel(compactHot ? "展开原件位置" : "收起原件位置")
            Spacer()
            if coverage.missing > 0 {
                let issue = coverage.absent == coverage.missing ? "项缺少本地原件" : "项原件不完整"
                originalButton(group,.missing,"\(coverage.missing) "+issue)
            }
            if coverage.unknown > 0 && m.cat.hasBackupTarget { originalButton(group,.unknown,"\(coverage.unknown) 项原件待核对") }
            if coverage.listed > 0 { originalButton(group,.listed,"\(coverage.listed) 项仅有清单") }
        }.frame(height:28)
    }

    private func originalButton(_ group:StorageGroup,_ gap:BackupGap,_ title:String) -> some View {
        let open = details?.group == group.id && details?.gap == gap
        return Button {
            details = open ? nil : (group.id,gap)
        } label:{
            HStack(spacing:5) {
                Text(title)
                Image(systemName:open ? "chevron.up" : "chevron.down").font(.caption)
            }.contentShape(Rectangle())
        }.foregroundStyle(gap == .missing ? Color.warn : Color.infoInk)
            .help("查看具体文件、现有副本和处理建议")
    }

    @ViewBuilder private func backupsSection(_ groups:[StorageGroup]) -> some View {
        HStack {
            Text("备份").font(.system(size:17,weight:.semibold))
            Spacer()
            if !groups.isEmpty {
                Button { editor = .backup(nil) } label:{
                    Label("添加备份",systemImage:"plus").foregroundStyle(Color.accentInk)
                }
            }
        }.frame(height:28).padding(.top,8)
        if groups.isEmpty {
            Button { editor = .backup(nil) } label:{
                HStack(spacing:14) {
                    Image(systemName:"externaldrive.badge.plus").font(.system(size:22)).foregroundStyle(Color.muted)
                    Text("已有 NAS 或网盘备份？添加后可检查还缺哪些文件。")
                        .font(.system(size:13)).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Label("添加备份",systemImage:"plus").foregroundStyle(Color.accentInk)
                        .fixedSize().padding(.horizontal,12).frame(height:30)
                        .background(Color.accentInk.opacity(0.09),in:RoundedRectangle(cornerRadius:8))
                }.padding(.horizontal,20).frame(maxWidth:.infinity,minHeight:72)
                    .background(Color.shelf,in:RoundedRectangle(cornerRadius:15))
                    .overlay { RoundedRectangle(cornerRadius:15).strokeBorder(Color.edge).allowsHitTesting(false) }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("添加备份")
        } else {
            ForEach(groups) { group in backupRow(group) }
        }
    }

    private func backupRow(_ group:StorageGroup) -> some View {
        let sources = m.cat.sources.filter { $0.groupID == group.id }
        let coverage = GroupCoverage(group,assets:m.all,year:m.current)
        let checked = sources.contains { $0.lastCheck != nil || $0.latestManual != nil }
        let open = managingBackup == group.id
        let title = sources.map(\.name).joined(separator:" + ")
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:14) {
                Image(systemName:sources.count == 1 ? sources[0].symbol : "square.stack")
                    .font(.system(size:20,weight:.medium)).foregroundStyle(Color.diskBlue)
                    .frame(width:42,height:42).background(Color.diskBlue.opacity(0.10),in:RoundedRectangle(cornerRadius:11))
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:9) {
                        Text(title).font(.system(size:15,weight:.semibold)).lineLimit(1).truncationMode(.middle).help(title)
                        scopeTag(group).fixedSize()
                    }
                    Text(backupSubtitle(sources,coverage:coverage,checked:checked))
                        .font(.system(size:12)).foregroundStyle(Color.muted)
                        .lineLimit(1).truncationMode(.middle).help(sources.map(\.path).joined(separator:"\n"))
                }.frame(maxWidth:.infinity,alignment:.leading)
                if checked && group.scope != .optional && coverage.total > 0 {
                    if coverage.complete == coverage.total {
                        Label("已全部校验",systemImage:"checkmark.circle").foregroundStyle(Color.accentInk)
                    } else {
                        if coverage.missing > 0 { gapButton(group,.missing,coverage.missing,"待备份") }
                        if coverage.unknown > 0 { gapButton(group,.unknown,coverage.unknown,"待核对") }
                        if coverage.listed > 0 { gapButton(group,.listed,coverage.listed,"清单匹配") }
                    }
                }
                if !checked, sources.count == 1, let source = sources.first {
                    Button("检查备份") { editor = .inventory(source) }.buttonStyle(ActionStyle())
                } else if checked {
                    recheckButton(sources)
                } else {
                    Menu("检查备份") {
                        ForEach(sources) { source in
                            Button(source.name) { editor = .inventory(source) }
                        }
                    }.menuStyle(.borderlessButton).fixedSize()
                }
                Button {
                    managingBackup = open ? nil : group.id
                } label:{
                    HStack(spacing:5) {
                        Text(open ? "收起" : "管理")
                        Image(systemName:open ? "chevron.up" : "chevron.down").font(.caption)
                    }.foregroundStyle(Color.accentInk).contentShape(Rectangle())
                }.accessibilityLabel((open ? "收起" : "管理")+title)
            }.frame(minHeight:82).padding(.horizontal,20)
            if let details, details.group == group.id {
                BackupDetails(group:group,gap:details.gap,assets:m.all,year:m.current,shared:sources.count > 1)
            }
            if open { backupControls(group,sources:sources) }
        }.background(Color.shelf,in:RoundedRectangle(cornerRadius:15))
            .clipShape(RoundedRectangle(cornerRadius:15))
            .overlay { RoundedRectangle(cornerRadius:15).strokeBorder(Color.edge).allowsHitTesting(false) }
    }

    private func backupSubtitle(_ sources:[Source],coverage:GroupCoverage,checked:Bool) -> String {
        if sources.count > 1 {
            let summary = "\(sources.count) 个位置合存一份"
            return checked ? summary+" · 已校验 \(coverage.complete) / \(coverage.total) 项" : summary+" · 尚未检查"
        }
        guard let source = sources.first else { return "" }
        let status = lastCheck(source)
        return checked && coverage.total > 0 ? "已校验 \(coverage.complete) / \(coverage.total) 项 · "+status : status
    }

    private func lastCheck(_ source:Source) -> String {
        if let year = source.latestManual, let run = source.annualChecks?[year],
           (run.observed ?? run.started) > (source.lastCheck ?? .distantPast) {
            return (year == 0 ? ArchiveRule.undated : "\(year) 年")+" · 已记录年度清单"
        }
        guard let date = source.lastCheck else { return "尚未检查" }
        let method = source.inventory.map { $0.origin+" · " } ?? ""
        return method+date.formatted(date:.numeric,time:.shortened)
    }

    private func backupControls(_ group:StorageGroup,sources:[Source]) -> some View {
        VStack(alignment:.leading,spacing:0) {
            Divider()
            HStack(spacing:16) {
                Text(sources.count > 1 ? "每项在任一位置完整保存即可，重复项只算一次。" : "备份范围").foregroundStyle(Color.muted)
                Spacer()
                Button("调整范围") { editor = .group(group) }
                if m.cat.shareableBackups.contains(where:{ $0.id == group.id }) {
                    Button("添加位置分担这份备份") { editor = .backup(group.id) }
                }
            }.frame(minHeight:42)
            ForEach(sources) { source in
                Divider()
                HStack(spacing:15) {
                    VStack(alignment:.leading,spacing:3) {
                        Text(source.name).fontWeight(.medium).foregroundStyle(Color.ink)
                        Text(source.path.isEmpty ? lastCheck(source) : source.path)
                            .font(.caption).foregroundStyle(Color.muted)
                    }.lineLimit(1).truncationMode(.middle).help(source.path)
                    Spacer()
                    if sources.count == 1 {
                        Button("按年检查") { editor = .manual(source) }
                    }
                    Button(sources.count == 1 ? "选择校验方式" : "检查此位置") { editor = .inventory(source) }
                    if source.medium != .phone && source.lastCheck != nil {
                        Button("检查目录") { editor = .audit(source) }
                    }
                    Button("编辑位置") { editor = .medium(source) }
                    Button("移除") { disabling = source }.foregroundStyle(Color.muted)
                }.frame(minHeight:56)
            }
        }.foregroundStyle(Color.accentInk).padding(.horizontal,20).background(Color.plane.opacity(0.5))
    }

    private func hotSummary(_ settings:HotSettings) -> String {
        let reserve = settings.reserveBytes == 0 ? "不额外预留空间" : "预留 "+sizeText(settings.reserveBytes)
        return "Mac 优先保留最近 \(settings.recentMonths) 个月的原件  ·  "+reserve
    }

    private var summary:String {
        let unbound = m.demo ? 0 : m.cat.sources.filter { $0.path.isEmpty && $0.inventory == nil }.count
        let offline = m.demo ? m.cat.sources.filter { !$0.connected }.count : 0
        if m.cat.sources.isEmpty { return m.cat.current.name+" · 接入备份后可按需盘点。" }
        var parts = [m.cat.current.name,"\(m.cat.groups.count) 个存储组","\(m.cat.sources.count) 个位置"]
        if offline > 0 { parts.append("\(offline) 个离线") }
        if unbound > 0 { parts.append("\(unbound) 个未绑定") }
        return parts.joined(separator:"   ·   ")
    }

    private var footer:some View {
        HStack(spacing:9) {
            if m.busy {
                ProgressView().controlSize(.small)
                Text(m.progress)
                Spacer()
                Button("取消扫描") { m.job?.cancel() }.foregroundStyle(Color.accentInk)
            } else if m.demo {
                Image(systemName:"info.circle")
                Text(m.cat.photoLibrary ? "「重新校验」只核对演示数据，不会连接实际设备。" : "在个人库中选择文件库，接入目录后即可手动盘点。")
                Spacer()
                Button("配置个人库") { m.perform { try m.openLibrary(false); m.managing = true } }
                    .foregroundStyle(Color.accentInk)
            } else {
                Image(systemName:"lock")
                if m.cat.photoLibrary {
                    Text(m.cat.hasBackupTarget ?
                         "手动补传后点「重新校验」。离线保留上次结果，清单匹配不计入完整校验。" :
                         "点「添加备份」选择目录或登记网盘。")
                    Spacer()
                } else {
                    Text("文件库只记录相对路径和大小。浏览时不访问远程目录。")
                    Spacer()
                    Button("资产库与介质") { m.organizing = true; m.managing = false }.foregroundStyle(Color.accentInk)
                }
            }
        }.font(.callout).foregroundStyle(Color.muted)
    }

    private func addLocation(_ group:StorageGroup) {
        guard canAddLocation(group) else { return }
        let name = group.medium == .cloud && !m.cat.sources.contains(where:{ $0.groupID == group.id }) ? group.name : ""
        editor = .medium(Source(name:name,groupID:group.id,connected:m.demo,medium:group.medium))
    }

    private func canAddLocation(_ group:StorageGroup) -> Bool {
        !m.cat.photoLibrary
    }

    private func groupRow(_ g:StorageGroup) -> some View {
        let media = m.cat.sources.filter { $0.groupID == g.id }
        let coverage = showsCoverage ? GroupCoverage(g,assets:m.all,year:m.current) : nil
        let targets = media.filter { $0.remote && !$0.isManagedOriginals && m.cat.photoLibrary }
        let expanded = m.expandedGroups.contains(g.id)
        let grouped = !m.demo && media.contains { $0.isApplePhotos || $0.isManagedOriginals }
        let policyLabel = m.cat.photoLibrary ? g.summary(m.current) : (g.scope == .all ? "全部文件" : "仅记录")
        let names = media.map { s in
            let state = s.accessLabel(demo:m.demo)
            if media.count == 1 && s.name == g.name { return "1 个位置 · "+state }
            if !m.demo { return s.path.isEmpty ? s.name+"（"+state+"）" : s.name }
            return s.connected ? s.name : s.name+"（"+state+"）"
        }.joined(separator:"、")
        return VStack(spacing:0) {
            HStack(spacing:16) {
                Button {
                    if expanded { m.expandedGroups.remove(g.id) }
                    else { m.expandedGroups.insert(g.id) }
                } label:{
                    HStack(spacing:16) {
                        HStack(spacing:12) {
                            Image(systemName:expanded ? "chevron.down" : "chevron.right")
                                .font(.system(size:11,weight:.semibold)).foregroundStyle(Color.muted).frame(width:13)
                            Image(systemName:g.medium.icon).font(.system(size:18)).foregroundStyle(g.tier.tint)
                                .frame(width:38,height:38).background(g.tier.tint.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
                            VStack(alignment:.leading,spacing:6) {
                                Text(g.name).font(.system(size:15,weight:.semibold)).help(g.name)
                                if grouped {
                                    Text(deviceSummary(media)).font(.callout).foregroundStyle(Color.muted).help(names)
                                } else if !media.isEmpty {
                                    Text(names).lineLimit(2).font(.callout).foregroundStyle(Color.muted).help(names)
                                } else {
                                    Text(g.medium.rawValue).font(.callout).foregroundStyle(Color.muted)
                                }
                            }.lineLimit(1)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        VStack(alignment:.leading,spacing:6) {
                            Text(policyLabel).lineLimit(2).help(policyLabel)
                            if !grouped { Text(g.tier.rawValue).font(.callout).foregroundStyle(Color.muted) }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        if let coverage {
                            coverageBar(g,coverage).frame(width:122,alignment:.leading)
                        }
                    }.frame(minHeight:localOnly ? 76 : 88).contentShape(Rectangle())
                }.accessibilityLabel((expanded ? "收起 " : "展开 ")+g.name+"，"+names+"，"+policyLabel)
                if media.isEmpty && !m.demo && canAddLocation(g) {
                    Button(m.cat.photoLibrary ? "接入备份" : "接入文件位置") { addLocation(g) }
                        .foregroundStyle(Color.accentInk).frame(width:108)
                } else if !m.demo && media.count == 1, let first = media.first,
                          !first.isManagedOriginals && first.lastCheck == nil && first.latestManual == nil && (!m.cat.photoLibrary || first.remote) {
                    Button("盘点") { editor = .inventory(first) }.frame(width:108).foregroundStyle(Color.accentInk)
                } else if let coverage {
                    VStack(spacing:5) {
                        actions(coverage,in:g,backup:!targets.isEmpty,expanded:expanded)
                        if !expanded && !targets.isEmpty { recheckButton(targets) }
                    }.frame(width:108)
                } else if !m.cat.localStorageOnly {
                    Text("\(media.count) 个位置").frame(width:108).foregroundStyle(Color.muted)
                }
                if media.contains(where:\.isManagedOriginals) {
                    Button(localOnly ? "存储设置" : "设置") { m.settingsPage = .storage }
                        .frame(width:localOnly ? 92 : 58).foregroundStyle(Color.muted)
                        .accessibilityLabel("存储设置").help(m.cat.hotSettings.map(hotSummary) ?? "存储设置")
                } else {
                    Button("编辑") { editor = .group(g) }.foregroundStyle(Color.muted)
                        .frame(width:58).help("编辑"+g.name+"的规则").accessibilityLabel("编辑规则 "+g.name)
                }
            }.padding(.horizontal,18)
                .background(hovered == g.id ? Color.surface : .clear)
                .onHover { inside in hovered = inside ? g.id : nil }
            if let details, details.group == g.id, !targets.isEmpty {
                BackupDetails(group:g,gap:details.gap,assets:m.all,year:m.current)
            }
            if expanded {
                VStack(spacing:0) {
                    if grouped {
                        deviceLocations(media)
                    } else {
                        ForEach(media) { s in location(s) }
                    }
                    if (!media.isEmpty || m.demo) && canAddLocation(g) {
                        HStack {
                            Button { addLocation(g) } label:{
                                Label(m.cat.photoLibrary ? "接入备份" : "添加文件位置",systemImage:"plus")
                            }.foregroundStyle(Color.accentInk).accessibilityLabel("接入至 "+g.name)
                            Spacer()
                        }.frame(height:40)
                    }
                }.padding(.leading,45).padding(.trailing,18).padding(.vertical,6)
                    .background(Color.plane)
            }
        }.disabled(m.busy)
    }

    @ViewBuilder private func coverageBar(_ g:StorageGroup,_ count:GroupCoverage) -> some View {
        let media = m.cat.sources.filter { $0.groupID == g.id }
        if !m.cat.photoLibrary {
            let count = media.reduce(0) { $0+($1.inventory?.files.count ?? 0) }
            Text(count > 0 ? "\(count) 个文件" : media.isEmpty ? "未接入" : "未盘点").foregroundStyle(Color.muted)
        } else if !media.isEmpty && media.allSatisfy({ $0.isManagedOriginals && $0.copies.isEmpty }) {
            Text("暂无原件").foregroundStyle(Color.muted)
        } else if g.scope != .optional && !m.demo && media.allSatisfy({ $0.lastCheck == nil && $0.annualChecks?.values.contains(where:{ $0.currentReceipt != nil }) != true }) {
            Text(media.isEmpty ? "未接入" : "未盘点").foregroundStyle(Color.muted)
        } else if count.total == 0 {
            Text(g.scope == .optional ? "不检查缺失" : "暂无适用素材").foregroundStyle(Color.muted).font(.callout)
        } else if let percent = count.verifiedPercent {
            VStack(alignment:.leading,spacing:8) {
                Text("\(percent)%  ·  \(count.complete)/\(count.total)").monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                GeometryReader { geo in
                    Capsule().fill(Color.edge).overlay(alignment:.leading) {
                        Capsule().fill(Color.accentInk).frame(width:geo.size.width*CGFloat(count.complete)/CGFloat(count.total))
                    }
                }.frame(height:5)
                if !m.demo, let date = media.compactMap(\.lastCheck).min() {
                    Text((media.count > 1 ? "最早 " : "")+date.formatted(date:.numeric,time:.omitted))
                        .font(.caption).foregroundStyle(Color.muted)
                }
            }
        } else {
            VStack(alignment:.leading,spacing:5) {
                Text("未核实").foregroundStyle(Color.muted)
                if media.contains(where:{ $0.inventory != nil || $0.annualChecks?.values.contains(where:{ $0.currentReceipt != nil }) == true }) {
                    Text("清单匹配 \(count.listed*100/count.total)%").font(.caption).foregroundStyle(Color.infoInk)
                }
            }
        }
    }

    // Coverage belongs to the whole group. Show secondary evidence only when expanded.
    @ViewBuilder private func actions(_ count:GroupCoverage,in group:StorageGroup,backup:Bool,expanded:Bool) -> some View {
        VStack(spacing:7) {
            if count.missing > 0 {
                gapButton(group,.missing,count.missing,backup ? "待备份" : "待补齐")
            }
            if count.unknown > 0 && (expanded || count.missing == 0) {
                gapButton(group,.unknown,count.unknown,"未核实")
            }
            if count.listed > 0 && (expanded || count.missing + count.unknown == 0) {
                gapButton(group,.listed,count.listed,"清单匹配")
            }
            if count.complete == count.total {
                if count.total == 0 { Text("—").foregroundStyle(Color.muted) }
                else { Label("完整",systemImage:"checkmark.circle").foregroundStyle(Color.accentInk) }
            }
        }
    }

    @ViewBuilder private func recheckButton(_ targets:[Source]) -> some View {
        if let first = targets.first, targets.count == 1 {
            Button("重新校验") { recheck(first) }
                .foregroundStyle(Color.accentInk)
                .help(recheckHint(first)).accessibilityLabel("重新校验 "+first.name)
                .disabled(m.importWorking)
        } else if !targets.isEmpty {
            Menu("重新校验") {
                ForEach(targets) { source in
                    Button(source.name) { recheck(source) }.help(recheckHint(source))
                }
            }.menuStyle(.borderlessButton).fixedSize().disabled(m.importWorking)
        }
    }

    private func recheckHint(_ source:Source) -> String {
        switch source.recheckMode(in:m.cat) {
        case .example: return "仅核对演示数据"
        case .contents: return "重新读取这个位置的原件并校验内容，可能唤醒硬盘"
        case .directory: return "重新读取目录清单，可能唤醒硬盘。不会读取原片内容"
        case .chooseEvidence: return "选择新的清单或可访问的目录"
        }
    }

    private func recheck(_ source:Source) {
        m.recheck(source) { editor = .inventory($0) }
    }

    private func gapButton(_ group:StorageGroup,_ gap:BackupGap,_ count:Int,_ title:String) -> some View {
        let label = "\(title) \(count) 项"
        let backup = m.cat.photoLibrary && m.cat.sources.contains { $0.groupID == group.id && $0.remote && !$0.isManagedOriginals }
        let open = details?.group == group.id && details?.gap == gap
        return Button {
            if backup {
                details = open ? nil : (group.id,gap)
            } else {
                m.go(.needs)
                m.groupFilter = (group.id,gap)
            }
        } label:{
            HStack(spacing:5) {
                Text(label).monospacedDigit()
                Image(systemName:open ? "chevron.down" : "chevron.right").font(.caption2)
            }.lineLimit(1).minimumScaleFactor(0.8).frame(minHeight:22).contentShape(Rectangle())
        }.foregroundStyle(gap == .missing ? Color.warn : gap == .listed ? Color.infoInk : Coverage.unknown.color)
            .accessibilityLabel(m.cat.storageTitle(group)+"，"+label)
            .help(m.cat.storageTitle(group)+" · "+label+"。查看上次记录，不访问设备。")
    }

    private func deviceKey(_ source:Source) -> String {
        guard let root = MountedDisk.root(of:source.path) else { return "Mac" }
        return m.cat.diskID(source) ?? root
    }

    private func deviceSummary(_ media:[Source]) -> String {
        let devices = Set(media.map(deviceKey)).count
        let libraries = media.filter(\.isApplePhotos).count
        return "\(devices) 台设备" + (libraries > 0 ? " · \(libraries) 个 Apple 照片图库" : "")
    }

    private func deviceLocations(_ media:[Source]) -> some View {
        let groups = Dictionary(grouping:media,by:deviceKey)
        let keys = groups.keys.sorted { a,b in a != b && (a == "Mac" || (b != "Mac" && a < b)) }
        return ForEach(keys,id:\.self) { key in
            if let rows = groups[key], let first = rows.first {
                let title = m.disks.first { $0.uuid == key }?.name ?? first.photoDeviceName
                if key != keys.first { Divider().padding(.vertical,5) }
                Label(title,systemImage:key == "Mac" ? MacModel.current.symbol : "externaldrive")
                    .font(.system(size:13,weight:.semibold))
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,8)
                ForEach(rows.sorted { $0.isManagedOriginals && !$1.isManagedOriginals }) { source in
                    if source.isManagedOriginals || source.isApplePhotos {
                        LocalLocationRow(m:m,source:source).padding(.leading,26)
                    } else { location(source).padding(.leading,20) }
                }
            }
        }
    }

    private func location(_ s:Source) -> some View {
        let bound = m.demo || !s.path.isEmpty
        return HStack(spacing:12) {
            Image(systemName:s.symbol).font(.system(size:15)).frame(width:28).foregroundStyle(Color.muted)
            Group {
                VStack(alignment:.leading,spacing:4) {
                    HStack {
                        Text(s.name).fontWeight(.medium)
                        if let device = m.cat.device(s.deviceID), device.name != s.name {
                            Text(device.name).font(.caption).foregroundStyle(Color.accentInk)
                                .padding(.horizontal,7).padding(.vertical,2).background(Color.accentInk.opacity(0.08),in:Capsule())
                        }
                    }
                    if s.isManagedOriginals {
                        Text(s.medium == .mac ? "管理中心" : "托管原件").font(.caption).foregroundStyle(Color.muted)
                    } else if let year = s.latestManual, let run = s.annualChecks?[year], (run.observed ?? run.started) > (s.lastCheck ?? .distantPast) {
                        let period = year == 0 ? ArchiveRule.undated : "\(year) 年"
                        let status = run.currentReceipt != nil ? "已记录清单" : "待校验"
                        Text("年度校验 · \(period) · \(status)")
                            .font(.caption).foregroundStyle(Color.muted)
                    } else if !m.demo, let date = s.lastCheck {
                        Text((s.inventory?.origin ?? "完整校验")+" · "+date.formatted(date:.numeric,time:.shortened))
                            .font(.caption).foregroundStyle(Color.muted).help(s.path)
                    } else if !m.demo && bound {
                        Text(s.path).font(.caption).foregroundStyle(Color.muted).truncationMode(.middle).help(s.path)
                    }
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }
            Text(s.lastCheck == nil && s.latestManual != nil ? "按年核对" : s.inventory.map { "\($0.files.count) 个文件" } ?? (s.copies.isEmpty && !s.isManagedOriginals ? "未盘点" : "\(s.catalogView.copies.count) 项"))
                .monospacedDigit().foregroundStyle(Color.muted)
            HStack(spacing:6) {
                if m.demo { Circle().fill(s.connected ? Color.accentInk : Color.muted).frame(width:6,height:6) }
                Text(m.cat.diskMatch(s,in:m.disks)?.label ?? s.accessLabel(demo:m.demo)).foregroundStyle(Color.muted)
            }.frame(width:82)
            if m.demo {
                Button(s.connected ? "模拟断开" : "模拟接入") {
                    var value = m.cat
                    if let i = value.sources.firstIndex(where:{ $0.id == s.id }) {
                        value.sources[i].connected.toggle()
                        m.perform { try m.commit(value) }
                    }
                }.foregroundStyle(Color.accentInk)
            }
            if m.cat.photoLibrary && !s.isManagedOriginals && s.medium != .phone && s.lastCheck != nil {
                Button("目录检查") { editor = .audit(s) }.help("用上次盘点或扫描检查项目和年度目录")
            }
            if s.remote && !s.isManagedOriginals && m.cat.photoLibrary {
                if s.latestManual != nil {
                    Button("年度记录") { editor = .manual(s) }
                }
                if !m.demo && s.lastCheck == nil && s.latestManual == nil {
                    Button("盘点") { editor = .inventory(s) }.foregroundStyle(Color.accentInk)
                } else {
                    recheckButton([s])
                    if !m.demo && [.contents,.directory].contains(s.recheckMode(in:m.cat)) {
                        Button { editor = .inventory(s) } label:{ Image(systemName:"ellipsis.circle") }
                            .help("更改校验方式").accessibilityLabel("更改校验方式")
                    }
                }
            } else if !m.demo && !s.isManagedOriginals {
                if !m.cat.photoLibrary || s.inventory != nil {
                    Button("盘点") { editor = .inventory(s) }.foregroundStyle(Color.accentInk)
                } else if bound {
                    Button("重新核对") { m.scan(s) }.foregroundStyle(Color.accentInk)
                }
            }
            if s.isManagedOriginals {
                Button("查看") { m.go(.all,source:s.id) }.foregroundStyle(Color.accentInk).frame(width:58)
            } else {
                Button("编辑") { editor = .medium(s) }
                    .frame(width:58).foregroundStyle(bound ? Color.muted : Color.accentInk).accessibilityLabel("编辑位置 "+s.name)
            }
        }.frame(minHeight:52)
    }
}

struct GroupEditor: View {
    @ObservedObject var m:Model
    @State var draft:StorageGroup
    @Environment(\.dismiss) var dismiss
    @State private var failure = ""
    var existing:Bool { m.cat.group(draft.id) != nil }
    @State private var advanced = false
    private var allowedMedia:[Medium] {
        guard m.cat.photoLibrary else { return Medium.allCases.filter { $0 != .phone } }
        if let current = m.cat.group(draft.id), !current.medium.isBackupLocation { return [current.medium] }
        return Medium.allCases.filter(\.isBackupLocation)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            let fixedLayer = m.cat.photoLibrary && draft.medium.isBackupLocation
            Text(fixedLayer ? "调整备份范围" : existing ? "编辑存储组" : "新建存储组").font(.title2.bold())
            Grid(alignment:.leading,horizontalSpacing:17,verticalSpacing:14) {
                if !fixedLayer { GridRow { Text("名称"); TextField("存储组名称",text:$draft.name) } }
                BackupScopeRows(group:$draft,files:!m.cat.photoLibrary,layer:fixedLayer,allowTagged:m.cat.group(draft.id)?.scope == .tagged)
            }
            DisclosureGroup("高级选项",isExpanded:$advanced) {
                VStack(alignment:.leading,spacing:12) {
                    if !fixedLayer && allowedMedia.count > 1 {
                        Picker("默认类型",selection:$draft.medium) {
                            ForEach(allowedMedia,id:\.self) { Label($0.rawValue,systemImage:$0.icon).tag($0) }
                        }.onChange(of:draft.medium) { old,medium in
                            guard !existing, m.cat.photoLibrary else { return }
                            let preset = StorageGroup.backup(medium)
                            if draft.name == StorageGroup.backup(old).name { draft.name = preset.name }
                            draft.tier = preset.tier
                            draft.scope = preset.scope
                            draft.requireXMP = preset.requireXMP
                        }
                    }
                    if fixedLayer {
                        Toggle("校验时包含已有的 XMP 文件",isOn:$draft.requireXMP)
                    } else if m.cat.photoLibrary {
                        BackupRuleOptions(group:$draft)
                        Text(explanation).font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                    } else {
                        Picker("用途",selection:$draft.tier) {
                            ForEach(Tier.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                    }
                }.padding(.top,10)
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(Color.warn) }
            HStack {
                if existing {
                    if m.cat.groups.count > 1 && !m.cat.sources.contains(where:{ $0.groupID == draft.id }) {
                        Button("移除空组") { save(remove:true) }
                    }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存规则") { save(remove:false) }.buttonStyle(ActionStyle(primary:true))
            }
        }.padding(24).frame(width:510).background(Color.shelf).tint(.accentInk)
    }
    var explanation:String {
        switch draft.scope {
        case .recent: return "当年计入保留期。更早的副本满足其他组要求后，才会出现在可释放清单。"
        case .phone: return "用于核对手机已自动上传的目录，只检查手机拍摄或进入过手机图库的素材。与归档目录在同一台 NAS 上时，仍只算一台设备。"
        case .tagged: return "保留这个存储组原来的备份范围。"
        case .optional: return "显示副本，但不要求补齐。可用于临时中转目录。"
        case .all: return "每项素材都要在此组有一份完整副本。用途用于区分热数据、冷备和容灾，检查以覆盖范围为准。"
        }
    }
    func save(remove:Bool) {
        var value = m.cat
        guard !value.sources.contains(where:{ $0.groupID == draft.id && $0.isManagedOriginals }),
              remove || allowedMedia.contains(draft.medium) else {
            failure = "请在「存储设置」管理 Mac 和移动硬盘。"; return
        }
        draft.name = draft.name.trimmingCharacters(in:.whitespacesAndNewlines)
        if remove { value.groups.removeAll { $0.id == draft.id } }
        else if let i = value.groups.firstIndex(where:{$0.id == draft.id}) { value.groups[i] = draft }
        else { value.groups.append(draft) }
        do {
            try m.commit(value)
            dismiss()
            m.note("存储规则已更新")
        }
        catch { failure = error.localizedDescription }
    }
}

struct MediumEditor: View {
    @ObservedObject var m:Model
    @State var draft:Source
    @State private var failure = ""
    @State private var confirmRemove = false
    @State private var advanced = false
    @Environment(\.dismiss) var dismiss
    var existing:Source? { m.cat.sources.first { $0.id == draft.id } }
    private var backupOnly:Bool { m.cat.photoLibrary && (existing?.remote ?? true) }
    private var allowedGroups:[StorageGroup] {
        guard m.cat.photoLibrary else { return m.cat.groups }
        if backupOnly { return m.cat.groups.filter { $0.id == draft.groupID } }
        return m.cat.groups.filter { group in
            if group.id == existing?.groupID { return true }
            return group.medium.isBackupLocation == backupOnly &&
                !m.cat.sources.contains(where:{ $0.groupID == group.id && $0.isManagedOriginals })
        }
    }
    private var allowedMedia:[Medium] {
        guard m.cat.photoLibrary else { return Medium.allCases.filter { $0 != .phone } }
        if let existing, !existing.remote { return [existing.medium ?? .folder] }
        return Medium.allCases.filter(\.isBackupLocation)
    }
    private var choices:some View {
        VStack(alignment:.leading,spacing:12) {
            if !backupOnly {
                Picker("所属组",selection:$draft.groupID) {
                    ForEach(allowedGroups) { Text($0.name).tag($0.id) }
                }.onChange(of:draft.groupID) { _, id in
                    if existing == nil { draft.medium = m.cat.group(id)?.medium }
                }
            }
            Picker("位置类型",selection:Binding(get:{draft.medium ?? .folder},set:{draft.medium = $0})) {
                ForEach(allowedMedia,id:\.self) { Label($0.rawValue,systemImage:$0.icon).tag($0) }
            }.disabled(allowedMedia.count == 1)
            if draft.medium != .phone {
                Picker("存储介质",selection:$draft.deviceID) {
                    Text("暂不关联").tag(nil as UUID?)
                    ForEach(m.cat.devices.filter { !backupOnly || $0.medium.isBackupLocation || existing?.deviceID == $0.id }) { device in
                        Text(device.name).tag(Optional(device.id))
                    }
                }
                if m.cat.devices.isEmpty {
                    Text("保存位置后，可在「资产库与介质」登记所在介质。").font(.caption).foregroundStyle(Color.muted)
                }
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(existing == nil ? (backupOnly ? "接入备份" : "添加文件位置") : "编辑位置").font(.title2.bold())
            TextField(backupOnly ? "备份位置名称" : "位置名称",text:$draft.name)
            if backupOnly && !m.demo {
                BackupFolderPicker(path:$draft.path,failure:$failure,cloud:draft.medium == .cloud,locked:existing?.copies.isEmpty == false)
                DisclosureGroup("高级选项",isExpanded:$advanced) { choices.padding(.top,10) }
            } else { choices }
            if m.demo { Toggle("模拟在线",isOn:$draft.connected) }
            else if m.cat.photoLibrary && !backupOnly {
                Text("可在「已有位置」管理原目录的归属和硬盘识别。")
                    .font(.callout).foregroundStyle(Color.muted)
            }
            else if !backupOnly {
                HStack {
                    Text(draft.path.isEmpty ? "未绑定，可先登记" : draft.path)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button("选择目录…") {
                        let picker = NSOpenPanel()
                        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
                        picker.canChooseFiles = false
                        picker.canChooseDirectories = true
                        guard picker.runModal() == .OK, let url = picker.url?.resolvingSymlinksInPath() else { return }
                        failure = ""
                        if draft.path != url.path { draft.diskUUID = nil }
                        draft.path = url.path
                        if draft.diskUUID == nil { draft.captureDisk() }
                        if draft.name.isEmpty { draft.name = url.lastPathComponent }
                    }.disabled(existing?.copies.isEmpty == false)
                }
                if draft.medium == .network { NASConnection(failure:$failure) }
                Text("保存位置后点「盘点」，可读取文件名和大小，或导入 JSON 清单。").font(.callout).foregroundStyle(Color.muted)
            }
            Divider()
            if !failure.isEmpty { Text(failure).foregroundStyle(Color.warn) }
            HStack {
                if existing != nil { Button("移除位置") { confirmRemove = true } }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存位置") { save(false) }.buttonStyle(ActionStyle(primary:true))
            }
        }.padding(24).frame(width:510).background(Color.shelf).tint(.accentInk)
        .alert("移除该位置的索引？",isPresented:$confirmRemove) {
            Button("取消",role:.cancel) {}
            Button("移除",role:.destructive) { save(true) }
        } message:{ Text("仅此处存在的素材将从当前列表消失，原文件保留。") }
    }
    func save(_ remove:Bool) {
        do {
            var value = m.cat
            guard !draft.isManagedOriginals, existing?.isManagedOriginals != true,
                  remove || (allowedMedia.contains(draft.medium ?? .folder) &&
                    allowedGroups.contains(where:{ $0.id == draft.groupID }) &&
                    (!value.photoLibrary || backupOnly || existing?.path == draft.path)) else {
                failure = "位置已变化，请返回存储管理核对。"; return
            }
            draft.name = draft.name.trimmingCharacters(in:.whitespacesAndNewlines)
            if draft.medium == .phone { draft.deviceID = nil }
            if remove {
                try m.withdrawDirectory(draft.id)
            } else {
                if !m.demo {
                    if draft.remote { draft.diskUUID = nil }
                    if !draft.path.isEmpty { try m.validateDirectory(draft) }
                    if let existing, existing.path != draft.path { draft.inventory = nil; draft.annualChecks = nil }
                    if existing?.path != draft.path { draft.connected = false; draft.listingOnly = nil }
                }
                if let i = value.sources.firstIndex(where:{$0.id == draft.id}) { value.sources[i] = draft }
                else { value.sources.append(draft) }
                try m.commit(value)
                m.expandedGroups.insert(draft.groupID)
            }
            dismiss()
            m.note(remove ? "已移除位置索引，原件保留" : "位置已保存")
        } catch { failure = error.localizedDescription }
    }
}

struct InventoryEditor:View {
    @ObservedObject var m:Model
    let source:Source
    @Environment(\.dismiss) private var dismiss
    @State private var useAli:Bool
    @State private var relativeToLibrary = false
    @State private var showJSON = false
    @State private var showInstructions = false
    private let setup:Bool

    init(m:Model,source:Source,direct:Bool? = nil) {
        self.m = m
        self.source = source
        setup = direct != nil
        _useAli = State(initialValue:direct ?? (source.inventory?.aliScope != nil ||
            (source.path.isEmpty && source.inventory == nil && !m.aliAppID.isEmpty)))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text((source.lastCheck == nil && source.latestManual == nil ? "检查备份 · " : "重新校验 · ")+source.name).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            }
            if let date = source.lastCheck {
                Text((source.inventory?.origin ?? "完整校验")+" · "+date.formatted(date:.numeric,time:.shortened))
                    .foregroundStyle(Color.muted).lineLimit(2)
            }
            if !setup && m.cat.photoLibrary && source.medium == .cloud && source.listingOnly != true {
                Picker("方式",selection:$useAli) {
                    Text("阿里云盘直连").tag(true)
                    Text("目录与 JSON 清单").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
            }
            if m.cat.photoLibrary && source.medium == .cloud && source.listingOnly != true && useAli {
                AliPanel(m:m,source:source,start:start)
            } else {
                if !source.path.isEmpty {
                    folderOptions
                    Label("读取目录或校验内容可能会唤醒硬盘。",systemImage:"moon.zzz")
                        .font(.callout).foregroundStyle(Color.muted)
                } else if !setup && source.medium != .cloud && source.listingOnly != true {
                    Text("也可以在「编辑位置」中选择已连接的共享目录。").foregroundStyle(Color.muted)
                }
                if source.path.isEmpty {
                    jsonOptions
                } else if !setup {
                    DisclosureGroup("改用 JSON 清单",isExpanded:$showJSON) { jsonOptions.padding(.top,10) }
                }
            }
            Text(m.cat.photoLibrary ? "清单匹配不代表内容相同，不能据此移除本地原件。" : "文件库清单仅供检索，不能证明文件内容完整。")
                .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            if !source.copies.isEmpty {
                Text("更新清单后，旧的完整校验记录只作历史参考。重新完整校验后再计入已验证覆盖率。")
                    .font(.caption).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(24).frame(width:550).background(Color.shelf).tint(.accentInk)
    }
    private var jsonOptions:some View {
        VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:12) {
                HStack(spacing:14) {
                    Image(systemName:"doc.text.fill").font(.system(size:26)).foregroundStyle(Color.diskGold)
                    VStack(alignment:.leading,spacing:5) {
                        Text("JSON 文件清单").fontWeight(.semibold)
                        Text("使用备份位置最新的完整清单。")
                            .font(.callout).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Button("选择清单") { selectListing() }.buttonStyle(ActionStyle(primary:true))
                }
                if source.path.isEmpty && m.cat.photoLibrary {
                    Divider()
                    HStack {
                        VStack(alignment:.leading,spacing:4) {
                            Text("清单起点")
                            Text("例如 "+(relativeToLibrary ? "" : m.cat.current.name+"/")+"年度/2022/旅行/a.jpg")
                                .font(.callout).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Picker("清单起点",selection:$relativeToLibrary) {
                            Text("备份根目录").tag(false)
                            Text(m.cat.current.name).tag(true)
                        }.labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                            .onAppear { relativeToLibrary = source.inventory?.listingLibrary != nil }
                    }
                }
            }.padding(16).background(Color.plane.opacity(0.72),in:RoundedRectangle(cornerRadius:14))
                .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.edge).allowsHitTesting(false) }
            DisclosureGroup("如何准备清单",isExpanded:$showInstructions) {
                Text("从备份位置导出完整的 JSON 数组，每项包含相对路径 Path 和字节数 Size。可用 rclone lsjson -R --files-only 生成。补传后请重新导出。")
                    .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                    .textSelection(.enabled).padding(.top,6)
            }
        }
    }

    private func selectListing() {
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.allowedContentTypes = [.json]
        panel.message = "请选择「"+source.name+"」最新的完整文件清单，勿使用来源目录或单个年份的清单。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        start(.json(url,relativeToLibrary:relativeToLibrary))
    }

    private var folderOptions:some View {
        VStack(alignment:.leading,spacing:12) {
            Label(source.path,systemImage:"folder").font(.callout).foregroundStyle(Color.muted)
                .lineLimit(2).truncationMode(.middle).help(source.path)
            Divider()
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:4) {
                    Text("快速核对").fontWeight(.medium)
                    Text("只读取文件名和大小。").font(.callout).foregroundStyle(Color.muted)
                }
                Spacer()
                Button("读取目录清单") { start(.folder) }.buttonStyle(ActionStyle(primary:true))
            }
            if m.cat.photoLibrary {
                Divider()
                HStack(spacing:14) {
                    VStack(alignment:.leading,spacing:4) {
                        Text("核对文件内容").fontWeight(.medium)
                        Text("逐个读取文件，可能下载全部素材。").font(.callout).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Button("完整校验") { dismiss(); m.scan(source) }.buttonStyle(ActionStyle())
                }
            }
        }.padding(16).background(Color.plane.opacity(0.72),in:RoundedRectangle(cornerRadius:14))
            .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.edge).allowsHitTesting(false) }
    }

    func start(_ request:InventoryRequest) {
        dismiss()
        m.inventory(source,request:request)
    }
}

// Expand only the selected status. Reading this list uses the saved catalog,
// never thumbnails, Finder, or a network volume.
private struct BackupDetails:View {
    let group:StorageGroup
    let gap:BackupGap
    let assets:[Asset]
    let year:Int
    var shared = false

    var body:some View {
        let items = assets.filter { BackupGap($0,in:group,year:year) == gap }
        if !items.isEmpty {
            VStack(alignment:.leading,spacing:8) {
                Text(explanation).font(.callout).foregroundStyle(Color.muted)
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(items) { asset in
                            let row = asset.backupDetail(in:group,gap:gap)
                            HStack(spacing:14) {
                                Text(asset.day).foregroundStyle(Color.muted).monospacedDigit()
                                Text(row.name).truncationMode(.middle).textSelection(.enabled)
                                    .frame(maxWidth:.infinity,alignment:.leading).help(row.name)
                                Text(row.status).foregroundStyle(gap == .missing ? Color.warn : Color.muted)
                            }.lineLimit(1).font(.callout).frame(height:30).padding(.trailing,12)
                        }
                    }
                }.id(gap).frame(height:CGFloat(min(items.count,5))*30)
            }.padding(.vertical,12).padding(.leading,43).padding(.trailing,18)
                .background(Color.plane)
        }
    }

    private var explanation:String {
        switch gap {
        case .missing: return shared ? "将缺少的文件补到其中一个位置，同一项的照片和配套文件放在一起，再重新校验该位置。" : "按上次校验列出缺少的文件。请手动补传，再点「重新校验」。"
        case .unknown: return "现有记录无法确认这些素材是否完整。请用最新清单或原件重新校验。"
        case .listed: return "清单中的文件名和大小相符，尚未校验文件内容。"
        }
    }
}
