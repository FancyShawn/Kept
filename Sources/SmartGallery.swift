import SwiftUI

struct CategoryMenu:View {
    @ObservedObject var m:Model
    let ids:Set<String>
    var presentation:ChoicePresentation = .compact
    var body:some View {
        ChoiceMenu(label:"调整分类",value:"调整分类",icon:"tag",tint:.accentInk,presentation:presentation) {
            ForEach(ImageCategory.allCases,id:\.self) { category in
                Button("标为"+category.rawValue) { m.setCategory(category,for:ids) }
            }
            Divider()
            Button("恢复自动分类") { m.setCategory(nil,for:ids) }
        }.disabled(m.busy || m.importWorking)
    }
}

struct ImageClassification:View {
    @ObservedObject var m:Model
    let asset:Asset
    var body:some View {
        let manual = m.cat.current.imageCategories?[asset.id]
        let hint = m.automaticHint(asset)
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(manual?.rawValue ?? hint.map { "疑似"+$0.category.rawValue } ?? "图片分类")
                    .fontWeight(.medium)
                Spacer()
                CategoryMenu(m:m,ids:[asset.id]).fixedSize()
            }
            if manual != nil {
                Text("手动标记 · 仅在本图库生效").font(.caption).foregroundStyle(Color.muted)
            } else if let hint {
                Text(hint.reason).font(.caption).foregroundStyle(Color.muted)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}

struct SmartTagButtons:View {
    @ObservedObject var m:Model
    let tags:[String]
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            Label("自动标签",systemImage:"sparkles").font(.caption).foregroundStyle(Color.muted)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:65),spacing:5)],alignment:.leading,spacing:5) {
                ForEach(tags,id:\.self) { tag in
                    Button(tag) { m.showTag(tag) }
                        .font(.caption).lineLimit(1).padding(.horizontal,9).padding(.vertical,5)
                        .foregroundStyle(Color.accentInk).background(Color.accentInk.opacity(0.09),in:Capsule())
                        .help("在全部素材中查看「\(tag)」")
                }
            }
        }
    }
}

private struct AnalysisStatus:View {
    @ObservedObject var m:Model
    @ObservedObject var progress:AnalysisProgress
    var body:some View {
        HStack(spacing:10) {
            if m.analysisPaused {
                Text("本机分析已暂停")
                Button("继续分析") { m.analysisPaused = false }.foregroundStyle(Color.accentInk)
            } else if let done = progress.done {
                ProgressView(value:Double(done),total:Double(max(1,m.photoIDs.count))).frame(width:82)
                Text("本机分析 \(done) / \(m.photoIDs.count)").monospacedDigit()
                Button("暂停") { m.analysisPaused = true }.foregroundStyle(Color.accentInk)
            } else if m.busy || m.importWorking {
                Text("当前任务结束后继续分析")
            } else {
                Label("已分析 \(m.photoIndex.photos.count) / \(m.photoIDs.count) 张",systemImage:"internaldrive")
                if m.photoIndex.missing > 0 || m.photoIndex.failed > 0 || m.photoIndex.saveFailed {
                    Button("重试") { m.analysisRetry += 1 }.foregroundStyle(Color.accentInk)
                }
            }
        }.font(.callout).foregroundStyle(Color.muted)
    }
}

struct SmartGallery:View {
    @ObservedObject var m:Model
    let navigation:BrowserNavigation
    private var expanded:Bool { navigation.expandedSections.contains("自动标签") }
    private struct Album:Identifiable {
        let id:String
        let cover:Asset
        let count:Int
    }
    private func albums(_ items:[Asset],assets:[String:Asset]) -> [Album] {
        var images = [String:[String]]()
        var preferred = [String:String]()
        for group in m.photoIndex.groups {
            for id in group.dropFirst() { preferred[id] = group.first }
        }
        for item in items {
            for tag in m.photoIndex.photos[item.id]?.tags ?? [] { images[tag,default:[]].append(item.id) }
        }
        var used = Set<String>()
        let common = ["天空","户外","水域","云层","植物","车辆","动物"]
        return images.keys.sorted {
            (common.contains($0) ? 1 : 0,-images[$0]!.count,$0) <
            (common.contains($1) ? 1 : 0,-images[$1]!.count,$1)
        }.map { tag in
            let matches = images[tag]!
            let cover = matches.first { preferred[$0] == nil && !used.contains($0) }
                ?? matches.first { !used.contains(preferred[$0] ?? $0) }
                ?? matches.first { preferred[$0] == nil } ?? matches[0]
            used.insert(preferred[cover] ?? cover)
            return Album(id:tag,cover:assets[cover]!,count:matches.count)
        }
    }

