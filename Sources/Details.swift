import SwiftUI

struct Inspector:View {
    @ObservedObject var m:Model
    let a:Asset
    var closePreviewDetails:(()->Void)?
    @AppStorage("galleryInspector") private var showsInspector = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open:String?
    @State private var expandedRules = false

    private var inPreview:Bool { closePreviewDetails != nil }
    private var locations:[LocationEvidence] {
        a.locations.map { LocationEvidence($0,asset:a,catalog:m.cat,disks:m.disks) }
    }

    var body:some View {
        let rows = locations
        VStack(spacing:0) {
            HStack(spacing:4) {
                Text("素材详情").font(.system(size:13,weight:.semibold))
                Spacer()
                if !inPreview && a.deleted == nil {
                    Button { m.toggleStar(a) } label:{
                        Image(systemName:a.favorite ? "heart.fill" : "heart")
                            .foregroundStyle(a.favorite ? Color.dangerInk : .muted)
                    }.buttonStyle(IconActionStyle()).disabled(m.busy || m.importWorking)
                        .help(a.favorite ? "取消收藏" : "加入收藏").accessibilityLabel(a.favorite ? "取消收藏" : "加入收藏")
                }
                if inPreview || a.deleted == nil {
                    Button {
                        if let closePreviewDetails { closePreviewDetails() }
                        else { showsInspector = false }
                    } label:{ Image(systemName:"xmark") }
                        .buttonStyle(IconActionStyle()).help("收起详情").accessibilityLabel("收起详情")
                }
            }.frame(height:inPreview ? 72 : KeptUI.controlHeight)
                .padding(.top,inPreview ? 0 : KeptUI.browserTop)
                .padding(.bottom,inPreview ? 0 : 10)
            KeptScrollView {
                VStack(alignment:.leading,spacing:14) {
                    identity
                    Divider()
                    storage(rows)
                    if a.deleted == nil {
                        Divider()
                        ProjectMembershipView(m:m,a:a)
                        if let tags = m.photoIndex.photos[a.id]?.tags, !tags.isEmpty {
                            SmartTagButtons(m:m,tags:tags)
                        }
                        if a.kind == .photo { ImageClassification(m:m,asset:a) }
                        if let info = m.insights.entries[a.id] { InsightDetails(info:info) }
                        Divider()
                        CaptureDetails(m:m,a:a)
                    }
                    Divider()
                    files
                    if a.deleted == nil { coverage }
                }.padding(.top,4).padding(.bottom,20)
            }
            if !inPreview && a.deleted == nil { actions }
        }
        .padding(.horizontal,18).frame(width:KeptUI.inspectorWidth).background(Color.shelf)
        .onChange(of:rows.map(\.id),initial:true) { _,_ in
            open = rows.first(where:{ $0.state.warning })?.id
        }
    }

