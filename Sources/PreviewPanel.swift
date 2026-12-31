import SwiftUI

struct PreviewPanel:View {
    @ObservedObject var m:Model
    // A selection or comparison has its own order. Always read current metadata.
    let order:[String]?
    private var items:[Asset] {
        let visible = m.visible
        guard let order else { return visible }
        let byID = Dictionary(uniqueKeysWithValues:visible.map { ($0.id,$0) })
        return order.compactMap { byID[$0] }
    }
    private func step(_ delta:Int) {
        let list = items
        guard let index = list.firstIndex(where:{ $0.id == m.selected }),
              list.indices.contains(index+delta) else { return }
        m.selected = list[index+delta].id
    }
    private func edit(_ action:(Asset)->Void) {
        let list = items
        guard !m.busy, !m.importWorking, let index = list.firstIndex(where:{ $0.id == m.selected }) else { return }
        let item = list[index]
        action(item)
        let remaining = items
        if remaining.isEmpty { m.panel = nil }
        else if !remaining.contains(where:{ $0.id == item.id }) {
            m.selected = remaining[min(index,remaining.count-1)].id
        }
    }
    @State private var pendingDeletion:String?
    var body:some View {
        let list = items
        let index = list.firstIndex { $0.id == m.selected }
        Group {
            if let index {
                let a = list[index]
                OfflineViewer(m:m,a:a) { zoom in
                    Group {
                        if pendingDeletion == a.id {
                            confirmation(a)
                        } else {
                            toolbar(a,index:index,count:list.count,zoom:zoom)
                        }
                    }.padding(.horizontal,18).frame(height:72)
                }.id(a.id+String(m.previewRevision))
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color.plane)
        .onChange(of:index == nil,initial:true) { _,missing in
            guard missing, m.previewing else { return }
            if let first = list.first { m.selected = first.id }
            else { m.panel = nil }
        }
        .onChange(of:m.selected) { _,_ in pendingDeletion = nil }
    }

    private func toolbar(_ a:Asset,index:Int,count:Int,zoom:PreviewZoom?) -> some View {
        HStack(spacing:10) {
            Button { m.panel = nil } label:{ icon("chevron.backward") }
                .background(Color.surface,in:Circle())
                .keyboardShortcut(.cancelAction).help("返回 (Esc)").accessibilityLabel("返回")
            if let zoom { PreviewZoomBar(zoom:zoom) }
            Spacer()
            if count > 1 {
                HStack(spacing:2) {
                    Button { step(-1) } label:{ icon("arrow.left") }
                        .keyboardShortcut(.leftArrow,modifiers:[]).disabled(index == 0)
                        .help("上一项 (←)").accessibilityLabel("上一项")
                    Button { step(1) } label:{ icon("arrow.right") }
                        .keyboardShortcut(.rightArrow,modifiers:[]).disabled(index+1 == count)
                        .help("下一项 (→)").accessibilityLabel("下一项")
                }.background(Color.surface,in:Capsule())
            }
            if a.deleted == nil {
                HStack(spacing:2) {
                    Button { edit(m.toggleStar) } label:{
                        icon(a.favorite ? "heart.fill" : "heart")
                            .foregroundStyle(a.favorite ? Color.red : Color.primary)
                    }.keyboardShortcut("f",modifiers:[])
                        .help(a.favorite ? "取消收藏 (F)" : "加入收藏 (F)")
                        .accessibilityLabel(a.favorite ? "取消收藏" : "加入收藏")
                    if !a.appleControlled {
                        Button { pendingDeletion = m.selected } label:{ icon("trash") }
                            .keyboardShortcut("\u{7f}",modifiers:.command)
                            .help("将当前素材移入回收站 (⌘⌫)").accessibilityLabel("移入回收站")
                    }
                }.padding(.horizontal,4).background(Color.surface,in:Capsule())
                    .disabled(m.busy || m.importWorking)
            } else {
                Button { edit(m.mark) } label:{
                    Label("恢复素材",systemImage:"arrow.uturn.backward")
                        .padding(.horizontal,12).frame(height:34).background(Color.surface,in:Capsule())
                }.foregroundStyle(Color.accentInk).disabled(m.busy || m.importWorking)
            }
        }.overlay {
            VStack(spacing:3) {
                Text(chineseDate(a.day)).font(.system(size:16,weight:.semibold))
                Text("\(index+1) / \(count)  ·  \(a.name)")
                    .font(.caption).monospacedDigit().foregroundStyle(Color.muted)
                    .truncationMode(.middle).help(a.name)
            }.lineLimit(1).padding(.horizontal,254)
        }
    }

    private func confirmation(_ a:Asset) -> some View {
        HStack(spacing:12) {
            Image(systemName:"trash").foregroundStyle(Color.warn)
            VStack(alignment:.leading,spacing:3) {
                Text("将「\(a.name)」移入回收站？").fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(a.onlyKnownCopy ? "未核实有第二份完整副本。移入回收站会保留原件，可恢复。" :
                    "在整个图库中隐藏这一项，保留所有原件。可从回收站恢复。")
                    .font(.caption).foregroundStyle(Color.muted)
            }
            Spacer()
            Button("取消") { pendingDeletion = nil }.keyboardShortcut(.cancelAction)
                .buttonStyle(ActionStyle())
            Button("移入回收站") {
                guard pendingDeletion == a.id, m.selected == a.id else { return }
                pendingDeletion = nil
                edit { m.confirmPreviewDeletion($0.id) }
            }.buttonStyle(ActionStyle(danger:true)).disabled(m.busy || m.importWorking)
        }
    }

    private func icon(_ symbol:String) -> some View {
        Image(systemName:symbol).font(.system(size:15,weight:.medium))
            .frame(width:34,height:34).contentShape(Rectangle())
    }
}
