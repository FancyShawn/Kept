import SwiftUI

struct OriginalExportPanel:View {
    @ObservedObject var m:Model
    let request:ExportRequest
    @Environment(\.dismiss) private var dismiss
    @State private var monthly = false
    @State private var subset:Set<String>?
    @State private var result:ExportResult?
    @State private var failure = ""
    @State private var savedManifest = false
    @State private var position = 0
    @State private var work:Task<ExportResult,Error>?
    @State private var folder:URL?

    private var items:[Asset] {
        guard let subset else { return request.items }
        return request.items.filter { subset.contains($0.id) }
    }
    private var records:[ExportRecord] {
        m.cat.projects.first(where:{ $0.id == request.project })?.exports ?? []
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(m.demo ? "模拟导出原片" : "导出原片").font(KeptUI.title)
            if let result {
                Text("完成 \(result.record.completed.count) 项 · 未完成 \(result.record.remaining.count) 项")
                    .font(KeptUI.section).monospacedDigit()
                if result.interrupted { Text("已停止，完成的文件已保留。") }
                if !result.issues.isEmpty {
                    KeptScrollView {
                        VStack(alignment:.leading,spacing:8) {
                            ForEach(result.issues.indices,id:\.self) { i in
                                Text(result.issues[i]).textSelection(.enabled)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(maxHeight:180)
                }
                if let folder { Button("在访达中打开") { NSWorkspace.shared.open(folder) } }
            } else {
                summary
                if work != nil {
                    ProgressView("正在核对并复制第 \(position) 项，共 \(items.count) 项",value:Double(max(0,position-1)),total:Double(max(1,items.count)))
                } else {
                    ChoiceSegments("文件夹",selection:$monthly,showLabel:true,options:[
                        Choice(false,"同一文件夹"),Choice(true,"按年月")
                    ])
                    if request.project != nil && subset == nil {
                        Button(savedManifest ? (m.demo ? "已模拟保存清单" : "已保存相册清单") : "另存相册清单（JSON）…",action:saveManifest)
                            .disabled(savedManifest || m.exporting)
                            .help("仅保存素材标识、拍摄日期、文件相对路径和内容摘要，可离线使用。")
                    }
                    if !records.isEmpty { history }
                }
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(Color.warn).textSelection(.enabled) }
            HStack {
                Spacer()
                if let work {
                    Button("停止") { work.cancel() }.buttonStyle(ActionStyle())
                } else if result != nil {
                    Button("完成") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary:true))
                } else {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                    Button(m.demo ? "模拟导出 \(items.count) 项" : "选择文件夹并导出…",action:choose)
                        .keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary:true))
                        .disabled(m.busy || m.importWorking || items.isEmpty)
                }
            }
        }.padding(24).frame(width:524).background(Color.shelf).tint(.accentInk)
            .interactiveDismissDisabled(work != nil)
            .onDisappear { work?.cancel() }
    }

    private var summary:some View {
        let batch = items
        return VStack(alignment:.leading,spacing:8) {
            Text(request.title).lineLimit(1).truncationMode(.middle).font(KeptUI.section)
            Text("\(batch.count) 项 · \(batch.reduce(0) { $0 + $1.files.count }) 个文件 · \(sizeText(batch.reduce(0) { $0 + $1.bytes }))")
                .monospacedDigit()
            if request.project != nil {
                Text(subset == nil ? "整本相册，包含筛选外和折叠的素材。" : "仅导出上次未完成且仍在相册中的素材。")
                if subset != nil && work == nil { Button("改为整本相册") { subset = nil } }
            }
            Text("原片和配套文件一起复制，重名自动加序号。跳过离线、缺件和冲突项，完成后可查看明细。")
                .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            if m.demo { Text("仅模拟文件操作，不会写入本机。").foregroundStyle(Color.accentInk) }
        }
    }

    private var history:some View {
        DisclosureGroup("相册导出记录（最近 20 次）") {
            KeptScrollView {
                VStack(alignment:.leading,spacing:8) {
                    ForEach(records) { record in
                        HStack {
                            Text(record.date.formatted(date:.numeric,time:.shortened))
                            Spacer()
                            Text("完成 \(record.completed.count) 项")
                            if !record.remaining.isEmpty {
                                Button("重试剩余 \(record.remaining.count) 项") { subset = Set(record.remaining) }
                            }
                        }.font(KeptUI.caption).monospacedDigit()
                    }
                }.padding(.top,8)
            }.frame(height:118)
        }
    }

    private func saveManifest() {
        guard request.token == LibraryEditToken(m.cat) else { return }
        let job = OriginalExport(catalog:m.cat,items:items,root:m.store.root)
        let title = request.title
        var url:URL?
        if !m.demo {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = title+".json"
            panel.message = "清单包含文件相对路径和内容摘要，不含原件。请选择新文件名。"
            guard panel.runModal() == .OK, let choice = panel.url else { return }
            url = choice
        }
        let destination = url
        failure = ""
        m.exporting = true
        Task { @MainActor in
            defer { m.exporting = false }
            do {
                try await Task.detached { try job.writeManifest(title,to:destination) }.value
                savedManifest = true
            } catch { failure = error.localizedDescription }
        }
    }

    private func choose() {
        failure = ""
        if !m.demo {
            let picker = NSOpenPanel()
            picker.canChooseDirectories = true
            picker.canChooseFiles = false
            picker.canCreateDirectories = true
            picker.prompt = "导出到这里"
            guard picker.runModal() == .OK, let url = picker.url else { return }
            folder = url
        }
        guard !m.busy, !m.importWorking, request.token == LibraryEditToken(m.cat) else {
            failure = "图库已变化，请关闭后重新选择。"
            return
        }
        let job = OriginalExport(catalog:m.cat,items:items,root:m.store.root)
        let target = folder, byMonth = monthly
        let count = job.items.count
        m.exporting = true
        position = 1
        let task = Task.detached(priority:.userInitiated) {
            try job.run(to:target,monthly:byMonth) { index in
                if index == 1 || index == count || index % max(1,count/200) == 0 {
                    Task { @MainActor in position = index }
                }
            }
        }
        work = task
        Task { @MainActor in
            defer { work = nil; m.exporting = false }
            do {
                let report = try await task.value
                result = report
                m.track(.export,.export,report.interrupted ? .cancelled : (report.record.remaining.isEmpty ? .done : .failed),items:report.record.completed.count)
                do { try m.saveExport(report.record,for:request) }
                catch { failure = "文件已保留，导出记录未能保存。"+error.localizedDescription }
            } catch { m.track(.export,.export,.failed); failure = error.localizedDescription }
        }
    }
}