    private var identity:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:4) {
                Text(a.stem).foregroundStyle(Color.ink).font(.system(size:19,weight:.semibold)).lineLimit(1)
                    .truncationMode(.middle).help(a.name).textSelection(.enabled)
                Spacer(minLength:0)
                if !inPreview {
                    Button { m.selected = a.id; m.panel = .preview(nil) } label:{
                        Image(systemName:"arrow.up.left.and.arrow.down.right")
                    }.buttonStyle(IconActionStyle()).help("放大预览").accessibilityLabel("放大预览")
                }
            }
            let kind = a.kind == .live ? "实况照片" : a.kind.rawValue
            Text(kind+" · \(a.files.count) 个文件 · "+sizeText(a.bytes)).monospacedDigit()
            Text(a.stamp.text).monospacedDigit()
                .foregroundStyle(a.dateDisputed || a.year == 0 ? Color.warn : .muted)
            if let date = a.deleted {
                Text("移入回收站于 "+date.formatted(date:.numeric,time:.shortened)).foregroundStyle(Color.warn)
            } else if a.conflict || a.dateDisputed || a.year == 0 {
                Text(a.conflict ? "同名配对或副本信息有差异，需核对原件。" : "拍摄时间待核对").foregroundStyle(Color.warn)
            }
        }.font(KeptUI.caption).foregroundStyle(Color.muted)
    }

    private func storage(_ rows:[LocationEvidence]) -> some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text("存储位置").fontWeight(.semibold)
                Spacer()
                Text("上次校验").font(KeptUI.caption).foregroundStyle(Color.muted)
            }.padding(.bottom,4)
            if a.locations.isEmpty {
                Text("仅有历史记录，原件位置待核对。请核对清单路径或接入归档目录校验。")
                    .font(KeptUI.caption).foregroundStyle(Color.warn)
            } else if a.deleted == nil && !a.appleControlled && a.onlyKnownCopy {
                Label(a.copyProtection.rawValue,systemImage:"shield.lefthalf.filled")
                    .font(KeptUI.caption).foregroundStyle(Color.warn)
                    .help("按上次完整校验判断。清单、预览和缺件副本不计入完整副本。")
            }
            ForEach(rows) { row in
                disclosure(row)
                if row.id == open {
                    ComponentDetails(m:m,a:a,row:row,rows:rows)
                }
            }
            if a.deleted == nil {
                ForEach(a.gaps(m.current).filter { group in
                    !rows.contains { $0.location.source.groupID == group.id && $0.state != .released } ||
                    a.status(group.id) == .listed || a.status(group.id) == .unknown
                }) { group in
                    groupRow(group)
                }
                if a.onlyKnownCopy || a.needsBackup(m.current) {
                    Button {
                        m.panel = nil
                        m.managing = true
                    } label:{
                        HStack {
                            Text("查看备份设置")
                            Image(systemName:"chevron.right").font(.caption)
                        }
                    }.font(KeptUI.caption).foregroundStyle(Color.accentInk).padding(.top,5)
                }
            }
        }
    }

    private func disclosure(_ row:LocationEvidence) -> some View {
        let source = row.location.source
        let name = source.remote ? m.cat.backupLocationName(source) : source.displayName
        let status = row.title(for:a)
        let expanded = open == row.id
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration:0.15)) { open = expanded ? nil : row.id }
        } label:{
            HStack(spacing:6) {
                if source.remote { StorageIdentityIcon(source:source).frame(width:18,height:18) }
                else { Image(systemName:source.symbol).frame(width:16).foregroundStyle(Color.muted) }
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:2)
                HStack(spacing:4) {
                    Image(systemName:row.state.warning ? "exclamationmark.circle" : row.state == .verified ? "checkmark" : "clock")
                    Text(status)
                }.font(KeptUI.caption).foregroundStyle(row.state.warning ? Color.warn : .muted).fixedSize()
                Image(systemName:expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size:9)).foregroundStyle(Color.muted)
            }.frame(minHeight:28).contentShape(Rectangle())
        }.help(name+" · "+status).accessibilityLabel(name).accessibilityValue(status+(expanded ? "，已展开" : "，已收起"))
    }

    private func groupRow(_ group:StorageGroup) -> some View {
        let status = a.status(group.id)
        let title = m.cat.storageTitle(group)
        return VStack(alignment:.leading,spacing:5) {
            HStack {
                if let tint = StorageMarkTint.palette(a.groups)[group.id] {
                    StorageMark(tint:tint,coverage:status)
                }
                Text(title).lineLimit(1).truncationMode(.middle).help(title)
                Spacer(minLength:4)
                Text(status == .listed ? "清单匹配" : status.label).fixedSize()
                    .foregroundStyle(status == .full ? Color.muted : .warn)
            }
            if status == .listed, let hit = a.inventoryHits[group.id] {
                Text(hit.name+" / "+hit.path+" · "+hit.at.formatted(date:.numeric,time:.shortened))
                    .textSelection(.enabled).foregroundStyle(Color.muted)
                Text("仅核对名称和大小").foregroundStyle(Color.muted)
            }
        }.font(KeptUI.caption).padding(.vertical,4)
    }

    private var coverage:some View {
        let applicable = a.groups.filter { $0.applies(a,m.current) }
        return Group {
            if !applicable.isEmpty {
                Divider()
                Button { expandedRules.toggle() } label:{
                    HStack {
                        Text("适用存放规则").fontWeight(.semibold)
                        Spacer()
                        Text("\(applicable.count)").monospacedDigit()
                        Image(systemName:expandedRules ? "chevron.down" : "chevron.right").font(.caption)
                    }.contentShape(Rectangle())
                }.accessibilityValue(expandedRules ? "已展开" : "已收起")
                if expandedRules {
                    ForEach(applicable) { group in groupRow(group) }
                    if !a.appleControlled {
                        Label(a.copyProtection.rawValue,systemImage:"shield")
                            .font(KeptUI.caption).foregroundStyle(a.onlyKnownCopy ? Color.warn : Color.muted)
                    }
                    Text("按规则统计覆盖情况。合存位置按一份备份计算。")
                        .font(KeptUI.caption).foregroundStyle(Color.muted)
                }
            }
        }
    }

    private var files:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("组成文件").fontWeight(.semibold)
                Spacer()
                Text("\(a.files.count)").monospacedDigit().foregroundStyle(Color.muted)
            }
            ForEach(a.files,id:\.self) { part in
                ComponentRow(part:part,value:sizeText(part.size))
            }
        }
    }

    private var actions:some View {
        VStack(spacing:8) {
            Divider()
            if a.released {
                Button("撤销模拟释放") { m.undoRelease(a) }.buttonStyle(ActionStyle())
            }
            if a.appleControlled {
                Label("请在 Apple「照片」中删除",systemImage:"photo.on.rectangle.angled")
                    .font(.callout).foregroundStyle(Color.muted)
                    .help("删除后同步图库，在册会更新这项素材的状态。")
            } else {
                Button { m.mark(a) } label:{
                    Label("移入回收站…",systemImage:"trash").frame(maxWidth:.infinity,minHeight:30)
                }.foregroundStyle(Color.muted)
            }
        }.disabled(m.busy || m.importWorking).padding(.bottom,10)
    }
}

