import SwiftUI

struct CategoryMenu:View {
    @ObservedObject var m:Model
    let ids:Set<String>
    var body:some View {
        Menu {
            ForEach(ImageCategory.allCases,id:\.self) { category in
                Button("标为"+category.rawValue) { m.setCategory(category,for:ids) }
            }
            Divider()
            Button("恢复自动分类") { m.setCategory(nil,for:ids) }
        } label:{
            Label("调整分类",systemImage:"tag")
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
                CategoryMenu(m:m,ids:[asset.id]).menuStyle(.borderlessButton).fixedSize()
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
                Text("已暂停")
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
    @State private var expanded = false
    @State private var filter = Filter.all
    private enum Filter:String,CaseIterable {
        case all = "全部", burst = "连拍", compressed = "疑似压缩副本", unpicked = "尚未收藏"
        func matches(_ group:PhotoComparison) -> Bool {
            switch self {
            case .all: return true
            case .burst: return group.burst
            case .compressed: return !group.compressed.isEmpty
            case .unpicked: return group.unpicked
            }
        }
    }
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
        let collections = albums(items,assets:assets)
        let groups = m.photoIndex.groups.compactMap { ids in
            PhotoComparison(ids.compactMap { assets[$0] },index:m.photoIndex)
        }
        let shown = groups.filter(filter.matches)
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("智能整理").font(.system(size:24,weight:.bold))
                Spacer()
                if !items.isEmpty { AnalysisStatus(m:m,progress:m.analysisProgress) }
            }.padding(.top,36)
            Text("仅在这台 Mac 上分析照片和实况封面，硬盘离线时也能搜索。")
                .foregroundStyle(Color.muted).padding(.top,7).padding(.bottom,20)
            if !review.isEmpty {
                reviewButton(review).padding(.bottom,18)
            }
            Divider()
            if items.isEmpty {
                VStack(spacing:14) {
                    Image(systemName:"photo.on.rectangle.angled").font(.system(size:40)).foregroundStyle(Color.muted)
                    Text("导入照片后，这里会显示自动标签和相似照片").font(.headline)
                    Button("导入照片") { m.importing = true }.buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:16) {
                        warnings
                        HStack(spacing:12) {
                            categoryButton(.screenshots,items:items)
                            categoryButton(.stickers,items:items)
                        }.padding(.bottom,5)
                        HStack(alignment:.firstTextBaseline) {
                            Text("自动标签").font(.system(size:18,weight:.semibold))
                            Text("\(collections.count)").foregroundStyle(Color.muted)
                            Spacer()
                            if collections.count > 5 {
                                Button(expanded ? "收起" : "查看全部") { expanded.toggle() }.foregroundStyle(Color.accentInk)
                            }
                        }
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
                        Divider().padding(.vertical,6)
                        HStack(alignment:.firstTextBaseline) {
                            Text("相似照片").font(.system(size:18,weight:.semibold))
                            Text("\(m.photoIndex.groups.count) 组 · \(m.photoIndex.members.count) 张").foregroundStyle(Color.muted)
                            Spacer()
                            Text("按预览清晰度和曝光推荐，原件均保留").font(.callout).foregroundStyle(Color.muted)
                        }
                        if !groups.isEmpty {
                            HStack(spacing:6) {
                                ForEach(Filter.allCases,id:\.self) { choice in
                                    Button { filter = choice } label:{
                                        Text("\(choice.rawValue)  \(groups.filter(choice.matches).count)")
                                            .font(.system(size:13,weight:.medium))
                                            .foregroundStyle(filter == choice ? Color.accentInk : Color.muted)
                                            .padding(.horizontal,12).frame(height:29)
                                            .background(filter == choice ? Color.accentInk.opacity(0.12) : Color.surface,in:Capsule())
                                            .contentShape(Capsule())
                                    }
                                }
                            }
                        }
                        if groups.isEmpty {
                            VStack(spacing:10) {
                                Image(systemName:"rectangle.stack").font(.title).foregroundStyle(Color.muted)
                                Text("暂未发现相似照片")
                                Text("同一张照片的不同尺寸或压缩版本会在这里并排显示。").foregroundStyle(Color.muted)
                            }.frame(maxWidth:.infinity).padding(.vertical,40)
                        } else if shown.isEmpty {
                            HStack {
                                Text(filter == .unpicked ? "每组都已有收藏" : "没有符合条件的相似组").foregroundStyle(Color.muted)
                                Button("查看全部相似照片") { filter = .all }.foregroundStyle(Color.accentInk)
                            }.padding(.vertical,24)
                        }
                        ForEach(shown) { group in
                            SmartComparison(m:m,group:group)
                        }
                    }.padding(.vertical,21)
                }.scrollIndicators(.hidden)
            }
        }.padding(.horizontal,28).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }

    private func categoryButton(_ page:SectionID,items:[Asset]) -> some View {
        let matches = items.filter { m.matches($0,page) }
        return Button { m.go(page) } label:{
            HStack(spacing:12) {
                if let cover = matches.first {
                    MediaFrame(asset:cover,store:m.store,fit:page == .stickers,revision:m.previewRevision)
                        .frame(width:54,height:48).clipShape(RoundedRectangle(cornerRadius:7))
                } else {
                    Image(systemName:page.icon).font(.title2).foregroundStyle(Color.muted).frame(width:54,height:48)
                }
                VStack(alignment:.leading,spacing:4) {
                    Text(page.rawValue).font(.headline)
                    Text("\(matches.count) 张 · "+sizeText(matches.reduce(0){ $0+$1.bytes }))
                        .font(.callout).foregroundStyle(Color.muted)
                }
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(Color.muted)
            }.padding(12).background(Color.shelf,in:RoundedRectangle(cornerRadius:11))
                .contentShape(Rectangle())
        }.help("查看疑似\(page.rawValue)和手动标记的照片")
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
                if !m.demo { Button("补齐离线预览") { m.settingsPage = .previews }.foregroundStyle(Color.accentInk) }
            }.foregroundStyle(Color.warn)
        }
        if m.photoIndex.failed > 0 { Text("\(m.photoIndex.failed) 张照片未能生成标签，仍可比较相似度。").foregroundStyle(Color.warn) }
        if m.photoIndex.saveFailed { Text("本次分析未能保存，下次打开时会重新计算。").foregroundStyle(Color.warn) }
    }

    private func albumButton(_ album:Album) -> some View {
        Button { m.showTag(album.id) } label:{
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

private struct SmartComparison:View {
    @ObservedObject var m:Model
    let group:PhotoComparison
    var items:[Asset] { group.items }
    var body:some View {
        if let first = items.first {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    if group.burst {
                        Label(m.demo ? "模拟连拍" : "疑似连拍",systemImage:"square.stack.3d.up")
                            .foregroundStyle(Color.accentInk).help("画面相似，拍摄日期和文件名中的连拍前缀一致")
                    }
                    Text(first.day).fontWeight(.medium)
                    Text("·  \(items.count) 张").foregroundStyle(Color.muted)
                    Spacer()
                    Button { m.toggleStar(first) } label:{
                        Label(first.favorite ? "已收藏推荐" : "收藏推荐",systemImage:first.favorite ? "heart.fill" : "heart")
                    }.foregroundStyle(Color.accentInk).disabled(m.busy || m.importWorking)
                }
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:min(items.count,3)),spacing:14) {
                    ForEach(items) { item in
                        entry(item,recommended:item.id == first.id)
                    }
                }
            }.padding(16).background(Color.shelf,in:RoundedRectangle(cornerRadius:14))
        }
    }
    private func entry(_ item:Asset,recommended:Bool) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Button {
                m.selected = item.id
                m.panel = .preview(items.map(\.id))
            } label:{
                Color.photoMat.aspectRatio(items.count == 2 ? 1.95 : 1.5,contentMode:.fit)
                    .overlay { MediaFrame(asset:item,store:m.store,fit:true,revision:m.previewRevision) }
                    .overlay(alignment:.topLeading) {
                        if recommended {
                            Label("推荐",systemImage:"sparkles").font(.system(size:11,weight:.semibold))
                                .foregroundStyle(Color.onAccent).padding(.horizontal,9).padding(.vertical,5)
                                .background(Color.accentInk,in:Capsule()).padding(10)
                        }
                    }.clipShape(RoundedRectangle(cornerRadius:9))
                    .overlay { RoundedRectangle(cornerRadius:9).strokeBorder(recommended ? Color.accentInk : Color.edge,lineWidth:recommended ? 2 : 1) }
                    .contentShape(Rectangle())
            }.help("放大查看 · "+item.name)
            HStack {
                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                Spacer()
                if group.compressed.contains(item.id) {
                    Text("疑似压缩副本").font(.caption).foregroundStyle(Color.warn).fixedSize()
                        .help("画面相似，照片文件不超过推荐照片的三分之一，且预览清晰度较低。请放大核对。")
                }
                Button { m.toggleStar(item) } label:{
                    Image(systemName:item.favorite ? "heart.fill" : "heart").foregroundStyle(item.favorite ? Color.red : Color.muted)
                }.help(item.favorite ? "取消收藏" : "加入收藏").disabled(m.busy || m.importWorking)
            }
            if let metrics = m.photoIndex.photos[item.id] {
                Text("清晰度 \(metrics.sharpness)  ·  过暗或过亮 \(metrics.clipping)%  ·  "+sizeText(item.files[0].size))
                    .foregroundStyle(Color.muted).font(.caption).lineLimit(1).minimumScaleFactor(0.82)
                    .help("清晰度按缩略图边缘强度估算，仅适合同组比较。亮度接近纯黑或纯白的像素占比越高，推荐分越低。")
            }
        }
    }
}
