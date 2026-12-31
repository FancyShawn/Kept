import SwiftUI

// Capacity uses decimal file units throughout. A full disk has zero room for
// new imports even if the reserve exceeds the available byte count.
func capacityText(_ bytes:Int64) -> String {
    bytes <= 0 ? "0 GB" : sizeText(bytes)
}

extension StorageCapacity {
    func room(after reserve:Int64) -> String { capacityText(free-reserve) }
}

/// The fill and the leading label always show *used* space. Reserve is a
/// constraint on placement, never included in the used bytes.
struct StorageCapacityMeter:View {
    let total:Int64
    let free:Int64
    let reserve:Int64
    var estimate:Bool

    init(space:StorageCapacity,reserve:Int64) {
        self.init(total:space.total,free:space.free,reserve:reserve,estimate:false)
    }
    init(total:Int64,free:Int64,reserve:Int64,estimate:Bool) {
        self.total = total
        self.free = min(max(0,free),total)
        self.reserve = reserve
        self.estimate = estimate
    }

    var body:some View {
        let used = total-free
        let low = free < reserve
        let left = (estimate ? "预计已用 " : "已用 ")+capacityText(used)+" / "+capacityText(total)
        let right = "可用 "+capacityText(free)
        return VStack(spacing:7) {
            HStack(spacing:4) {
                Text(left)
                Spacer(minLength:2)
                if low { Image(systemName:"exclamationmark.circle").foregroundStyle(Color.warn) }
                Text(right).foregroundStyle(low ? Color.warn : .muted)
            }.font(KeptUI.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            GeometryReader { proxy in
                Capsule().fill(Color.edge).overlay(alignment:.leading) {
                    Capsule().fill((low ? Color.warn : Color.accentInk).opacity(0.8))
                        .frame(width:proxy.size.width*CGFloat(used)/CGFloat(max(total,1)))
                }
            }.frame(height:5)
        }.contentShape(Rectangle())
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(left+"，"+right)
            .accessibilityValue("预留 "+capacityText(reserve)+"，预计还可存入 "+capacityText(free-reserve))
    }
}

// One card per physical volume. Keep its identity separate from the paths
// and the Photos library IDs, including when a disk has been renamed.
struct StorageDeviceSection:Identifiable {
    let id:String
    let name:String
    let rows:[Source]
    let mount:MountedDisk?
    let match:MountedDisk.Match
    var mac:Bool { id == "Mac" }
    var online:Bool { match == .matched }
    var managed:Bool { rows.contains { !$0.isApplePhotos } }