private struct ComponentRow:View {
    let part:Component
    let value:String
    var warning = false
    var body:some View {
        HStack(spacing:6) {
            Image(systemName:part.ext == "XMP" ? "doc.text" : (ScannerEngine.movies.contains(part.ext) ? "film" : "photo"))
                .frame(width:16)
            Text(part.name).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer(minLength:3)
            Text(value).monospacedDigit().fixedSize()
        }.font(KeptUI.caption).foregroundStyle(warning ? Color.warn : Color.muted)
            .help(part.name+" · "+value)
    }
}

private struct ComponentDetails:View {
    @ObservedObject var m:Model
    let a:Asset
    let row:LocationEvidence
    let rows:[LocationEvidence]
    @State private var explaining = false
    @State private var showPath = false

    var body:some View {
        let loc = row.location
        let source = loc.source
        let time = source.scanned.formatted(date:.numeric,time:.shortened)
        let repair = CompanionRepair(target:row,among:rows)
        VStack(alignment:.leading,spacing:8) {
            VStack(alignment:.leading,spacing:7) {
                ForEach(a.files,id:\.self) { part in
                    let original = loc.copy.files.first { $0.hash == part.hash }
                    ComponentRow(part:original ?? part,value:row.result(part),warning:row.missing.contains(part) && row.state.warning)
                }
                Text((source.verifiedIndex && source.activeManual(a.year) == nil ? "内容校验 · " : "上次记录 · ")+time)
                    .font(KeptUI.caption).foregroundStyle(Color.muted)
                if let photo = loc.copy.applePhoto {
                    Text(source.photoDeviceName+" · "+source.path).textSelection(.enabled)
                    if !photo.albums.isEmpty { Text("相册 · "+photo.albums.joined(separator:"、")) }
                } else if row.state != .released {
                    HStack {
                        Button(showPath ? "收起路径" : "查看路径") { showPath.toggle() }
                        Spacer()
                        Button { m.revealOriginal(loc) } label:{
                            Label("在访达中定位",systemImage:"folder")
                        }.disabled(row.state == .offline)
                            .help("只访问所选位置，可能唤醒硬盘或下载文件。")
                    }.foregroundStyle(Color.accentInk)
                    if showPath {
                        if source.storesOriginals(inSample:a.sample) { Text("在册管理原件") }
                        Text(source.path.isEmpty ? loc.copy.primary : (source.path as NSString).appendingPathComponent(loc.copy.primary))
                            .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    }
                }
            }.font(KeptUI.caption).foregroundStyle(Color.muted).padding(10)
                .frame(maxWidth:.infinity,alignment:.leading).background(Color.surface,in:RoundedRectangle(cornerRadius:9))
            if a.deleted == nil, let repair {
                Button {
                    explaining = true
                } label:{
                    HStack {
                        Text(repair.original.ext == "MOV" ? "如何补齐实况视频" : "如何补齐配套文件")
                        Image(systemName:"chevron.right").font(.caption)
                    }
                }.foregroundStyle(Color.accentInk).font(KeptUI.caption)
                    .popover(isPresented:$explaining) {
                        RepairGuide(m:m,repair:repair,close:{ explaining = false })
                    }
            } else if row.state.warning {
                Text("请先核对位置、文件名和版本，避免覆盖已有文件。").foregroundStyle(Color.warn).font(KeptUI.caption)
            }
        }.padding(.bottom,4)
    }
}

