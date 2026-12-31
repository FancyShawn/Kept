import SwiftUI

struct FolderList:View {
    @ObservedObject var m:Model
    var embedded = false
    @State private var removal:Source?
    @State private var impact = ""
    @State private var binding:Source?
    @State private var newPath = ""
    @State private var error = ""
    @State private var selectedDisk:String?

    private var folders:[Source] {
        m.existingLocations
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
    private func attempt(_ operation:() throws -> Void) {
        do { try operation(); error = "" }
        catch { self.error = error.localizedDescription }
    }
    var body:some View {
        let all = folders
        let disks = m.disks.filter { disk in
            guard let uuid = disk.uuid, m.disks.filter({$0.uuid == uuid}).count == 1 else { return false }
            return all.contains { !$0.remote && m.cat.diskID($0) == uuid && MountedDisk.root(of:$0.path) != nil }
        }
        let active = disks.first { $0.uuid == selectedDisk }
        let list = all.filter { active == nil || (!$0.remote && m.cat.diskID($0) == active?.uuid) }
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(embedded ? "位置维护" : m.cat.current.name).font(.headline)
                Spacer()
                if !disks.isEmpty && all.count > 1 {
                    ChoiceMenu(label:"按硬盘筛选",value:active?.name ?? "按硬盘筛选",icon:"externaldrive",
                               tint:active == nil ? .muted : .accentInk) {
                        MenuChoices("硬盘",selection:Binding(get:{ active?.uuid },set:{ selectedDisk = $0 })) {
                            Text("全部位置").tag(nil as String?)
                            ForEach(disks,id:\.root) { disk in Text(disk.name).tag(disk.uuid) }
                        }
                    }.frame(maxWidth:172).help("按已接入的硬盘筛选目录")
                }
            }
            if !list.isEmpty {
                let rows = VStack(spacing:0) {
                    ForEach(list) { source in
                        if source.id != list.first?.id { Divider() }
                        row(source)
                    }
                }.padding(.horizontal,16)
                if embedded {
                    rows.background(Color.shelf,in:RoundedRectangle(cornerRadius:12))
                } else {
                    KeptScrollView(gutter:.padded) { rows }.frame(height:min(CGFloat(list.count)*86,346))
                        .background(Color.surface,in:RoundedRectangle(cornerRadius:12))
                }
            }
            if let previous = m.undoDirectory {
                HStack {
                    Text("已移除「"+(m.cat.current.lastWithdrawal?.members.map { $0.source.name }.joined(separator:" + ") ?? previous.name)+"」").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("撤销移除") { attempt { try m.restoreDirectory() } }
                        .foregroundStyle(Color.accentInk).help("恢复本库最近一次移除的位置")
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true) }
        }
        .onAppear { if !embedded { m.refreshDisks() } }
        .alert("移除位置「"+(removal?.name ?? "")+"」？",isPresented:Binding(get:{removal != nil},set:{if !$0 { removal = nil }}),presenting:removal) { source in
            Button("取消",role:.cancel) {}
            Button("移除位置",role:.destructive) { attempt { try m.withdrawDirectory(source.id) } }
        } message:{ source in
            Text((source.path.isEmpty ? "" : source.path+"\n\n")+"\(impact)不会删除原文件、备份或缓存。可撤销最近一次移除。")
        }
        .alert("确认这是原来的硬盘？",isPresented:Binding(get:{binding != nil},set:{if !$0 { binding = nil }}),presenting:binding) { source in
            Button("取消",role:.cancel) {}
            Button("确认") { attempt { try m.confirmDisk(source.id,at:newPath) } }
        } message:{ source in
            let linked = m.cat.enclosingDevice(source)?.root.isEmpty == false
            Text(source.path == newPath ?
                "旧记录没有卷标识。请核对「\(newPath)」确实在原盘上。确认后会在 Mac 记住当前硬盘，不会扫描文件。" :
                "\(source.path)\n→ \(newPath)\n\n"+(linked ? "将核对介质身份并更新关联目录的路径，可能涉及其他资产库。" : "只更新本机路径，不移动文件。"))
        }
    }

    private func row(_ s:Source) -> some View {
        let state = m.cat.diskMatch(s,in:m.disks)
        let label = state?.label ?? (m.demo ? s.accessLabel(demo:true) : (s.medium ?? .folder).rawValue)
        return HStack(spacing:12) {
            Image(systemName:state == nil ? s.symbol : "externaldrive").font(.system(size:19))
                .foregroundStyle(state == .matched ? Color.accentInk : Color.muted).frame(width:26)
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:8) {
                    Text(s.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    Text(label).font(.caption).foregroundStyle(state == .matched ? Color.accentInk : (state == nil || state == .offline ? Color.muted : Color.warn))
                    if case .moved(let path) = state {
                        Button("更新路径") { newPath = path; binding = s }.foregroundStyle(Color.accentInk).help(path)
                    } else if state == .unknown {
                        Button("确认硬盘") { newPath = s.path; binding = s }.foregroundStyle(Color.accentInk)
                    }
                }
                Text(s.inPlace == true ? "原地建库 · "+(s.path.isEmpty ? s.name : s.path) : s.path).font(.callout).foregroundStyle(Color.muted)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(s.path)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if m.cat.photoLibrary && !s.isApplePhotos && s.inventory == nil {
                Button(s.inPlace == true ? "重新扫描" : "目录归属") { m.proposed = s; m.panel = .folder }
                    .foregroundStyle(Color.accentInk).disabled(m.busy || m.importWorking)
                    .help("调整年份、相册及排除规则，使用本机索引")
            }
            if !embedded {
                Button("查看") { m.panel = nil; m.go(.all,source:s.id) }
                    .foregroundStyle(Color.accentInk).help("只看此目录的素材")
            }
            if !embedded || !s.isApplePhotos {
                Button("移除位置") {
                    impact = ""
                    if m.cat.photoLibrary {
                        let ids = m.disappearingAfterWithdrawal(s.id)
                        let linked = m.all.filter { ids.contains($0.id) && !$0.projects.isEmpty }.count
                        impact = "\(ids.count) 项将从相册隐藏，其中 \(linked) 项属于相册。其他位置仍有记录的素材会保留。\n\n"
                    }
                    removal = s
                }.foregroundStyle(Color.muted).disabled(m.busy || m.importWorking)
            }
        }.frame(height:embedded ? 64 : 86)
    }
}
