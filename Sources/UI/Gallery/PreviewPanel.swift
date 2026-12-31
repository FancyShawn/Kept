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
    @State private var showDetails = true

    var body:some View {
        let list = items
        let index = list.firstIndex { $0.id == m.selected }
        Group {
            if let index {
                let a = list[index]
                let confirming = pendingDeletion == a.id
                HStack(spacing:0) {
                    VStack(spacing:0) {
                        OfflineViewer(m:m,a:a) { zoom in
                            Group {
                                if confirming { Color.clear }
                                else { toolbar(a,index:index,count:list.count,zoom:zoom) }
                            }.padding(.horizontal,18).frame(height:72)
                        }.id(a.id+String(m.previewRevision))
                        if list.count > 1 { filmstrip(list,index:index) }
                    }
                    if showDetails && a.deleted == nil {
                        Divider()
                        Inspector(m:m,a:a,closePreviewDetails:{ showDetails = false }).id(a.id)
                    }
                }
                .disabled(confirming)
                .accessibilityHidden(confirming)
                .overlay(alignment:.top) {
                    if confirming {
                        confirmation(a).padding(.horizontal,18).frame(height:72).background(Color.plane)
                    }
                }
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
        let details = showDetails && a.deleted == nil
        return HStack(spacing:8) {
            Button { m.panel = nil } label:{ Image(systemName:"chevron.backward") }
                .buttonStyle(IconActionStyle())
                .keyboardShortcut(.cancelAction).help("返回 (Esc)").accessibilityLabel("返回")
                .background {
                    Button("") { m.panel = nil }.keyboardShortcut(.space,modifiers:[])
                        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
                }
            if let zoom { PreviewZoomBar(zoom:zoom,compact:details) }
            Spacer(minLength:0)
            VStack(spacing:3) {
                Text(a.place.isEmpty ? a.stem : a.place).font(KeptUI.section)
                Text(chineseDate(a.day)+" · \(index+1) / \(count)")
                    .font(KeptUI.caption).monospacedDigit().foregroundStyle(Color.muted)
            }.lineLimit(1).truncationMode(.middle).help(a.name)
            Spacer(minLength:0)
            if a.deleted == nil {
                Button { edit(m.toggleStar) } label:{
                    Image(systemName:a.favorite ? "heart.fill" : "heart")
                        .foregroundStyle(a.favorite ? Color.dangerInk : Color.muted)
                }.buttonStyle(IconActionStyle()).keyboardShortcut("f",modifiers:[])
                    .help(a.favorite ? "取消收藏 (F)" : "加入收藏 (F)")
                    .accessibilityLabel(a.favorite ? "取消收藏" : "加入收藏")
                    .disabled(m.busy || m.importWorking)
                if !a.appleControlled {
                    Button { pendingDeletion = m.selected } label:{ Image(systemName:"trash") }
                        .buttonStyle(IconActionStyle()).keyboardShortcut("\u{7f}",modifiers:.command)
                        .help("将当前素材移入回收站 (⌘⌫)").accessibilityLabel("移入回收站")
                        .disabled(m.busy || m.importWorking)
                }
                Button { showDetails.toggle() } label:{ Image(systemName:"sidebar.right") }
                    .buttonStyle(IconActionStyle(selected:showDetails)).keyboardShortcut("i",modifiers:[])
                    .help("切换详情 (I)").accessibilityLabel("切换详情")
                    .accessibilityValue(showDetails ? "已展开" : "已收起")
            } else {
                Button { edit(m.mark) } label:{
                    Label("恢复素材",systemImage:"arrow.uturn.backward")
                }.buttonStyle(ActionStyle()).disabled(m.busy || m.importWorking)
            }
        }
    }

    private func filmstrip(_ list:[Asset],index:Int) -> some View {
        let start = max(0,min(index-3,list.count-7))
        return HStack(spacing:6) {
            Button { step(-1) } label:{ Image(systemName:"chevron.left") }
                .buttonStyle(IconActionStyle()).keyboardShortcut(.leftArrow,modifiers:[])
                .disabled(index == 0).help("上一项 (←)").accessibilityLabel("上一项")
            ForEach(list[start..<min(start+7,list.count)]) { item in
                let current = item.id == m.selected
                Button { m.selected = item.id } label:{
                    MediaFrame(asset:item,store:m.store,revision:m.previewRevision)
                        .frame(width:54,height:38).clipShape(RoundedRectangle(cornerRadius:6))
                        .opacity(current ? 1 : 0.72)
                        .padding(2).overlay {
                            if current { RoundedRectangle(cornerRadius:8).strokeBorder(Color.accentInk,lineWidth:2) }
                        }.contentShape(Rectangle())
                }.help(item.name).accessibilityLabel("预览 "+item.name)
                    .accessibilityAddTraits(current ? .isSelected : [])
            }
            Button { step(1) } label:{ Image(systemName:"chevron.right") }
                .buttonStyle(IconActionStyle()).keyboardShortcut(.rightArrow,modifiers:[])
                .disabled(index+1 == list.count).help("下一项 (→)").accessibilityLabel("下一项")
        }.padding(.top,3).padding(.bottom,12)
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

}
