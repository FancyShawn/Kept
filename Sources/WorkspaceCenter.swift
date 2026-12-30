import SwiftUI
import UniformTypeIdentifiers

private enum WorkspaceSheet:Identifiable {
    case library(AssetLibrary), device(StorageDevice)
    var id:UUID {
        switch self {
        case .library(let l): return l.id
        case .device(let d): return d.id
        }
    }
}

struct WorkspaceCenter:View {
    @ObservedObject var m:Model
    @State private var editor:WorkspaceSheet?
    @State private var result = ""
    @State private var failure = false

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("资产库与介质").font(.system(size:24,weight:.bold))
                Spacer()
            }.padding(.top,35)
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:230),spacing:14)],spacing:14) {
                        ForEach(m.cat.libraries) { library in libraryCard(library) }
                    }
                    let managed = m.cat.mainLibrary.sources.filter { $0.isManagedOriginals && $0.deviceID == nil }
                    HStack {
                        Text("存储介质").font(.system(size:18,weight:.semibold))
                        Text("\(managed.count + m.cat.devices.count)").foregroundStyle(Color.muted)
                        Spacer()
                        if !m.demo {
                            Button("读取身份…") { identify() }.buttonStyle(ActionStyle())
                        }
                        Button("登记介质") { editor = .device(StorageDevice(name:"",medium:.disk)) }
                            .buttonStyle(ActionStyle(primary:true))
                    }.padding(.top,10)
                    Text(m.demo ? "演示区仅模拟关联。切换到个人库后，可在选定的根目录写入介质元数据。" :
                         "只有点击写入才会在根目录更新 \(DeviceMetadata.relativePath)。")
                        .foregroundStyle(Color.muted).font(.callout)
                    if m.cat.devices.isEmpty && managed.isEmpty {
                        VStack(spacing:13) {
                            Image(systemName:"externaldrive.badge.plus").font(.system(size:32)).foregroundStyle(Color.accentInk)
                            Text("登记你的第一块介质").font(.headline)
                            Text("先在主相册的存储管理中添加位置，再将同一块盘上的位置关联起来。")
                                .foregroundStyle(Color.muted)
                        }.padding(35).frame(maxWidth:.infinity).background(Color.shelf,in:RoundedRectangle(cornerRadius:13))
                    } else {
                        VStack(spacing:0) {
                            ForEach(managed) { source in
                                HStack(spacing:15) {
                                    Image(systemName:(source.medium ?? .mac).icon).font(.system(size:19)).foregroundStyle(Color.accentInk)
                                        .frame(width:39,height:39).background(Color.accentInk.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                                    VStack(alignment:.leading,spacing:6) {
                                        Text(source.name).font(.system(size:14,weight:.semibold))
                                        Text(m.cat.mainLibrary.name+" · 热存储").font(.callout).foregroundStyle(Color.muted)
                                    }
                                    Spacer()
                                    Button("存储管理") { m.organizing = false; m.managing = true }.foregroundStyle(Color.accentInk)
                                }.padding(15)
                                if source.id != managed.last?.id || !m.cat.devices.isEmpty { Divider() }
                            }
                            ForEach(m.cat.devices) { d in
                                if d.id != m.cat.devices.first?.id { Divider() }
                                deviceRow(d)
                            }
                        }.background(Color.shelf,in:RoundedRectangle(cornerRadius:13))
                    }
                    let missing = m.cat.mainLibrary.sources.filter { !$0.isManagedOriginals && $0.deviceID == nil && $0.medium != .phone }
                    if !missing.isEmpty {
                        Text("尚未关联 · "+missing.map(\.name).joined(separator:"、"))
                            .foregroundStyle(Color.warn).font(.callout).textSelection(.enabled)
                    }
                }.padding(.bottom,16)
            }
            Divider()
            HStack {
                if m.writingMetadata { ProgressView().controlSize(.small) }
                Text(result.isEmpty ? "介质文件只记录本介质的清单与同步情况。" : result)
                    .font(.callout).foregroundStyle(failure ? Color.warn : Color.muted).textSelection(.enabled).lineLimit(3)
                Spacer()
                if m.demo {
                    Button("切换到个人库") { m.perform { try m.openLibrary(false); m.organizing = true } }.foregroundStyle(Color.accentInk)
                }
            }.frame(minHeight:36).padding(.bottom,10)
        }.padding(.horizontal,26).background(Color.plane).disabled(m.busy)
        .sheet(item:$editor) { item in
            switch item {
            case .library(let library): LibraryEditor(m:m,library:library)
            case .device(let device): DeviceEditor(m:m,device:device)
            }
        }
    }

    private func libraryCard(_ lib:AssetLibrary) -> some View {
        let active = lib.id == m.cat.mainLibrary.id
        return VStack(alignment:.leading,spacing:14) {
            HStack {
                Image(systemName:lib.kind.symbol).font(.system(size:19))
                    .foregroundStyle(lib.kind == .photos ? Color.accentInk : Color.infoInk)
                if active { Text("当前").font(.caption).foregroundStyle(Color.accentInk) }
                Spacer()
                if active {
                    Button { editor = .library(lib) } label:{ Image(systemName:"pencil").padding(5) }
                        .help("编辑资产库").accessibilityLabel("编辑资产库 "+lib.name).foregroundStyle(Color.muted)
                }
            }
            Button {
                m.switchLibrary(lib.id)
            } label:{
                VStack(alignment:.leading,spacing:7) {
                    HStack {
                        Text(lib.name).font(.system(size:17,weight:.semibold)).lineLimit(1)
                        Spacer()
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)
                    }
                    Text(active ? "\(lib.visiblePhotoCount) 项素材  ·  \(lib.sources.count) 个位置" : "开发中")
                        .font(.callout).foregroundStyle(Color.muted)
                }.contentShape(Rectangle())
            }.accessibilityLabel("打开资产库 "+lib.name)
        }.padding(17).background(active ? Color.accentInk.opacity(0.075) : Color.shelf,in:RoundedRectangle(cornerRadius:13))
            .overlay { RoundedRectangle(cornerRadius:13).strokeBorder(active ? Color.accentInk.opacity(0.5) : Color.edge) }
    }

    private func deviceRow(_ d:StorageDevice) -> some View {
        let linked = m.cat.links(d.id)
        let managed = linked.contains { $0.1.isManagedOriginals }
        let names = m.cat.libraries.filter { lib in linked.contains { $0.0.id == lib.id } }.map(\.name)
        return HStack(spacing:15) {
            Image(systemName:d.medium.icon).font(.system(size:19)).foregroundStyle(Color.accentInk)
                .frame(width:39,height:39).background(Color.accentInk.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:6) {
                HStack {
                    Text(d.name).font(.system(size:14,weight:.semibold))
                    Text(String(d.id.uuidString.prefix(8))).font(.caption.monospaced()).foregroundStyle(Color.muted)
                }
                Text(names.isEmpty ? "尚未关联位置" : names.joined(separator:"、")+" · \(linked.count) 个位置")
                    .foregroundStyle(Color.muted).font(.callout)
            }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).help(d.id.uuidString)
            VStack(alignment:.leading,spacing:6) {
                Text(d.root.isEmpty ? "未选根目录" : d.root).truncationMode(.middle).help(d.root)
                Text(d.lastWrite.map { "上次写入 "+$0.formatted(date:.numeric,time:.shortened) } ?? "仅本机登记")
                    .font(.caption).foregroundStyle(Color.muted)
            }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            if !m.demo {
                Button(d.root.isEmpty ? "导出元数据…" : "写入元数据…") { publish(d,export:d.root.isEmpty) }
                    .foregroundStyle(Color.accentInk)
                if !d.root.isEmpty {
                    Menu {
                        Button("导出 JSON 副本…") { publish(d,export:true) }
                        if !managed && d.savedDigest != nil { Button("重新定位根目录…") { move(d) } }
                    } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            if managed {
                Text("专属图库").font(.callout).foregroundStyle(Color.muted)
            } else {
                Button("编辑") { editor = .device(d) }.foregroundStyle(Color.accentInk).accessibilityLabel("编辑介质 "+d.name)
            }
        }.padding(.horizontal,17).frame(minHeight:78)
    }

    private func perform(_ label:String,action:@escaping (Catalog) throws -> (Catalog?,String)) {
        guard !m.busy, !m.demo else { return }
        let snapshot = m.cat
        m.writingMetadata = true
        failure = false
        result = label
        Task { @MainActor in
            defer { m.writingMetadata = false }
            do {
                let (value,notice) = try await Task.detached(priority:.utility) { try action(snapshot) }.value
                if let value {
                    // Volume ejection may have invalidated a source during the write.
                    var merged = value
                    let offline = Set(m.cat.allSources.filter { !$0.connected }.map(\.id))
                    for x in merged.libraries.indices {
                        for y in merged.libraries[x].sources.indices where offline.contains(merged.libraries[x].sources[y].id) {
                            merged.libraries[x].sources[y].connected = false
                        }
                    }
                    try m.commit(merged,bump:false)
                }
                result = notice
            } catch { failure = true; result = error.localizedDescription }
        }
    }
    private func publish(_ device:StorageDevice,export:Bool) {
        let info = "只包含该介质关联的库名、相对路径、大小、已知哈希、删除标记与同步记录。JSON 未加密，不含原件或授权令牌。"
        if export {
            let panel = NSSavePanel()
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = DeviceMetadata.fileName
            panel.message = info+" 离线时可手动放至目标根目录的 \(DeviceMetadata.directory)/，导出不代表已同步。"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            perform("正在导出介质文件…") { catalog in
                guard !DeviceMetadata.isReservedPath(url.path), !ScannerEngine.inPackage(url),
                      !catalog.allSources.contains(where:{ $0.medium == .phone && DirectoryIdentity.contains($0.path,url.path) })
                else { throw CatalogError("请选择独立的导出目录。更新已登记介质请使用写入功能。") }
                let data = try DeviceDocument(catalog:catalog,device:device).encoded()
                try data.write(to:url,options:.withoutOverwriting)
                guard try Data(contentsOf:url) == data else { throw CatalogError("导出回读不符。") }
                return (nil,"已导出并回读 JSON。尚未确认目标介质收到此文件。")
            }
        } else {
            guard m.confirm("写入「"+device.name+"」的元数据？",device.root+"/\(DeviceMetadata.relativePath)\n"+info+" 本次操作可能唤醒硬盘。","写入并回读") else { return }
            perform("正在核对身份并写入…") { catalog in
                let saved = try DeviceMetadata.write(device.id,catalog:catalog)
                var value = catalog
                guard let i = value.devices.firstIndex(where:{ $0.id == saved.id }) else { throw CatalogError("介质不存在。") }
                value.devices[i] = saved
                return (value,"已更新 "+device.name+" 的 \(DeviceMetadata.relativePath) 并回读校验。原文件未改动。")
            }
        }
    }
    private func identify() {
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.json]
        panel.message = "选择介质根目录或导出的 storage.json，仅核对身份，不改动绑定。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform("正在读取身份…") { catalog in
            let data:Data
            if url.hasDirectoryPath {
                guard let found = try DeviceMetadata.read(root:url.path) else { throw CatalogError("此根目录没有 \(DeviceMetadata.relativePath)。") }
                data = found
            } else { data = try Data(contentsOf:url) }
            let doc = try DeviceDocument.decode(data)
            let registered = catalog.device(doc.storageId)
            let state:String
            if doc.workspaceId != catalog.workspaceID { state = "来自其他工作区，未绑定" }
            else if let registered {
                if url.hasDirectoryPath && registered.root != url.path { state = "路径变化或克隆，请核对后重新定位" }
                else if registered.savedDigest == nil { state = "身份已登记，尚无直接写入记录" }
                else if registered.savedDigest == DeviceMetadata.digest(data) { state = "与上次写入相符" }
                else { state = "身份已登记，内容与上次写入不同" }
            } else { state = "未在本机登记" }
            return (nil,doc.name+" · "+doc.storageId.uuidString+" · 版本 \(doc.revision) · "+state+"\n"+doc.libraries.map(\.name).joined(separator:"、"))
        }
    }
    private func move(_ device:StorageDevice) {
        guard let path = chooseRoot() else { return }
        guard m.confirm("重新定位「"+device.name+"」？","将核对选定目录的身份，并同时调整各库已关联位置的路径。若为复制盘请取消并另行登记。\n"+path,"核对并定位") else { return }
        perform("正在核对原介质…") { catalog in
            var value = catalog
            try value.relocate(device.id,to:path)
            return (value,"已更新各库在本机记录的路径，请手动盘点。")
        }
    }
}

