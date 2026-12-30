import SwiftUI
import UniformTypeIdentifiers

struct ImportButton:View {
    @ObservedObject var m:Model
    var body:some View {
        HStack(spacing:0) {
            Button { m.importing = true } label:{
                Label("导入",systemImage:"square.and.arrow.down")
                    .padding(.horizontal,12).frame(height:34).contentShape(Rectangle())
            }.help("从文件夹导入，去重并复制到 Mac 或移动硬盘")
            Rectangle().fill(Color.onAccent.opacity(0.32)).frame(width:1,height:18)
            Menu {
                Button { m.importing = true } label:{ Label("从文件夹导入…",systemImage:"folder") }
                Button { m.chooseApplePhotos() } label:{ Label("接入 Apple 照片…",systemImage:"photo.on.rectangle.angled") }
                    .disabled(m.demo)
                Divider()
                Button { m.showPhotoSync() } label:{ Label("同步 Apple 照片…",systemImage:"arrow.triangle.2.circlepath") }
                    .disabled(m.demo || m.cat.appleSources.isEmpty)
            } label:{
                Image(systemName:"chevron.down")
                    .font(.system(size:11,weight:.semibold))
                    .frame(width:30,height:34).contentShape(Rectangle())
            }.menuStyle(.button).menuIndicator(.hidden)
                .accessibilityLabel("更多导入操作").help(m.demo ? "接入 Apple 照片请切换到个人库" : "更多导入操作")
        }.buttonStyle(.plain).font(.system(size:13,weight:.medium)).foregroundStyle(Color.onAccent)
            .background(Color.accentInk,in:RoundedRectangle(cornerRadius:9)).fixedSize()
            .disabled(m.busy || m.importWorking).opacity(m.busy || m.importWorking ? 0.5 : 1)
    }
}

extension ApplePackage {
    @MainActor static func makeOpenPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "接入 Apple 照片"
        panel.message = "选择 Mac 或移动硬盘上的照片图库。接入后原件仍由「照片」管理。"
        panel.prompt = "选择图库"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        // The default extension lookup requires public.data. Photos libraries
        // conform to com.apple.package instead, so that lookup grays them out.
        if let type = UTType(filenameExtension:"photoslibrary",conformingTo:.package), !type.isDynamic {
            panel.allowedContentTypes = [type]
        }
        return panel
    }
}

extension Model {
    func chooseApplePhotos() {
        guard !busy, !importWorking, !demo, let group = cat.hotGroup else { return }
        let panel = ApplePackage.makeOpenPanel()
        panel.directoryURL = FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        refreshDisks()
        perform {
            let source = try ApplePackage.draft(url,group:group.id)
            if let existing = cat.appleSources.first(where:{ $0.mountedPhotos(disks)?.path == source.path }) {
                appleRequest = AppleRequest(only:existing.id)
                return
            }
            try validateDirectory(source)
            appleRequest = AppleRequest(newSource:source)
        }
    }
    func showPhotoSync(only:String? = nil) {
        guard !busy, !importWorking, !demo, !cat.appleSources.isEmpty else { return }
        refreshDisks()
        appleRequest = AppleRequest(only:only)
    }
}

