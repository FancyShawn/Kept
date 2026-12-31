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
    case rename(GroupID,LibraryEditToken)
    case health, year(Int)
    var id:String {
        switch self {
        case .backup(let value): return "backup:"+(value?.rawValue ?? "new")
        case .group(let value): return "group:"+value.id.rawValue
        case .rename(let id,_): return "rename:"+id.rawValue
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editor:StorageSheet?
    @State private var hovered:GroupID?
    @State private var showingSpace = false
    @State private var compactHot = false
    @State private var reviewingSafety = false
    @State private var disabling:BackupRemoval?
    @State private var managingBackup:GroupID?
    @State private var backupTab = BackupTab.results
    @State private var chosenLocation:String?
    @State private var displayedYear = Calendar(identifier:.gregorian).component(.year,from:Date())
    @State private var details:(group:GroupID,gap:BackupGap)?
    private var allOpen:Bool { m.cat.groups.allSatisfy { m.expandedGroups.contains($0.id) } }
    private var showsCoverage:Bool { !m.cat.photoLibrary || m.cat.hasBackupTarget }
    private var localOnly:Bool { m.cat.localStorageOnly && m.cat.groups.count == 1 && m.cat.hotSettings != nil }
    private var canViewSpace:Bool { m.cat.hasBackupTarget || m.cat.hotSettings != nil }

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            if m.cat.photoLibrary, let id = managingBackup, let backup = m.cat.visibleBackups.first(where:{ $0.id == id }) {
                backupPage(backup)
            } else if m.cat.photoLibrary && reviewingSafety {
                StorageRiskPage(m:m,close:{ reviewingSafety = false },add:{ editor = .backup(nil) },
                                inspect:{ editor = .health },recheck:recheck)
                    .disabled(m.busy || m.importWorking)
            } else if m.cat.photoLibrary {
                let settings = m.cat.storagePreferences
                let local = m.cat.sources.first { $0.id == settings?.macID }.flatMap { m.cat.group($0.groupID) }
                GeometryReader { bounds in
                    // Respect the available height after any progress or demo footer.
                    devicePage(local ?? m.cat.hotGroup ?? m.cat.firstGroup,settings:settings,
                               compact:bounds.size.height < 690)
                }
            } else {
                fileStoragePage
            }
            if m.busy || m.demo || !m.cat.photoLibrary {
                Divider()
                footer.frame(minHeight:58)
            }
        }.padding(.horizontal,KeptUI.margin).background(Color.plane)
            .onAppear { m.refreshDisks() }
            .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)) { _ in displayedYear = m.current }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                displayedYear = m.current
                m.refreshBackupMounts()
            }
            .onReceive(NotificationCenter.default.publisher(for:.NSSystemTimeZoneDidChange)) { _ in displayedYear = m.current }
            .onChange(of:m.cat.current.id) { _,_ in details = nil; managingBackup = nil; compactHot = false; reviewingSafety = false; editor = nil; disabling = nil }
            .onChange(of:m.cat.current.revision) { _,_ in
                if let id = managingBackup, !m.cat.visibleBackups.contains(where:{ $0.id == id }) { managingBackup = nil }
                if let selection = details, let group = m.cat.group(selection.group),
                   !m.all.contains(where:{ BackupGap($0,in:group,year:m.current) == selection.gap }) {
                    details = nil
                }
            }
            .sheet(item:$disabling) { request in
                BackupRemovalSheet(request:request) {
                    disabling = nil
                    remove(request)
                }
            }
            .sheet(item:$editor) { item in
                switch item {
                case .backup(let id): BackupSetup(m:m,joining:id)
                case .group(let g): GroupEditor(m:m,draft:g)
                case .rename(let id,let token): BackupNameEditor(m:m,id:id,token:token)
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
                .foregroundStyle(issues > 0 ? Color.warn : Color.ink)
        }.buttonStyle(ActionStyle()).help("查看副本、残留文件和原件校验结果")
    }

    @ViewBuilder private var fileStoragePage:some View {
            HStack(spacing:12) {
                Text("存储管理").font(KeptUI.title)
                if m.cat.isMainLibrary { healthButton }
                if m.cat.hasBackupTarget {
                    Label("按需访问",systemImage:"moon.zzz").font(.callout).foregroundStyle(Color.accentInk)
                        .padding(.vertical,5).padding(.horizontal,9).background(Color.accentInk.opacity(0.10),in:Capsule())
                        .help("浏览和统计仅读取 Mac 本地记录，不会自动探测 NAS。")
                }
                Spacer()
                if !m.existingLocations.isEmpty || m.undoDirectory != nil {
                    Button("位置维护") { m.proposed = nil; m.panel = .folder }.buttonStyle(ActionStyle())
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
            KeptScrollView {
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

    private func devicePage(_ local:StorageGroup,settings:HotSettings?,compact:Bool) -> some View {
        let devices = StorageDeviceSection.sections(in:m.cat,disks:m.disks,group:local.id)
        let deviceRows = Set(devices.flatMap { $0.rows.map(\.id) })
        let folders = m.cat.sources.filter { $0.groupID == local.id && !deviceRows.contains($0.id) }
        let backups = m.cat.visibleBackups
        // Overall protection and a gap at one destination answer different
        // questions. Enumerate assets once so two gaps never double the count.
        let year = displayedYear
        let pending = backups.isEmpty ? [] : m.all.filter { item in
            backups.contains { group in BackupGap(item,in:group,year:year) != nil }
        }
        let backupIDs = Set(backups.map(\.id))
        let others = m.cat.groups.filter { group in
            group.id != local.id && !backupIDs.contains(group.id) && m.cat.sources.contains { $0.groupID == group.id }
        }
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:4) {
                    Text("存储管理").font(KeptUI.title)
                    let report = m.storageSafety
                    if report.total > 0 && report.count == 0 {
                        Label("\(report.total) 项均有第二份 · 按上次核实记录",systemImage:"checkmark.circle")
                            .foregroundStyle(Color.muted).font(KeptUI.caption)
                    } else {
                        Text(report.total == 0 ? "暂无素材" : "共 \(report.total) 项 · 按上次核实记录")
                            .font(.callout).foregroundStyle(Color.muted)
                    }
                }
                Spacer()
                healthButton
                Button { m.settingsPage = .storage } label:{
                    Label("存储设置",systemImage:"slider.horizontal.3")
                }.buttonStyle(ActionStyle()).disabled(settings == nil).help("添加移动硬盘、调整 Mac 预留空间和日常存储范围")
            }.frame(minHeight:50).padding(.top,21).padding(.bottom,16)
            KeptScrollView {
                VStack(alignment:.leading,spacing:compact ? 8 : 12) {
                    if m.storageSafety.count > 0 {
                        StorageSafetyBanner(m:m,compact:compact) { reviewingSafety = true }.padding(.bottom,compact ? 0 : 4)
                    } else if !pending.isEmpty {
                        pendingNotice(pending)
                    }
                    hotHeading(local)
                    if let details, details.group == local.id {
                        OriginalGaps(m:m,group:local,gap:details.gap)
                    }
                    if !compactHot {
                        if !devices.isEmpty {
                            VStack(spacing:0) {
                                ForEach(devices) { device in
                                    if device.id != devices.first?.id { Divider() }
                                    if let settings { DeviceStorageCard(m:m,device:device,settings:settings,compact:compact) }
                                    else { ForEach(device.rows) { source in location(source) } }
                                }
                            }.background(Color.shelf,in:RoundedRectangle(cornerRadius:14))
                                .clipShape(RoundedRectangle(cornerRadius:14))
                                .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.edge).allowsHitTesting(false) }
                        }
                        ForEach(folders) { source in location(source) }
                    }
                    backupsSection(backups,pending:pending,compact:compact)
                    if !others.isEmpty {
                        Text("其他已接入位置").font(KeptUI.section).foregroundStyle(Color.muted).padding(.top,8)
                        ForEach(others) { group in
                            groupRow(group)
                        }
                    }
                }.padding(.bottom,compact ? 12 : 22).padding(.trailing,2)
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
                withAnimation(reduceMotion ? nil : .easeInOut(duration:0.15)) { compactHot.toggle() }
            } label:{
                HStack(spacing:9) {
                    Image(systemName:compactHot ? "chevron.right" : "chevron.down").font(.caption).foregroundStyle(Color.muted)
                    Text(StorageGroup.dailyTitle).font(KeptUI.section)
                }.contentShape(Rectangle())
            }.accessibilityLabel(compactHot ? "展开日常存储" : "收起日常存储")
            DailyScopeButton(m:m,group:group)
            Spacer()
            if coverage.missing > 0 {
                let issue = coverage.absent == coverage.missing ? "项未在本地找到" : "项原件不完整"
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

    private func showPending(_ items:[Asset]) {
        m.showCollection(SmartCollection(section:"存储管理",title:"待核对的备份",
            reason:"按素材去重，包括缺件、待核对和仅有清单的记录。请在详情中核对各位置。",items:items),storage:true)
    }

    private func pendingNotice(_ items:[Asset]) -> some View {
        Button { showPending(items) } label:{
            HStack(spacing:16) {
                Image(systemName:"exclamationmark.circle").foregroundStyle(Color.warn).font(.title2)
                VStack(alignment:.leading,spacing:4) {
                    Text("\(items.count) 项备份需要核对").font(KeptUI.section)
                    Text("已有独立副本，部分备份位置仍有缺件或尚未完成校验。")
                        .font(KeptUI.caption).foregroundStyle(Color.muted)
                }
                Spacer(minLength:0)
                HStack { Text("查看详情"); Image(systemName:"chevron.right").font(.caption) }
            }.padding(.horizontal,18).frame(minHeight:76)
                .background(Color.warn.opacity(0.07),in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func backupsSection(_ groups:[StorageGroup],pending:[Asset],compact:Bool) -> some View {
        HStack(spacing:16) {
            Text("备份").font(KeptUI.section)
            if !pending.isEmpty && m.storageSafety.count > 0 {
                Button { showPending(pending) } label:{
                    HStack(spacing:5) {
                        Text("\(pending.count) 项待核对").font(KeptUI.caption).monospacedDigit()
                        Image(systemName:"chevron.right").font(.caption)
                    }.frame(minHeight:26).contentShape(Rectangle())
                }.foregroundStyle(Color.warn)
                    .help("包括缺件、待核对或仅有清单的备份。相同素材只计一次。")
            }
            Spacer()
            Button("新建备份…") { m.chooseBackupFolder() }.foregroundStyle(Color.accentInk)
            if m.undoDirectory?.remote == true || m.undoDirectory?.backupFolder == true {
                Button("撤销移除") {
                    m.perform {
                        try m.restoreDirectory()
                        m.note("已恢复备份记录")
                    }
                }.foregroundStyle(Color.accentInk).help("恢复上次移除的备份位置")
            }
            if !groups.isEmpty {
                Button { editor = .backup(nil) } label:{
                    Label("接入已有备份",systemImage:"plus").foregroundStyle(Color.accentInk)
                }
            }
        }.frame(height:28).padding(.top,8)
        if groups.isEmpty {
            Button { editor = .backup(nil) } label:{
                HStack(spacing:14) {
                    Image(systemName:"externaldrive.badge.plus").font(.system(size:22)).foregroundStyle(Color.muted)
                    Text("接入已有备份只核对文件。要写入硬盘或 NAS，请点「新建备份」。")
                        .font(.system(size:13)).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Label("接入已有备份",systemImage:"plus").foregroundStyle(Color.accentInk)
                        .fixedSize().padding(.horizontal,12).frame(height:30)
                        .background(Color.accentInk.opacity(0.09),in:RoundedRectangle(cornerRadius:8))
                }.padding(.horizontal,20).frame(maxWidth:.infinity,minHeight:72)
                    .background(Color.shelf,in:RoundedRectangle(cornerRadius:15))
                    .overlay { RoundedRectangle(cornerRadius:15).strokeBorder(Color.edge).allowsHitTesting(false) }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("接入已有备份")
        } else {
            VStack(spacing:0) {
                ForEach(groups) { group in
                    if group.id != groups.first?.id { Divider() }
                    backupRow(group,compact:compact)
                }
            }.background(Color.shelf,in:RoundedRectangle(cornerRadius:14))
                .clipShape(RoundedRectangle(cornerRadius:14))
                .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.edge).allowsHitTesting(false) }
            Text("离线时保留上次记录。清单匹配不代表文件内容已校验。")
                .font(KeptUI.caption).foregroundStyle(Color.muted)
        }
    }

    private func reviewRemoval(_ sources:[Source],whole:Bool) {
        guard let first = sources.first, let group = m.cat.group(first.groupID) else { return }
        let title = whole ? m.cat.storageTitle(group) : m.cat.backupLocationName(first)
        disabling = BackupRemoval(title:title,sources:sources,library:m.cat.current.id,revision:m.cat.current.revision,
                            whole:whole,disappearing:m.disappearingAfterWithdrawal(ids:Set(sources.map(\.id))).count)
    }

    private func remove(_ item:BackupRemoval) {
        guard let first = item.sources.first else { return }
        m.perform {
            guard item.library == m.cat.current.id, item.revision == m.cat.current.revision else {
                throw CatalogError("位置已变化，请重新确认。")
            }
            if item.whole {
                try m.withdrawBackup(first.groupID,expected:Set(item.sources.map(\.id)),library:item.library,revision:item.revision)
            } else {
                try m.withdrawDirectory(first.id)
            }
            // Never leave the next location selected in a destructive settings view.
            if managingBackup == first.groupID { closeBackup() }
            if details?.group == first.groupID { details = nil }
            m.note("备份记录已移除，原文件仍保留")
        }
    }

    private enum BackupTab:String,CaseIterable {
        case results = "核对结果", tools = "检查工具", settings = "备份设置"
    }

    private func connection(_ sources:[Source]) -> some View {
        let states = sources.map { BackupConnection($0,demo:m.demo,mounts:m.backupMounts) }
        return BackupStatusLabel(state:.summary(states),demo:m.demo).fixedSize()
    }

    private func backupIcon(_ sources:[Source]) -> some View {
        let shared = sources.count > 1
        return ZStack {
            ForEach(Array(sources.prefix(2).reversed())) { source in
                StorageIdentityIcon(source:source)
                    .frame(width:shared ? 32 : 42,height:shared ? 29 : 38)
                    .offset(x:shared ? (source.id == sources.first?.id ? -7 : 7) : 0,
                            y:shared ? (source.id == sources.first?.id ? 6 : -6) : 0)
            }
        }.frame(width:48,height:42)
    }

    private func backupRow(_ group:StorageGroup,compact:Bool) -> some View {
        let sources = m.cat.sources.filter { $0.groupID == group.id }
        let coverage = GroupCoverage(group,assets:m.all,year:m.current)
        let title = m.cat.storageTitle(group)
        let checked = sources.filter(\.hasCheckRecord).count
        let line = backupSubtitle(sources,coverage:coverage,checked:checked)
        let outstanding = coverage.total-coverage.complete
        let status = coverage.missing == outstanding ? "待补齐" : coverage.listed == outstanding ? "清单匹配" : "待核对"
        return Button {
            backupTab = .results
            chosenLocation = nil
            if coverage.missing > 0 { details = (group.id,.missing) }
            else if coverage.unknown > 0 { details = (group.id,.unknown) }
            else if coverage.listed > 0 { details = (group.id,.listed) }
            else { details = nil }
            managingBackup = group.id
        } label:{
            HStack(spacing:16) {
                backupIcon(sources)
                VStack(alignment:.leading,spacing:6) {
                    HStack(spacing:9) {
                        Text(title).font(.system(size:15,weight:.semibold)).lineLimit(1).truncationMode(.middle).help(title)
                        scopeTag(group).frame(maxWidth:140,alignment:.leading)
                    }
                    HStack(spacing:10) {
                        connection(sources)
                        Text(line).lineLimit(1).truncationMode(.tail).monospacedDigit().help(line)
                    }.font(KeptUI.caption).foregroundStyle(Color.muted)
                }.frame(maxWidth:.infinity,alignment:.leading)
                if coverage.total == 0 {
                    Text(group.scope == .optional ? "仅记录" : "暂无适用素材").foregroundStyle(Color.muted)
                } else if outstanding == 0 {
                    Label("已校验 \(coverage.total) 项",systemImage:"checkmark").foregroundStyle(Color.muted)
                } else {
                    Text("\(outstanding) 项"+status).foregroundStyle(coverage.listed == outstanding ? Color.muted : Color.warn)
                        .monospacedDigit().fixedSize()
                }
                Image(systemName:"chevron.right").font(.callout).foregroundStyle(Color.muted)
            }.padding(.horizontal,18).frame(minHeight:compact ? 68 : 76).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("管理"+title+"，查看核对结果和备份设置")
            .contextMenu {
                Button("重命名备份…") { editor = .rename(group.id,LibraryEditToken(m.cat)) }
                    .disabled(m.busy || m.importWorking)
            }
            .onHover { inside in hovered = inside ? group.id : nil }
            .background(hovered == group.id ? Color.surface : .clear)
    }

    private func closeBackup() {
        managingBackup = nil
        chosenLocation = nil
        details = nil
        hovered = nil
    }

    private func backupPage(_ group:StorageGroup) -> some View {
        let sources = m.cat.sources.filter { $0.groupID == group.id }
        let coverage = GroupCoverage(group,assets:m.all,year:m.current)
        let title = m.cat.storageTitle(group)
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Button(action:closeBackup) {
                    Label("存储管理",systemImage:"chevron.left")
                }.foregroundStyle(Color.accentInk).keyboardShortcut(.cancelAction).help("返回存储管理 (Esc)")
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)
                Text(title).font(KeptUI.section).lineLimit(1).truncationMode(.middle).help(title)
                Spacer()
            }.frame(height:34).padding(.top,KeptUI.browserTop)
            HStack(spacing:14) {
                backupIcon(sources)
                VStack(alignment:.leading,spacing:6) {
                    Text(coverage.total == 0 ? group.rangeLabel : "已校验 \(coverage.complete) / \(coverage.total) 项")
                        .font(KeptUI.title).monospacedDigit()
                    HStack(spacing:10) {
                        connection(sources)
                        Text(sources.count > 1 ? "已检查 \(sources.filter(\.hasCheckRecord).count) / \(sources.count) 个位置 · 合存一份" :
                             sources.first.map(lastCheck) ?? "尚未检查").lineLimit(1)
                    }.foregroundStyle(Color.muted).font(KeptUI.caption)
                }
                Spacer()
                if sources.count == 1, let source = sources.first {
                    let repeatable = source.hasCheckRecord
                    Button {
                        if repeatable { recheck(source) } else if source.backupFolder == true { backupTab = .settings } else { editor = .inventory(source) }
                    } label:{
                        Label(repeatable ? "重新校验" : (source.backupFolder == true ? "备份设置" : "检查备份"),systemImage:repeatable ? "arrow.clockwise" : "checkmark.shield")
                    }.buttonStyle(ActionStyle(primary:true)).help(repeatable ? recheckHint(source) : "选择校验方式")
                } else if sources.contains(where:\.hasCheckRecord) {
                    recheckButton(sources)
                } else {
                    ChoiceMenu(label:"检查备份",value:"检查备份",tint:.accentInk) {
                        ForEach(sources) { source in
                            Button(m.cat.backupLocationName(source)) { editor = .inventory(source) }
                        }
                    }.fixedSize()
                }
            }.frame(height:64).padding(.vertical,20)
            ChoiceSegments("管理备份",selection:$backupTab,options:BackupTab.allCases.map { Choice($0,$0.rawValue) })
                .frame(width:340,height:KeptUI.controlHeight).padding(.bottom,20)
            Divider()
            KeptScrollView {
                VStack(alignment:.leading,spacing:16) {
                    switch backupTab {
                    case .results: backupResults(group,sources:sources,coverage:coverage)
                    case .tools:
                        if let source = sources.first(where:{ $0.id == chosenLocation }) ?? sources.first {
                            HStack(spacing:12) {
                                locationHeader(source,shared:sources.count > 1)
                                if sources.count > 1 {
                                    ChoiceField("当前备份位置",selection:Binding(get:{ source.id },set:{ chosenLocation = $0 }),
                                                options:sources.map { Choice($0.id,m.cat.backupLocationName($0)) })
                                        .frame(width:210)
                                }
                            }
                            checkTools(source,shared:sources.count > 1)
                        }
                    case .settings: backupSettings(group,sources:sources)
                    }
                }.padding(.vertical,18).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.disabled(m.busy || m.importWorking)
    }

    @ViewBuilder private func backupResults(_ group:StorageGroup,sources:[Source],coverage:GroupCoverage) -> some View {
        HStack(spacing:16) {
            Text(group.summary(m.current)).foregroundStyle(Color.muted)
            Spacer()
            if coverage.missing > 0 { gapButton(group,.missing,coverage.missing,"待补齐") }
            if coverage.unknown > 0 { gapButton(group,.unknown,coverage.unknown,"待核对") }
            if coverage.listed > 0 { gapButton(group,.listed,coverage.listed,"清单匹配") }
        }
        if coverage.total == 0 {
            Text(group.scope == .optional ? "此位置仅保留记录，不检查缺失。" : "当前范围内没有需要核对的素材。")
                .foregroundStyle(Color.muted)
        } else if coverage.complete == coverage.total {
            Label("上次记录中，范围内的原件均已校验。",systemImage:"checkmark.circle")
        }
        if sources.count > 1 {
            Text("各位置记录").font(KeptUI.section).padding(.top,6)
            VStack(spacing:0) {
                ForEach(sources) { source in
                    if source.id != sources.first?.id { Divider() }
                    Button {
                        chosenLocation = source.id
                        backupTab = .tools
                    } label:{
                        HStack(spacing:12) {
                            StorageIdentityIcon(source:source).frame(width:30,height:28)
                            Text(m.cat.backupLocationName(source)).fontWeight(.medium).lineLimit(1)
                            Spacer()
                            connection([source])
                            Text(lastCheck(source)).lineLimit(1).foregroundStyle(Color.muted)
                            Image(systemName:"chevron.right").foregroundStyle(Color.muted)
                        }.frame(height:52).contentShape(Rectangle())
                    }
                }
            }.padding(.horizontal,16).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
        }
        if let details, details.group == group.id {
            BackupDetails(m:m,group:group,gap:details.gap,shared:sources.count > 1,fullPage:true)
        }
    }

    private func locationHeader(_ source:Source,shared:Bool) -> some View {
        let name = m.cat.backupLocationName(source)
        return HStack(spacing:12) {
            if shared { StorageIdentityIcon(source:source).frame(width:34,height:30) }
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:10) {
                    Text(name).font(KeptUI.section).lineLimit(1).truncationMode(.middle).help(name)
                    if shared { connection([source]).font(KeptUI.caption).foregroundStyle(Color.muted) }
                }
                if !source.path.isEmpty || shared {
                    Text(source.path.isEmpty ? lastCheck(source) : source.path)
                        .font(KeptUI.caption).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled).help(source.path.isEmpty ? lastCheck(source) : source.path)
                }
            }
            Spacer()
        }.frame(minHeight:46)
    }

    private func toolRow(_ icon:String,_ name:String,_ hint:String,danger:Bool = false,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:15) {
                Image(systemName:icon).foregroundStyle(danger ? Color.dangerInk : Color.muted).frame(width:24)
                VStack(alignment:.leading,spacing:4) {
                    Text(name).fontWeight(.medium).foregroundStyle(danger ? Color.dangerInk : Color.ink)
                    Text(hint).font(KeptUI.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)
            }.padding(.horizontal,16).padding(.vertical,11).frame(minHeight:60).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func checkTools(_ source:Source,shared:Bool) -> some View {
        VStack(spacing:0) {
            toolRow("checkmark.shield",shared ? "检查此位置" : "选择校验方式","按这个位置支持的方式更新清单或校验文件内容。") { editor = .inventory(source) }
            if !shared {
                Divider()
                toolRow("calendar","按年检查","按年份核对，或另存离线年度清单工具。") { editor = .manual(source) }
            }
            if source.medium != .phone && source.lastCheck != nil {
                Divider()
                toolRow("folder.badge.questionmark","检查目录","核对年月和相册目录，查看存放建议。") { editor = .audit(source) }
            }
        }.background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
    }

    @ViewBuilder private func backupSettings(_ group:StorageGroup,sources:[Source]) -> some View {
        Text("备份位置").font(KeptUI.section)
        VStack(spacing:0) {
            ForEach(sources) { source in
                let name = m.cat.backupLocationName(source)
                if source.id != sources.first?.id { Divider() }
                HStack(spacing:10) {
                    locationHeader(source,shared:sources.count > 1)
                    if m.demo {
                        let action = source.connected ? "模拟断开" : "模拟接入"
                        Button(action) { m.toggleSampleConnection(source) }
                            .accessibilityLabel(action+" "+name)
                    }
                    Button("编辑位置") { editor = .medium(source) }
                        .accessibilityLabel("编辑位置 "+name).help("修改名称或关联介质")
                    if sources.count > 1 {
                        Button("移除位置记录…") { reviewRemoval([source],whole:false) }
                            .buttonStyle(ActionStyle(danger:true))
                            .accessibilityLabel("移除位置记录 "+name).help("仅移除「"+name+"」的记录，保留原文件")
                    }
                }.buttonStyle(ActionStyle()).padding(.vertical,13)
            }
        }.padding(.horizontal,16).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
        Text("整份备份").font(KeptUI.section)
        VStack(spacing:0) {
            toolRow("pencil","重命名备份…",m.cat.storageTitle(group)) { editor = .rename(group.id,LibraryEditToken(m.cat)) }
            Divider()
            toolRow("slider.horizontal.3","调整范围",group.summary(m.current)) { editor = .group(group) }
            if m.cat.shareableBackups.contains(where:{ $0.id == group.id }) {
                Divider()
                toolRow("plus","添加位置分担这份备份","多个位置合存一份，相同素材只计算一次。") { editor = .backup(group.id) }
            }
            Divider()
            toolRow("minus.circle","移除备份记录…","从图库移除整份备份的记录，保留设备上的文件。",danger:true) { reviewRemoval(sources,whole:true) }
        }.background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
        if sources.count == 1, let source = sources.first, source.inventory == nil,
           source.backupFolder == true || (source.medium == .network && group.scope != .phone && (m.demo || !source.path.isEmpty)) {
            BackupControls(m:m,source:source)
        }
    }

    private func backupSubtitle(_ sources:[Source],coverage:GroupCoverage,checked:Int) -> String {
        let progress = sources.count > 1 ? "已检查 \(checked) / \(sources.count) 个位置 · 合存一份" :
            sources.first.map(lastCheck) ?? "尚未检查"
        if coverage.total == 0 || coverage.complete == coverage.total || checked == 0 { return progress }
        return progress+" · 已校验 \(coverage.complete) / \(coverage.total) 项"
    }

    private func lastCheck(_ source:Source) -> String {
        if let year = source.latestManual, let run = source.activeManual(year) {
            let period = year == 0 ? ArchiveRule.undated : "\(year) 年"
            if let receipt = run.currentReceipt {
                return period+" · 年度清单 · "+receipt.date.formatted(date:.numeric,time:.shortened)
            }
            return period+" · 年度清单待核对"
        }
        guard let date = source.lastCheck else { return "尚未检查" }
        return "上次"+(source.inventory?.origin ?? "原件校验")+" · "+date.formatted(date:.numeric,time:.shortened)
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
                Button(m.activeBackup == nil ? "取消扫描" : "停止备份") { m.job?.cancel() }.foregroundStyle(Color.accentInk)
            } else if m.demo {
                Image(systemName:"info.circle")
                Text(m.cat.photoLibrary ? "演示库使用模拟设备和容量，不会连接实际硬盘、NAS 或网盘。" : "示例清单只包含模拟文件名和大小。")
                Spacer()
                Button("配置个人库") { m.perform { try m.openLibrary(false); m.managing = true } }
                    .foregroundStyle(Color.accentInk)
            } else {
                Image(systemName:"lock")
                if m.cat.photoLibrary {
                    Text(m.cat.hasBackupTarget ?
                         "手动补传后点「重新校验」。离线保留上次结果，清单匹配不计入完整校验。" :
                         "点「接入已有备份」选择目录或登记网盘。")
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
        let grouped = media.contains { $0.isApplePhotos || $0.isManagedOriginals }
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
                                Text(m.cat.storageTitle(g)).font(.system(size:15,weight:.semibold)).help(m.cat.storageTitle(g))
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
                }.accessibilityLabel((expanded ? "收起 " : "展开 ")+m.cat.storageTitle(g)+"，"+names+"，"+policyLabel)
                if media.isEmpty && canAddLocation(g) {
                    Button(m.cat.photoLibrary ? "接入备份" : "接入文件位置") { addLocation(g) }
                        .foregroundStyle(Color.accentInk).frame(width:108)
                } else if media.count == 1, let first = media.first,
                          !first.isManagedOriginals && !first.hasCheckRecord && (!m.cat.photoLibrary || first.remote) {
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
                BackupDetails(m:m,group:g,gap:details.gap)
            }
            if expanded {
                VStack(spacing:0) {
                    if grouped {
                        deviceLocations(media)
                    } else {
                        ForEach(media) { s in location(s) }
                    }
                    if !media.isEmpty && canAddLocation(g) {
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
        } else if g.scope != .optional && !media.contains(where:\.hasCheckRecord) {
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
                if let date = media.compactMap(\.lastCheck).min() {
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
            Button { recheck(first) } label:{
                Text("重新校验").frame(minHeight:30).contentShape(Rectangle())
            }.foregroundStyle(Color.accentInk)
                .help(recheckHint(first)).accessibilityLabel("重新校验 "+first.name)
                .disabled(m.importWorking)
        } else if !targets.isEmpty {
            ChoiceMenu(label:"重新校验",value:"重新校验",tint:.accentInk) {
                ForEach(targets) { source in
                    if source.hasCheckRecord {
                        Button(m.cat.backupLocationName(source)+" · 重新校验") { recheck(source) }.help(recheckHint(source))
                    } else {
                        Button(m.cat.backupLocationName(source)+" · 尚未检查") { editor = .inventory(source) }.help("选择校验方式")
                    }
                }
            }.fixedSize().disabled(m.importWorking)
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
        let label = "\(count) 项"+title
        let backup = m.cat.photoLibrary && m.cat.sources.contains { $0.groupID == group.id && ($0.remote || $0.backupFolder == true) && !$0.isManagedOriginals }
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
            }.lineLimit(1).minimumScaleFactor(0.85).frame(minHeight:28).contentShape(Rectangle())
        }.foregroundStyle(gap == .listed ? Color.muted : Color.warn)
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
            StorageIdentityIcon(source:s).frame(width:28,height:26)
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
                    } else if let date = s.lastCheck {
                        Text((s.inventory?.origin ?? "完整校验")+" · "+date.formatted(date:.numeric,time:.shortened))
                            .font(.caption).foregroundStyle(Color.muted).help(s.path)
                    } else if bound {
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
                Button(s.connected ? "模拟断开" : "模拟接入") { m.toggleSampleConnection(s) }
                    .foregroundStyle(Color.accentInk)
            }
            if m.cat.photoLibrary && !s.isManagedOriginals && s.medium != .phone && s.lastCheck != nil {
                Button("目录检查") { editor = .audit(s) }.help("用上次盘点或扫描检查年度和月份目录")
            }
            if s.remote && !s.isManagedOriginals && m.cat.photoLibrary {
                if s.latestManual != nil {
                    Button("年度记录") { editor = .manual(s) }
                }
                if !s.hasCheckRecord {
                    Button("盘点") { editor = .inventory(s) }.foregroundStyle(Color.accentInk)
                } else {
                    recheckButton([s])
                    if !m.demo && [.contents,.directory].contains(s.recheckMode(in:m.cat)) {
                        Button { editor = .inventory(s) } label:{ Image(systemName:"ellipsis.circle") }
                            .help("更改校验方式").accessibilityLabel("更改校验方式")
                    }
                }
            } else if !s.storesOriginals(inSample:m.demo) {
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

private struct BackupNameEditor:View {
    @ObservedObject var m:Model
    let id:GroupID
    let token:LibraryEditToken
    @Environment(\.dismiss) private var dismiss
    @State private var name:String
    @State private var failure = ""

    init(m:Model,id:GroupID,token:LibraryEditToken) {
        self.m = m
        self.id = id
        self.token = token
        _name = State(initialValue:m.cat.backupTitle(id))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("重命名备份").font(KeptUI.title)
            BackupInput("备份名称",text:$name,autofocus:true)
                .onChange(of:name) { _,_ in failure = "" }
            Text("只修改整份备份的显示名称，各位置和文件夹的名称保持不变。")
                .font(KeptUI.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            if !failure.isEmpty { Text(failure).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true) }
            HStack {
                Button("恢复默认名称") { name = m.cat.defaultBackupTitle(id) }
                    .disabled(name == m.cat.defaultBackupTitle(id))
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do {
                        try m.renameBackup(id,to:name,token:token)
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary:true))
                    .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || m.busy || m.importWorking)
            }.buttonStyle(ActionStyle())
        }.padding(24).frame(width:460).background(Color.shelf).tint(.accentInk)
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
        return [.network,.cloud]
    }
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            let fixedLayer = m.cat.photoLibrary && draft.medium.isBackupLocation
            Text(fixedLayer ? "调整备份范围" : existing ? "编辑存储组" : "新建存储组").font(.title2.bold())
            Grid(alignment:.leading,horizontalSpacing:17,verticalSpacing:14) {
                if !fixedLayer { GridRow { Text("名称"); TextField("存储组名称",text:$draft.name) } }
                BackupScopeRows(group:$draft,files:!m.cat.photoLibrary,layer:fixedLayer,savedScope:m.cat.group(draft.id)?.scope)
            }
            DisclosureGroup("高级选项",isExpanded:$advanced) {
                VStack(alignment:.leading,spacing:12) {
                    if !fixedLayer && allowedMedia.count > 1 {
                        ChoiceField("默认类型",selection:$draft.medium,showLabel:true,options:
                            allowedMedia.map { Choice($0,$0.rawValue,icon:$0.icon) }).onChange(of:draft.medium) { old,medium in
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
                        ChoiceSegments("用途",selection:$draft.tier,showLabel:true,options:
                            Tier.allCases.map { Choice($0,$0.rawValue) })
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
    // The backup row owns removal, including scope, confirmation and undo.
    private var hasBackupRow:Bool {
        guard let existing, m.cat.photoLibrary else { return false }
        return m.cat.visibleBackups.contains { $0.id == existing.groupID }
    }
    private var allowedGroups:[StorageGroup] {
        guard m.cat.photoLibrary else { return m.cat.groups }
        if backupOnly { return m.cat.groups.filter { $0.id == draft.groupID } }
        return m.cat.groups.filter { group in
            if group.id == existing?.groupID { return true }
            return group.medium.isBackupLocation == backupOnly &&
                !m.cat.sources.contains(where:{ $0.groupID == group.id && $0.storesOriginals(inSample:m.demo) })
        }
    }
    private var allowedMedia:[Medium] {
        guard m.cat.photoLibrary else { return Medium.allCases.filter { $0 != .phone } }
        if let existing, !existing.remote || existing.medium == .phone { return [existing.medium ?? .folder] }
        return [.network,.cloud]
    }
    private var choices:some View {
        VStack(alignment:.leading,spacing:12) {
            if !backupOnly {
                ChoiceField("所属组",selection:$draft.groupID,showLabel:true,options:
                    allowedGroups.map { Choice($0.id,$0.name) }).onChange(of:draft.groupID) { _, id in
                    if existing == nil { draft.medium = m.cat.group(id)?.medium }
                }
            }
            ChoiceField("位置类型",selection:Binding(get:{draft.medium ?? .folder},set:{draft.medium = $0}),
                        showLabel:true,options:allowedMedia.map { Choice($0,$0.rawValue,icon:$0.icon) }).disabled(allowedMedia.count == 1)
            if draft.medium != .phone {
                let devices = m.cat.devices.filter { !backupOnly || $0.medium.isBackupLocation || existing?.deviceID == $0.id }
                ChoiceField("存储介质",selection:$draft.deviceID,showLabel:true,options:
                    [Choice(nil,"暂不关联")] + devices.map { Choice(Optional($0.id),$0.name) })
                if m.cat.devices.isEmpty {
                    Text("保存位置后，可在「资产库与介质」登记所在介质。").font(.caption).foregroundStyle(Color.muted)
                }
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(existing == nil ? (backupOnly ? "接入备份" : "添加文件位置") : "编辑位置").font(.title2.bold())
            BackupInput(backupOnly ? "备份位置名称" : "位置名称",text:$draft.name)
            if backupOnly {
                if !m.demo { BackupFolderPicker(path:$draft.path,failure:$failure,cloud:draft.medium == .cloud,locked:existing?.copies.isEmpty == false) }
                DisclosureGroup("高级选项",isExpanded:$advanced) { choices.padding(.top,10) }
            } else { choices }
            if m.demo { Toggle("模拟在线",isOn:$draft.connected) }
            else if m.cat.photoLibrary && !backupOnly {
                Text("可在「位置维护」中调整目录归属或核对硬盘。")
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
                if existing != nil && !hasBackupRow { Button("移除位置") { confirmRemove = true } }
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
                guard !hasBackupRow else { throw CatalogError("请进入对应备份的「备份设置」移除记录。") }
                try m.withdrawDirectory(draft.id)
            } else {
                if draft.remote && existing?.name != draft.name && value.sources.contains(where:{
                    $0.id != draft.id && $0.remote && $0.name.localizedCaseInsensitiveCompare(draft.name) == .orderedSame
                }) { throw CatalogError("已有同名位置，请修改名称。") }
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

    init(m:Model,source:Source) {
        self.m = m
        self.source = source
        _useAli = State(initialValue:source.inventory?.aliScope != nil ||
            (!m.demo && source.path.isEmpty && source.inventory == nil && !m.aliAppID.isEmpty))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text((source.hasCheckRecord ? "重新校验 · " : "检查备份 · ")+m.cat.backupLocationName(source)).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            }
            if let date = source.lastCheck {
                Text((source.inventory?.origin ?? "完整校验")+" · "+date.formatted(date:.numeric,time:.shortened))
                    .foregroundStyle(Color.muted).lineLimit(2)
            }
            if !m.demo && m.cat.photoLibrary && source.medium == .cloud && source.listingOnly != true {
                ChoiceSegments("方式",selection:$useAli,options:[
                    Choice(true,"阿里云盘直连"),Choice(false,"目录与 JSON 清单")
                ])
            }
            if !m.demo && m.cat.photoLibrary && source.medium == .cloud && source.listingOnly != true && useAli {
                AliPanel(m:m,source:source,start:start)
            } else {
                if m.demo || !source.path.isEmpty {
                    folderOptions
                    Label(m.demo ? "只核对模拟挂载，不会连接真实设备。" : "读取目录或校验内容可能会唤醒硬盘。",systemImage:"moon.zzz")
                        .font(.callout).foregroundStyle(Color.muted)
                } else if source.medium != .cloud && source.listingOnly != true {
                    Text("也可以在「编辑位置」中选择已连接的共享目录。").foregroundStyle(Color.muted)
                }
                if source.path.isEmpty {
                    jsonOptions
                } else {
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
                            Text("例如 "+(relativeToLibrary ? "" : m.cat.current.name+"/")+"年度/2022/05/a.jpg")
                                .font(.callout).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        ChoiceField("清单起点",selection:$relativeToLibrary,options:[
                            Choice(false,"备份根目录"),Choice(true,m.cat.current.name)
                        ]).frame(width:196)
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
        if m.demo { dismiss(); m.checkSample(source,using:.listing(relative:relativeToLibrary)); return }
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.allowedContentTypes = [.json]
        panel.message = "请选择「"+source.name+"」最新的完整文件清单，勿使用来源目录或单个年份的清单。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        start(.json(url,relativeToLibrary:relativeToLibrary))
    }

    private var folderOptions:some View {
        VStack(alignment:.leading,spacing:12) {
            Label(m.demo ? source.name : source.path,systemImage:"folder").font(.callout).foregroundStyle(Color.muted)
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
        if m.demo { m.checkSample(source,using:.listing(relative:false)) }
        else { m.inventory(source,request:request) }
    }
}

// Expand only the selected status. Reading this list uses the saved catalog,
// never thumbnails, Finder, or a network volume.
private struct BackupDetails:View {
    @ObservedObject var m:Model
    let group:StorageGroup
    let gap:BackupGap
    var shared = false
    var fullPage = false

    var body:some View {
        let year = m.current
        let items = m.all.filter { BackupGap($0,in:group,year:year) == gap }
        if !items.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                Text(explanation).font(.callout).foregroundStyle(Color.muted)
                if fullPage {
                    HStack(spacing:14) {
                        Text("拍摄日期").frame(width:92,alignment:.leading)
                        Text("文件名")
                        Spacer()
                        Text("核对结果")
                            .frame(width:96,alignment:.leading)
                        Text("操作").frame(width:80,alignment:.trailing)
                    }.font(KeptUI.caption).foregroundStyle(Color.muted)
                        .padding(.horizontal,16).frame(height:34)
                        .background(Color.shelf,in:RoundedRectangle(cornerRadius:8))
                    rows(items).padding(.horizontal,16)
                } else {
                    KeptScrollView(gutter:.panel) { rows(items) }
                        .id(gap).frame(height:CGFloat(min(items.count,5))*30)
                }
            }.padding(.vertical,fullPage ? 0 : 12)
                .padding(.leading,fullPage ? 0 : 43).padding(.trailing,fullPage ? 0 : 18)
                .background(Color.plane)
        }
    }

    private func rows(_ items:[Asset]) -> some View {
        LazyVStack(spacing:0) {
            ForEach(items) { asset in
                let row = asset.backupDetail(in:group,gap:gap)
                HStack(spacing:14) {
                    Text(asset.day).foregroundStyle(Color.muted).monospacedDigit()
                        .frame(width:fullPage ? 92 : nil,alignment:.leading)
                    Text(row.name).truncationMode(.middle).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading).help(row.name)
                    Text(row.status).foregroundStyle(gap == .listed ? Color.muted : Color.warn)
                        .frame(width:fullPage ? 96 : nil,alignment:.leading).help(row.status)
                    Button("在图库查看") {
                        m.showCollection(SmartCollection(section:"存储管理",title:m.cat.storageTitle(group),
                            reason:explanation,items:items),storage:true)
                        m.selected = asset.id
                    }.foregroundStyle(Color.accentInk).accessibilityLabel("在图库查看 "+asset.name)
                        .frame(width:fullPage ? 80 : nil,alignment:.trailing)
                }.lineLimit(1).font(fullPage ? KeptUI.body : .callout)
                    .frame(height:fullPage ? 40 : 30).padding(.trailing,fullPage ? 0 : 12)
                if fullPage && asset.id != items.last?.id { Divider() }
            }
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
