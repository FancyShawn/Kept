import SwiftUI

struct Inspector: View {
    @ObservedObject var m:Model
    var a:Asset
    @State private var open:String?
    func title(_ name:String,_ count:Int) -> some View {
        HStack {
            Text(name).fontWeight(.semibold)
            Spacer()
            Text("\(count)").foregroundStyle(Color.muted)
        }.padding(.bottom,5)
    }
    func locationLabel(_ loc:Location) -> (String,Color) {
        if a.releasedIDs.contains(loc.source.id) { return ("已模拟释放",.muted) }
        if a.deleted != nil { return !m.demo || loc.source.connected ? ("已标记",.warn) : ("等待接入",.muted) }
        if let photo = loc.copy.applePhoto {
            if loc.source.mountedPhotos(m.disks) == nil { return ("离线 · 上次记录",.muted) }
            return photo.local ? ("Apple 照片",.accentInk) : ("仅索引",.muted)
        }
        if loc.source.inventory != nil || loc.source.activeManual(a.year) != nil { return ("历史索引",.muted) }
        if m.demo && !loc.source.connected { return ("离线 · 上次记录",.muted) }
        if loc.copy.uncertain || a.conflict { return ("待核对",.warn) }
        if let part = loc.copy.missingLivePart { return ("缺 "+part,.warn) }
        let missing = a.files.filter { part in !loc.copy.files.contains { $0.hash == part.hash } }.map(\.ext)
        if !missing.isEmpty {
            if m.cat.group(loc.source.groupID)?.requireXMP == false && missing == ["XMP"] { return ("无 XMP",.muted) }
            return ("缺 "+missing.joined(separator:" / "),.warn)
        }
        return (m.demo ? "完整" : "上次完整",.accentInk)
    }
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Text("素材详情").font(.system(size:16,weight:.semibold))
                Spacer()
                Button { m.toggleStar(a) } label: {
                    Image(systemName:a.favorite ? "heart.fill" : "heart")
                        .foregroundStyle(a.favorite ? Color.red : .ink).font(.system(size:17))
                }.help(a.favorite ? "取消收藏" : "加入收藏")
            }.padding(.top,a.deleted == nil ? 41 : 19).padding(.bottom,19)
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Button { m.selected = a.id; m.panel = .preview(nil) } label:{
                        Color.clear.aspectRatio(m.section.showWholeImage ? 1.2 : 1.66,contentMode:.fit)
                            .overlay { InspectorCover(m:m,a:a).id(m.previewRevision) }
                            .overlay(alignment:.bottomTrailing) {
                                Image(systemName:"arrow.up.left.and.arrow.down.right")
                                    .foregroundStyle(.white)
                                    .padding(7).background(.black.opacity(0.55),in:Circle()).padding(9)
                            }.clipShape(RoundedRectangle(cornerRadius:10))
                    }.help("放大预览")
                    HStack(alignment:.center){
                        Text(a.stem).font(.system(size:19,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(a.kind == .live ? "Live Photo" : a.kind.rawValue)
                            .font(.system(size:11,weight:.medium)).foregroundStyle(Color.accentInk)
                            .padding(.horizontal,8).padding(.vertical,4).background(Color.accentInk.opacity(0.10),in:Capsule())
                    }
                    AssetYearView(m:m,a:a)
                    if let info = m.insights.entries[a.id], a.deleted == nil {
                        InsightDetails(info:info)
                    }
                    if a.kind == .photo && a.deleted == nil {
                        ImageClassification(m:m,asset:a)
                    }
                    if let tags = m.photoIndex.photos[a.id]?.tags, !tags.isEmpty, a.deleted == nil {
                        SmartTagButtons(m:m,tags:tags)
                    }
                    if a.deleted == nil {
                        Divider()
                        ProjectMembershipView(m:m,a:a)
                        Divider()
                        ForEach(a.groups.filter { $0.applies(a,m.current) }) { group in
                            let status = a.status(group.id)
                            let hit = a.inventoryHits[group.id]
                            HStack {
                                Text(m.cat.storageTitle(group)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(status == .listed ? "清单匹配" : status.label)
                                    .foregroundStyle(status == .absent ? Color.warn : status.color)
                            }.font(.caption)
                            if status == .listed, let hit {
                                Text(hit.name+" / "+hit.path+" · "+hit.at.formatted(date:.numeric,time:.shortened))
                                    .textSelection(.enabled).font(.caption2).foregroundStyle(Color.muted)
                            }
                        }
                    }
                    Divider().padding(.vertical,3)
                    title("组成文件",a.files.count)
                    ForEach(a.files,id:\.self) { part in
                        HStack(spacing:9) {
                            Image(systemName:part.ext == "XMP" ? "doc.text" : (ScannerEngine.movies.contains(part.ext) ? "film" : "photo"))
                                .frame(width:17).foregroundStyle(Color.muted)
                            Text((part.file as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:4)
                            Text(sizeText(part.size)).foregroundStyle(Color.muted)
                        }.font(.system(size:12)).help(part.name)
                    }
                    if a.conflict {
                        Text("同名配对或副本信息有差异，需核对原件。").font(.caption).foregroundStyle(Color.warn)
                    }
                    Divider().padding(.vertical,4)
                    title("存储位置",a.locations.count)
                    if a.locations.isEmpty {
                        Text("仅有历史记录，原件位置待核对。请按上面的清单路径查找，或接入归档目录完整校验。")
                            .font(.caption).foregroundStyle(Color.warn)
                    }
                    ForEach(a.locations) { loc in
                        let tag = locationLabel(loc)
                        Button {
                            withAnimation(.easeInOut(duration:0.15)) { open = open == loc.id ? nil : loc.id }
                        } label: {
                            HStack(spacing:9) {
                                Image(systemName:loc.source.symbol).font(.system(size:14)).frame(width:17).foregroundStyle(Color.muted)
                                Text(loc.source.displayName).lineLimit(1)
                                Spacer(minLength:2)
                                Text(tag.0).foregroundStyle(tag.1).font(.system(size:12))
                                Image(systemName:open == loc.id ? "chevron.down" : "chevron.right").font(.system(size:9)).foregroundStyle(Color.muted)
                            }.frame(height:20).contentShape(Rectangle())
                        }
                        if open == loc.id {
                            VStack(alignment:.leading,spacing:6) {
                                if let photo = loc.copy.applePhoto {
                                    Text(loc.source.photoDeviceName+" · "+loc.source.path).textSelection(.enabled)
                                    if !photo.albums.isEmpty { Text("相册 · "+photo.albums.joined(separator:"、")) }
                                } else if loc.source.isManagedOriginals {
                                    Text("在册管理原件 · \(loc.copy.files.count) 个文件")
                                } else {
                                    Text(loc.source.path+"/"+loc.copy.primary).textSelection(.enabled)
                                }
                                if !m.demo {
                                    Text("扫描于 "+loc.source.scanned.formatted(date:.numeric,time:.shortened))
                                    if !loc.source.isApplePhotos {
                                        Button { m.revealOriginal(loc) } label:{
                                            Label("在访达中取原片",systemImage:"folder")
                                        }.foregroundStyle(Color.accentInk).help("只访问这个位置，选中原片及配套文件。可能唤醒硬盘。")
                                    }
                                }
                            }.font(.caption).foregroundStyle(Color.muted).padding(9).frame(maxWidth:.infinity,alignment:.leading)
                                .background(Color.surface,in:RoundedRectangle(cornerRadius:8))
                        }
                    }
                    if let when = a.deleted {
                        Text("移入回收站于 "+when.formatted(date:.numeric,time:.shortened)).font(.caption).foregroundStyle(Color.warn)
                    } else if !m.demo && !a.locations.isEmpty {
                        Text("优先显示 Mac 或已挂载硬盘的原片，浏览不会主动访问 NAS 或云盘。").font(.caption).foregroundStyle(Color.muted)
                    }
                }.padding(.bottom,16).padding(.trailing,14)
            }.scrollIndicators(.hidden)
            if a.deleted == nil {
                Divider().padding(.bottom,12)
                if m.demo && a.released {
                    Button { m.undoRelease(a) } label: {
                        Text("撤销模拟释放").frame(maxWidth:.infinity)
                    }.buttonStyle(ActionStyle()).padding(.bottom,8)
                }
                if a.appleControlled {
                    Label("请在 Apple「照片」中删除",systemImage:"photo.on.rectangle.angled")
                        .font(.callout).foregroundStyle(Color.muted).padding(.bottom,18)
                        .help("删除后同步图库，在册会更新这项素材的状态。")
                } else {
                    Button { m.mark(a) } label: {
                        Label("移入回收站…",systemImage:"trash").frame(maxWidth:.infinity)
                    }.buttonStyle(ActionStyle(danger:true)).disabled(m.busy || m.importWorking).padding(.bottom,18)
                }
            }
        }.padding(.horizontal,19).frame(width:281).background(Color.shelf)
    }
}

