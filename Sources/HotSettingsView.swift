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
    @State private var macSpace:Space?
    @State private var diskSpace = [String:Space]()
    @State private var months = 6
    @State private var reserve:Int64 = 50_000_000_000
    @State private var years = 3
    @State private var error = ""

    private static let mark = Bundle.main.url(forResource:"KeptMark",withExtension:"png")
        .flatMap { NSImage(contentsOf:$0) }

    private struct Space {
        let total:Int64
        let free:Int64
        var label:String { "可用 "+sizeText(free)+" / "+sizeText(total) }
        init?(_ root:URL) {
            guard let v = try? root.resourceValues(forKeys:[.volumeAvailableCapacityKey,.volumeTotalCapacityKey]),
                  let total = v.volumeTotalCapacity, total > 0, let free = v.volumeAvailableCapacity else { return nil }
            self.total = Int64(total)
            self.free = Int64(free)
        }
    }

    // Keep the names of pending volumes visible if one is disconnected.
    // Never silently substitute a different drive mounted under the same name.
    private var candidates:[MountedDisk] {
        let used = Set(registered.compactMap { m.cat.diskID($0) } + adding.compactMap(\.uuid))
        return available.filter { disk in disk.uuid.map { !used.contains($0) } ?? false }
    }
    private var disconnected:Bool { adding.contains { !available.contains($0) } }
    private var changed:Bool {
        guard let settings = m.cat.hotSettings else { return false }
        return !adding.isEmpty || !removed.isEmpty || months != settings.recentMonths ||
            reserve != settings.reserveBytes || years != (m.cat.hotGroup?.years ?? 3)
    }

    var body:some View {
        Group {
            if onEdit != nil {
                settingsContent.onChange(of:changed) { _, dirty in onEdit?(dirty) }
            } else {
                dialog
            }
        }
        .onAppear { load() }
        .onChange(of:m.disks) { _,_ in refreshVolumes() }
    }

    private var settingsContent:some View {
        VStack(alignment:.leading,spacing:20) {
            HStack(spacing:12) {
                Text("热存储").font(.system(size:24,weight:.bold))
                Spacer()
                if changed {
                    Button("撤销更改") { load() }.foregroundStyle(Color.muted)
                }
                Button("保存更改") { save() }
                    .buttonStyle(ActionStyle(primary:changed && !disconnected))
                    .keyboardShortcut("s")
                    .disabled(!changed || disconnected || m.busy || m.importWorking)
                    .opacity(changed && !disconnected ? 1 : 0.5)
            }
            validation
            deviceList
            VStack(alignment:.leading,spacing:10) {
                Text("存放规则").font(.headline)
                VStack(spacing:0) {
                    HStack {
                        Text("Mac 优先存放")
                        Spacer()
                        monthPicker.frame(width:202)
                    }.frame(minHeight:52)
                    Divider()
                    HStack {
                        Text("Mac 预留空间")
                        Spacer()
                        reservePicker.buttonStyle(.bordered).frame(width:156)
                    }.frame(minHeight:52)
                    Divider()
                    HStack {
                        Text("热存储保留范围")
                        Spacer()
                        yearPicker.buttonStyle(.bordered).frame(width:156)
                    }.frame(minHeight:52)
                }.padding(.horizontal,18).background(Color.shelf,in:RoundedRectangle(cornerRadius:12))
                Text("保留范围用于核对副本，在册不会自动删除原件。").font(.callout).foregroundStyle(Color.muted)
            }
        }
    }

    @ViewBuilder private var validation:some View {
        if disconnected {
            Text("待添加的硬盘已断开或名称有变，请重新接入，或先移除后再保存。")
                .font(.callout).foregroundStyle(Color.warn)
        } else if !error.isEmpty {
            Text(error).font(.callout).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
        }
    }

    private var dialog:some View {
        VStack(alignment:.leading,spacing:15) {
            header
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    deviceList
                    if m.usesPreviousMacLocation {
                        Label("原有文件保留在原处，新导入将使用专属图库。",systemImage:"info.circle")
                            .foregroundStyle(Color.warn).font(.callout)
                    }
                    preferences
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            validation
            Divider()
            footer
        }.frame(width:608,height:min(532,(NSScreen.main?.visibleFrame.height ?? 800)-148))
            .padding(26).background(Color.shelf,in:RoundedRectangle(cornerRadius:onboarding ? 20 : 0))
            .overlay { if onboarding { RoundedRectangle(cornerRadius:20).strokeBorder(Color.edge) } }
            .buttonStyle(.plain).tint(.accentInk)
    }

    private var header:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:10) {
                if let mark = Self.mark {
                    Image(nsImage:mark).resizable().interpolation(.high).scaledToFit()
                        .frame(width:34,height:34).accessibilityHidden(true)
                }
                Text("在册").font(.system(size:22,weight:.semibold))
                Text("Kept").font(.system(size:16,weight:.medium)).foregroundStyle(Color.muted)
                Divider().frame(height:22).padding(.horizontal,4)
                Text(onboarding ? "配置热存储" : "热存储设置").font(.system(size:21,weight:.semibold))
            }
            Text("Mac 和移动硬盘一起存放原件。硬盘离线时，仍可在 Mac 浏览预览。")
                .font(.system(size:13)).foregroundStyle(Color.muted)
        }
    }

    private var deviceList:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:14) {
                Image(systemName:"desktopcomputer").font(.system(size:22,weight:.medium))
                    .foregroundStyle(Color.accentInk).frame(width:42,height:42)
                    .background(Color.accentInk.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:9) {
                    HStack(spacing:10) {
                        Text("Mac 本机").font(.headline)
                        Label("由在册管理",systemImage:"checkmark.circle.fill")
                            .foregroundStyle(Color.accentInk).font(.callout)
                        Spacer()
                        if let macSpace { Text(macSpace.label).font(.callout).foregroundStyle(Color.muted) }
                    }
                    if let macSpace {
                        GeometryReader { proxy in
                            let used = min(1,max(0,1-Double(macSpace.free)/Double(macSpace.total)))
                            Capsule().fill(Color.track).overlay(alignment:.leading) {
                                Capsule().fill(Color.accentInk.opacity(0.84)).frame(width:proxy.size.width*used)
                            }
                        }.frame(height:5)
                    }
                }
            }.padding(15).background(Color.surface,in:RoundedRectangle(cornerRadius:12))

            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:9) {
                    Image(systemName:"externaldrive").foregroundStyle(Color.muted)
                    Text("移动硬盘").font(.headline)
                    Text("可选").font(.caption).foregroundStyle(Color.muted)
                    Spacer()
                    Button {
                        m.refreshDisks()
                        refreshVolumes()
                    } label: { Label("刷新",systemImage:"arrow.clockwise") }
                        .foregroundStyle(Color.muted).font(.callout)
                }.frame(height:42)
                ForEach(registered) { source in registeredRow(source) }
                ForEach(adding,id:\.uuid) { disk in volumeRow(disk,selected:true) }
                ForEach(candidates,id:\.uuid) { disk in volumeRow(disk,selected:false) }
                if registered.isEmpty && adding.isEmpty && candidates.isEmpty {
                    Text("未检测到可添加的移动硬盘。可以先使用 Mac，接入硬盘后再添加。")
                        .foregroundStyle(Color.muted).font(.callout).padding(.bottom,14)
                }
            }.padding(.horizontal,16).background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            if !adding.isEmpty || onEdit == nil {
                Text("保存后，在册会在所选硬盘的根目录创建或识别「\(ManagedLocation.packageName)」。")
                    .font(.callout).foregroundStyle(Color.muted)
            }
            if !removed.isEmpty {
                Text("移除后不再向该盘分配新素材，已有原件仍保留在盘上。")
                    .foregroundStyle(Color.warn).font(.callout)
            }
        }
    }

    private func registeredRow(_ source:Source) -> some View {
        let uuid = m.cat.diskID(source)
        let disk = available.first { $0.uuid == uuid }
        let name = disk?.name ?? MountedDisk.root(of:source.path).map { ($0 as NSString).lastPathComponent }
            ?? (source.name as NSString).lastPathComponent
        let removing = removed.contains(source.id)
        let state = m.cat.diskMatch(source,in:m.disks)
        let status:String
        if removing { status = "待移除" }
        else if state == .matched { status = disk == nil ? "不可用" : "已接入" }
        else { status = state?.label ?? "待核对" }
        return driveRow(name:name,status:status,active:!removing && state == .matched && disk != nil,
                        space:uuid.flatMap { diskSpace[$0] },action:removing ? "撤销移除" : "移除") {
            if removing { removed.remove(source.id) } else { removed.insert(source.id) }
            error = ""
        }
    }

    private func volumeRow(_ disk:MountedDisk,selected:Bool) -> some View {
        let online = available.contains(disk)
        let status = online ? (selected ? "待添加" : "可添加") : "已断开"
        return driveRow(name:disk.name,status:status,active:online,space:disk.uuid.flatMap { diskSpace[$0] },
                        action:selected ? "移除" : "添加") {
            if selected { adding.removeAll { $0.uuid == disk.uuid } }
            else if online && !adding.contains(disk) { adding.append(disk) }
            error = ""
        }
    }

    private func driveRow(name:String,status:String,active:Bool,space:Space?,action:String,
                          change:@escaping () -> Void) -> some View {
        VStack(spacing:0) {
            Divider()
            HStack(spacing:10) {
                Circle().fill(active ? Color.accentInk : Color.muted).frame(width:6,height:6)
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(name)
                Text(status).font(.caption).foregroundStyle(active ? Color.accentInk : Color.muted)
                Spacer()
                if let space { Text(space.label).font(.caption).foregroundStyle(Color.muted) }
                Button(action,action:change).foregroundStyle(action == "移除" ? Color.muted : Color.accentInk)
                    .frame(minWidth:48,alignment:.trailing).accessibilityLabel(action+" "+name)
            }.frame(height:39)
        }
    }

    private var monthPicker:some View {
        Picker("Mac 优先存放",selection:$months) {
            Text("最近半年").tag(6)
            Text("最近一年").tag(12)
        }.labelsHidden().pickerStyle(.segmented)
    }
    private var reservePicker:some View {
        Picker("Mac 预留空间",selection:$reserve) {
            ForEach(reserveChoices,id:\.self) { n in
                Text(n == 0 ? "不额外预留" : sizeText(n)).tag(n)
            }
        }.labelsHidden()
    }
    private var yearPicker:some View {
        Picker("热存储保留范围",selection:$years) {
            ForEach(Array(Set([1,2,3,5,10,years])).sorted(),id:\.self) { n in
                Text("近 \(n) 个自然年").tag(n)
            }
        }.labelsHidden()
    }
    private var preferences:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:18) {
                VStack(alignment:.leading,spacing:7) {
                    Text("Mac 优先存放")
                    monthPicker
                }.frame(maxWidth:.infinity,alignment:.leading)
                VStack(alignment:.leading,spacing:7) {
                    Text("Mac 预留空间")
                    reservePicker
                }.frame(width:138,alignment:.leading)
                VStack(alignment:.leading,spacing:7) {
                    Text("热存储保留范围")
                    yearPicker
                }.frame(width:146,alignment:.leading)
            }.padding(16).background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            Text("保留范围用于检查副本，不会自动删除原件。").font(.callout).foregroundStyle(Color.muted)
        }
    }

    private var footer:some View {
        HStack(spacing:16) {
            if onboarding {
                Button("体验演示库") { m.perform { try m.openLibrary(true) } }
            } else {
                Button("取消") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            }
            Spacer()
            Button(onboarding ? "完成设置" : "保存设置") { save() }
                .buttonStyle(ActionStyle(primary:true)).keyboardShortcut(.defaultAction)
                .disabled(disconnected || m.busy || m.importWorking)
                .opacity(disconnected ? 0.55 : 1)
        }
    }

    private var reserveChoices:[Int64] {
        Array(Set([0,5,10,20,30,50,80,100,200,500].map { Int64($0)*1_000_000_000 }+[reserve])).sorted()
    }
    private func load() {
        removed.removeAll()
        adding.removeAll()
        error = ""
        years = m.cat.hotGroup?.years ?? 3
        if let settings = m.cat.hotSettings ?? m.cat.current.hotStorage {
            registered = settings.diskIDs.compactMap { id in
                m.cat.sources.first { $0.id == id && $0.medium == .disk && $0.isManagedOriginals }
            }
            months = settings.recentMonths == 12 ? 12 : 6
            reserve = max(0,settings.reserveBytes)
        }
        m.refreshDisks()
        refreshVolumes()
    }
    private func refreshVolumes() {
        available = m.availableHotDisks
        macSpace = Space(m.store.root)
        var space = [String:Space]()
        for disk in available {
            if let uuid = disk.uuid { space[uuid] = Space(URL(fileURLWithPath:disk.root,isDirectory:true)) }
        }
        diskSpace = space
    }
    private func save() {
        guard !disconnected else { return }
        do {
            try m.saveManagedStorage(keeping:registered.filter { !removed.contains($0.id) },adding:adding,
                                     recentMonths:months,reserveBytes:reserve,years:years)
            if onEdit != nil { load() }
            else if onboarding { m.go(.all) }
            else { dismiss() }
            onSave?()
            m.note("热存储已更新")
        } catch { self.error = error.localizedDescription }
    }
}
