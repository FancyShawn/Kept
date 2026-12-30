import SwiftUI

// Freeze the group while the user edits it. Changing a checkbox must not
// cause the very row under the pointer to disappear into the skipped group.
struct ImportDetailRequest:Identifiable {
    let id = UUID()
    let group:ImportGroup
    let rows:[ImportRow]
    let first:UUID
    let editable:Bool

    init(_ group:ImportGroup,focus:ImportRow,flowRows:[ImportRow],finished:Bool) {
        self.group = group
        first = focus.id
        editable = !finished && group.editable
        rows = editable ? flowRows.filter { ImportCategory($0) == group.category && $0.allowed } : group.rows
    }
}

struct ImportItemReview:View {
    let request:ImportDetailRequest
    @ObservedObject var flow:ImportFlow
    let demo:Bool
    let cache:URL
    @State private var picked:Set<UUID>
    @State private var focus:UUID
    @Environment(\.dismiss) private var dismiss

    init(request:ImportDetailRequest,flow:ImportFlow,demo:Bool,cache:URL) {
        self.request = request
        self.flow = flow
        self.demo = demo
        self.cache = cache
        _focus = State(initialValue:request.first)
        _picked = State(initialValue:flow.selected.intersection(request.rows.map(\.id)))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Text(request.group.titleForDetail).font(.system(size:21,weight:.semibold))
                Text(request.editable ? "已选 \(picked.count) / \(request.rows.count) 项" : "共 \(request.rows.count) 项")
                    .foregroundStyle(Color.muted).monospacedDigit()
                Spacer()
                if request.editable {
                    if request.group.category != .manual {
                        Button("全选") { picked = Set(request.rows.map(\.id)) }.foregroundStyle(Color.accentInk)
                    }
                    Button("取消全选") { picked = [] }.foregroundStyle(Color.muted)
                }
            }
            HStack(alignment:.top,spacing:16) {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing:4) {
                            ForEach(request.rows) { row in
                                entry(row).id(row.id)
                            }
                        }
                    }.onAppear { scroll.scrollTo(request.first,anchor:.center) }
                }.frame(maxWidth:.infinity)
                if let current = request.rows.first(where:{ $0.id == focus }) {
                    ScrollView { inspector(current) }.id(current.id).frame(width:320)
                        .background(Color.shelf,in:RoundedRectangle(cornerRadius:12))
                }
            }
            Divider()
            HStack {
                if request.editable {
                    Text(request.group.category == .manual ? "请逐项核对，只勾选你确认无误的素材。" : "取消勾选只会跳过本次导入。")
                        .foregroundStyle(Color.muted)
                    Spacer()
                    Button("取消") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                    Button("完成选择") {
                        flow.selected = flow.selected.subtracting(request.rows.map(\.id)).union(picked)
                        dismiss()
                    }.buttonStyle(ActionStyle(primary:true)).keyboardShortcut(.defaultAction)
                } else {
                    Text(request.group.stage == .skipped ? "本次跳过，不改动任何文件。" : "本次导入明细").foregroundStyle(Color.muted)
                    Spacer()
                    Button("返回") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                }
            }
        }.frame(width:806,height:min(512,(NSScreen.main?.visibleFrame.height ?? 800)-170))
            .padding(22).background(Color.plane).buttonStyle(.plain).tint(.accentInk).preferredColorScheme(.dark)
    }

    private func thumbnail(_ row:ImportRow) -> some View {
        ImportThumbnail(row:row,demo:demo,staged:flow.previewFolder,cache:cache)
    }

    private func entry(_ row:ImportRow) -> some View {
        HStack(spacing:10) {
            if request.editable {
                Toggle("",isOn:Binding(get:{ picked.contains(row.id) },set:{ value in
                    if value { picked.insert(row.id) } else { picked.remove(row.id) }
                    focus = row.id
                })).labelsHidden().toggleStyle(.checkbox).accessibilityLabel(row.incoming.files[0].name)
            }
            Button { focus = row.id } label:{
                HStack(spacing:12) {
                    thumbnail(row).frame(width:69,height:48)
                    VStack(alignment:.leading,spacing:6) {
                        Text(row.incoming.files[0].name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(row.incoming.day+"   ·   "+row.incoming.files.map(\.ext).joined(separator:" + "))
                            .font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if row.allowed { Text(sizeText(row.bytes)).font(.callout).foregroundStyle(Color.muted) }
                }.contentShape(Rectangle())
            }
        }.padding(9).background(focus == row.id ? Color.accentInk.opacity(0.11) : Color.clear,in:RoundedRectangle(cornerRadius:9))
    }

    private func reason(_ row:ImportRow) -> String {
        if request.group.videoConflict { return "照片相同，附带的实况视频不同。保留图库中的视频，跳过来源中的版本。" }
        if row.kind == .fill && row.writes.allSatisfy({ $0.part.ext == "XMP" }) {
            return "原片内容相同。只把缺少的说明文件放到已有原片旁，文件名与原片保持一致。"
        }
        if row.kind == .duplicate && row.anchor != nil { return "图库里已经有这份素材的全部文件。" }
        return row.detail
    }

    private func inspector(_ row:ImportRow) -> some View {
        let assigned = flow.allocated[row.id]
        let issue = flow.report?.errors[row.id]
        return VStack(alignment:.leading,spacing:12) {
            thumbnail(row).frame(height:148)
            if let issue { Text(issue).foregroundStyle(Color.warn) }
            Text(reason(row)).fontWeight(.medium).foregroundStyle(row.allowed ? Color.primary : request.group.category.tint)
            if let date = row.incoming.dateEvidence, !date.isEmpty {
                Text(date).font(.callout).foregroundStyle(Color.muted)
            }
            if let anchor = row.anchor {
                fileList("图库已有",anchor.files.map(\.name))
            }
            if row.allowed {
                let completed = flow.report?.finished.contains(row.id) == true
                let title = flow.report != nil ? (completed ? "已写入" : "原计划写入") :
                    (picked.contains(row.id) ? (row.anchor == nil ? "将添加" : "只补充以下文件") : "勾选后添加")
                fileList(title+(assigned.map { " · "+$0 } ?? ""),row.writes.map(\.output.name),accent:true)
            }
            fileList("来源文件",row.incoming.files.map(\.file))
        }.padding(15).frame(maxWidth:.infinity,alignment:.leading)
    }

    private func fileList(_ title:String,_ names:[String],accent:Bool = false) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Divider().padding(.bottom,4)
            Text(title).font(.callout.weight(.semibold))
            ForEach(Array(names.enumerated()),id:\.offset) { _,name in
                Text(name).font(.caption).foregroundStyle(accent ? Color.accentInk : Color.muted)
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}
