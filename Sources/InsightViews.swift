import SwiftUI

struct InsightControls:View {
    @ObservedObject var m:Model
    @ObservedObject var progress:AnalysisProgress
    @State private var confirming = false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) {
                if let count = progress.done {
                    ProgressView().controlSize(.small)
                    Text("深入分析 \(count) / \(m.all.filter { $0.deleted == nil }.count)").monospacedDigit().foregroundStyle(Color.muted)
                    Button("停止") { m.insightJob?.cancel() }.buttonStyle(ActionStyle())
                } else {
                    if m.insights.finished {
                        Button("清除结果") { m.clearInsights() }
                            .foregroundStyle(Color.muted).help("仅清除本次深入分析结果，保留照片和普通自动标签")
                    }
                    Button { confirming = true } label:{
                        Label(m.insights.finished ? "重新分析…" : "深入分析…",systemImage:"text.viewfinder")
                    }.buttonStyle(ActionStyle()).disabled(m.busy || m.importWorking || m.all.allSatisfy { $0.deleted != nil })
                }
            }
        }
        .alert("在这台 Mac 上深入分析？",isPresented:$confirming) {
            Button("取消",role:.cancel) {}
            Button("开始分析") { m.startInsights() }
        } message:{
            Text("读取本机及已挂载移动硬盘上的可用原件，图片缺少原片时使用预览。跳过 NAS 原件和云端下载。文字、地点和相似面孔分组只保存在内存，切换图库或退出时清除。不会修改文件。")
        }
    }
}

struct InsightRows:View {
    @ObservedObject var m:Model
    let navigation:BrowserNavigation
    private var expanded:Set<String> { navigation.expandedSections }
    var body:some View {
        let rows = SmartCollections(items:m.all,photos:m.photoIndex,index:m.insights,page:m.smartPage,category:m.category).rows
        let sections = rows.reduce(into:[String]()) { if !$0.contains($1.section) { $0.append($1.section) } }
        let groups = Dictionary(grouping:rows,by:\.section)
        if rows.isEmpty {
            Text("拍摄日期明确的照片会自动按月精选，同日多张照片可组成事件。")
                .foregroundStyle(Color.muted).padding(.vertical,24)
        }
        ForEach(sections,id:\.self) { section in
            let list = groups[section] ?? []
            let open = expanded.contains(section)
            HStack {
                Text(section).font(KeptUI.section)
                Text("\(list.count) 组").font(KeptUI.caption).monospacedDigit().foregroundStyle(Color.muted)
                Spacer()
                if list.count > 3 {
                    Button(open ? "收起" : "查看全部") {
                        if open { navigation.expandedSections.remove(section) } else { navigation.expandedSections.insert(section) }
                    }.foregroundStyle(Color.accentInk)
                }
            }.padding(.top,8).id(section)
            if section == "回忆" {
                Text("每月优先选一张收藏或画面清晰的照片。").font(KeptUI.caption).foregroundStyle(Color.muted)
            }
            if section == "拍摄地点" {
                CapturePlot(rows:list) { openCollection($0) }
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:3),spacing:12) {
                ForEach(list.prefix(open ? list.count : 3)) { row in
                    Button { openCollection(row) } label:{
                        HStack(spacing:11) {
                            if let cover = row.items.first {
                                MediaFrame(asset:cover,store:m.store,revision:m.previewRevision)
                                    .frame(width:66,height:60).clipShape(RoundedRectangle(cornerRadius:KeptUI.photoRadius))
                            }
                            VStack(alignment:.leading,spacing:5) {
                                Text(row.title).font(.system(size:14,weight:.medium)).lineLimit(1).truncationMode(.middle)
                                let place = row.section == "拍摄事件" ? row.items.first?.place ?? "" : ""
                                Text((place.isEmpty ? "" : place+" · ")+"\(row.items.count) 项")
                                    .lineLimit(1).font(KeptUI.caption).foregroundStyle(Color.muted)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.muted)
                        }.padding(11).contentShape(Rectangle())
                    }.buttonStyle(DiscoveryCardStyle())
                        .accessibilityLabel("\(row.title)，\(row.items.count) 项").help(row.reason+" · "+sizeText(row.bytes))
                }
            }
        }
    }

    private func openCollection(_ row:SmartCollection) {
        navigation.discoveryAnchor = row.section
        m.showCollection(row)
    }
}

private struct DiscoveryCardStyle:ButtonStyle {
    @State private var hover = false
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.background(hover ? Color.edge : Color.panelFill,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
            .opacity(configuration.isPressed ? 0.7 : 1).onHover { hover = $0 }
    }
}

// Offline coordinate plot. No map provider receives a user's location.
private struct CapturePlot:View {
    let rows:[SmartCollection]
    let select:(SmartCollection)->Void
    var body:some View {
        let points = rows.compactMap(\.point)
        let lat = points.map(\.lat), lon = points.map(\.lon)
        let west = lon.min() ?? 0, east = lon.max() ?? 0
        let north = lat.max() ?? 0, south = lat.min() ?? 0
        let scale = max(0.01,cos((north+south)*Double.pi/360))
        GeometryReader { geo in
            let unit = min((geo.size.width-76)/max(0.01,(east-west)*scale),(geo.size.height-60)/max(0.01,north-south))
            ZStack {
                Canvas { c,size in
                    var path = Path()
                    for x in stride(from:0.0,to:size.width,by:32) {
                        path.move(to:CGPoint(x:x,y:0)); path.addLine(to:CGPoint(x:x,y:size.height))
                    }
                    for y in stride(from:0.0,to:size.height,by:32) {
                        path.move(to:CGPoint(x:0,y:y)); path.addLine(to:CGPoint(x:size.width,y:y))
                    }
                    c.stroke(path,with:.color(Color.accentInk.opacity(0.09)),lineWidth:1)
                }
                ForEach(rows) { row in
                    if let p = row.point {
                        Button { select(row) } label:{
                            Text("\(row.items.count)").font(.caption.bold()).foregroundStyle(Color.onAccent)
                                .padding(6).frame(minWidth:28,minHeight:28)
                                .background(Color.accentInk,in:Capsule())
                        }.help(p.label).position(x:geo.size.width/2+(p.lon-(east+west)/2)*scale*unit,
                                               y:geo.size.height/2-(p.lat-(north+south)/2)*unit)
                    }
                }
            }.background(Color.accentInk.opacity(0.05))
                .overlay(alignment:.topLeading) { Text("↑ 北   ·   离线分布图").font(.caption).foregroundStyle(Color.muted).padding(9) }
                .clipShape(RoundedRectangle(cornerRadius:12))
        }.frame(height:184)
    }
}

struct InsightDetails:View {
    let info:MediaInsight
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            if !info.camera.isEmpty { Label(info.camera,systemImage:"camera") }
            if let point = info.point { Label(point.label,systemImage:"mappin").textSelection(.enabled) }
            if let duration = info.duration { Label(String(format:"%.1f 秒",duration),systemImage:"film") }
            if !info.flags.isEmpty { Text(info.flags.joined(separator:" · ")).foregroundStyle(Color.accentInk) }
            if !info.text.isEmpty {
                DisclosureGroup("识别文字") {
                    Text(info.text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }.font(.callout)
    }
}