    static func sections(in catalog:Catalog,disks:[MountedDisk],group:GroupID) -> [Self] {
        let sources = catalog.sources.filter {
            $0.groupID == group && ($0.storesOriginals(inSample:catalog.demo) || $0.isApplePhotos)
        }
        let groups = Dictionary(grouping:sources) { source -> String in
            // Sample volumes have no mount path. Never coalesce them into the Mac.
            if catalog.demo { return source.medium == .mac ? "Mac" : source.deviceID?.uuidString ?? source.id }
            guard let root = MountedDisk.root(of:source.path) else { return "Mac" }
            return catalog.diskID(source) ?? root
        }
        return groups.compactMap { key, members -> Self? in
            let rows = members.sorted { !$0.isApplePhotos && $1.isApplePhotos }
            guard let first = rows.first else { return nil }
            if catalog.demo {
                return Self(id:key,name:key == "Mac" ? MacModel.current.rawValue : first.name,
                            rows:rows,mount:nil,match:first.connected ? .matched : .offline)
            }
            let disk = disks.first { $0.uuid == key }
            var match = catalog.diskMatch(first,in:disks) ?? .matched
            if first.isApplePhotos, first.mountedPhotos(disks) != nil { match = .matched }
            let title = match == .matched ? disk?.name ?? first.photoDeviceName : first.photoDeviceName
            return Self(id:key,name:title,rows:rows,mount:disk,match:match)
        }.sorted {
            if $0.mac != $1.mac { return $0.mac }
            if $0.name == $1.name { return $0.id < $1.id }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

struct DeviceStorageCard:View {
    @ObservedObject var m:Model
    let device:StorageDeviceSection
    let settings:HotSettings
    var compact = false
    @State private var capacity:StorageCapacity?
    @State private var collapsed = true
    @State private var itemCount:Int?
    @State private var showCapacity = false
    @State private var activation = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var allocating:Bool {
        device.mac || device.rows.contains { settings.diskIDs.contains($0.id) }
    }
    private var subtitle:String {
        if !device.online {
            return device.match == .offline ? "离线 · 仍可浏览已有预览" : "请在存储设置中核对硬盘"
        }
        if !device.managed { return "外部图库 · 已接入" }
        if !allocating { return "已接入 · 已停止分配新素材" }
        if device.mac, let capacity { return "本机 · 预计还可存入 "+capacity.room(after:reserve) }
        return device.mac ? "本机" : "已接入"
    }

    private func toggleDetails() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration:0.15)) { collapsed.toggle() }
    }
    private var reserve:Int64 {
        if device.mac { return settings.reserveBytes }
        return device.managed ? (capacity?.total ?? 0) / 20 : 0
    }

    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:16) {
                Button(action:toggleDetails) {
                    HStack(spacing:16) {
                        DeviceArt(mac:device.mac,online:device.online)
                        VStack(alignment:.leading,spacing:4) {
                            Text(device.name).font(.system(size:15,weight:.semibold)).lineLimit(1)
                                .truncationMode(.middle).help(device.name)
                            StorageStatusLabel(text:subtitle+(itemCount.map { " · \($0) 项" } ?? ""),
                                               online:device.online ? true : (device.match == .offline ? false : nil))
                                .font(KeptUI.caption).foregroundStyle(Color.muted).monospacedDigit()
                                .lineLimit(2).fixedSize(horizontal:false,vertical:true)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.accessibilityLabel((collapsed ? "展开" : "收起")+device.name)
                    .accessibilityValue(subtitle+(itemCount.map { "，\($0) 项" } ?? ""))
                if m.demo, let source = device.rows.first {
                    Button(device.online ? "模拟断开" : "模拟接入") { m.toggleSampleConnection(source) }
                        .foregroundStyle(Color.accentInk).frame(minWidth:84,minHeight:32).contentShape(Rectangle())
                        .accessibilityLabel((device.online ? "模拟断开 " : "模拟接入 ")+device.name)
                }
                if device.online, let capacity {
                    Button { showCapacity = true } label:{
                        StorageCapacityMeter(space:capacity,reserve:reserve).padding(.vertical,8)
                    }.frame(minWidth:250,maxWidth:324).help("查看设备容量和预留空间")
                        .popover(isPresented:$showCapacity,arrowEdge:.bottom) { breakdown(capacity) }
                }
                Button(action:toggleDetails) {
                    Image(systemName:collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size:11,weight:.semibold)).foregroundStyle(Color.muted)
                        .frame(width:24,height:32).contentShape(Rectangle())
                }.accessibilityLabel((collapsed ? "展开" : "收起")+device.name+"的图库")
            }.padding(.horizontal,18).frame(minHeight:compact ? 68 : 76)
            if device.online, device.managed, allocating, let capacity, capacity.free < reserve {
                HStack(spacing:12) {
                    Label("低于预留值 "+capacityText(reserve-capacity.free)+"，预计还可存入 0 GB。请释放空间"+(device.mac ? "或调整规则。" : "。"),systemImage:"exclamationmark.circle")
                        .foregroundStyle(Color.warn)
                    Spacer(minLength:0)
                    if device.mac {
                        Button("调整规则") { m.settingsPage = .storage }.foregroundStyle(Color.accentInk)
                    }
                }.padding(.horizontal,18).padding(.bottom,12)
            }
            if !collapsed {
                Divider().overlay(Color.edge)
                VStack(spacing:0) {
                    ForEach(device.rows) { source in
                        if source.id != device.rows.first?.id { Divider().padding(.leading,44) }
                        LocalLocationRow(m:m,source:source)
                    }
                }.padding(.horizontal,18).padding(.vertical,3).background(Color.plane.opacity(0.50))
            }
        }
            .task(id:CountKey(library:m.cat.current.id,revision:m.cat.current.revision,sources:device.rows.map(\.id))) {
                itemCount = nil
                let sources = Set(device.rows.map(\.id)), items = m.all
                let count = await Task.detached(priority:.utility) {
                    items.reduce(0) { n,item in
                        let visible = item.deleted == nil && item.locations.contains {
                            sources.contains($0.source.id) && !item.releasedIDs.contains($0.source.id)
                        }
                        return visible ? n+1 : n
                    }
                }.value
                if !Task.isCancelled { itemCount = count }
            }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                activation += 1
            }
            .task(id:Refresh(library:m.cat.current.id,revision:m.cat.current.revision,activation:activation,mount:device.mount,match:device.match)) {
                guard device.online else { capacity = nil; showCapacity = false; return }
                if m.demo {
                    capacity = StorageCapacity(sampleMac:device.mac)
                    return
                }
                let root = m.store.root, volume = device.mount, internalDisk = device.mac
                let space = await Task.detached(priority:.utility) { () -> StorageCapacity? in
                    if internalDisk { return StorageCapacity(root) }
                    // Never inspect a remembered directory or an arbitrary network share.
                    guard let volume, let uuid = volume.uuid,
                          MountedDisk.match(volume.root,expected:uuid,in:MountedDisk.list()) == .matched else { return nil }
                    return StorageCapacity(URL(fileURLWithPath:volume.root,isDirectory:true))
                }.value
                if !Task.isCancelled { capacity = space }
            }
    }

    private struct CountKey:Equatable {
        let library:UUID
        let revision:Int
        let sources:[String]
    }

    private struct Refresh:Equatable {
        let library:UUID
        let revision:Int
        let activation:Int
        let mount:MountedDisk?
        let match:MountedDisk.Match
    }

    private func breakdown(_ space:StorageCapacity) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Text(device.name).font(.headline).lineLimit(1)
            StorageCapacityMeter(space:space,reserve:reserve)
            if let itemCount { LabeledContent("图库素材",value:"\(itemCount) 项") }
            if device.managed {
                if device.mac {
                    LabeledContent("优先留在本机",value:settings.recentMonths == 12 ? "最近一年" : "最近半年")
                }
                LabeledContent("预留空间",value:capacityText(reserve))
                Divider()
                if !allocating { Text("已停止分配新素材，已有原件仍保留在盘上。").foregroundStyle(Color.muted) }
                LabeledContent(allocating ? "预计还可存入" : "扣除预留后可用",value:space.room(after:reserve)).fontWeight(.medium)
                let rate = StorageInsights.growth(device.rows)
                if rate > 0 {
                    let months = Double(max(0,space.free-reserve))/Double(rate)
                    Text("近 90 天月均导入 "+sizeText(rate)+"，按此速度约可再用 "+String(format:"%.1f",months)+" 个月。")
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                } else {
                    Text("近 90 天缺少导入记录，暂不估算剩余月份。").font(.caption).foregroundStyle(Color.muted)
                }
            }
        }.monospacedDigit().padding(18).frame(width:320)
    }
}

