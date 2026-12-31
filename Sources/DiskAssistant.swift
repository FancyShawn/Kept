import SwiftUI

struct DiskPreferences:View {
    @ObservedObject var m:Model
    @State private var enabled = true
    @State private var ignored = 0
    var body:some View {
        HStack {
            Toggle("接入新硬盘或原地建库盘时提示",isOn:$enabled).toggleStyle(.checkbox)
                .onChange(of:enabled) { _,value in m.defaults.set(value,forKey:m.diskPreference+".enabled") }
            Spacer()
            if ignored > 0 {
                Button("恢复提示（\(ignored) 块）") {
                    m.defaults.removeObject(forKey:m.diskPreference+".ignored")
                    ignored = 0
                }.buttonStyle(ActionStyle())
            }
        }.onAppear {
            enabled = m.defaults.object(forKey:m.diskPreference+".enabled") as? Bool ?? true
            ignored = m.defaults.stringArray(forKey:m.diskPreference+".ignored")?.count ?? 0
        }
    }
}
struct DiskAssistant:View {
    @ObservedObject var m:Model
    let disk:MountedDisk
    private var directory:URL? { disk.root.hasPrefix("/") ? URL(fileURLWithPath:disk.root,isDirectory:true) : nil }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Label(disk.name,systemImage:"externaldrive").font(KeptUI.title)
            Text("选择用途后再确认目录和操作。接入本身不会移动文件。").foregroundStyle(Color.muted)
            ForEach(m.cat.sources.filter { $0.inPlace == true && $0.diskUUID == disk.uuid }) { source in
                action("检查变化 · "+source.name,"arrow.clockwise") { m.proposed = source; m.panel = .folder }
            }
            action("原地建库，保留已有目录","folder.badge.plus") { m.chooseReference(at:directory) }
            action("添加日常存储，前往选择硬盘","internaldrive") { m.settingsPage = .storage }
            action("作为备份硬盘，选择位置","externaldrive.badge.plus") { m.chooseBackupFolder(at:directory) }
            action("复制导入，保留来源","square.and.arrow.down") {
                m.importDirectory = directory
                m.importing = true
            }
            HStack {
                if let id = disk.uuid {
                    Button("忽略此盘") {
                        let key = m.diskPreference+".ignored"
                        m.defaults.set((m.defaults.stringArray(forKey:key) ?? [])+[id],forKey:key)
                        m.assistantDisk = nil
                    }
                }
                Spacer()
                Button("暂不处理") { m.assistantDisk = nil }.keyboardShortcut(.cancelAction)
            }.buttonStyle(ActionStyle())
        }.padding(26).frame(width:480)
    }
    private func action(_ title:String,_ symbol:String,_ run:@escaping ()->Void) -> some View {
        Button {
            let library = m.cat.current.id
            m.assistantDisk = nil
            DispatchQueue.main.async {
                if library == m.cat.current.id && !m.busy { run() }
            }
        } label:{
            HStack {
                Label(title,systemImage:symbol)
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(Color.muted)
            }.padding(12).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
