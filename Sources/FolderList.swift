import SwiftUI

struct FolderList:View {
    @ObservedObject var m:Model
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
                Text((m.demo ? "演示库" : m.cat.current.name)+" · \(list.count) 个目录")
                    .font(.headline)
                Spacer()
                if !disks.isEmpty {
                    Menu {
                        Button("全部位置") { selectedDisk = nil }
                        ForEach(disks,id:\.root) { disk in
                            Button(disk.name) { selectedDisk = disk.uuid }
                        }
                    } label: {
                        HStack(spacing:6) {
                            Image(systemName:"externaldrive")
                            Text(active?.name ?? "按硬盘筛选").lineLimit(1).truncationMode(.middle)
                            Image(systemName:"chevron.down").font(.caption2)
                        }.foregroundStyle(active == nil ? Color.muted : Color.accentInk)
                    }.menuIndicator(.hidden).frame(maxWidth:160).help("按已接入的硬盘筛选目录")
                }
            }
            if list.isEmpty {
                VStack(spacing:10) {
                    Image(systemName:"folder").font(.system(size:28))
                    Text("没有可维护的位置").font(.headline)
                    Text("如果撤回了某个位置，可在下方恢复。")
                }.frame(maxWidth:.infinity,minHeight:140).foregroundStyle(Color.muted)
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            } else {
                ScrollView {
                    VStack(spacing:0) {
                        ForEach(list) { source in
                            if source.id != list.first?.id { Divider() }
                            row(source)
                        }
                    }.padding(.horizontal,14)
                }.frame(height:min(CGFloat(list.count)*86,346))
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            }
            if let previous = m.undoDirectory {
                HStack {
                    Text("已撤回「"+previous.name+"」").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("恢复上次撤回") { attempt { try m.restoreDirectory() } }
                        .foregroundStyle(Color.accentInk).help("重启后也可恢复本库最近一次撤回的目录")
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true) }
            Text("撤回只移除本库里的位置记录，原件和备份保留。插盘只识别硬盘，文件变化需手动核对。")
                .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
        }
        .onAppear { m.refreshDisks() }
        .alert("撤回已有位置「"+(removal?.name ?? "")+"」？",isPresented:Binding(get:{removal != nil},set:{if !$0 { removal = nil }}),presenting:removal) { source in
            Button("取消",role:.cancel) {}
            Button("撤回位置",role:.destructive) { attempt { try m.withdrawDirectory(source.id) } }
        } message:{ source in
            Text((source.path.isEmpty ? "" : source.path+"\n\n")+"\(impact)不会删除原文件、备份或缓存。可恢复本库最近一次撤回的目录，重启后仍有效。")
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
        let count = s.inventory.map { "\($0.files.count) 个文件" } ?? (s.copies.isEmpty ? "未扫描" : "\(s.catalogView.copies.count) 项")
        return HStack(spacing:12) {
            Image(systemName:state == nil ? s.symbol : "externaldrive").font(.system(size:19))
                .foregroundStyle(state == .matched ? Color.accentInk : Color.muted).frame(width:26)
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:8) {
                    Text(s.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(count).font(.caption).foregroundStyle(Color.muted).fixedSize()
                }
                Text(m.demo ? "示例目录" : s.path).font(.callout).foregroundStyle(Color.muted)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(s.path)
                HStack(spacing:8) {
                    Text(label).foregroundStyle(state == .matched ? Color.accentInk : (state == nil || state == .offline ? Color.muted : Color.warn))
                    if case .moved(let path) = state {
                        Button("更新路径…") { newPath = path; binding = s }.foregroundStyle(Color.accentInk).help(path)
                        Text(path).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted).help(path)
                    } else if state == .unknown {
                        Button("确认硬盘…") { newPath = s.path; binding = s }.foregroundStyle(Color.accentInk)
                    } else if let group = m.cat.group(s.groupID) {
                        Text("·  "+group.name).foregroundStyle(Color.muted).lineLimit(1)
                    }
                }.font(.caption)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if m.cat.photoLibrary && !s.isApplePhotos && s.inventory == nil {
                Button("归属…") { m.proposed = s }
                    .foregroundStyle(Color.accentInk).disabled(m.busy || m.importWorking)
                    .help("调整年份、项目及排除规则，使用本机索引")
            }
            Button("查看") { m.panel = nil; m.go(.all,source:s.id) }
                .foregroundStyle(Color.accentInk).help("只看此目录的素材")
            Button("撤回位置") {
                impact = ""
                if m.cat.photoLibrary {
                    let ids = m.disappearingAfterWithdrawal(s.id)
                    let linked = m.all.filter { ids.contains($0.id) && $0.project != nil }.count
                    impact = "\(ids.count) 项将从相册隐藏，其中 \(linked) 项属于项目。其他位置仍有记录的素材会保留。\n\n"
                }
                removal = s
            }.foregroundStyle(Color.muted).disabled(m.busy || m.importWorking)
        }.frame(height:86)
    }
}
