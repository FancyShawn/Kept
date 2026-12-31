import SwiftUI

struct TrashHeader<Actions:View>:View {
    @ObservedObject var m:Model
    @Binding var pending:Bool
    @Binding var query:String
    var focus:FocusState<Bool>.Binding
    @ViewBuilder let actions:()->Actions

    var body:some View {
        HStack(spacing:10) {
            HStack(spacing:22) {
                tab("回收站",m.trashCount,false)
                tab("外部副本待核对",m.cat.current.pendingCleanup?.count ?? 0,true)
            }
            Spacer(minLength:4)
            if !query.isEmpty || (pending ? m.cat.current.pendingCleanup != nil : m.trashCount > 0) {
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass")
                    TextField(pending ? "搜索文件名或位置" : "搜索回收站",text:$query)
                        .textFieldStyle(.plain).focused(focus)
                    if query.isEmpty {
                        Text("⌘F").font(KeptUI.caption)
                    } else {
                        Button { query = "" } label:{ Image(systemName:"xmark.circle.fill") }
                            .accessibilityLabel("清除搜索")
                    }
                }.foregroundStyle(Color.muted).padding(.horizontal,11)
                    .frame(minWidth:124,idealWidth:190,maxWidth:210).frame(height:KeptUI.controlHeight)
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius))
                    .overlay {
                        if focus.wrappedValue {
                            RoundedRectangle(cornerRadius:KeptUI.controlRadius).strokeBorder(Color.accentInk)
                                .allowsHitTesting(false)
                        }
                    }
                    .background { Button("") { focus.wrappedValue = true }.keyboardShortcut("f").opacity(0) }
            }
            actions()
        }.frame(height:48).overlay(alignment:.bottom) { Divider() }.padding(.top,28)
        if pending && m.cat.current.pendingCleanup != nil {
            Text("请逐个核对其他位置的副本，再决定是否保留。关闭提醒不会删除文件。")
                .font(KeptUI.body).foregroundStyle(Color.muted).padding(.top,12)
        } else if !pending && m.trashCount > m.appleTrash.count {
            Text("移入回收站后仍保留原件，恢复后可在图库中查看。")
                .font(KeptUI.body).foregroundStyle(Color.muted).padding(.top,12)
        }
    }

    private func tab(_ title:String,_ count:Int,_ isPending:Bool) -> some View {
        let active = pending == isPending
        return Button { pending = isPending } label:{
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(title).font(.system(size:17,weight:active ? .semibold : .medium))
                    .foregroundStyle(active ? Color.ink : Color.muted)
                Text("\(count)").font(.system(size:14,weight:.medium)).monospacedDigit()
                    .foregroundStyle(Color.muted)
            }.fixedSize().frame(height:48)
                .overlay(alignment:.bottom) {
                    if active { Capsule().fill(Color.accentInk).frame(height:2) }
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct TrashFilters:View {
    @ObservedObject var m:Model
    let filtered:Bool
    var body:some View {
        Menu {
            MenuChoices("显示方式",selection:$m.grid) {
                Label("网格",systemImage:"square.grid.2x2").tag(true)
                Label("列表",systemImage:"list.bullet").tag(false)
            }
            Divider()
            MenuChoices("类型",selection:$m.kind) {
                ForEach(Kind.allCases,id:\.self) { kind in Text(kind.rawValue).tag(kind) }
            }
            MenuChoices("存储位置",selection:$m.sourceID,nested:true) {
                Text("全部位置").tag(nil as String?)
                ForEach(m.cat.sources) { source in
                    Label(source.name,systemImage:source.symbol).tag(Optional(source.id))
                }
            }
            MenuChoices("拍摄年份",selection:$m.year,nested:true) {
                Text("全部年份").tag(0)
                let years = Set(m.all.filter { $0.deleted != nil }.map { $0.year == 0 ? -1 : $0.year })
                ForEach(years.sorted(by:>),id:\.self) { year in Text(captureYearTitle(year)).tag(year) }
            }
        } label:{
            Image(systemName:"slider.horizontal.3")
        }.menuStyle(.button).buttonStyle(IconActionStyle(selected:filtered)).menuIndicator(.hidden)
            .accessibilityLabel("筛选与显示方式").help("筛选与显示方式")
    }
}

struct TrashEmptyState:View {
    let icon:String
    let title:String
    let searching:Bool
    let detail:String
    let reset:()->Void
    var body:some View {
        VStack(spacing:10) {
            Image(systemName:searching ? "magnifyingglass" : icon)
                .font(.system(size:35,weight:.light)).foregroundStyle(Color.muted).padding(.bottom,6)
            Text(searching ? "没有匹配的项目" : title).font(.system(size:17,weight:.semibold))
            if searching {
                Button("清除搜索和筛选",action:reset).foregroundStyle(Color.accentInk)
            } else {
                Text(detail).foregroundStyle(Color.muted)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

struct TrashSelectionBar:View {
    @ObservedObject var m:Model
    let items:[Asset]
    let total:Int
    let selecting:Bool
    let selectAll:()->Void
    let invert:()->Void
    let dismiss:()->Void
    let preview:(Asset)->Void
    @State private var details = false

    var body:some View {
        let ids = Set(items.map(\.id))
        HStack(spacing:12) {
            if items.count == 1, let item = items.first {
                VStack(alignment:.leading,spacing:4) {
                    Text(item.name).lineLimit(1).truncationMode(.middle).fontWeight(.medium).help(item.name)
                    summary
                }
                Button { preview(item) } label:{ Image(systemName:"eye") }
                    .buttonStyle(IconActionStyle()).help("预览").accessibilityLabel("预览")
                Button { details.toggle() } label:{ Image(systemName:"info.circle") }
                    .buttonStyle(IconActionStyle(selected:details)).help("素材详情").accessibilityLabel("素材详情")
                    .popover(isPresented:$details,arrowEdge:.top) {
                        Inspector(m:m,a:item).frame(height:520).buttonStyle(.plain)
                    }
                    .onChange(of:m.panel) { _,_ in details = false }
            } else {
                VStack(alignment:.leading,spacing:4) {
                    Text(items.isEmpty ? "选择要处理的素材" : "已选 \(items.count) 项").fontWeight(.medium).monospacedDigit()
                    if !items.isEmpty { summary }
                }
            }
            if selecting {
                Button(items.count == total ? "取消全选" : "全选",action:items.count == total ? invert : selectAll)
                    .foregroundStyle(Color.accentInk)
                if !items.isEmpty && items.count < total { Button("反选",action:invert).foregroundStyle(Color.accentInk) }
            }
            Spacer(minLength:0)
            if !items.isEmpty {
                Button { m.reviewTrash(ids) } label:{
                    Text(m.demo ? "模拟彻底删除…" : "彻底删除…")
                }.buttonStyle(ActionStyle(danger:true)).fixedSize()
                Button { m.mark(ids,restoring:true) } label:{
                    Label("恢复 \(items.count) 项",systemImage:"arrow.uturn.backward").frame(minWidth:70)
                }.buttonStyle(ActionStyle(primary:true)).fixedSize()
            }
            Button(action:dismiss) {
                Image(systemName:"xmark")
            }.buttonStyle(IconActionStyle()).help("取消选择 (Esc)").accessibilityLabel("取消选择").keyboardShortcut(.cancelAction)
        }.frame(height:68).disabled(m.importWorking)
    }
    private var summary:some View {
        let count = items.reduce(0) { $0+$1.files.count }
        let bytes = items.reduce(Int64(0)) { $0+$1.bytes }
        return Text("\(count) 个文件 · "+sizeText(bytes)).font(KeptUI.caption)
            .foregroundStyle(Color.muted).monospacedDigit().lineLimit(1)
    }
}

struct AppleTrashList:View {
    let rows:[AppleTrashRow]
    let fillsSpace:Bool
    @State private var expanded = false

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            let title = HStack(spacing:9) {
                Image(systemName:"photo.on.rectangle.angled").foregroundStyle(Color.muted)
                Text("Apple 照片 · 最近删除").fontWeight(.medium)
                Text("\(rows.count) 项").foregroundStyle(Color.muted)
                Spacer()
                Label("只读",systemImage:"lock").font(.callout).foregroundStyle(Color.muted)
                if !fillsSpace {
                    Image(systemName:expanded ? "chevron.down" : "chevron.right")
                        .font(.caption).foregroundStyle(Color.muted)
                }
            }.frame(height:50).contentShape(Rectangle())
            if fillsSpace { title } else { Button { expanded.toggle() } label:{ title } }
            if expanded || fillsSpace {
                Text("请在「照片」中恢复或删除，再从「导入」菜单同步图库。在册不会清空这些项目。")
                    .font(.callout).foregroundStyle(Color.muted).padding(.bottom,12)
                KeptScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(rows) { row in
                            HStack(spacing:12) {
                                Image(systemName:"doc").foregroundStyle(Color.muted)
                                Text(row.item.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(row.library).foregroundStyle(Color.muted).lineLimit(1)
                            }.frame(height:36)
                        }
                    }.padding(.trailing,10)
                }.frame(maxHeight:fillsSpace ? .infinity : min(144,CGFloat(rows.count)*36))
            }
            if !fillsSpace { Divider() }
        }
    }
}
