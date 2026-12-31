import SwiftUI

struct ImportNoticeView:View {
    @ObservedObject var m:Model
    let notice:Model.ImportNotice

    var body:some View {
        HStack(spacing:14) {
            Text((m.demo ? "演示库 · " : "") + (notice.withdrawn ? "已撤回" : (notice.restored ? "已恢复" : "已导入")) + " \(notice.count) 项")
                .monospacedDigit()
            if !notice.withdrawn, notice.count >= 3, let event = m.recentEvent(notice.batchID) {
                Button("查看事件 · \(event.items.count) 项") {
                    m.smartPage = .discover
                    m.showCollection(event)
                    m.dismissImportNotice()
                }.foregroundStyle(Color.accentInk).help(event.title+"，可在预览后建为项目")
            }
            Button(notice.withdrawn ? "恢复" : "撤回") { m.toggleImported(notice) }
                .fontWeight(.semibold).foregroundStyle(Color.accentInk)
                .help(notice.withdrawn ? "恢复本批素材在图库中的显示" : "从图库隐藏本批素材，保留文件")
                .disabled(m.busy || m.importWorking)
            Button { m.dismissImportNotice() } label:{
                Image(systemName:"xmark").font(.system(size:11,weight:.semibold))
                    .foregroundStyle(.secondary).frame(width:22,height:22).contentShape(Rectangle())
            }.accessibilityLabel("关闭导入提示")
        }.buttonStyle(.plain).padding(.leading,18).padding(.trailing,10).padding(.vertical,10)
            .background(.regularMaterial,in:Capsule())
            .overlay { Capsule().strokeBorder(Color.edge).allowsHitTesting(false) }
            .shadow(color:.black.opacity(0.2),radius:8,y:3)
    }
}

struct BatchAction:View {
    @ObservedObject var m:Model
    let entry:BatchEntry
    @State private var confirming = false
    @State private var failure = ""
    var body:some View {
        let action = entry.withdrawn ? "恢复本批导入" : "撤回本批导入"
        Button(action) { confirming = true }
            .buttonStyle(ActionStyle()).disabled(m.busy || m.importWorking)
            .alert(action+"？",isPresented:$confirming) {
                Button("取消",role:.cancel) {}
                Button(entry.withdrawn ? "恢复导入" : "撤回导入") {
                    do {
                        try m.setBatch(entry.id,withdrawn:!entry.withdrawn)
                        if m.importNotice?.batchID == entry.id { m.dismissImportNotice() }
                    }
                    catch { failure = error.localizedDescription }
                }
            } message: {
                Text(entry.date+" · "+entry.input+"\n写入位置\n"+entry.target+"\n\n只更新本批 \(entry.fileCount) 个文件在图库中的显示状态。不会删除、移动或重新复制文件。")
            }
            .alert("无法更新导入记录",isPresented:Binding(get:{!failure.isEmpty},set:{ if !$0 { failure = "" } })) {
                Button("好") { failure = "" }
            } message: { Text(failure) }
    }
}

struct ImportHistoryView:View {
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        let entries = m.importHistory
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("导入记录").font(.title2.bold())
                Text(m.demo ? "演示库" : m.cat.current.name).foregroundStyle(Color.muted)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            }
            if entries.isEmpty {
                VStack(spacing:10) {
                    Image(systemName:"clock.arrow.circlepath").font(.system(size:28))
                    Text("还没有可撤回的导入批次").font(.headline)
                    Text("导入完成后可以在这里撤回或恢复整批素材。")
                        .foregroundStyle(Color.muted)
                }.frame(maxWidth:.infinity,minHeight:142).background(Color.surface,in:RoundedRectangle(cornerRadius:12))
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(entries) { entry in
                            if entry.id != entries.first?.id { Divider() }
                            historyRow(entry).padding(.vertical,14)
                        }
                    }.padding(.horizontal,16)
                }.frame(height:340).background(Color.surface,in:RoundedRectangle(cornerRadius:12))
                Text("撤回后本批素材从图库隐藏，文件仍留在原处，可随时恢复。")
                    .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(24).frame(width:640).background(Color.shelf).tint(.accentInk)
    }
    private func historyRow(_ entry:BatchEntry) -> some View {
        return HStack(spacing:16) {
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text(entry.input).lineLimit(1).font(.headline).truncationMode(.middle)
                    Text(entry.date).font(.caption).foregroundStyle(Color.muted)
                }
                Text(entry.summary).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(entry.target)
                HStack {
                    Text("本批 \(entry.fileCount) 个文件 · 完成 \(entry.completed) 项")
                    if let project = m.cat.projects.first(where:{ $0.id == entry.projectID }) {
                        Text(project.name).lineLimit(1).foregroundStyle(Color.accentInk)
                    }
                    if entry.incomplete { Text("部分完成").foregroundStyle(Color.warn) }
                    if !entry.indexed { Text("导入时未重扫").foregroundStyle(Color.warn) }
                    if entry.withdrawn { Text("已撤回").foregroundStyle(Color.accentInk) }
                }.font(.caption)
            }.frame(maxWidth:.infinity,alignment:.leading)
            BatchAction(m:m,entry:entry)
        }
    }
}
