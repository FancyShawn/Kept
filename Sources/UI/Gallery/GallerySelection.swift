import SwiftUI

struct GallerySelectionInspector:View {
    @ObservedObject var m:Model
    let items:[Asset]
    let selection:ProjectSelection
    let create:()->Void
    let preview:(Asset)->Void

    private var allStarred:Bool { items.allSatisfy(\.favorite) }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("已选 \(items.count) 项").font(KeptUI.section).monospacedDigit()
                Spacer()
                if !items.isEmpty {
                    Text(sizeText(items.reduce(0) { $0 + $1.bytes })).foregroundStyle(Color.muted)
                }
            }.frame(height:KeptUI.controlHeight).padding(.top,KeptUI.browserTop)
            if items.isEmpty {
                Spacer()
                VStack(spacing:12) {
                    Image(systemName:"checkmark.circle").font(.largeTitle).foregroundStyle(Color.accentInk)
                    Text("点按或框选素材").font(.headline)
                    Text("按住 ⇧ 点按可连续选择\n按 ⌘A 全选当前结果")
                        .multilineTextAlignment(.center).lineSpacing(4).foregroundStyle(Color.muted)
                }.frame(maxWidth:.infinity)
                Spacer()
            } else {
                HStack(spacing:6) {
                    ForEach(items.prefix(3)) { item in
                        Button { preview(item) } label:{
                            MediaFrame(asset:item,store:m.store,fit:m.section.showWholeImage,revision:m.previewRevision)
                                .frame(height:items.count == 1 ? 110 : 76)
                                .clipShape(RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                        }.help("预览「\(item.stem)」")
                    }
                }
                ForEach([Kind.photo,.live,.video],id:\.self) { kind in
                    let count = items.filter { $0.kind == kind }.count
                    if count > 0 {
                        HStack {
                            Text(kind.rawValue)
                            Spacer()
                            Text("\(count)").monospacedDigit().foregroundStyle(Color.muted)
                        }
                    }
                }
                Divider()
                Button { m.setFavorite(!allStarred,for:selection.ids) } label:{
                    Label(allStarred ? "取消收藏" : "加入收藏",systemImage:allStarred ? "heart.slash" : "heart")
                        .frame(maxWidth:.infinity)
                }.buttonStyle(ActionStyle())
                Button { m.openExport(selection.ids) } label:{
                    Label("导出所选原片…",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity)
                }.buttonStyle(ActionStyle())
                ChoiceMenu(label:"设置相册",value:"设置相册",icon:"folder",tint:.accentInk,presentation:.field) {
                    BatchProjectItems(m:m,selection:selection,create:create)
                }.help("可加入多本相册，移出只影响所选相册")
                if items.allSatisfy({ $0.kind == .photo }) {
                    CategoryMenu(m:m,ids:selection.ids,presentation:.field)
                }
                ChoiceMenu(label:"校正时间或关联版本",value:"时间与版本",icon:"clock",tint:.accentInk,presentation:.field) {
                    Button("调整拍摄时间…") { m.openReview(.time(items,suggestions:false)) }
                    if items.count == 2, items.allSatisfy({ $0.kind != .video }) {
                        Button("关联为不同版本…") {
                            let existing = m.relations.related[items[0].id]?.first { $0.id == selection.ids }
                            let pair = VersionMatch(source:items[0].id,variant:items[1].id,reason:"手动选择 · 请指定原图")
                            m.openReview(.versions([existing ?? pair]))
                        }
                    }
                }
                Spacer()
                if items.contains(where:\.appleControlled) {
                    Text("外部图库原件请在 Apple「照片」中删除，随后同步图库。")
                        .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true).padding(.bottom,18)
                } else {
                    Text("移入回收站后可恢复，所有原件均保留。")
                        .font(.caption).foregroundStyle(Color.muted)
                    Button { m.mark(selection.ids,restoring:false) } label:{
                        Label("移入回收站…",systemImage:"trash").frame(maxWidth:.infinity)
                    }.buttonStyle(ActionStyle(danger:true)).help("移入回收站 (⌘⌫)")
                }
            }
        }.padding(.horizontal,19).padding(.bottom,18).frame(width:KeptUI.inspectorWidth).background(Color.shelf)
            .disabled(m.busy || m.importWorking)
    }
}