// Small hardware illustrations help distinguish a volume from the libraries it contains.
struct DeviceArt:View {
    let mac:Bool
    let online:Bool
    private let metal = LinearGradient(colors:[.white.opacity(0.94),Color(white:0.62),Color(white:0.80)],
                                       startPoint:.topLeading,endPoint:.bottomTrailing)
    var body:some View {
        ZStack {
            if mac {
                if MacModel.current != .unknown, let image = NSImage(named:NSImage.computerName) {
                    Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                        .frame(width:56,height:56)
                } else {
                    Image(systemName:MacModel.current.symbol).font(.system(size:32))
                        .foregroundStyle(Color.muted)
                }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius:6).fill(Color(white:0.27)).frame(width:49,height:31).offset(y:5)
                    RoundedRectangle(cornerRadius:6).fill(metal)
                        .overlay { RoundedRectangle(cornerRadius:6).strokeBorder(.white.opacity(0.42),lineWidth:0.7) }
                        .frame(width:49,height:30).offset(y:-2)
                    HStack(spacing:2) {
                        ForEach(0..<6,id:\.self) { _ in Capsule().fill(.black.opacity(0.5)).frame(width:1.5,height:3) }
                        Spacer()
                        Circle().fill(online ? .mint : Color(white:0.6)).frame(width:3,height:3)
                    }.frame(width:37).offset(y:16.5)
                }
            }
        }.frame(width:48,height:42).opacity(online ? 1 : 0.64)
            .shadow(color:.black.opacity(0.16),radius:2,y:2).accessibilityHidden(true)
    }
}
