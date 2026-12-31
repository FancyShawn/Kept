import AppKit
import SwiftUI

struct HotSettingsView:View {
    @ObservedObject var m:Model
    var onboarding = false
    var onSave:(() -> Void)?
    var onEdit:((Bool)->Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var registered = [Source]()
    @State private var removed = Set<String>()
    @State private var adding = [MountedDisk]()
    @State private var available = [MountedDisk]()
    @State private var macSpace:StorageCapacity?
    @State private var diskSpace = [String:StorageCapacity]()
    @State private var months = 6
    @State private var reserve:Int64 = 50_000_000_000
    @State private var years = 3
    @State private var scope = Scope.recent
    @State private var error = ""
    @State private var review:Review?
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Review:Identifiable {
        case migration, retention, inspection
        var id:Self { self }
    }

    private static let mark = Bundle.main.url(forResource:"KeptMark",withExtension:"png")
        .flatMap { NSImage(contentsOf:$0) }

    // Keep the names of pending volumes visible if one is disconnected.
    // Never silently substitute a different drive mounted under the same name.
    private var candidates:[MountedDisk] {
        let used = Set(registered.compactMap { m.demo ? $0.id : m.cat.diskID($0) } + adding.compactMap(\.uuid))
        return available.filter { disk in disk.uuid.map { !used.contains($0) } ?? false }
    }
    private var disconnected:Bool { adding.contains { !available.contains($0) } }
    private var changeCount:Int {
        guard let settings = m.cat.storagePreferences else { return 0 }
        var count = adding.count + removed.count
        if months != settings.recentMonths { count += 1 }
        if reserve != settings.reserveBytes { count += 1 }
        if scope != (m.cat.hotGroup?.scope ?? .recent) ||
            (scope == .recent && years != (m.cat.hotGroup?.years ?? 3)) { count += 1 }
        return count
    }
    private var changed:Bool { changeCount > 0 }
    private var includesDisk:Bool { !adding.isEmpty || registered.contains { !removed.contains($0.id) } }
    private var ruleSummary:String {
        let time = months == 6 ? "近半年" : "近一年"
        let end = m.current
        let range = scope == .all ? "全部年份" : years == 1 ? "\(end) 年" : "\(end-years+1)–\(end) 年"
        let place = includesDisk ? "Mac 和移动硬盘合计" : "Mac "
        return time+"优先留在 Mac。"+range+"的原件由 "+place+"保留一份。"
    }

    var body:some View {
        Group {
            if onEdit != nil {
                settingsContent.onChange(of:changed) { _,dirty in onEdit?(dirty) }
            } else {
                dialog
            }
        }
        .onAppear { load() }
        .onChange(of:m.disks) { _,_ in refreshVolumes() }
    }

    private var settingsContent:some View {
        VStack(spacing:0) {
            GeometryReader { bounds in
                settingsPage(compact:bounds.size.height < 720)
            }
            if changed || !error.isEmpty {
                Divider()
                VStack(alignment:.leading,spacing:8) {
                    validation
                    HStack(spacing:16) {
                        Text("\(changeCount) 项更改待保存").foregroundStyle(Color.muted).monospacedDigit()
                        Spacer()
                        Button("撤销更改") { load() }.buttonStyle(ActionStyle())
                        Button("保存更改") { save() }.buttonStyle(ActionStyle(primary:true))
                            .keyboardShortcut("s")
                            .disabled(!changed || disconnected || m.busy || m.importWorking)
                    }
                }.frame(maxWidth:806).padding(.horizontal,32).padding(.vertical,12)
            }
        }
        .sheet(item:$review,onDismiss:refreshVolumes) { action in
            switch action {
            case .migration: HotOptimizationView(m:m).interactiveDismissDisabled(m.importWorking)
            case .retention: RetentionReview(m:m)
            case .inspection: StorageInsightView(m:m)
            }
        }
    }

    private func settingsPage(compact:Bool) -> some View {
        KeptScrollView(gutter:.padded) {
            VStack(alignment:.leading,spacing:compact ? 16 : 22) {
                HStack(spacing:12) {
                    Text("存储设置").font(KeptUI.title)
                    Spacer()
                    Button {
                        m.settingsPage = nil
                        m.organizing = false
                        m.managing = true
                    } label:{
                        HStack { Text("存储管理"); Image(systemName:"arrow.right") }
                    }.buttonStyle(ActionStyle()).disabled(changed || m.busy || m.importWorking)
                        .help(changed ? "请先保存或撤销更改" : "查看设备和备份位置")
                }
                deviceList(compact:compact)
                DiskPreferences(m:m)
                preferences
                if !registered.isEmpty || m.cat.hasBackupTarget { originalTools }
                if !m.existingLocations.isEmpty || m.undoDirectory != nil {
                    FolderList(m:m,embedded:true)
                        .disabled(changed || m.busy || m.importWorking)
                }
                maintenance
            }.frame(maxWidth:806,alignment:.leading)
                .padding(.horizontal,32).padding(.top,44).padding(.bottom,compact ? 14 : 32)
                .frame(maxWidth:.infinity)
        }
    }

    private var maintenance:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("图库维护").font(KeptUI.section)
            VStack(spacing:0) {
                HStack {
                    Text("检查原件和设备连接")
                    Spacer()
                    Button("存储检查") { review = .inspection }.buttonStyle(ActionStyle())
                }.frame(minHeight:52)
                if m.settingsPages.contains(.maintenance) {
                    Divider()
                    HStack {
                        Text("找回相册、标签和位置记录")
                        Spacer()
                        Button("恢复管理快照…") { m.settingsPage = .maintenance }.buttonStyle(ActionStyle())
                    }.frame(minHeight:52)
                }
            }.padding(.horizontal,18).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
                .disabled(changed || m.busy || m.importWorking)
        }
    }

    private var originalTools:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("原件管理").font(KeptUI.section)
            VStack(spacing:0) {
                if !registered.isEmpty {
                    let online = registered.contains { source in
                        m.demo ? source.connected : m.cat.diskMatch(source,in:m.disks) == .matched &&
                            available.contains { $0.uuid == m.cat.diskID(source) }
                    }
                    HStack(spacing:16) {
                        Text(online ? "本机空间低于预留值时，可将较早的原件移到移动硬盘。" : "接入已添加的移动硬盘后，可预览本机原件的迁移方案。")
                        Spacer(minLength:0)
                        Button("预览迁移") { review = .migration }
                            .buttonStyle(ActionStyle()).disabled(!online)
                    }.frame(minHeight:52)
                }
                if m.cat.hasBackupTarget {
                    if !registered.isEmpty { Divider() }
                    HStack(spacing:16) {
                        Text("按拍摄年份查看保留原因和预计可释放的空间。")
                        Spacer(minLength:0)
                        Button("查看保留情况") { review = .retention }.buttonStyle(ActionStyle())
                    }.frame(minHeight:52)
                }
            }.padding(.horizontal,18).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
                .disabled(changed || m.busy || m.importWorking)
            if changed {
                Text("请先保存或撤销更改，再管理原件。").font(.callout).foregroundStyle(Color.muted)
            }
        }
    }

    @ViewBuilder private var validation:some View {
        if disconnected {
            Text("待添加的硬盘已断开或名称有变，请重新接入，或先取消添加再保存。")
                .font(.callout).foregroundStyle(Color.warn)
        } else if !error.isEmpty {
            Text(error).font(.callout).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
        }
    }

    private var dialog:some View {
        VStack(alignment:.leading,spacing:18) {
            header
            KeptScrollView {
                VStack(alignment:.leading,spacing:16) {
                    deviceList(compact:true)
                    if m.usesPreviousMacLocation {
                        Label("原有文件保留在原处，新导入将使用专属图库。",systemImage:"info.circle")
                            .foregroundStyle(Color.warn).font(KeptUI.body)
                    }
                    if onboarding {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration:0.15)) { expanded.toggle() }
                        } label:{
                            HStack(spacing:6) {
                                Text(expanded ? "收起存放规则" : "调整存放规则")
                                Image(systemName:expanded ? "chevron.up" : "chevron.down").font(KeptUI.caption)
                            }.frame(minHeight:28).contentShape(Rectangle())
                        }.foregroundStyle(Color.accentInk)
                    }
                    if !onboarding || expanded { preferences }
                    else {
                        Text(ruleSummary+"本机"+(reserve == 0 ? "不额外预留空间。" : "预留 "+capacityText(reserve)+"。"))
                            .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                        reserveWarning
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            validation
            Divider()
            footer
        }.frame(width:630,height:min(536,(NSScreen.main?.visibleFrame.height ?? 800)-148))
            .padding(26).background(Color.plane,in:RoundedRectangle(cornerRadius:onboarding ? 20 : 0))
            .buttonStyle(.plain).tint(.accentInk)
    }

    private var header:some View {
        VStack(alignment:.leading,spacing:8) {
            if onboarding, let mark = Self.mark {
                Image(nsImage:mark).resizable().interpolation(.high).scaledToFit()
                    .frame(width:52,height:52).accessibilityHidden(true)
            }
            Text(onboarding ? "原件存在哪里？" : "存储设置").font(KeptUI.title)
            Text("从这台 Mac 开始，之后也能添加移动硬盘。已有文件不会移动，硬盘离线时仍可浏览预览。")
                .font(KeptUI.body).foregroundStyle(Color.muted)
        }
    }

    private func deviceList(compact:Bool) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                Text(StorageGroup.dailyTitle).font(KeptUI.section)
                if m.demo {
                    Text("演示库 · 使用模拟设备和容量").foregroundStyle(Color.muted).font(KeptUI.caption)
                }
                Spacer()
                Button {
                    m.refreshDisks()
                    refreshVolumes()
                } label: { Label("刷新",systemImage:"arrow.clockwise") }
                    .foregroundStyle(Color.muted).font(KeptUI.caption).help("刷新可用移动硬盘和容量")
            }
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:14) {
                    DeviceArt(mac:true,online:true)
                    VStack(alignment:.leading,spacing:4) {
                        Text(MacModel.current.rawValue).font(.system(size:15,weight:.semibold))
                        Text(macSpace.map { (onEdit == nil ? "预计还可存入 " : "本机 · 预计还可存入 ")+$0.room(after:reserve) } ?? "本机 · 容量暂不可用")
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .font(KeptUI.caption).foregroundStyle(Color.muted).monospacedDigit()
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if let macSpace { StorageCapacityMeter(space:macSpace,reserve:reserve).frame(width:258) }
                    if hasVolumes { Color.clear.frame(width:120,height:1).accessibilityHidden(true) }
                }.frame(minHeight:compact ? 68 : 76)
                ForEach(registered) { source in registeredRow(source).frame(minHeight:compact ? 68 : 76) }
                ForEach(adding,id:\.uuid) { disk in volumeRow(disk,selected:true).frame(minHeight:compact ? 68 : 76) }
                ForEach(candidates,id:\.uuid) { disk in volumeRow(disk,selected:false).frame(minHeight:compact ? 68 : 76) }
                if !hasVolumes {
                    Divider()
                    Label("未检测到可添加的移动硬盘。接入后可以在这里添加。",systemImage:"externaldrive")
                        .foregroundStyle(Color.muted).font(KeptUI.caption).frame(minHeight:44)
                }
            }.padding(.horizontal,18).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
            if !adding.isEmpty {
                Text(m.demo ? "仅在演示库中分配新素材，不会写入真实硬盘。" : "保存后会在所选硬盘的根目录创建或识别「\(ManagedLocation.packageName)」图库包。")
                    .font(KeptUI.caption).foregroundStyle(Color.muted)
            }
            if !removed.isEmpty {
                Text("保存后会停止向所选硬盘分配新素材。已有原件仍保留在原处，设备连接不变。")
                    .foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
            }
        }
    }

    private var hasVolumes:Bool { !registered.isEmpty || !adding.isEmpty || !candidates.isEmpty }

    private func registeredRow(_ source:Source) -> some View {
        let uuid = m.demo ? source.id : m.cat.diskID(source)
        let disk = available.first { $0.uuid == uuid }
        let name = disk?.name ?? MountedDisk.root(of:source.path).map { ($0 as NSString).lastPathComponent }
            ?? (source.name as NSString).lastPathComponent
        let removing = removed.contains(source.id)
        let state:MountedDisk.Match? = m.demo ? (source.connected ? .matched : .offline) : m.cat.diskMatch(source,in:m.disks)
        let status:String
        if removing { status = "待停止分配" }
        else if state == .matched { status = disk == nil ? "不可用" : "已接入" }
        else { status = state?.label ?? "待核对" }
        return driveRow(name:name,status:status,active:state == .matched && disk != nil,
                        space:uuid.flatMap { diskSpace[$0] },action:removing ? "撤销" : "停止分配新素材") {
            if removing { removed.remove(source.id) } else { removed.insert(source.id) }
            error = ""
        }
    }

    private func volumeRow(_ disk:MountedDisk,selected:Bool) -> some View {
        let online = available.contains(disk)
        let known = m.cat.sources.contains {
            $0.storesOriginals(inSample:m.demo) && $0.medium == .disk && disk.uuid != nil &&
                (m.demo ? $0.id : m.cat.diskID($0)) == disk.uuid
        }
        let status = online ? (selected ? (known ? "待恢复分配" : "待添加") : known ? "已接入 · 已停止分配新素材" : "可添加") : "已断开"
        return driveRow(name:disk.name,status:status,active:online,space:disk.uuid.flatMap { diskSpace[$0] },
                        action:selected ? (known ? "撤销" : "取消添加") : (known ? "恢复分配新素材" : "添加移动硬盘")) {
            if selected { adding.removeAll { $0.uuid == disk.uuid } }
            else if online && !adding.contains(disk) { adding.append(disk) }
            error = ""
        }
    }

    private func driveRow(name:String,status:String,active:Bool,space:StorageCapacity?,action:String,
                          change:@escaping () -> Void) -> some View {
        VStack(spacing:0) {
            Divider()
            HStack(spacing:14) {
                DeviceArt(mac:false,online:active)
                VStack(alignment:.leading,spacing:4) {
                    Text(name).font(.system(size:15,weight:.semibold)).lineLimit(1).truncationMode(.middle).help(name)
                    Text(status).font(KeptUI.caption).foregroundStyle(Color.muted).lineLimit(2)
                }.frame(maxWidth:.infinity,alignment:.leading)
                if let space { StorageCapacityMeter(space:space,reserve:space.total/20).frame(width:258) }
                Button(action,action:change).buttonStyle(ActionStyle())
                    .frame(width:120,alignment:.trailing).accessibilityLabel(action+" "+name)
            }.frame(maxHeight:.infinity)
        }
    }

    private var monthPicker:some View {
        ChoiceSegments("优先留在本机",selection:$months,options:[Choice(6,"最近半年"),Choice(12,"最近一年")])
    }
    private var reservePicker:some View {
        ChoiceField("本机预留空间",selection:$reserve,options:reserveChoices.map { n in
            Choice(n,n == 0 ? "不额外预留" : sizeText(n))
        })
    }
    private var yearPicker:some View {
        let choices = Array(Set([1,2,3,5,10,years])).sorted()
        return ChoiceField("保留范围",selection:Binding<Int?>(
            get:{ scope == .all ? nil : years },
            set:{ value in
                scope = value == nil ? .all : .recent
                if let value { years = value }
            }
        ),options:[Choice(nil,"全部年份")] + choices.map { Choice(Optional($0),"近 \($0) 个自然年") })
    }
    private var preferences:some View {
        VStack(alignment:.leading,spacing:10) {
            if !onboarding { Text("存放规则").font(KeptUI.section) }
            VStack(spacing:0) {
                ruleRow("优先留在本机") { monthPicker }
                Divider()
                ruleRow("本机预留空间") { reservePicker }
                Divider()
                ruleRow("保留范围") { yearPicker }
            }.padding(.horizontal,18).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
            Text(ruleSummary+"调整范围不会自动删除文件。")
                .font(KeptUI.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            reserveWarning
        }
    }

    private func ruleRow<Field:View>(_ label:String,@ViewBuilder field:()->Field) -> some View {
        HStack {
            Text(label)
            Spacer()
            field().frame(width:208)
        }.frame(minHeight:52)
    }

    @ViewBuilder private var reserveWarning:some View {
        if let macSpace, macSpace.free < reserve {
            Label("本机可用空间低于预留值 "+capacityText(reserve-macSpace.free)+"，预计还可存入 0 GB。请调低预留值或释放本机空间。",systemImage:"exclamationmark.circle")
                .foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
                .padding(14).frame(maxWidth:.infinity,alignment:.leading)
                .background(Color.warn.opacity(0.07),in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
        }
    }

    private var footer:some View {
        HStack(spacing:16) {
            if onboarding {
                if m.guide == .storage {
                    Button("上一步") { m.guide = .sources }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                }
                Button("体验演示库") { m.perform { try m.openLibrary(true) } }
            } else {
                Button("取消") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            }
            Spacer()
            Button(onboarding ? (includesDisk ? "使用 Mac 和移动硬盘" : "先用这台 Mac") : "保存设置") { save() }
                .buttonStyle(ActionStyle(primary:true)).keyboardShortcut(.defaultAction)
                .disabled(disconnected || m.busy || m.importWorking)
        }
    }

    private var reserveChoices:[Int64] {
        Array(Set([0,5,10,20,30,50,80,100,150,200,500].map { Int64($0)*1_000_000_000 }+[reserve])).sorted()
    }
    private func load() {
        removed.removeAll()
        adding.removeAll()
        error = ""
        registered = []
        scope = m.cat.hotGroup?.scope ?? .recent
        years = m.cat.hotGroup?.years ?? 3
        if let settings = m.cat.storagePreferences ?? m.cat.current.hotStorage {
            registered = settings.diskIDs.compactMap { id in
                m.cat.sources.first { $0.id == id && $0.medium == .disk && $0.storesOriginals(inSample:m.demo) }
            }
            months = settings.recentMonths == 12 ? 12 : 6
            reserve = max(0,settings.reserveBytes)
        }
        m.refreshDisks()
        refreshVolumes()
    }
    private func refreshVolumes() {
        if m.demo {
            available = m.availableHotDisks
            diskSpace = Dictionary(uniqueKeysWithValues:available.compactMap(\.uuid).map { ($0,StorageCapacity(sampleMac:false)) })
            macSpace = StorageCapacity(sampleMac:true)
            return
        }
        available = m.availableHotDisks
        macSpace = StorageCapacity(m.store.root)
        var space = [String:StorageCapacity]()
        for disk in available {
            if let uuid = disk.uuid { space[uuid] = StorageCapacity(URL(fileURLWithPath:disk.root,isDirectory:true)) }
        }
        diskSpace = space
    }
    private func save() {
        guard !disconnected else { return }
        do {
            try m.saveManagedStorage(keeping:registered.filter { !removed.contains($0.id) },adding:adding,
                                     recentMonths:months,reserveBytes:reserve,years:years,scope:scope)
            if onEdit != nil { load() }
            else if onboarding { m.go(.all) }
            else { dismiss() }
            onSave?()
            if m.guide != .ready { m.note("存放规则已更新，已有原件未移动") }
        } catch { self.error = error.localizedDescription }
    }
}