private struct RepairGuide:View {
    @ObservedObject var m:Model
    let repair:CompanionRepair
    let close:()->Void

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("补齐 "+repair.original.name).font(KeptUI.section).lineLimit(2).truncationMode(.middle)
            Text("以下是上次校验的路径。先确认两处设备已接入并核对照片，再在访达中复制缺少的文件，和目标照片放在同一目录。遇到重名请停止，保留原件。")
            path("从",location:repair.from,file:repair.original.file)
            path("到",location:repair.to,file:repair.destination)
            Text("复制后，请在「存储管理」中重新校验对应位置。校验可能唤醒设备并读取整个目录。")
                .font(KeptUI.caption).foregroundStyle(Color.muted)
            HStack {
                Button("关闭",action:close).buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button("前往存储管理") {
                    close()
                    m.panel = nil
                    m.managing = true
                }.buttonStyle(ActionStyle(primary:true)).disabled(m.busy || m.importWorking)
            }
        }.fixedSize(horizontal:false,vertical:true).padding(20).frame(width:385).buttonStyle(.plain)
    }

    private func path(_ title:String,location:Location,file:String) -> some View {
        let root = location.source.path
        let path = root.isEmpty ? file : (root as NSString).appendingPathComponent(file)
        return VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(title+" "+location.source.displayName).fontWeight(.medium)
                Spacer()
                Button("定位") { m.revealOriginal(location) }.foregroundStyle(Color.accentInk)
                    .help("定位已记录的文件，可能唤醒硬盘或下载文件。")
            }
            Text(path).font(KeptUI.caption).foregroundStyle(Color.muted).lineLimit(3).truncationMode(.middle)
                .help(path).textSelection(.enabled)
        }
    }
}

private struct FolderPanel:View {
    @ObservedObject var m:Model
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text(m.proposed?.inPlace == true ? "原地建库" : (m.proposed == nil ? "位置维护" : "目录归属")).font(.system(size:19,weight:.semibold))
                Spacer()
                Button { m.panel = nil } label: { Image(systemName:"xmark.circle.fill").font(.system(size:19)).foregroundStyle(Color.muted) }
                    .keyboardShortcut(.cancelAction)
            }
            folder
        }.padding(24).frame(width:718).background(Color.shelf)
            .buttonStyle(.plain).tint(.accentInk)
    }
    @ViewBuilder var folder:some View {
        if let proposed = m.proposed, proposed.inPlace == true {
            FolderSetup(m:m,source:proposed).id(proposed.id)
        } else if let proposed = m.proposed, let src = m.cat.sources.first(where:{
            $0.id == proposed.id && !$0.isManagedOriginals && !$0.remote && $0.inventory == nil
        }) {
            FolderSetup(m:m,source:src).id(src.id)
        } else if m.settingsPage == nil { FolderList(m:m) }
    }
}