private struct FolderPanel:View {
    @ObservedObject var m:Model
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text(m.proposed == nil ? "已有位置" : "目录归属").font(.system(size:19,weight:.semibold))
                Spacer()
                Button { m.panel = nil } label: { Image(systemName:"xmark.circle.fill").font(.system(size:19)).foregroundStyle(Color.muted) }
                    .keyboardShortcut(.cancelAction)
            }
            folder
        }.padding(24).frame(width:718).background(Color.shelf)
            .buttonStyle(.plain).tint(.accentInk)
    }
    @ViewBuilder var folder:some View {
        if let proposed = m.proposed, let src = m.cat.sources.first(where:{
            $0.id == proposed.id && !$0.isManagedOriginals && !$0.remote && $0.inventory == nil
        }) {
            FolderSetup(m:m,source:src).id(src.id)
        } else { FolderList(m:m) }
    }
}

private struct LibraryInDevelopment:View {
    @ObservedObject var m:Model
    var body:some View {
        VStack(spacing:12) {
            Image(systemName:"hammer")
                .font(.system(size:32,weight:.medium)).foregroundStyle(Color.accentInk)
                .frame(width:72,height:72).background(Color.accentInk.opacity(0.09),in:Circle())
            Text(m.cat.current.name).font(.system(size:24,weight:.bold))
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
                    if m.section == .smart { SmartGallery(m:m).id(m.cat.current.id) }
                    else { Gallery(m:m) }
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
            if m.hotSetupRequired {
                HotSettingsView(m:m,onboarding:true).id(m.cat.workspaceID)
            } else {
                workspace
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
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
            .ignoresSafeArea().background(Color.plane).buttonStyle(.plain)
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
            .sheet(item:$m.appleRequest) { request in
                ApplePhotosPanel(m:m,request:request)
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

private struct AssetYearView:View {
    @ObservedObject var m:Model
    let a:Asset
    @State private var editor = false
    @State private var draft = ""
    @State private var error = ""
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(a.day+"   ·   "+sizeText(a.bytes)).foregroundStyle(Color.muted)
                Spacer()
                Button(a.year == 0 || a.dateDisputed ? "确认年份" : "改年份") {
                    draft = m.nearbyYear(a).map(String.init) ?? (a.year == 0 ? "" : String(a.year))
                    error = ""
                    editor = true
                }.foregroundStyle(Color.accentInk).disabled(m.busy || a.deleted != nil)
            }
            if let evidence = a.dateEvidence {
                Text(evidence).font(.caption).foregroundStyle(a.dateDisputed ? Color.warn : Color.muted)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }.font(.system(size:12))
            .sheet(isPresented:$editor) {
                VStack(alignment:.leading,spacing:14) {
                    Text("确认拍摄年份").font(.headline)
                    if let suggested = m.nearbyYear(a) {
                        Text("同一文件夹中前后相邻的照片均拍于 \(String(suggested)) 年，请核对建议年份。")
                            .font(.callout).foregroundStyle(Color.accentInk)
                    }
                    Text(a.name).lineLimit(1).truncationMode(.middle)
                    Text("只调整在册里的年份和保留期限。原件、拍摄信息和项目归属保持不变。")
                        .fixedSize(horizontal:false,vertical:true).foregroundStyle(Color.muted)
                    TextField("例如 2023",text:$draft).textFieldStyle(.roundedBorder)
                    if !error.isEmpty { Text(error).foregroundStyle(Color.warn) }
                    HStack {
                        if m.cat.current.yearOverrides?[a.id] != nil {
                            Button("恢复自动识别") { save(nil) }.foregroundStyle(Color.accentInk)
                        }
                        Spacer()
                        Button("取消") { editor = false }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                        Button("确认") {
                            guard let value = Int(draft), (1900...2200).contains(value) else {
                                error = "请输入 1900 到 2200 之间的年份。"; return
                            }
                            save(value)
                        }.keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary:true))
                    }
                }.padding(24).frame(width:404).background(Color.shelf)
            }
    }
    private func save(_ year:Int?) {
        do {
            try m.setYear(year,for:a.id)
            editor = false
            if m.year != 0, let asset = m.all.first(where:{ $0.id == a.id }) {
                m.year = asset.year == 0 ? -1 : asset.year
            }
        } catch { self.error = error.localizedDescription }
    }
}
