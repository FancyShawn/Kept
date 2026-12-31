import SwiftUI
import AppKit

private extension SettingsPage {
    var icon:String {
        switch self {
        case .storage: return "internaldrive"
        case .previews: return "photo.on.rectangle.angled"
        case .maintenance: return "clock.arrow.circlepath"
        }
    }
}

struct LibrarySettings:View {
    @ObservedObject var m:Model
    let page:SettingsPage
    @State private var edited = false
    @State private var pending:SettingsPage?
    @State private var confirmDiscard = false
    @State private var hover:SettingsPage?
    @AppStorage(KeptAppearance.key) private var appearance = KeptAppearance.system

    private func navigate(_ next:SettingsPage?) {
        guard next != page else { return }
        if edited {
            pending = next
            confirmDiscard = true
        } else {
            m.settingsPage = next
        }
    }

    var body:some View {
        HStack(spacing:0) {
            sidebar
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    switch page {
                    case .storage:
                        HotSettingsView(m:m,onEdit:{ edited = $0 })
                    case .previews:
                        Text(page.rawValue).font(.system(size:24,weight:.bold)).frame(height:34)
                        PreviewStatus(m:m)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .padding(20).background(Color.shelf,in:RoundedRectangle(cornerRadius:14))
                        if m.busy {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text(m.progress).lineLimit(2)
                                Spacer()
                                Button("取消") { m.job?.cancel() }.foregroundStyle(Color.accentInk)
                            }
                        }
                    case .maintenance:
                        LibraryMaintenance(m:m)
                    }
                }
                .frame(maxWidth:806,alignment:.leading)
                .padding(.horizontal,40).padding(.top,44).padding(.bottom,40)
                .frame(maxWidth:.infinity,alignment:.center)
            }.id(page).scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color.plane)
        .alert("放弃对原件存储设置的更改？",isPresented:$confirmDiscard) {
            Button("继续编辑",role:.cancel) {}
            Button("放弃更改",role:.destructive) {
                edited = false
                m.settingsPage = pending
            }
        } message:{
            Text("离开后会保留上次保存的设置。")
        }
    }

    private var sidebar:some View {
        VStack(alignment:.leading,spacing:4) {
            HStack(spacing:10) {
                Button { navigate(nil) } label:{
                    Image(systemName:"chevron.left").font(.system(size:14,weight:.semibold))
                        .frame(width:30,height:30).background(Color.surface,in:Circle())
                }.keyboardShortcut(.cancelAction).help("返回 (Esc)").accessibilityLabel("返回")
                Text("设置").font(.system(size:21,weight:.semibold))
            }.frame(height:34).padding(.leading,6).padding(.bottom,20)
            ForEach(m.settingsPages,id:\.self) { entry in
                let active = entry == page
                Button { navigate(entry) } label:{
                    HStack(spacing:12) {
                        Image(systemName:entry.icon).font(.system(size:16,weight:.medium)).frame(width:21)
                        Text(entry.rawValue).font(.system(size:14,weight:active ? .semibold : .regular))
                        Spacer()
                        if edited && entry == .storage {
                            Circle().fill(Color.accentInk).frame(width:6,height:6).help("尚未保存")
                        }
                    }
                    .padding(.horizontal,13).frame(height:42)
                    .foregroundStyle(active ? Color.accentInk : Color.ink)
                    .background(active ? Color.accentInk.opacity(0.13) : hover == entry ? Color.surface : .clear,
                                in:RoundedRectangle(cornerRadius:9))
                    .contentShape(Rectangle())
                }
                .onHover { inside in hover = inside ? entry : nil }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Spacer()
            Menu {
                Picker("外观",selection:$appearance) {
                    ForEach(KeptAppearance.allCases,id:\.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }.pickerStyle(.inline)
            } label:{
                Label("外观 · \(appearance.title)",systemImage:"circle.lefthalf.filled")
            }.menuStyle(.borderlessButton).menuIndicator(.visible)
                .frame(maxWidth:.infinity,minHeight:34)
                .accessibilityLabel("外观").accessibilityValue(appearance.title)
                .padding(.horizontal,12).padding(.bottom,8)
            Divider().padding(.horizontal,6)
            HStack(spacing:12) {
                Image(systemName:m.cat.current.kind.symbol).font(.title3).foregroundStyle(Color.accentInk)
                VStack(alignment:.leading,spacing:4) {
                    Text(m.cat.current.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(m.demo ? "演示图库" : "个人图库").font(.caption).foregroundStyle(Color.muted)
                }
            }.padding(.horizontal,13).padding(.vertical,15)
        }
        .padding(.horizontal,14).padding(.top,44).padding(.bottom,8)
        .frame(width:224).background(Color.shelf)
    }
}

private struct LibraryMaintenance:View {
    @ObservedObject var m:Model

    var body:some View {
        let list = m.store.list(m.demo)
        VStack(alignment:.leading,spacing:22) {
            HStack {
                Text("图库维护与恢复").font(.system(size:24,weight:.bold))
                Spacer()
                Button("导出快照…") { m.exportCopy() }.buttonStyle(ActionStyle())
                Button("从文件恢复…") { m.restore() }.buttonStyle(ActionStyle())
            }.frame(height:34)
            if !m.demo { destination }
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text("本机快照").font(.headline)
                    Text("\(list.count) / 12").font(.callout).foregroundStyle(Color.muted).monospacedDigit()
                    Spacer()
                    Button("在访达中查看") { NSWorkspace.shared.open(m.store.backups) }.foregroundStyle(Color.accentInk)
                }
                Text("自动保留所有资产库最近 12 份整理记录，不含原件及预览。快照未加密，请妥善保管。")
                    .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                VStack(spacing:0) {
                    if list.isEmpty {
                        Text("暂无本机快照").foregroundStyle(Color.muted).frame(maxWidth:.infinity).padding()
                    }
                    ForEach(list,id:\.self) { url in
                        if url != list.first { Divider() }
                        snapshotRow(url)
                    }
                }.padding(.horizontal,18).background(Color.shelf,in:RoundedRectangle(cornerRadius:12))
            }
            if m.demo {
                Button("重置演示数据") {
                    if m.confirm("重置演示库？","将重置演示区的全部资产库、介质和模拟记录，个人库不受影响。","重置") {
                        m.perform {
                            var fresh = Catalog.example(year:m.current)
                            fresh.addDemoScenes(year:m.current)
                            try m.commit(fresh)
                            m.go(.all)
                            m.settingsPage = nil
                        }
                    }
                }.buttonStyle(ActionStyle())
            }
        }.disabled(m.busy || m.backingUp)
    }

    private var destination:some View {
        HStack(spacing:14) {
            Image(systemName:"externaldrive").font(.title2).foregroundStyle(Color.accentInk)
            VStack(alignment:.leading,spacing:5) {
                Text("外部备份").font(.headline)
                if let path = m.mirror {
                    Text(path).lineLimit(1).truncationMode(.middle).help(path)
                        .font(.callout).foregroundStyle(Color.muted)
                    Text(m.backupSummary).font(.callout).foregroundStyle(m.backupFailed ? Color.warn : Color.muted)
                } else {
                    Text("手动将最新快照保存到其他位置。").font(.callout).foregroundStyle(Color.muted)
                }
            }
            Spacer()
            if m.mirror != nil {
                Button("忘记位置") { m.forgetBackupDestination() }
                    .foregroundStyle(Color.muted).help("仅清除本机设置，保留外部文件")
                Button(m.backingUp ? "备份中…" : m.backupFailed ? "重试备份" : "立即备份") {
                    m.backupNow()
                }.buttonStyle(ActionStyle())
            } else {
                Button("选择位置并备份…") { m.chooseBackupDestination() }.buttonStyle(ActionStyle())
            }
        }.padding(18).background(Color.shelf,in:RoundedRectangle(cornerRadius:12))
    }

    private func snapshotRow(_ url:URL) -> some View {
        let info = try? url.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey])
        let stamp = info?.contentModificationDate?.formatted(date:.numeric,time:.standard) ?? url.lastPathComponent
        return HStack(spacing:12) {
            Image(systemName:"clock.arrow.circlepath").foregroundStyle(Color.muted)
            Text(stamp).monospacedDigit().lineLimit(1)
            Spacer()
            Text(sizeText(Int64(info?.fileSize ?? 0))).foregroundStyle(Color.muted)
            Button("恢复…") { m.restore(url) }.foregroundStyle(Color.accentInk)
                .accessibilityLabel("恢复 "+stamp+" 的快照")
        }.frame(height:46)
    }
}
