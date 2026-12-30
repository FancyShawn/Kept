import SwiftUI

struct GallerySelectionInspector:View {
    @ObservedObject var m:Model
    let items:[Asset]
    let selection:ProjectSelection
    let create:()->Void
    let preview:(Asset)->Void

    private var restoring:Bool { m.section == .trash }
    private var allStarred:Bool { items.allSatisfy(\.favorite) }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("已选 \(items.count) 项").font(.system(size:16,weight:.semibold))
                Spacer()
                if !items.isEmpty {
                    Text(sizeText(items.reduce(0) { $0 + $1.bytes })).foregroundStyle(Color.muted)
                }
            }.padding(.top,41)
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
                                .frame(height:items.count == 1 ? 144 : 76)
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
                if !restoring {
                    Divider()
                    Button { m.setFavorite(!allStarred,for:selection.ids) } label:{
                        Label(allStarred ? "取消收藏" : "加入收藏",systemImage:allStarred ? "heart.slash" : "heart")
                            .frame(maxWidth:.infinity)
                    }.buttonStyle(ActionStyle())
                    BatchProjectMenus(m:m,selection:selection,create:create)
                        .menuStyle(.borderlessButton).padding(.horizontal,13).frame(height:34)
                        .background(Color.surface,in:RoundedRectangle(cornerRadius:9))
                    if items.allSatisfy({ $0.kind == .photo }) {
                        CategoryMenu(m:m,ids:selection.ids)
                            .menuStyle(.borderlessButton).padding(.horizontal,13).frame(height:34)
                            .background(Color.surface,in:RoundedRectangle(cornerRadius:9))
                    }
                }
                Spacer()
                Text(restoring ? "恢复后，素材会重新出现在原来的项目和拍摄年份中。" : "移入回收站会在整个图库中隐藏所选素材。所有原件均保留，可随时恢复。")
                    .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                Button { m.mark(selection.ids,restoring:restoring) } label:{
                    Label(restoring ? "恢复 \(items.count) 项素材" : "移入回收站…",
                          systemImage:restoring ? "arrow.uturn.backward" : "trash")
                        .frame(maxWidth:.infinity)
                }.buttonStyle(ActionStyle(primary:restoring,danger:!restoring))
                    .help(restoring ? "恢复所选素材" : "移入回收站 (⌘⌫)")
                if restoring { PurgeButton(m:m,ids:selection.ids) }
            }
        }.padding(.horizontal,19).padding(.bottom,18).frame(width:281).background(Color.shelf)
            .disabled(m.busy || m.importWorking)
    }
}
