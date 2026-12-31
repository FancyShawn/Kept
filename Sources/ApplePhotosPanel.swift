import SwiftUI
import UniformTypeIdentifiers

struct ImportButton:View {
    @ObservedObject var m:Model
    @State private var history = false
    var body:some View {
        HStack(spacing:0) {
            Button { m.importing = true } label:{
                Label("导入",systemImage:"square.and.arrow.down")
                    .padding(.horizontal,12).frame(height:34).contentShape(Rectangle())
            }.help("从文件夹导入，去重并复制到 Mac 或移动硬盘")
            Rectangle().fill(Color.onAccent.opacity(0.32)).frame(width:1,height:18)
            Menu {
                Button { m.importing = true } label:{ Label("从文件夹导入",systemImage:"folder") }
                Button {
                    m.refreshDisks()
                    m.assistantDisk = m.disks.first ?? MountedDisk(root:m.demo ? "旅行硬盘" : "硬盘接入助手",uuid:nil)
                } label:{ Label("硬盘接入助手…",systemImage:"externaldrive") }
                Button { m.chooseReference() } label:{ Label("原地建库…",systemImage:"folder.badge.plus") }
                if !m.existingLocations.isEmpty || m.undoDirectory != nil {
                    Button { m.proposed = nil; m.panel = .folder } label:{ Label("位置维护…",systemImage:"folder") }
                }
                Button { m.chooseApplePhotos() } label:{ Label("接入 Apple 照片",systemImage:"photo.on.rectangle.angled") }
                Divider()
                Button { m.showPhotoSync() } label:{ Label("同步 Apple 照片",systemImage:"arrow.triangle.2.circlepath") }
                    .disabled(m.cat.appleSources.isEmpty)
                Divider()
                Button { history = true } label:{ Label("导入记录…",systemImage:"clock.arrow.circlepath") }
            } label:{
                Image(systemName:"chevron.down")
                    .font(.system(size:11,weight:.semibold))
                    .frame(width:30,height:34).contentShape(Rectangle())
            }.menuStyle(.button).menuIndicator(.hidden)
                .accessibilityLabel("更多导入操作").help("更多导入操作")
        }.buttonStyle(.plain).font(.system(size:13,weight:.medium)).foregroundStyle(Color.onAccent)
            .background(Color.accentInk,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius)).fixedSize()
            .sheet(isPresented:$history) { ImportHistoryView(m:m) }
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
    func chooseReference(at directory:URL? = nil) {
        var url:URL?
        if !demo {
            let picker = NSOpenPanel()
            picker.title = "原地建库"
            picker.message = "只读取所选目录，索引和预览保存在本机。"
            picker.directoryURL = directory
            picker.canChooseDirectories = true
            picker.canChooseFiles = false
            guard picker.runModal() == .OK else { return }
            url = picker.url
        }
        perform { proposed = try referenceDraft(url); panel = .folder }
    }
    func chooseApplePhotos() {
        guard !busy, !importWorking, let group = cat.hotGroup else { return }
        if demo {
            perform {
                if let existing = cat.appleSources.first { showPhotoSync(only:existing.id) }
                else { appleRequest = AppleRequest(newSource:try cat.samplePhotos(year:current)) }
            }
            return
        }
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
        guard !busy, !importWorking, !cat.appleSources.isEmpty else { return }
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
            Text(adding ? "读取照片、视频、收藏和相册，缓存可用的预览。原件保留在原图库，不会写回「照片」。" : "同步收藏、相册和删除状态。仅由「照片」管理的项目会跟随原图库移除，不会删除在册原件。")
                .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            if !adding {
                Toggle("全选在线图库",isOn:Binding(get:{ !online.isEmpty && chosen == online },
                                              set:{ selected = $0 ? online : [] }))
                    .toggleStyle(.checkbox).disabled(online.isEmpty || m.busy || finished)
            }
            KeptScrollView(gutter:.padded) {
                VStack(spacing:0) {
                    ForEach(sources) { library in
                        if sources.first?.id != library.id { Divider() }
                        row(library)
                    }
                }.padding(.horizontal,15)
            }.frame(height:min(316,CGFloat(sources.count)*76))
                .background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            if finished {
                KeptScrollView {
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
                Text(adding ? (m.demo ? "演示图库 · 不读取系统照片" : location.path) : "\(location.photoDeviceName) · \(source.copies.count) 项 · \(source.scanned.formatted(date:.numeric,time:.shortened))")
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
        let context = m.cat
        m.progress = "正在读取图库…"
        m.job = Task { @MainActor in
            defer { m.progress = ""; m.job = nil; finished = true }
            for library in plan {
                do {
                    try Task.checkCancellation()
                    let excluded = context.current.suppressedPreviews
                    let result:Source
                    if context.demo {
                        guard library.path.isEmpty else { throw CatalogError("演示库只能同步示例照片。") }
                        var sample = library
                        sample.scanned = Date()
                        result = sample
                    } else {
                        guard let mounted = library.mountedPhotos(MountedDisk.list()) else {
                            throw CatalogError("硬盘已离线，已跳过。")
                        }
                        try m.validateDirectory(mounted)
                        m.progress = "正在读取「\(mounted.name)」…"
                        let operation = Task.detached(priority:.utility) {
                            try await ApplePackage(mounted).scan(mounted,cache:cache,skipPreviews:excluded) { message in
                                Task { @MainActor in if model.job != nil && model.appleRequest?.id == request.id { model.progress = message } }
                            }
                        }
                        result = try await withTaskCancellationHandler(operation:{ try await operation.value },onCancel:{ operation.cancel() })
                    }
                    try Task.checkCancellation()
                    guard context.demo == m.demo, context.workspaceID == m.cat.workspaceID,
                          context.current.id == m.cat.current.id else { throw CancellationError() }
                    var next = m.cat
                    try next.mergeApplePhotos(result)
                    try m.commit(next)
                    m.previewRevision += 1
                    let copies = result.copies.filter { !excluded.contains($0.id) }
                    let favorites = copies.filter { $0.applePhoto?.favorite == true }.count
                    let absent = copies.filter { $0.applePhoto?.local != true }.count
                    let recent = m.appleTrash.filter { $0.sourceID == result.id }.count
                    var summary = "「\(result.name)」已同步 \(copies.count) 项，收藏 \(favorites) 项"
                    if recent > 0 { summary += "，最近删除 \(recent) 项" }
                    if absent > 0 { summary += "，\(absent) 项未找到完整本地原件" }
                    report.append(summary)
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

// All locations on a device share one set of trailing columns. Keep
// browsing available offline, and require an explicit action for any I/O.
struct LocalLocationRow:View {
    @ObservedObject var m:Model
    let source:Source
    @State private var removing = false
    private var photos:Bool { source.isApplePhotos }
    private var title:String { photos ? source.name : "在册原件" }
    @State private var hovering = false
    @State private var totals:Totals?
    private struct Totals {
        var count = 0
        var bytes:Int64 = 0
        var unavailable = 0
        init(_ source:Source,hidden:Set<String>) {
            var seen = Set<String>()
            for copy in source.catalogView.copies where !hidden.contains(copy.id) {
                if seen.insert(copy.id).inserted { count += 1 }
                if copy.applePhoto?.local == false { unavailable += 1 }
                else { bytes += copy.files.reduce(Int64(0)) { $0+$1.size } }
            }
        }
    }
    private static let photosIcon = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.Photos")
        .map { NSWorkspace.shared.icon(forFile:$0.path) }
    private static let keptIcon = Bundle.main.url(forResource:"KeptMark",withExtension:"png").flatMap { NSImage(contentsOf:$0) }
    @ViewBuilder private var icon:some View {
        if let image = photos ? Self.photosIcon : Self.keptIcon {
            Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                .frame(width:photos ? 30 : 21,height:photos ? 30 : 21)
        } else {
            Image(systemName:photos ? source.symbol : "archivebox").font(.system(size:18)).foregroundStyle(Color.accentInk)
        }
    }
    var body:some View {
        let online = source.mountedPhotos(m.disks) != nil
        HStack(spacing:14) {
            Button { m.go(.all,source:source.id) } label:{
                HStack(spacing:14) {
                    icon.frame(width:30,height:30)
                    Text(title).font(.system(size:14,weight:.medium)).lineLimit(1).truncationMode(.middle)
                    if photos {
                        Text("上次同步 "+source.scanned.formatted(.relative(presentation:.named).locale(Locale(identifier:"zh_CN"))))
                            .font(.system(size:12)).foregroundStyle(Color.muted).lineLimit(1).layoutPriority(-1)
                            .help(source.scanned.formatted(date:.numeric,time:.shortened))
                    }
                    Spacer(minLength:0)
                    if let totals {
                        Text("\(totals.count) 项").frame(minWidth:64,alignment:.trailing)
                        Text(totals.unavailable > 0 ? "\(totals.unavailable) 项未下载" : totals.count == 0 ? "—" : sizeText(totals.bytes))
                            .frame(width:108,alignment:.trailing).help("上次记录的本地原件大小，不含图库缓存")
                    }
                    Text("查看").foregroundStyle(Color.accentInk).padding(.leading,22)
                }.monospacedDigit().frame(minHeight:52).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("查看"+title).help(source.path)
            ZStack {
                if photos {
                    ChoiceMenu(label:"管理"+source.name,value:"管理",tint:.accentInk) {
                        Button("同步") { m.showPhotoSync(only:source.id) }.disabled(!online)
                        Button("迁移到在册") { m.migrateApplePhotos(source) }
                            .disabled(!online || source.copies.isEmpty)
                        Divider()
                        Button("解除关联") { removing = true }
                    }.fixedSize()
                        .disabled(m.importWorking || m.busy)
                        .accessibilityLabel("管理"+source.name).help("同步、迁移或解除关联")
                }
            }.frame(width:54,height:28)
        }.background(hovering ? Color.surface : .clear,in:RoundedRectangle(cornerRadius:9))
        .onHover { hovering = $0 }
        .task(id:m.cat.current.revision) {
            let hidden = Set(m.cat.deleted.keys).union(photos ? m.cat.current.suppressedIDs : [])
            let input = source
            let summary = await Task.detached(priority:.utility) { Totals(input,hidden:hidden) }.value
            if !Task.isCancelled { totals = summary }
        }
        .alert("解除「\(source.name)」的关联？",isPresented:$removing) {
            Button("取消",role:.cancel) {}
            Button("解除关联") { m.perform { try m.withdrawDirectory(source.id) } }
        } message:{
            Text("仅在这个图库中的照片将从在册消失。已迁移的照片仍在在册，Apple 照片中的原件也会保留。")
        }
    }
}
