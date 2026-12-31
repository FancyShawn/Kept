import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Model {
    func choosePicture() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "以图搜图"
        panel.message = "选一张图片，在当前图库查找相似画面。只在本机比对，不导入图片。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        readPicture(file:url,name:url.lastPathComponent)
    }

    func findVersions(_ item:Asset) {
        let url = item.sample ? Bundle.main.url(forResource:item.id,withExtension:"jpg",subdirectory:"Samples") :
            LocalPreview.poster(item.id,in:store.cache)
        guard let url else { note("没有可用的本机预览"); return }
        readPicture(file:url,name:item.name,assetID:item.id)
    }

    // Offer an example from this library only, preferring a simple pair.
    var compressedExample:Asset? {
        guard !photoIndex.groups.isEmpty else { return nil }
        let indexed = Dictionary(uniqueKeysWithValues:all.map { ($0.id,$0) })
        var fallback:Asset?
        for ids in photoIndex.groups {
            guard let pair = PhotoComparison(ids.compactMap { indexed[$0] },index:photoIndex),
                  let item = pair.items.first(where:{ pair.compressed.contains($0.id) }) else { continue }
            if ids.count == 2 { return item }
            if fallback == nil { fallback = item }
        }
        return fallback
    }

    func acceptPicture(_ providers:[NSItemProvider]) -> Bool {
        guard !busy, !importWorking, !previewing, let provider = providers.first else { return false }
        let isFile = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        let type = isFile ? UTType.fileURL : .image
        guard provider.hasItemConformingToTypeIdentifier(type.identifier) else { return false }
        let ticket = UUID()
        pictureRequest = ticket
        provider.loadDataRepresentation(forTypeIdentifier:type.identifier) { [weak self] data,_ in
            Task { @MainActor in
                guard let self, self.pictureRequest == ticket else { return }
                if let data, isFile, let url = URL(dataRepresentation:data,relativeTo:nil), url.isFileURL {
                    self.readPicture(file:url,name:url.lastPathComponent)
                } else if !isFile, let data {
                    self.readPicture(data:data,name:"拖入的图片")
                } else {
                    self.pictureRequest = nil
                    self.note("无法读取，请拖入本地图片文件")
                }
            }
        }
        return true
    }

    private func readPicture(file:URL? = nil,data:Data? = nil,name:String,assetID:String? = nil) {
        let ticket = UUID()
        pictureRequest = ticket
        Task {
            let result = await Task.detached(priority:.userInitiated) {
                let access = file?.startAccessingSecurityScopedResource() == true
                defer { if access { file?.stopAccessingSecurityScopedResource() } }
                return PictureQuery.decode(file:file,data:data,name:name,assetID:assetID)
            }.value
            guard pictureRequest == ticket else { return }
            pictureRequest = nil
            guard !previewing, !importing, !managing, !organizing, settingsPage == nil else { return }
            guard let result else { note("无法读取图片，请选择本机可用的图片文件"); return }
            showPicture(result)
        }
    }
}

struct PictureSearchButton:View {
    @ObservedObject var m:Model
    @State private var open = false
    var body:some View {
        Button { open = true } label:{
            Group {
                if m.pictureRequest != nil { ProgressView().controlSize(.small) }
                else { Image(systemName:"photo").font(.system(size:15,weight:.medium)) }
            }.frame(width:24,height:27).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(m.pictureQuery == nil ? Color.muted : Color.accentInk)
            .accessibilityLabel("以图搜图与搜索示例").help("以图搜图 · 也可把图片拖入图库")
            .popover(isPresented:$open,arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:12) {
                    Text("以图搜图").font(.headline)
                    Button {
                        open = false
                        DispatchQueue.main.async { m.choosePicture() }
                    } label:{
                        VStack(spacing:6) {
                            Label("选择图片或拖到这里",systemImage:"photo.on.rectangle").fontWeight(.medium)
                            Text("在当前图库查找相似画面，不导入图片").font(.caption).foregroundStyle(Color.muted)
                        }.frame(maxWidth:.infinity).padding(.vertical,14)
                            .background(Color.surface,in:RoundedRectangle(cornerRadius:9))
                            .contentShape(Rectangle())
                    }.foregroundStyle(Color.accentInk)
                        .onDrop(of:[.fileURL,.image],isTargeted:nil) { files in
                            open = false
                            return m.acceptPicture(files)
                        }
                    if let example = m.compressedExample {
                        Button { open = false; m.findVersions(example) } label:{
                            HStack(spacing:10) {
                                MediaFrame(asset:example,store:m.store).frame(width:52,height:36)
                                    .clipShape(RoundedRectangle(cornerRadius:5))
                                Text("用压缩图找原图").fontWeight(.medium)
                                Spacer()
                                Image(systemName:"chevron.right").foregroundStyle(Color.muted)
                            }.contentShape(Rectangle())
                        }
                    }
                    Divider()
                    Text("试试这样搜").font(.callout).foregroundStyle(Color.muted)
                    ForEach(["今年的连拍","没有备份的截图","收藏的视频","去年冬天的咖啡"],id:\.self) { phrase in
                        Button {
                            open = false
                            m.go(.all)
                            m.search = phrase
                        } label:{
                            HStack {
                                Image(systemName:"magnifyingglass").foregroundStyle(Color.muted)
                                Text(phrase)
                                Spacer()
                                Image(systemName:"arrow.up.left").foregroundStyle(Color.muted)
                            }.contentShape(Rectangle())
                        }
                    }
                }.padding(17).frame(width:292).foregroundStyle(Color.ink).buttonStyle(.plain)
            }
    }
}

