import SwiftUI

struct CaptureDetails:View {
    @ObservedObject var m:Model
    let a:Asset
    var body:some View {
        let suggestion = m.relations.suggestions[a.id]
        let versions = m.relations.related[a.id] ?? []
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("拍摄时间").font(KeptUI.body).fontWeight(.semibold)
                Spacer(minLength:2)
                if a.deleted == nil {
                    Button(a.dateDisputed || a.year == 0 ? "核对时间" : "调整时间") {
                        m.openReview(.time([a],suggestions:false))
                    }.fixedSize().foregroundStyle(Color.accentInk)
                }
            }
            Text([a.stamp.text,a.dateEvidence].compactMap { $0 }.joined(separator:" · "))
                .font(KeptUI.caption).monospacedDigit().foregroundStyle(a.dateDisputed ? Color.warn : Color.muted)
                .fixedSize(horizontal:false,vertical:true)
            if let suggestion {
                Button {
                    m.openReview(.time([a],suggestions:true))
                } label:{
                    Label("建议 "+suggestion.value.text,systemImage:"clock.arrow.circlepath")
                }.foregroundStyle(Color.accentInk).help(suggestion.reason)
            }
            if !versions.isEmpty {
                Button { m.openReview(.versions(versions)) } label:{
                    HStack {
                        Label("其他版本 · \(versions.count)",systemImage:"rectangle.on.rectangle")
                        Spacer()
                        Image(systemName:"chevron.right")
                    }.contentShape(Rectangle())
                }.foregroundStyle(Color.accentInk).padding(.top,4)
            }
        }.font(KeptUI.caption).disabled(m.busy || m.importWorking)
    }
}

struct PhotoReviewLinks:View {
    @ObservedObject var m:Model
    @State private var undo:LibraryEditToken?
    @State private var confirmingUndo = false
    var body:some View {
        let index = m.relations
        let count = m.cat.current.lastCaptureEdit?.count ?? 0
        if !index.repairs.isEmpty || !index.pairs.isEmpty || count > 0 {
            HStack(spacing:20) {
                if !index.repairs.isEmpty {
                    Button { m.openReview(.time(index.repairs.compactMap { index.items[$0.id] },suggestions:true)) } label:{
                        Label("拍摄时间修复 · \(index.repairs.count)",systemImage:"clock.arrow.circlepath")
                    }
                }
                if !index.pairs.isEmpty {
                    Button { m.openReview(.versions(index.pairs)) } label:{
                        Label("照片版本 · \(index.pairs.count) 对",systemImage:"rectangle.on.rectangle")
                    }
                }
                Spacer()
                if count > 0 {
                    Button("撤销上次时间调整") { undo = LibraryEditToken(m.cat); confirmingUndo = true }
                        .alert("恢复 \(count) 项调整前的时间？",isPresented:$confirmingUndo) {
                            Button("取消",role:.cancel) {}
                            Button("撤销调整") { if let undo { m.perform { try m.undoCaptureEdit(undo) } } }
                        }
                }
            }.foregroundStyle(Color.accentInk).fontWeight(.medium).disabled(m.busy || m.importWorking)
        }
    }
}

struct PhotoReviewSheet:View {
    @ObservedObject var m:Model
    let request:PhotoReviewRequest
    var body:some View {
        Group {
            switch request.content {
            case .time(let items,let suggested):
                RepairPanel(m:m,items:items,token:request.token,suggested:suggested)
            case .versions(let matches):
                VersionPanel(m:m,matches:matches,token:request.token)
            }
        }.padding(24).background(Color.shelf).foregroundStyle(Color.ink).buttonStyle(.plain).tint(.accentInk)
    }
}

