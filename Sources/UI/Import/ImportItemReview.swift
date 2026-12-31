import SwiftUI

struct ImportDetailRequest:Identifiable {
    let section:ImportSection
    let first:Int
    var id:UUID { section.rows[first].id }
}

// Optional enlargement uses the very same selection as the grid.
struct ImportItemReview:View {
    let request:ImportDetailRequest
    @ObservedObject var flow:ImportFlow
    let demo:Bool
    let cache:URL
    @State private var index:Int
    @Environment(\.dismiss) private var dismiss

    init(request:ImportDetailRequest,flow:ImportFlow,demo:Bool,cache:URL) {
        self.request = request
        self.flow = flow
        self.demo = demo
        self.cache = cache
        _index = State(initialValue:request.first)
    }

    var body:some View {
        let rows = request.section.rows
        let row = rows[index]
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:10) {
                Text(row.incoming.files[0].name).font(KeptUI.section).lineLimit(1).truncationMode(.middle)
                    .help(row.incoming.files[0].name)
                Spacer()
                if rows.count > 1 {
                    Button { index -= 1 } label: { Image(systemName:"chevron.left") }.buttonStyle(IconActionStyle())
                        .disabled(index == 0).keyboardShortcut(.leftArrow,modifiers:[]).accessibilityLabel("上一项")
                    Text("\(index+1) / \(rows.count)").monospacedDigit().foregroundStyle(Color.muted)
                    Button { index += 1 } label: { Image(systemName:"chevron.right") }.buttonStyle(IconActionStyle())
                        .disabled(index+1 == rows.count).keyboardShortcut(.rightArrow,modifiers:[]).accessibilityLabel("下一项")
                }
            }
            HStack(alignment:.top,spacing:20) {
                ImportThumbnail(row:row,demo:demo,staged:flow.previewFolder,cache:cache,fit:true)
                    .id(row.id).clipShape(RoundedRectangle(cornerRadius:KeptUI.photoRadius))
                KeptScrollView { inspector(row) }.id(row.id).frame(width:248)
            }
            HStack {
                if row.allowed && flow.report == nil {
                    Toggle(row.previouslyDeleted ? "重新导入此项" : (row.kind == .restore ? "恢复此项" : "导入此项"),isOn:Binding(get:{ flow.selected.contains(row.id) },
                                                 set:{ _ in flow.toggle(row) })).toggleStyle(.checkbox)
                }
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(ActionStyle(primary:true)).keyboardShortcut(.cancelAction)
            }
        }.frame(width:806,height:min(512,(NSScreen.main?.visibleFrame.height ?? 800)-170))
            .padding(22).background(Color.plane).buttonStyle(.plain).tint(.accentInk)
    }

    private func inspector(_ original:ImportRow) -> some View {
        let preview = flow.report == nil ? flow.allocation : nil
        let place = preview?.placement(original.id,balance:flow.balance)
        let row = place?.row ?? original
        let assigned = place?.target.source.displayName ?? flow.allocated[row.id]
        let issue = flow.report?.errors[row.id]
        return VStack(alignment:.leading,spacing:12) {
            Text(row.previouslyDeleted ? "曾经删除" : ImportCategory(row).title).font(KeptUI.section)
            let parts = row.incoming.files
            Text("\(parts.count) 个文件 · "+sizeText(parts.reduce(0) { $0+$1.size }))
                .font(KeptUI.caption).monospacedDigit().foregroundStyle(Color.muted)
            if !row.incoming.day.isEmpty {
                Text("拍摄日期  "+row.incoming.day).monospacedDigit().foregroundStyle(Color.muted)
            }
            if let issue { Text(issue).foregroundStyle(Color.warn) }
            if preview != nil && flow.selected.contains(row.id) && place == nil {
                Text("空间不足，暂未分配。").foregroundStyle(Color.warn)
            }
            Text(row.explanation).foregroundStyle(row.kind == .review ? Color.warn : Color.primary)
            if let date = row.incoming.dateEvidence, !date.isEmpty {
                Text(date).font(.callout).foregroundStyle(Color.muted)
            }
            let completed = flow.report?.finished.contains(row.id) == true
            if let anchor = row.anchor {
                let visible = anchor.files.filter { !row.restores.contains($0) }
                if !visible.isEmpty { fileList("图库已有",visible.map(\.name)) }
            }
            if !row.restores.isEmpty {
                let title = flow.report != nil ? (completed ? "已恢复" : "原计划恢复") :
                    (flow.selected.contains(row.id) ? "将恢复" : "勾选后恢复")
                fileList(title+(assigned.map { " · "+$0 } ?? ""),row.restores.map(\.name),accent:true)
            }
            if row.allowed && !row.writes.isEmpty {
                let title = flow.report != nil ? (completed ? "已写入" : "原计划写入") :
                    (flow.selected.contains(row.id) ? (row.anchor == nil ? "将添加" : "只补充以下文件") : "勾选后添加")
                fileList(title+(assigned.map { " · "+$0 } ?? ""),row.writes.map(\.output.name),accent:true)
            }
            fileList("来源文件",row.incoming.files.map { row.incoming.applePhoto == nil ? $0.file : $0.name })
        }.padding(.trailing,8).frame(maxWidth:.infinity,alignment:.leading)
    }

    private func fileList(_ title:String,_ names:[String],accent:Bool = false) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Divider().padding(.bottom,4)
            Text(title).font(.callout.weight(.semibold))
            ForEach(Array(names.enumerated()),id:\.offset) { _,name in
                Text(name).font(KeptUI.caption).foregroundStyle(accent ? Color.ink : Color.muted)
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}