struct ApplePhotosPanel:View {
    @ObservedObject var m:Model
    let request:AppleRequest
    @State private var selected:Set<String>
    @State private var report:[String] = []
    @State private var stopped = false
    @State private var finished = false
    init(m:Model,request:AppleRequest) {
        self.m = m
        self.request = request
        _selected = State(initialValue:request.newSource.map { [$0.id] } ?? m.cat.photoSelection(m.disks,only:request.only))
    }
    private var adding:Bool { request.newSource != nil }
    private var sources:[Source] { request.newSource.map { [$0] } ?? m.cat.appleSources }
    private var online:Set<String> { Set(sources.filter { $0.mountedPhotos(m.disks) != nil }.map(\.id)) }
    private var chosen:Set<String> { selected.intersection(online) }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(adding ? "接入 Apple 照片" : "同步 Apple 照片").font(.system(size:22,weight:.semibold))
            Text("读取照片、视频、收藏和相册，缓存可用的预览。原件保留在原图库，不会写回「照片」。")
                .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            if !adding {
                Toggle("全选在线图库",isOn:Binding(get:{ !online.isEmpty && chosen == online },
                                              set:{ selected = $0 ? online : [] }))
                    .toggleStyle(.checkbox).disabled(online.isEmpty || m.busy || finished)
            }
            ScrollView {
                VStack(spacing:0) {
                    ForEach(sources) { library in
                        if sources.first?.id != library.id { Divider() }
                        row(library)
                    }
                }.padding(.horizontal,15)
            }.frame(height:min(316,CGFloat(sources.count)*76))
                .background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            if finished {
                ScrollView {
                    Text(report.joined(separator:"\n")).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                        .fixedSize(horizontal:false,vertical:true)
                }.frame(maxHeight:110)
            } else if m.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(stopped ? "正在停止…" : m.progress).lineLimit(1).truncationMode(.middle)
                }
            } else if adding {
                Text("首次接入会核对本地原件，图库较大时可能需要一些时间。").font(.callout).foregroundStyle(Color.muted)
            }
            Divider()
            HStack {
                if !adding && !finished {
                    Text("已选 \(chosen.count) 个图库，\(sources.count-online.count) 个离线").foregroundStyle(Color.muted)
                }
                Spacer()
                if m.busy {
                    Button("停止同步") { stopped = true; m.job?.cancel() }.buttonStyle(ActionStyle()).disabled(stopped)
                } else if finished {
                    Button("完成") { m.appleRequest = nil }.buttonStyle(ActionStyle(primary:true)).keyboardShortcut(.defaultAction)
                } else {
                    Button("取消") { m.appleRequest = nil }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                    Button(adding ? "接入图库" : "开始同步",action:start)
                        .buttonStyle(ActionStyle(primary:true)).disabled(chosen.isEmpty).opacity(chosen.isEmpty ? 0.45 : 1)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width:570).background(Color.plane).foregroundStyle(Color.ink)
            .tint(Color.accentInk).interactiveDismissDisabled(m.busy)
            .onChange(of:online) { _,new in selected.formIntersection(new) }
    }

    private func row(_ source:Source) -> some View {
        let mounted = source.mountedPhotos(m.disks)
        let available = mounted != nil
        let location = mounted ?? source
        return HStack(spacing:11) {
            if !adding {
                Toggle(source.name,isOn:Binding(get:{ chosen.contains(source.id) },set:{ value in
                    if value { selected.insert(source.id) } else { selected.remove(source.id) }
                })).labelsHidden().toggleStyle(.checkbox).disabled(!available || m.busy || finished)
            }
            Image(systemName:"photo.on.rectangle.angled").font(.system(size:19)).foregroundStyle(Color.accentInk)
            VStack(alignment:.leading,spacing:5) {
                Text(source.name).font(.headline)
                Text(adding ? location.path : "\(location.photoDeviceName) · \(source.copies.count) 项 · \(source.scanned.formatted(date:.numeric,time:.shortened))")
                    .font(.callout).foregroundStyle(Color.muted)
            }.lineLimit(1).truncationMode(.middle).help(location.path)
            Spacer()
            Label(available ? "在线" : "离线",systemImage:available ? "checkmark.circle" : "minus.circle")
                .foregroundStyle(available ? Color.accentInk : .muted).fixedSize()
        }.frame(height:75).opacity(available ? 1 : 0.62)
    }

    private func start() {
        guard !m.busy, !chosen.isEmpty else { return }
        let plan = sources.filter { chosen.contains($0.id) }
        let cache = m.store.cache
        let model = m
        m.progress = "正在读取图库…"
        m.job = Task { @MainActor in
            defer { m.progress = ""; m.job = nil; finished = true }
            for library in plan {
                do {
                    try Task.checkCancellation()
                    guard let source = library.mountedPhotos(MountedDisk.list()) else {
                        throw CatalogError("硬盘已离线，已跳过。")
                    }
                    try m.validateDirectory(source)
                    m.progress = "正在读取「\(source.name)」…"
                    let excluded = m.cat.current.suppressedPreviews
                    let operation = Task.detached(priority:.utility) {
                        try await ApplePackage(source).scan(source,cache:cache,skipPreviews:excluded) { message in
                            Task { @MainActor in if model.job != nil && model.appleRequest?.id == request.id { model.progress = message } }
                        }
                    }
                    let result = try await withTaskCancellationHandler(operation:{ try await operation.value },onCancel:{ operation.cancel() })
                    try Task.checkCancellation()
                    var next = m.cat
                    try next.mergeApplePhotos(result)
                    try m.commit(next)
                    m.previewRevision += 1
                    let favorites = result.copies.filter { $0.applePhoto?.favorite == true }.count
                    let absent = result.copies.filter { $0.applePhoto?.local != true }.count
                    report.append("「\(source.name)」已同步 \(result.copies.count) 项，收藏 \(favorites) 项"+(absent > 0 ? "，\(absent) 项未找到完整本地原件" : ""))
                } catch is CancellationError {
                    report.append("已停止，未完成的图库保留上次记录。")
                    break
                } catch {
                    report.append("「\(library.name)」"+error.localizedDescription)
                }
            }
            m.refreshDisks()
        }
    }
}

struct AppleLocationRow:View {
    @ObservedObject var m:Model
    let source:Source
    @State private var removing = false
    var body:some View {
        let online = source.mountedPhotos(m.disks) != nil
        HStack(spacing:12) {
            Image(systemName:source.symbol).frame(width:28).foregroundStyle(Color.accentInk)
            VStack(alignment:.leading,spacing:4) {
                Text(source.name).fontWeight(.medium)
                Text("Apple 照片 · 同步于 "+source.scanned.formatted(date:.numeric,time:.shortened))
                    .font(.caption).foregroundStyle(Color.muted)
            }.lineLimit(1).help(source.path)
            Spacer()
            Text("\(source.copies.count) 项").monospacedDigit().foregroundStyle(Color.muted)
            Text(online ? "在线" : "离线").foregroundStyle(online ? Color.accentInk : .muted).frame(width:82)
            Button("同步…") { m.showPhotoSync(only:source.id) }
                .disabled(!online).foregroundStyle(online ? Color.accentInk : .muted)
            Button("查看") { m.go(.all,source:source.id) }.foregroundStyle(Color.accentInk)
            Menu {
                Button("解除关联…") { removing = true }
            } label:{ Image(systemName:"ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("管理"+source.name)
        }.frame(height:56)
            .alert("解除「\(source.name)」的关联？",isPresented:$removing) {
                Button("取消",role:.cancel) {}
                Button("解除关联") { m.perform { try m.withdrawDirectory(source.id) } }
            } message:{ Text("仅移除在册中的来源记录，不会更改 Apple 照片或删除原件。可从「已有位置」恢复最近一次撤回。") }
    }
}
