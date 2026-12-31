import SwiftUI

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
    var managed:Bool { rows.contains(where:\.isManagedOriginals) }

    static func sections(in catalog:Catalog,disks:[MountedDisk],group:GroupID) -> [Self] {
        let sources = catalog.sources.filter { $0.groupID == group && ($0.isManagedOriginals || $0.isApplePhotos) }
        let groups = Dictionary(grouping:sources) { source -> String in
            guard let root = MountedDisk.root(of:source.path) else { return "Mac" }
            return catalog.diskID(source) ?? root
        }
        return groups.compactMap { key, members -> Self? in
            let rows = members.sorted { $0.isManagedOriginals && !$1.isManagedOriginals }
            guard let first = rows.first else { return nil }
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
    @State private var capacity:StorageCapacity?
    @State private var collapsed = false
    @State private var showCapacity = false
    @State private var activation = 0

    private var subtitle:String {
        if !device.online {
            return device.match == .offline ? "仍可浏览已有预览" : "请在存储设置中核对硬盘"
        }
        if device.mac {
            return "优先存放最近 \(settings.recentMonths) 个月的原件"
        }
        return device.managed ? "移动硬盘" : "外部图库"
    }
    private var reserve:Int64 {
        if device.mac { return settings.reserveBytes }
        return device.managed ? (capacity?.total ?? 0) / 20 : 0
    }

    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:18) {
                Button {
                    withAnimation(.easeInOut(duration:0.16)) { collapsed.toggle() }
                } label:{
                    HStack(spacing:16) {
                        DeviceArt(mac:device.mac,online:device.online)
                        VStack(alignment:.leading,spacing:6) {
                            HStack(spacing:10) {
                                Text(device.name).font(.system(size:16,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                                if device.mac {
                                    if MacModel.current != .unknown {
                                        Text("本机").font(.system(size:11,weight:.medium))
                                            .foregroundStyle(Color.accentInk)
                                            .padding(.horizontal,7).padding(.vertical,2)
                                            .background(Color.accentInk.opacity(0.1),in:Capsule()).fixedSize()
                                    }
                                } else {
                                    HStack(spacing:5) {
                                        Circle().fill(device.online ? Color.accentInk : .muted).frame(width:6,height:6)
                                        Text(device.online ? "在线" : device.match == .offline ? "离线" : device.match.label)
                                            .font(.system(size:12)).foregroundStyle(Color.muted)
                                    }.fixedSize()
                                }
                            }
                            Text(subtitle).font(.system(size:12)).foregroundStyle(Color.muted).lineLimit(1)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.accessibilityLabel((collapsed ? "展开" : "收起")+device.name)
                if device.online, let capacity {
                    Button { showCapacity = true } label:{ meter(capacity) }
                        .frame(maxWidth:360)
                        .help("查看设备容量和预留空间")
                        .popover(isPresented:$showCapacity,arrowEdge:.bottom) { breakdown(capacity) }
                }
                Button {
                    withAnimation(.easeInOut(duration:0.16)) { collapsed.toggle() }
                } label:{
                    Image(systemName:collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size:11,weight:.semibold)).foregroundStyle(Color.muted)
                        .frame(width:22,height:32).contentShape(Rectangle())
                }.accessibilityLabel(collapsed ? "展开图库" : "收起图库")
            }.padding(.horizontal,20).frame(minHeight:86)
            if !collapsed {
                Divider().overlay(Color.edge)
                VStack(spacing:0) {
                    ForEach(device.rows) { source in
                        if source.id != device.rows.first?.id { Divider().padding(.leading,44) }
                        LocalLocationRow(m:m,source:source)
                    }
                }.padding(.horizontal,18).padding(.vertical,3).background(Color.plane.opacity(0.50))
            }
        }.background(Color.shelf,in:RoundedRectangle(cornerRadius:15))
            .clipShape(RoundedRectangle(cornerRadius:15))
            .overlay { RoundedRectangle(cornerRadius:15).strokeBorder(Color.edge).allowsHitTesting(false) }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                activation += 1
            }
            .task(id:Refresh(revision:m.cat.current.revision,activation:activation,mount:device.mount,match:device.match)) {
                guard device.online else { capacity = nil; showCapacity = false; return }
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

    private struct Refresh:Equatable {
        let revision:Int
        let activation:Int
        let mount:MountedDisk?
        let match:MountedDisk.Match
    }

    private func meter(_ space:StorageCapacity) -> some View {
        let low = space.free < reserve
        let used = min(1,max(0,1-Double(space.free)/Double(space.total)))
        let color = low ? Color.warn : Color.accentInk
        return VStack(spacing:9) {
            HStack(spacing:6) {
                Text("可用 "+sizeText(space.free)).fontWeight(.medium).foregroundStyle(low ? Color.warn : .ink)
                if low { Image(systemName:"exclamationmark.circle.fill").foregroundStyle(Color.warn) }
                Spacer()
                Text("共 "+sizeText(space.total)).foregroundStyle(Color.muted)
            }.font(.system(size:12)).monospacedDigit()
            GeometryReader { proxy in
                Capsule().fill(Color.track)
                    .overlay(alignment:.leading) {
                        Capsule().fill(LinearGradient(colors:[color.opacity(0.65),color],startPoint:.leading,endPoint:.trailing))
                            .frame(width:proxy.size.width*used)
                    }
            }.frame(height:6)
        }.padding(.vertical,8).contentShape(Rectangle())
            .accessibilityElement(children:.combine)
            .accessibilityValue("已用 \(Int(used*100))%")
    }

    private func breakdown(_ space:StorageCapacity) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Text(device.name).font(.headline).lineLimit(1)
            LabeledContent("设备已用",value:sizeText(max(0,space.total-space.free)))
            LabeledContent("设备可用",value:sizeText(space.free))
            if device.managed {
                LabeledContent("预留空间",value:sizeText(reserve))
                Divider()
                LabeledContent("预计还可存入",value:sizeText(max(0,space.free-reserve))).fontWeight(.medium)
                let rate = StorageInsights.growth(device.rows)
                if rate > 0 {
                    let months = Double(max(0,space.free-reserve))/Double(rate)
                    Text("近 90 天月均导入 "+sizeText(rate)+"，按此速度约可再用 "+String(format:"%.1f",months)+" 个月。")
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                } else {
                    Text("近 90 天缺少导入记录，暂不估算剩余月份。").font(.caption).foregroundStyle(Color.muted)
                }
            }
        }.monospacedDigit().padding(18).frame(width:270)
    }
}

// Small hardware illustrations help distinguish a volume from the libraries it contains.
private struct DeviceArt:View {
    let mac:Bool
    let online:Bool
    private let metal = LinearGradient(colors:[.white.opacity(0.94),Color(white:0.62),Color(white:0.80)],
                                       startPoint:.topLeading,endPoint:.bottomTrailing)
    var body:some View {
        ZStack {
            if mac {
                if MacModel.current != .unknown, let image = NSImage(named:NSImage.computerName) {
                    Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                        .frame(width:70,height:70)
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
        }.frame(width:60,height:42).opacity(online ? 1 : 0.64)
            .shadow(color:.black.opacity(0.16),radius:2,y:2).accessibilityHidden(true)
    }
}