    var body:some View {
        let items = m.visible
        // Analysis excludes videos, but a year or component issue can affect any asset.
        let review = m.reviewItems
        let assets = Dictionary(uniqueKeysWithValues:items.map { ($0.id,$0) })
        let collections = m.smartPage == .discover ? albums(items,assets:assets) : []
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text(m.smartPage.rawValue).font(KeptUI.title)
                BrowserArrows(m:m,navigation:navigation).padding(.leading,8)
                Spacer()
                if !items.isEmpty { AnalysisStatus(m:m,progress:m.analysisProgress) }
                InsightControls(m:m,progress:m.insightProgress).padding(.leading,6)
            }.padding(.top,34).padding(.bottom,16)
            if m.smartPage == .discover && !review.isEmpty {
                reviewButton(review).padding(.bottom,18)
            }
            Divider()
            if !m.all.contains(where:{ $0.deleted == nil }) {
                VStack(spacing:14) {
                    Image(systemName:"photo.on.rectangle.angled").font(.system(size:40)).foregroundStyle(Color.muted)
                    Text("导入照片后，这里会显示自动标签和相似照片").font(.headline)
                    Button("导入照片") { m.importing = true }.buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if m.smartPage == .cleanup {
                warnings
                SmartCleanupView(m:m,plan:m.cleanupPlan)
            } else {
                ScrollViewReader { reader in
                    KeptScrollView {
                        LazyVStack(alignment:.leading,spacing:13) {
                            if m.insights.finished {
                                let n = m.insights.entries.values.filter(\.previewOnly).count
                                Text("本次深入分析 \(m.insights.entries.count) 项 · \(n) 项仅有预览 · \(m.insights.unavailable) 项不可用。可搜索图片文字和相机型号。")
                                    .font(KeptUI.caption).foregroundStyle(Color.muted)
                            } else {
                                Text("在 Mac 上分析预览。深入分析可识别文字、相似面孔、地点和重复视频。")
                                    .font(KeptUI.caption).foregroundStyle(Color.muted)
                            }
                            warnings
                            PhotoReviewLinks(m:m)
                            if !items.isEmpty {
                                HStack(alignment:.firstTextBaseline) {
                                    Text("自动标签").font(KeptUI.section)
                                    Text("\(collections.count) 个").font(KeptUI.caption).monospacedDigit().foregroundStyle(Color.muted)
                                    Spacer()
                                    if collections.count > 5 {
                                        Button(expanded ? "收起" : "查看全部") {
                                            if expanded { navigation.expandedSections.remove("自动标签") }
                                            else { navigation.expandedSections.insert("自动标签") }
                                        }.foregroundStyle(Color.accentInk)
                                    }
                                }.id("自动标签")
                                if collections.isEmpty {
                                    Text(m.photoIndex.photos.isEmpty ? "等待分析可用的预览" : "暂未识别出常用场景")
                                        .foregroundStyle(Color.muted).padding(.vertical,18)
                                } else {
                                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:5),spacing:12) {
                                        ForEach(collections.prefix(expanded ? collections.count : 5)) { album in
                                            albumButton(album)
                                        }
                                    }
                                }
                            }
                            InsightRows(m:m,navigation:navigation)
                        }.padding(.vertical,21)
                    }.id(m.smartPage)
                        .onAppear {
                            if let anchor = navigation.discoveryAnchor {
                                reader.scrollTo(anchor,anchor:.top)
                            }
                        }
                }
            }
        }.padding(.horizontal,28).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }

    private func reviewButton(_ items:[Asset]) -> some View {
        let reasons = Set(items.lazy.map { item -> String in
            if item.locations.isEmpty { return "原件位置" }
            if item.dateDisputed { return "拍摄年份" }
            if item.conflict {
                let pairing = item.kind == .live && item.locations.contains { $0.copy.uncertain }
                return pairing ? "实况配对" : "文件版本"
            }
            return item.locations.contains { $0.copy.missingLivePart != nil } ? "实况组件" : "组成文件"
        }).sorted().joined(separator:"、")
        return Button { m.go(.issues) } label:{
            HStack(spacing:12) {
                HStack(spacing:-14) {
                    ForEach(items.prefix(2)) { item in
                        MediaFrame(asset:item,store:m.store,revision:m.previewRevision)
                            .frame(width:50,height:40).clipShape(RoundedRectangle(cornerRadius:6))
                            .overlay { RoundedRectangle(cornerRadius:6).stroke(Color.shelf,lineWidth:2) }
                    }
                }.accessibilityHidden(true)
                Text("\(items.count) 项素材需要核对").fontWeight(.medium)
                Text(reasons).foregroundStyle(Color.muted).lineLimit(1)
                Spacer()
                HStack(spacing:5) {
                    Text("查看")
                    Image(systemName:"chevron.right").font(.caption)
                }.foregroundStyle(Color.accentInk)
            }.padding(.horizontal,14).padding(.vertical,10)
                .background(Color.shelf,in:RoundedRectangle(cornerRadius:11))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("查看 \(items.count) 项待核对素材，\(reasons)")
    }

    @ViewBuilder private var warnings:some View {
        if m.photoIndex.missing > 0 {
            HStack {
                Text("\(m.photoIndex.missing) 张照片缺少可用预览")
                Button("补齐离线预览") { m.settingsPage = .previews }.foregroundStyle(Color.accentInk)
            }.foregroundStyle(Color.warn)
        }
        if m.photoIndex.failed > 0 { Text("\(m.photoIndex.failed) 张照片未能生成标签，仍可比较相似度。").foregroundStyle(Color.warn) }
        if m.photoIndex.saveFailed { Text("本次分析未能保存，下次打开时会重新计算。").foregroundStyle(Color.warn) }
    }

    private func albumButton(_ album:Album) -> some View {
        Button {
            navigation.discoveryAnchor = "自动标签"
            m.showTag(album.id)
            navigation.tagSearch = m.search
        } label:{
            Color.clear.aspectRatio(1.46,contentMode:.fit)
                .overlay { MediaFrame(asset:album.cover,store:m.store,revision:m.previewRevision) }
                .overlay { LinearGradient(colors:[.clear,.black.opacity(0.76)],startPoint:.center,endPoint:.bottom) }
                .overlay(alignment:.bottomLeading) {
                    HStack {
                        Text(album.id).font(.system(size:15,weight:.semibold)).foregroundStyle(.white)
                        Spacer()
                        Text("\(album.count)").monospacedDigit().foregroundStyle(.white.opacity(0.88))
                    }.padding(12)
                }.clipShape(RoundedRectangle(cornerRadius:11)).contentShape(Rectangle())
        }.accessibilityLabel("\(album.id)，\(album.count) 张").help("查看「\(album.id)」照片")
    }
}