private struct VersionPanel:View {
    @ObservedObject var m:Model
    let matches:[VersionMatch]
    let token:LibraryEditToken
    @State private var position = 0
    @StateObject private var zoom = PreviewZoom()
    @State private var reversed = false
    @State private var error = ""
    @State private var adopting = false
    @State private var updatedToken:LibraryEditToken?
    private var pair:VersionMatch {
        let original = matches[position]
        return m.relations.related[original.source]?.first { $0.confirmed && $0.id == original.id } ?? original
    }
    private var currentToken:LibraryEditToken { updatedToken ?? token }

    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text("照片版本").font(KeptUI.section)
                Spacer()
                Text("同步缩放").font(KeptUI.caption).foregroundStyle(Color.muted)
                PreviewZoomBar(zoom:zoom,compact:true,synchronized:true)
                if matches.count > 1 {
                    Divider().frame(height:16)
                    Button { move(-1) } label:{ Image(systemName:"chevron.left") }
                        .buttonStyle(IconActionStyle()).accessibilityLabel("上一对").disabled(position == 0)
                    Text("\(position+1) / \(matches.count)").monospacedDigit().foregroundStyle(Color.muted).padding(.horizontal,8)
                    Button { move(1) } label:{ Image(systemName:"chevron.right") }
                        .buttonStyle(IconActionStyle()).accessibilityLabel("下一对").disabled(position == matches.count-1)
                }
            }
            if let a = m.relations.items[pair.source], let b = m.relations.items[pair.variant] {
                let original = reversed ? b : a
                let variant = reversed ? a : b
                HStack(spacing:16) {
                    card(a,original:!reversed)
                    card(b,original:reversed)
                }
                HStack {
                    Text(pair.reason).foregroundStyle(Color.muted).lineLimit(2)
                    Spacer()
                    if !pair.confirmed {
                        Button { reversed.toggle() } label:{ Label("交换原图",systemImage:"arrow.left.arrow.right") }
                            .foregroundStyle(Color.accentInk)
                    }
                }
                Divider()
                Text("关联只记录版本关系，保留两份文件。可在图库中选中两张照片手动关联。")
                    .font(.callout).foregroundStyle(Color.muted)
                if !error.isEmpty { Text(error).foregroundStyle(Color.warn) }
                HStack(spacing:12) {
                    Button(pair.confirmed ? "解除关联" : "忽略此对") {
                        save { try m.decideVersion(source:a.id,variant:b.id,linked:false,token:currentToken) }
                    }.foregroundStyle(Color.muted)
                    if original.stamp.valid && !original.dateDisputed && original.stamp != variant.stamp {
                        Button("采用原图时间…") { adopting = true }.foregroundStyle(Color.accentInk)
                            .alert("将「"+variant.name+"」的拍摄时间改为 "+original.stamp.text+"？",isPresented:$adopting) {
                                Button("取消",role:.cancel) {}
                                Button("采用时间") {
                                    save(close:false) { try m.editCaptures([variant.id:original.stamp],token:currentToken) }
                                }
                            } message:{ Text("只更新在册时间线和按年份计算的保留范围。请先核实两张照片是否同源。") }
                    }
                    Spacer()
                    close
                    if !pair.confirmed {
                        Button("确认关联") {
                            save(close:false) {
                                try m.decideVersion(source:original.id,variant:variant.id,linked:true,token:currentToken)
                                reversed = false
                            }
                        }.buttonStyle(ActionStyle(primary:true))
                    }
                }
            } else { Text("素材已变化，请重新打开。"); close }
        }.frame(width:704)
    }
    private var close:some View {
        Button("关闭") { m.photoReview = nil }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
    }
    private func move(_ offset:Int) {
        position += offset
        zoom.set(1)
        reversed = false
        error = ""
    }
    private func card(_ a:Asset,original:Bool) -> some View {
        let sources = a.locations.filter { !a.releasedIDs.contains($0.source.id) }.map { $0.source.displayName }
        let places = sources.isEmpty ? "暂无可核对的位置" : sources.joined(separator:"、")
        return VStack(alignment:.leading,spacing:8) {
            ComparisonPhoto(m:m,item:a,zoom:zoom).id(a.id)
                .frame(height:220).clipShape(RoundedRectangle(cornerRadius:KeptUI.photoRadius))
                .overlay { if original { RoundedRectangle(cornerRadius:KeptUI.photoRadius).strokeBorder(Color.accentInk,lineWidth:2) } }
            HStack {
                Text(original ? (pair.confirmed ? "原图" : "候选原图") : "版本").fontWeight(.semibold)
                    .foregroundStyle(original ? Color.accentInk : Color.muted)
                Text(a.name).lineLimit(1).truncationMode(.middle).help(a.name)
                Spacer(minLength:0)
                Text(sizeText(a.files[0].size)).fixedSize()
            }
            Text(a.stamp.text).monospacedDigit().foregroundStyle(Color.muted)
            Text(places).lineLimit(1).help(places).foregroundStyle(Color.muted)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func save(close:Bool = true,_ block:() throws -> Void) {
        do {
            try block()
            updatedToken = LibraryEditToken(m.cat)
            error = ""
            if close { m.photoReview = nil }
        }
        catch { self.error = error.localizedDescription }
    }
}

private struct RepairPanel:View {
    @ObservedObject var m:Model
    let items:[Asset]
    let token:LibraryEditToken
    let suggested:Bool
    @State private var day = ""
    @State private var time = ""
    @State private var offset = ""
    @State private var unit = 60
    @State private var checked = Set<String>()
    @State private var hints = [String:TimeSuggestion]()
    @State private var error = ""
    @State private var resetting = false
    private var single:Bool { items.count == 1 && !suggested }
    private var first:Asset { items[0] }

    private var changes:[String:CaptureStamp] {
        if single {
            let stamp = CaptureStamp(day:day,clock:time.isEmpty ? nil : (time.count == 5 ? time+":00" : time))
            return stamp.valid && (stamp != first.stamp || first.dateDisputed) ? [first.id:stamp] : [:]
        }
        var result = [String:CaptureStamp]()
        if suggested {
            for id in checked { result[id] = hints[id]?.value }
        } else if let n = Int(offset), (-5256000...5256000).contains(n) {
            for a in items { result[a.id] = a.stamp.shifted(minutes:n*unit) }
        }
        return result
    }
    var body:some View {
        let edits = changes
        VStack(alignment:.leading,spacing:16) {
            Text(suggested ? "拍摄时间修复" : single ? "调整拍摄时间" : "批量调整拍摄时间").font(KeptUI.section)
            if single {
                manual
            } else {
                if suggested {
                    HStack {
                        Text("勾选要采用的建议").foregroundStyle(Color.muted)
                        Spacer()
                        Button(checked.count == items.count ? "取消全选" : "全选") {
                            checked = checked.count == items.count ? [] : Set(items.map(\.id))
                        }.foregroundStyle(Color.accentInk)
                    }
                } else {
                    HStack(spacing:12) {
                        Text("统一偏移")
                        TextField("如 -8 或 +2",text:$offset).textFieldStyle(.roundedBorder).frame(width:116)
                        ChoiceSegments("偏移单位",selection:$unit,options:[Choice(1440,"天"),Choice(60,"小时"),Choice(1,"分钟")])
                            .frame(width:196)
                    }
                    Text("正数往后移，负数往前移。缺少具体时刻的照片只能按整天移动，无法调整的项目将跳过。")
                        .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                }
                KeptScrollView(gutter:.padded) {
                    LazyVStack(alignment:.leading,spacing:12) {
                        ForEach(items) { item in row(item,edit:edits[item.id]) }
                    }.padding(.horizontal,16).padding(.vertical,12)
                }.frame(height:min(300,CGFloat(items.count)*90+20)).background(Color.plane,in:RoundedRectangle(cornerRadius:10))
            }
            Text("只更改在册的时间线和按年份计算的保留范围，不改原件。可在「发现」撤销最近一次调整。")
                .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            if !error.isEmpty { Text(error).foregroundStyle(Color.warn) }
            HStack(spacing:12) {
                if single && m.cat.current.yearOverrides?[first.id] != nil {
                    Button("恢复自动识别") { resetting = true }.foregroundStyle(Color.accentInk)
                        .alert("移除这项素材的手动时间？",isPresented:$resetting) {
                            Button("取消",role:.cancel) {}
                            Button("恢复自动识别") { save([:],reset:[first.id]) }
                        }
                } else if !single {
                    Text("将调整 \(edits.count) / \(items.count) 项").foregroundStyle(Color.muted)
                }
                Spacer()
                Button("取消") { m.photoReview = nil }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(suggested ? "采用建议" : "确认调整") { save(edits) }
                    .buttonStyle(ActionStyle(primary:true)).disabled(edits.isEmpty).opacity(edits.isEmpty ? 0.45 : 1)
            }
        }.frame(width:single ? 460 : 580)
        .onAppear {
            hints = m.relations.suggestions
            day = first.year == 0 ? "" : first.day
            time = first.captureClock ?? ""
            if suggested && items.count == 1 { checked = [first.id] }
        }
    }
    private var manual:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:12) {
                MediaFrame(asset:first,store:m.store,fit:true).frame(width:88,height:68).clipShape(RoundedRectangle(cornerRadius:7))
                VStack(alignment:.leading,spacing:5) {
                    Text(first.name).lineLimit(1).truncationMode(.middle)
                    Text(first.stamp.text).foregroundStyle(Color.muted)
                    if let evidence = first.dateEvidence { Text(evidence).font(.caption).foregroundStyle(Color.muted) }
                }
            }
            HStack {
                TextField("年或日期 YYYY-MM-DD",text:$day).accessibilityLabel("拍摄日期")
                TextField("HH:mm:ss（可留空）",text:$time).accessibilityLabel("拍摄时刻")
            }.textFieldStyle(.roundedBorder)
            Text("例如 2023-05-18，或仅填 2023 并留空时刻。").font(.callout).foregroundStyle(Color.muted)
            if let hint = m.relations.suggestions[first.id] {
                Button("填入建议 · "+hint.value.text) {
                    day = hint.value.day
                    time = hint.value.clock ?? ""
                }.foregroundStyle(Color.accentInk)
                Text(hint.reason).font(.caption).foregroundStyle(Color.muted)
            }
        }
    }
    private func row(_ a:Asset,edit:CaptureStamp?) -> some View {
        let hint = suggested ? hints[a.id] : nil
        let target = hint?.value ?? edit
        return HStack(spacing:12) {
            if suggested {
                Toggle(a.name,isOn:Binding(get:{ checked.contains(a.id) },set:{ on in
                    if on { checked.insert(a.id) } else { checked.remove(a.id) }
                })).toggleStyle(.checkbox).labelsHidden().disabled(hint == nil)
            }
            MediaFrame(asset:a,store:m.store,fit:true).frame(width:72,height:62).clipShape(RoundedRectangle(cornerRadius:6))
            VStack(alignment:.leading,spacing:5) {
                Text(a.name).lineLimit(1).truncationMode(.middle)
                HStack {
                    Text(a.stamp.text)
                    Image(systemName:"arrow.right")
                    Text(target?.text ?? "不调整").foregroundStyle(Color.accentInk)
                }.font(.callout).monospacedDigit()
                if let hint {
                    Text(hint.confidence+" · "+hint.reason).font(.caption).foregroundStyle(Color.muted)
                        .lineLimit(2).help(hint.reason)
                }
            }
        }
    }
    private func save(_ edits:[String:CaptureStamp],reset:Set<String> = []) {
        do {
            try m.editCaptures(edits,reset:reset,token:token)
            if single, m.year != 0, let a = m.all.first(where:{ $0.id == first.id }) {
                m.year = a.year == 0 ? -1 : a.year
            }
            m.photoReview = nil
            m.note("已调整 \(edits.count + reset.count) 项拍摄时间")
        } catch { self.error = error.localizedDescription }
    }
}
