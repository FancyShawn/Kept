import SwiftUI

struct BackupRemoval:Identifiable {
    let id = UUID()
    let code = String(Int.random(in:100000...999999))
    let title:String
    let sources:[Source]
    let library:UUID
    let revision:Int
    let whole:Bool
    let disappearing:Int
}

struct BackupRemovalSheet:View {
    let request:BackupRemoval
    let confirm:() -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var entry = ""

    private var matches:Bool { entry == request.code }
    private var action:String { request.whole ? "移除备份记录" : "移除位置记录" }
    private var scope:String {
        if !request.whole { return "只从在册移除这个位置，其他备份位置不受影响。" }
        if request.sources.count > 1 { return "将从在册移除这份备份的全部 \(request.sources.count) 个位置。" }
        return "将从在册移除这份备份记录。"
    }

    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            VStack(alignment:.leading,spacing:8) {
                Text(action+"？").font(.system(size:20,weight:.semibold))
                Text(request.title).font(.headline).lineLimit(2).truncationMode(.middle).help(request.title)
                Text(scope+"原文件会保留，可撤销最近一次移除。")
                    .foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                if request.disappearing > 0 {
                    Text("有 \(request.disappearing) 项仅保存在移除范围内，将不再显示在图库中。")
                        .foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
                }
            }
            VStack(alignment:.leading,spacing:8) {
                HStack(spacing:12) {
                    Text("请输入确认码")
                    Text(request.code).font(.system(size:17,weight:.semibold,design:.monospaced))
                        .tracking(2).accessibilityLabel(request.code.map(String.init).joined(separator:" "))
                }
                BackupInput("6 位数字",text:$entry,autofocus:true)
                    .monospacedDigit()
            }
            HStack {
                if entry.count >= 6 && !matches {
                    Text("确认码不匹配，请重新输入。").font(KeptUI.caption).foregroundStyle(Color.dangerInk)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Button(action,role:.destructive) {
                    guard matches else { return }
                    confirm()
                }.buttonStyle(ActionStyle(danger:true)).disabled(!matches)
            }
        }.padding(24).frame(width:464).background(Color.shelf).tint(.accentInk)
    }
}
