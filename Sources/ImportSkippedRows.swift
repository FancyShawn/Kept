import SwiftUI

struct ImportSkippedRow:View {
    let section:ImportSection
    let demo:Bool
    let staged:URL?
    let cache:URL
    let inspect:(ImportDetailRequest)->Void

    private let width:CGFloat = 66
    private let height:CGFloat = 46
    private let gap:CGFloat = 6

    var body:some View {
        HStack(spacing:12) {
            HStack(spacing:8) {
                Text(section.heading).font(.system(size:15,weight:.semibold))
                Text("\(section.rows.count) 项").monospacedDigit().foregroundStyle(Color.muted)
            }.fixedSize().frame(minWidth:114,alignment:.leading)
            GeometryReader { geo in
                let slots = max(3,Int((geo.size.width+gap)/(width+gap)))
                let count = section.rows.count
                let head = count > slots ? slots/2 : count
                let tail = count > slots ? count-(slots-head-1) : count
                HStack(spacing:gap) {
                    ForEach(0..<head,id:\.self) { i in thumbnail(i) }
                    if head < tail {
                        Button { inspect(ImportDetailRequest(section:section,first:head)) } label: {
                            Image(systemName:"ellipsis").font(.headline).foregroundStyle(Color.muted)
                                .frame(width:width,height:height).contentShape(Rectangle())
                        }
                        .accessibilityLabel("查看中间的 \(tail-head) 项")
                        .help("查看中间的 \(tail-head) 项")
                        ForEach(tail..<count,id:\.self) { i in thumbnail(i) }
                    }
                }
            }.frame(height:height)
            Text("自动跳过").font(.callout).foregroundStyle(Color.muted).fixedSize()
        }.buttonStyle(.plain)
    }

    private func thumbnail(_ index:Int) -> some View {
        let row = section.rows[index]
        let name = row.incoming.files[0].name
        let shape = RoundedRectangle(cornerRadius:5,style:.continuous)
        return Button { inspect(ImportDetailRequest(section:section,first:index)) } label: {
            ImportThumbnail(row:row,demo:demo,staged:staged,cache:cache)
                .id(row.id).frame(width:width,height:height)
                .clipShape(shape).overlay { shape.strokeBorder(Color.edge) }.contentShape(shape)
        }
        .accessibilityLabel(name+"，"+section.heading+"，仅查看")
        .help(name+" · "+row.explanation)
    }
}