@MainActor
private func chooseRoot() -> String? {
    let picker = NSOpenPanel()
    picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
    picker.canChooseDirectories = true
    picker.canChooseFiles = false
    picker.message = "选择包含各资产库的共同根目录，不要选择年份、手机备份或 Apple 照片图库。"
    guard picker.runModal() == .OK else { return nil }
    return picker.url?.resolvingSymlinksInPath().standardizedFileURL.path
}

private struct LibraryEditor:View {
    @ObservedObject var m:Model
    @State var library:AssetLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var errorText = ""
    var existing:Bool { m.cat.libraries.contains { $0.id == library.id } }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(existing ? "编辑资产库" : "新建资产库").font(.title2.bold())
            TextField("资产库名称",text:$library.name)
            Picker("类型",selection:$library.kind) {
                ForEach(LibraryKind.allCases,id:\.self) { k in Text(k.rawValue).tag(k) }
            }.pickerStyle(.segmented).disabled(existing)
            Text(library.kind == .photos ? "独立管理照片、视频、实况组件、收藏、删除标记和备份规则。" : "按位置记录文件名和大小，支持搜索。普通文件暂不提供版本管理和自动备份。")
                .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            if existing { Text("ID  "+library.id.uuidString).font(.caption.monospaced()).textSelection(.enabled) }
            if !errorText.isEmpty { Text(errorText).foregroundStyle(Color.warn) }
            HStack {
                if existing && library.id != m.cat.libraries.first?.id && library.sources.isEmpty && library.deleted.isEmpty && library.favorites.isEmpty {
                    Button("移除空库") { save(true) }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save(false) }.buttonStyle(ActionStyle(primary:true))
            }
        }.padding(24).frame(width:470).background(Color.shelf)
    }
    func save(_ remove:Bool) {
        var value = m.cat
        let active = value.current.id
        let name = library.name.trimmingCharacters(in:.whitespacesAndNewlines)
        if let i = value.libraries.firstIndex(where:{ $0.id == library.id }) {
            if remove {
                value.libraries.remove(at:i)
                value.activeIndex = value.libraries.firstIndex(where:{ $0.id == active }) ?? 0
            } else { value.libraries[i].name = name; value.libraries[i].revision += 1 }
        } else { value.libraries.append(AssetLibrary(name,kind:library.kind)) }
        do {
            try m.commit(value,bump:false)
            if value.current.id != active { m.go(.all); m.organizing = true }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}

private struct DeviceEditor:View {
    @ObservedObject var m:Model
    @State var device:StorageDevice
    @Environment(\.dismiss) private var dismiss
    @State private var chosen = Set<String>()
    @State private var errorText = ""
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(m.cat.device(device.id) == nil ? "登记存储介质" : "编辑存储介质").font(.title2.bold())
            Text("ID  "+device.id.uuidString).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(Color.muted)
            TextField("介质名称，如旅行硬盘",text:$device.name)
            Picker("类型",selection:$device.medium) {
                ForEach(Medium.allCases.filter { $0 != .phone },id:\.self) { kind in Text(kind.rawValue).tag(kind) }
            }.pickerStyle(.segmented).disabled(device.savedDigest != nil)
                .onChange(of:device.medium) { _,kind in
                    if kind != .mac && kind != .disk { device.volumeID = nil }
                }
            if !m.demo {
                HStack {
                    Text(device.root.isEmpty ? "可先登记，暂不绑定根目录" : device.root).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    if device.savedDigest == nil {
                        if !device.root.isEmpty { Button("清空") { device.root = ""; device.volumeID = nil } }
                        Button("选择根目录…") {
                            guard let path = chooseRoot() else { return }
                            do {
                                device.volumeID = try DeviceMetadata.volume(path,medium:device.medium)
                                device.root = path
                                errorText = ""
                            } catch { errorText = error.localizedDescription }
                        }
                    }
                }
            }
            Divider()
            Text("关联已有位置").font(.headline)
            Text("勾选主相册中属于同一介质的目录。手机自动备份不参与写入。")
                .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            ScrollView {
                VStack(alignment:.leading,spacing:9) {
                    let sources = m.cat.mainLibrary.sources.filter { !$0.isManagedOriginals && $0.medium != .phone }
                    ForEach(sources) { s in
                        Toggle(isOn:Binding(get:{ chosen.contains(s.id) },set:{ enabled in
                            if enabled { chosen.insert(s.id) } else { chosen.remove(s.id) }
                        })) {
                            HStack {
                                Text(m.cat.mainLibrary.name+" / "+s.name).lineLimit(1)
                                Spacer()
                                Text(s.path.isEmpty ? (s.medium?.rawValue ?? "") : s.path)
                                    .font(.caption).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle).help(s.path)
                            }
                        }.disabled(s.deviceID != nil && s.deviceID != device.id)
                    }
                    if sources.isEmpty {
                        Text("可先保存，再到主相册的「存储管理」添加位置。").foregroundStyle(Color.muted)
                    }
                }.padding(6).frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:135).background(Color.plane,in:RoundedRectangle(cornerRadius:9))
            Text(errorText.isEmpty ? "保存仅更新 Mac 本机。写入介质需另行确认。" : errorText)
                .font(.callout).foregroundStyle(errorText.isEmpty ? Color.muted : Color.warn).fixedSize(horizontal:false,vertical:true)
            HStack {
                if device.savedDigest == nil && m.cat.device(device.id) != nil && m.cat.links(device.id).isEmpty {
                    Button("移除空介质") { save(true) }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存登记") { save(false) }.buttonStyle(ActionStyle(primary:true))
            }
        }.padding(24).frame(width:570).background(Color.shelf)
            .onAppear { chosen = Set(m.cat.links(device.id).map { $0.1.id }) }
    }
    func save(_ remove:Bool) {
        var value = m.cat
        do {
            if remove { value.devices.removeAll { $0.id == device.id } }
            else {
                device.name = device.name.trimmingCharacters(in:.whitespacesAndNewlines)
                if !device.root.isEmpty {
                    guard !DirectoryIdentity.overlaps(m.store.root.path,device.root),
                          !(m.mirror.map { DirectoryIdentity.contains($0,device.root) } ?? false)
                    else { throw CatalogError("请避开在册本机数据和管理备份目录。") }
                }
                try value.configure(device,locations:chosen)
            }
            try m.commit(value,bump:false)
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}

struct FilesPage:View {
    @ObservedObject var m:Model
    var body:some View {
        let locations = m.cat.sources.filter { m.sourceID == nil || m.sourceID == $0.id }
        let count = locations.reduce(0) { $0+($1.inventory?.files.count ?? 0) }
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text(m.cat.current.name).font(.system(size:24,weight:.bold)).lineLimit(1)
                Text("\(count) 个文件").foregroundStyle(Color.muted)
                Spacer()
                if !m.cat.sources.isEmpty { LocationFilter(m:m) }
                TextField("搜索文件名或路径",text:$m.search).textFieldStyle(.roundedBorder).frame(width:185)
                Button("管理位置") { m.managing = true }.buttonStyle(ActionStyle(primary:true))
            }.padding(.top,35)
            Text("按位置显示上次盘点的文件名和大小。相同文件可能出现多次，未进行内容校验或版本合并。")
                .font(.callout).foregroundStyle(Color.muted)
            Divider()
            if count == 0 {
                ContentUnavailableView("还没有文件清单",systemImage:"folder",description:Text("进入存储管理，添加独立目录后点「盘点」。"))
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        ForEach(locations) { s in
                            let rows = (s.inventory?.files ?? []).filter { m.search.isEmpty || $0.path.localizedCaseInsensitiveContains(m.search) }
                            if !rows.isEmpty {
                                Text(s.name+" · \(rows.count) 个文件").font(.headline).padding(.vertical,6)
                                ForEach(rows,id:\.path) { row in
                                    HStack {
                                        Image(systemName:"doc").foregroundStyle(Color.accentInk)
                                        Text(row.path).textSelection(.enabled).lineLimit(1).truncationMode(.middle).help(row.path)
                                        Spacer()
                                        Text(sizeText(row.size)).foregroundStyle(Color.muted)
                                    }.padding(.horizontal,12).frame(height:32)
                                    Divider()
                                }
                            }
                        }
                    }
                }
            }
        }.padding(.horizontal,26).background(Color.plane)
    }
}

private extension AssetLibrary {
    var visiblePhotoCount:Int {
        let sources = self.sources.map(\.catalogView)
        var ids = Set(sources.flatMap { $0.copies.map(\.id) })
        if sources.contains(where:{ $0.previousCopies != nil }) {
            let indexed = Set(sources.flatMap { $0.copies.flatMap { $0.files.map(\.hash) } })
            for source in sources {
                for copy in source.previousCopies ?? [] where !indexed.contains(copy.id) { ids.insert(copy.id) }
            }
        }
        return ids.subtracting(deleted.keys).count
    }
}
