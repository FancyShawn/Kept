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
                        .foregroundStyle(a.favorite ? Color.red : .white.opacity(0.8)).font(.system(size:17))
                }.help(a.favorite ? "取消收藏" : "加入收藏")
            }.padding(.top,41).padding(.bottom,19)
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Button { m.panel = .preview } label:{
                        Color.clear.aspectRatio(1.66,contentMode:.fit)
                            .overlay { InspectorCover(m:m,a:a).id(m.previewRevision) }
                            .overlay(alignment:.bottomTrailing) {
                                Image(systemName:"arrow.up.left.and.arrow.down.right")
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
                    if a.deleted == nil {
                        Divider()
                        ProjectMembershipView(m:m,a:a)
                        Divider()
                        ForEach(a.groups.filter { $0.applies(a,m.current) }) { group in
                            let status = a.status(group.id)
                            let hit = a.inventoryHits[group.id]
                            HStack {
                                Text(group.name).lineLimit(1)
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
                    title(a.deleted == nil ? "存储位置" : "全局删除标记",a.locations.count)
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
                                Text(loc.source.name).lineLimit(1)
                                Spacer(minLength:2)
                                Text(tag.0).foregroundStyle(tag.1).font(.system(size:12))
                                Image(systemName:open == loc.id ? "chevron.down" : "chevron.right").font(.system(size:9)).foregroundStyle(Color.muted)
                            }.frame(height:20).contentShape(Rectangle())
                        }
                        if open == loc.id {
                            VStack(alignment:.leading,spacing:6) {
                                if loc.source.isManagedOriginals {
                                    Text("在册管理原件 · \(loc.copy.files.count) 个文件")
                                } else {
                                    Text(loc.source.path+"/"+loc.copy.primary).textSelection(.enabled)
                                }
                                if !m.demo {
                                    Text("扫描于 "+loc.source.scanned.formatted(date:.numeric,time:.shortened))
                                    Button { m.revealOriginal(loc) } label:{
                                        Label("在访达中取原片",systemImage:"folder")
                                    }.foregroundStyle(Color.accentInk).help("只访问这个位置，选中原片及配套文件。可能唤醒硬盘。")
                                }
                            }.font(.caption).foregroundStyle(Color.muted).padding(9).frame(maxWidth:.infinity,alignment:.leading)
                                .background(Color.surface,in:RoundedRectangle(cornerRadius:8))
                        }
                    }
                    if let when = a.deleted {
                        Text("标记于 "+when.formatted(date:.numeric,time:.shortened)+"，原件未删除。").font(.caption).foregroundStyle(Color.warn)
                    } else if !m.demo && !a.locations.isEmpty {
                        Text("优先显示 Mac 或已挂载硬盘的原片，浏览不会主动访问 NAS 或云盘。").font(.caption).foregroundStyle(Color.muted)
                    }
                }.padding(.bottom,16).padding(.trailing,14)
            }.scrollIndicators(.hidden)
            Divider().padding(.bottom,12)
            if a.deleted == nil && m.demo && (a.candidate(m.current) || a.released) {
                Button { a.released ? m.undoRelease(a) : m.release([a.id]) } label: {
                    Text(a.released ? "撤销模拟释放" : "模拟释放过期副本").frame(maxWidth:.infinity)
                }.buttonStyle(ActionStyle()).padding(.bottom,8)
            }
            Button { m.mark(a) } label: {
                Label(a.deleted == nil ? "标记全局删除" : "恢复素材",systemImage:a.deleted == nil ? "trash" : "arrow.uturn.backward")
                    .frame(maxWidth:.infinity)
            }.buttonStyle(ActionStyle(primary:a.deleted != nil,danger:a.deleted == nil)).padding(.bottom,18)
        }.padding(.horizontal,19).frame(width:281).background(Color.shelf)
    }
}

