import SwiftUI

extension ImportSection {
    var isSkipped:Bool { id == .duplicates || id == .deleted || id == .skipped }
}

struct ImportSkippedRow:View {
    let section:ImportSection
    let demo:Bool
    let staged:URL?
    let cache:URL
    let inspect:(ImportDetailRequest)->Void

    @State private var expanded = false
    private var reason:String {
        switch section.id {
        case .duplicates: return "与库中或本批其他素材重复"
        case .deleted: return "已移入回收站，可先在回收站恢复"
        default:
            let reasons = section.rows.map { row -> String in
                row.allowed ? "未选择" : row.gridLabel ?? "无法导入"
            }
            return Set(reasons).sorted().joined(separator:"、")
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Divider()
            Button { expanded.toggle() } label:{
                HStack(spacing:10) {
                    Image(systemName:expanded ? "chevron.down" : "chevron.right")
                        .font(KeptUI.caption).foregroundStyle(Color.muted).frame(width:14)
                    Text("已跳过 \(section.rows.count) 项").font(KeptUI.body.weight(.medium)).monospacedDigit()
                    Text(reason).font(KeptUI.caption).foregroundStyle(section.id == .skipped ? Color.warn : Color.muted)
                    Spacer()
                }.frame(height:26).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "已展开" : "已收起")
            if expanded {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:150),spacing:12)],spacing:12) {
                    ForEach(section.rows) { row in
                        ImportTile(row:row,selected:false,editing:false,demo:demo,staged:staged,cache:cache,
                                   destination:nil,diskIndex:nil,toggle:{}) {
                            if let index = section.rows.firstIndex(where:{ $0.id == row.id }) {
                                inspect(ImportDetailRequest(section:section,first:index))
                            }
                        }
                    }
                }
            }
        }
    }
}