private struct LibraryInDevelopment:View {
    @ObservedObject var m:Model
    var body:some View {
        VStack(spacing:12) {
            Image(systemName:"hammer")
                .font(.system(size:32,weight:.medium)).foregroundStyle(Color.accentInk)
                .frame(width:72,height:72).background(Color.accentInk.opacity(0.09),in:Circle())
            Text(m.cat.current.name).font(KeptUI.title)
                .lineLimit(2).multilineTextAlignment(.center)
            Text("开发中，暂未开放").font(.system(size:14)).foregroundStyle(Color.muted)
            Button { m.switchLibrary(m.cat.mainLibrary.id) } label:{
                Label("返回"+m.cat.mainLibrary.name,systemImage:"arrow.left").lineLimit(1)
            }.buttonStyle(ActionStyle()).padding(.top,10)
        }.frame(maxWidth:420).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

struct RootView:View {
    @ObservedObject var m:Model
    @AppStorage(KeptAppearance.key) private var appearance = KeptAppearance.system
    @State private var choosingLibrary = false
    @State private var navigation = BrowserNavigation()
    private var workspace:some View {
        HStack(spacing:0) {
            Sidebar(m:m,choosingLibrary:$choosingLibrary).disabled(m.importWorking || m.writingMetadata)
            Divider()
            if !m.cat.isMainLibrary {
                LibraryInDevelopment(m:m)
            } else if m.organizing {
                WorkspaceCenter(m:m).id(m.cat.workspaceID)
            } else if m.managing {
                StorageCenter(m:m).id(m.cat.current.id)
            } else {
                // Keep the browser mounted so returning preserves scroll, filters and selection.
                Group {
                    if m.section == .smart { SmartGallery(m:m,navigation:navigation).id(m.cat.current.id) }
                    else { Gallery(m:m,navigation:navigation).id(m.cat.current.id) }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .disabled(m.previewing)
                .allowsHitTesting(!m.previewing)
                .accessibilityHidden(m.previewing)
                .opacity(m.previewing ? 0 : 1)
                .overlay {
                    if case .preview(let order) = m.panel {
                        PreviewPanel(m:m,order:order).disabled(choosingLibrary)
                    }
                }
            }
        }
    }
    var body:some View {
        Group {
            if let step = m.guide {
                GettingStarted(m:m,step:step)
            } else if m.hotSetupRequired {
                HotSettingsView(m:m,onboarding:true).id(m.cat.workspaceID)
            } else {
                workspace
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .onChange(of:BrowserNavigation.Route(m),initial:true) { _,_ in navigation.update(m) }
            .overlayPreferenceValue(LibraryButtonBounds.self) { bounds in
                if choosingLibrary, let bounds {
                    GeometryReader { proxy in
                        let button = proxy[bounds]
                        Button { choosingLibrary = false } label:{
                            Color.clear.contentShape(Rectangle())
                        }.accessibilityLabel("关闭资产库菜单")
                        LibraryDropdown(m:m,isPresented:$choosingLibrary)
                            .offset(x:button.minX,y:button.maxY+5)
                    }
                }
            }
            .disabled(m.settingsPage != nil)
            .accessibilityHidden(m.settingsPage != nil)
            .overlay {
                if let page = m.settingsPage {
                    LibrarySettings(m:m,page:page)
                        .onAppear { choosingLibrary = false }
                }
            }
            .ignoresSafeArea().background(Color.plane).foregroundStyle(Color.ink).font(KeptUI.body).buttonStyle(.plain)
            .task(id:m.analysisJob,priority:.utility) { await m.analyzePhotos() }
            .task(id:m.cat.current.id) {
                while !Task.isCancelled {
                    m.checkAuditSchedule()
                    do { try await Task.sleep(for:.seconds(3600)) } catch { return }
                }
            }
            .tint(Color.accentInk)
            .onChange(of:appearance) { _,mode in mode.apply(to:NSApplication.shared) }
            .onAppear { if !m.cat.appleSources.isEmpty { m.refreshDisks() } }
            .onChange(of:m.demo && m.guide == nil && m.settingsPage == nil,initial:true) { _,visible in
                if visible { m.showFirstTip("demo","演示库使用模拟设备。试试搜索 8464，点左上角库名可切回个人库。") }
            }
            .sheet(isPresented:$m.startingBackup) { BackupSetup(m:m,joining:nil) }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didMountNotification)) { event in
                if let url = event.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL { m.refreshDisks(mounted:url.path) }
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didRenameVolumeNotification)) { event in
                if let old = event.userInfo?[NSWorkspace.oldVolumeURLUserInfoKey] as? URL { m.volumeRemoved(old.path) }
                if let url = event.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL { m.refreshDisks(mounted:url.path) }
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didUnmountNotification)) { event in
                if let url = event.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL { m.volumeRemoved(url.path) }
            }
            .sheet(isPresented:Binding(get:{ m.panel == .folder },set:{ shown in
                if !shown && m.panel == .folder { m.panel = nil }
            })) { FolderPanel(m:m) }
            .sheet(isPresented:Binding(get:{ m.assistantDisk != nil },set:{ if !$0 { m.assistantDisk = nil } })) {
                if let disk = m.assistantDisk { DiskAssistant(m:m,disk:disk) }
            }
            .sheet(item:$m.appleRequest) { request in
                ApplePhotosPanel(m:m,request:request)
            }
            .sheet(item:$m.photoReview) { request in
                PhotoReviewSheet(m:m,request:request)
            }
            .sheet(isPresented:Binding(get:{ m.importing && !m.hotSetupRequired },set:{ m.importing = $0 })) {
                ImportCenter(m:m).id(m.demo)
                    .frame(width:990,height:min(690,(NSScreen.main?.visibleFrame.height ?? 800)-76))
                    .interactiveDismissDisabled(m.importWorking)
                    .buttonStyle(.plain).tint(.accentInk)
            }
            .overlay(alignment:.bottom) {
                VStack(spacing:8) {
                    if !m.status.isEmpty {
                        Text(m.status).padding(.horizontal,18).padding(.vertical,12).background(.regularMaterial,in:Capsule())
                    }
                    if let notice = m.importNotice, !m.previewing && m.settingsPage == nil && !m.importing && !m.managing && !m.organizing {
                        ImportNoticeView(m:m,notice:notice)
                            .transition(.move(edge:.bottom).combined(with:.opacity))
                    }
                }.padding(.bottom,44).animation(.easeOut(duration:0.16),value:m.importNotice != nil)
            }
    }
}
