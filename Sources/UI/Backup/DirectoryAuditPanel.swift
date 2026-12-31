import SwiftUI

struct DirectoryAuditPanel:View {
    @ObservedObject var m:Model
    let source:Source
    @Environment(\.dismiss) private var dismiss
    @State private var audit:DirectoryAudit?
    @State private var search = ""

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("目录检查").font(KeptUI.title)
                Text(source.name).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle).help(source.name)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            }
            if let audit {
                Text(audit.root+"　·　年度或相册目录").font(.headline).textSelection(.enabled)
                HStack {
                    Text("已检查 \(audit.checked) 个文件")
                    Text("待整理 \(audit.findings.count) 个").foregroundStyle(audit.findings.isEmpty ? Color.muted : Color.warn)
                    Text("未判断 \(audit.unknown) 个").foregroundStyle(Color.muted)
                    Spacer()
                    BackupInput("搜索年份、路径或原因",text:$search).frame(width:228)
                }.monospacedDigit()
                let rows = search.isEmpty ? audit.findings : audit.findings.filter {
                    ($0.reason+" "+$0.actual+" "+($0.suggested ?? "")).localizedCaseInsensitiveContains(search)
                }
                KeptScrollView(gutter:.panel) {
                    LazyVStack(alignment:.leading,spacing:0) {
                        if rows.isEmpty {
                            Text(!search.isEmpty ? "没有符合筛选的记录" :
                                    audit.checked == 0 ? "暂无可判断的文件，请先导入原片并确认拍摄年份。" : "已检查的文件中没有发现目录异常。")
                                .foregroundStyle(Color.muted).padding()
                        }
                        ForEach(rows) { row in
                            HStack(alignment:.top,spacing:14) {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(row.reason).foregroundStyle(Color.warn)
                                    Text(row.listed ? "清单推测" : "扫描记录").font(.caption).foregroundStyle(Color.muted)
                                }.frame(width:116,alignment:.leading)
                                VStack(alignment:.leading,spacing:4) {
                                    Text("现存　"+row.actual)
                                    if let path = row.suggested {
                                        Text("建议目录　"+path).foregroundStyle(Color.accentInk)
                                    }
                                }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                            }.font(.callout).padding(10)
                            Divider()
                        }
                    }
                }.frame(height:270).background(Color.plane,in:RoundedRectangle(cornerRadius:10))
                Text("检查范围　"+source.uploadRoot+"  ·  "+(source.lastCheck?.formatted(date:.numeric,time:.shortened) ?? ""))
                    .lineLimit(1).truncationMode(.middle).help(source.uploadRoot)
                Text("只检查已盘点范围。按年月和相册归档位置核对。清单结果请核实原片，勿直接删除或覆盖。手动整理后重新盘点。")
                    .foregroundStyle(Color.muted).font(.callout).fixedSize(horizontal:false,vertical:true)
            } else { ProgressView("正在核对本机记录…").frame(maxWidth:.infinity,minHeight:320) }
        }.padding(22).frame(width:760).background(Color.shelf).tint(.accentInk)
        .task {
            let rule = m.cat.archiveRule(source)
            let items = m.all
            let value = await Task.detached(priority:.userInitiated) { [source] in
                DirectoryAudit(source:source,rule:rule,assets:items)
            }.value
            if !Task.isCancelled { audit = value }
        }
    }
}