struct GallerySearchContext:View {
    @ObservedObject var m:Model
    let summary:String
    var body:some View {
        if let query = m.pictureQuery {
            HStack(spacing:10) {
                Image(decorative:query.preview,scale:1).resizable().scaledToFill()
                    .frame(width:46,height:34).clipShape(RoundedRectangle(cornerRadius:5))
                Text(query.name).lineLimit(1).truncationMode(.middle).help(query.name)
                Text("按画面相似度和清晰度排列").foregroundStyle(Color.muted).lineLimit(1)
                Spacer(minLength:0)
                Button("退出以图搜图") { m.pictureQuery = nil; m.selected = nil }.foregroundStyle(Color.accentInk).fixedSize()
            }.font(.callout).padding(.bottom,12)
        } else if !summary.isEmpty {
            HStack {
                Image(systemName:"line.3.horizontal.decrease")
                Text(summary).lineLimit(1).help(summary)
            }.font(.callout).foregroundStyle(Color.accentInk).padding(.bottom,11)
        }
    }
}

struct GalleryFilterChips:View {
    @ObservedObject var m:Model
    var body:some View {
        HStack(spacing:6) {
            if let src = m.source {
                chip(src.displayName) { m.sourceID = nil }
                    .help("按上次索引或清单匹配筛选，不连接设备 · "+src.displayName)
                if src.inPlace == true {
                    ChoiceMenu(label:"原目录",value:m.sourceFolder.isEmpty ? "全部子目录" : m.sourceFolder) {
                        MenuChoices("原目录",selection:$m.sourceFolder) {
                            Text("全部子目录").tag("")
                            ForEach(FolderSetup.paths(in:src).sorted(),id:\.self) { path in Text(path).tag(path) }
                        }
                    }.frame(maxWidth:158).onChange(of:m.sourceFolder) { _,_ in m.selected = nil }
                }
            }
            if m.year != 0 { chip(captureYearTitle(m.year)) { m.year = 0 } }
            if m.kind != .all { chip(m.kind.rawValue) { m.kind = .all } }
        }.padding(.top,10)
    }

    private func chip(_ value:String,clear:@escaping ()->Void) -> some View {
        Button { clear(); m.selected = nil } label:{
            HStack(spacing:5) {
                Text(value).lineLimit(1).truncationMode(.middle)
                Image(systemName:"xmark").font(.system(size:9,weight:.semibold))
            }.padding(.horizontal,9).frame(height:25).background(Color.surface,in:RoundedRectangle(cornerRadius:7))
        }.font(KeptUI.caption).accessibilityLabel("移除筛选 "+value)
    }
}

struct StackBadge:View {
    let stack:GalleryResults.Stack
    let compact:Bool
    let action:()->Void
    var body:some View {
        let text = stack.expanded ? "收起" : "\(stack.count)"
        let help = stack.expanded ? "收起这组相似照片" : "展开 \(stack.count) 张相似照片"
        Button(action:action) {
            HStack(spacing:4) {
                if !compact || stack.expanded { Image(systemName:stack.expanded ? "chevron.up" : "square.stack.fill") }
                if !compact || !stack.expanded { Text(text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65) }
            }.font(.system(size:11,weight:.semibold)).foregroundStyle(.white)
                .padding(.horizontal,compact ? 3 : 7).frame(width:compact ? 23 : nil,height:compact ? 19 : 23)
                .background(Color.black.opacity(0.65),in:Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityLabel(help).help(help)
    }
}