struct Panels:View {
    @ObservedObject var m:Model
    var type:Panel
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text(name).font(.system(size:19,weight:.semibold))
                Spacer()
                Button { m.panel = nil } label: { Image(systemName:"xmark.circle.fill").font(.system(size:19)).foregroundStyle(Color.muted) }
                    .keyboardShortcut(.cancelAction)
            }
            switch type {
            case .folder: folder
            case .backups: backups
            case .years: SpaceReview(m:m)
            case .cache: PreviewStatus(m:m)
            case .preview:
                if let a = m.chosen {
                    OfflineViewer(m:m,a:a).id(a.id+String(m.previewRevision))
                }
            }
        }.padding(24).frame(width:type == .preview ? min(1100,(NSScreen.main?.visibleFrame.width ?? 1200)-95) : (type == .folder || type == .years ? 718 : 570)).background(Color.shelf)
            .buttonStyle(.plain).tint(.accentInk).preferredColorScheme(.dark)
    }
    var name:String {
        switch type {
        case .folder: return m.proposed == nil ? "已有位置" : "目录归属"
        case .backups: return (m.demo ? "演示库" : "个人库")+" · 管理数据备份"
        case .years: return "备份与空间"
        case .preview: return m.chosen?.name ?? "预览"
        case .cache: return "离线预览 · "+m.cat.current.name
        }
    }
    @ViewBuilder var folder:some View {
        if let proposed = m.proposed, let src = m.cat.sources.first(where:{
            $0.id == proposed.id && !$0.isManagedOriginals && !$0.remote && $0.inventory == nil
        }) {
            FolderSetup(m:m,source:src).id(src.id)
        } else { FolderList(m:m) }
    }
    var backups:some View {
        let list = m.store.list(m.demo)
        return VStack(alignment:.leading,spacing:15) {
            Text("本机保留最近 12 份快照。每份涵盖全部资产库、介质、路径、索引、收藏和删除标记，不含原件及预览。")
            Text("本机快照无法防止整机损坏。快照未加密，请妥善保管。").foregroundStyle(Color.warn)
            if !m.demo {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Label("外部备份 · 按需访问",systemImage:"externaldrive").font(.headline)
                        Spacer()
                        if m.mirror != nil {
                            Button("忘记位置") { m.forgetBackupDestination() }
                                .foregroundStyle(Color.muted).help("仅清除本机设置，保留外部文件")
                        }
                    }
                    if let path = m.mirror {
                        Text(path).font(.caption).textSelection(.enabled).lineLimit(2).truncationMode(.middle).foregroundStyle(Color.muted)
                        HStack {
                            Text(m.backupSummary).font(.callout).foregroundStyle(m.backupFailed ? Color.warn : Color.muted)
                            Spacer()
                            Button(m.backingUp ? "备份中…" : m.backupFailed ? "重试备份" : "立即备份") {
                                m.backupNow()
                            }.buttonStyle(ActionStyle(primary:true))
                        }
                    } else {
                        Button("选择位置并备份…") { m.chooseBackupDestination() }.buttonStyle(ActionStyle(primary:true))
                    }
                    Text("仅手动复制最新管理快照。启动、保存和重新挂载均不会访问外部备份位置。")
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                }.padding(14).background(Color.surface,in:RoundedRectangle(cornerRadius:10))
                    .disabled(m.backingUp)
            } else {
                Text("外部备份改为手动执行。可在个人库中备份到移动硬盘或 NAS。").foregroundStyle(Color.muted)
            }
            HStack {
                Button("导出快照…") { m.exportCopy() }.buttonStyle(ActionStyle(primary:m.demo))
                Button("从文件恢复…") { m.restore() }.buttonStyle(ActionStyle())
                Spacer()
                Button("在访达中查看") { NSWorkspace.shared.open(m.store.backups) }.foregroundStyle(Color.accentInk)
            }
            Divider()
            Text("本机快照 · \(list.count)").font(.headline)
            ScrollView {
                VStack(spacing:12) {
                    ForEach(list,id:\.self) { url in
                        HStack {
                            Image(systemName:"clock.arrow.circlepath").foregroundStyle(Color.accentInk)
                            if let stamp = try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate {
                                Text(stamp.formatted(date:.numeric,time:.standard))
                            }
                            Spacer()
                            Text(sizeText(Int64((try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0))).foregroundStyle(Color.muted)
                            Button("恢复") { m.restore(url) }.foregroundStyle(Color.accentInk)
                        }
                    }
                }.padding(.horizontal,5)
            }.frame(height:m.demo ? 180 : 140)
            if m.demo {
                Button("重置演示数据") {
                    if m.confirm("重置演示库？","将重置演示区的全部资产库、介质和模拟记录，个人库不受影响。","重置") {
                        m.perform { try m.commit(.example(year:m.current)); m.go(.all); m.panel = nil }
                    }
                }.foregroundStyle(Color.muted)
            }
        }.disabled(m.busy)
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
                Gallery(m:m)
                if let a = m.chosen {
                    Divider()
                    Inspector(m:m,a:a).id(a.id)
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
            .ignoresSafeArea().background(Color.plane).buttonStyle(.plain)
            .tint(Color.accentInk).preferredColorScheme(.dark)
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
            .sheet(item:$m.panel) { Panels(m:m,type:$0) }
            .sheet(isPresented:Binding(get:{ m.importing && !m.hotSetupRequired },set:{ m.importing = $0 })) {
                ImportCenter(m:m).id(m.demo)
                    .frame(width:990,height:min(690,(NSScreen.main?.visibleFrame.height ?? 800)-76))
                    .interactiveDismissDisabled(m.importWorking)
                    .buttonStyle(.plain).tint(.accentInk).preferredColorScheme(.dark)
            }
            .overlay(alignment:.bottom) {
                if !m.status.isEmpty {
                    Text(m.status).padding(.horizontal,18).padding(.vertical,12).background(.regularMaterial,in:Capsule()).padding(.bottom,44)
                }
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
                    draft = a.year == 0 ? "" : String(a.year)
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
