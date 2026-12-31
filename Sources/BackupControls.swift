import SwiftUI

struct AutomationSettings:View {
    @ObservedObject var m:Model
    var body:some View {
        HStack {
            Text("备份与自动化").font(KeptUI.title)
            Spacer()
            Button("新建备份…") { m.chooseBackupFolder() }.buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
        }
        Text("每份备份单独开启。支持移动硬盘和 SMB 共享中的单个目录。NAS 首次设置前请先在访达连接。")
            .foregroundStyle(Color.muted)
        ForEach(m.cat.visibleBackups) { group in
            let sources = m.cat.sources.filter { $0.groupID == group.id }
            VStack(alignment:.leading,spacing:8) {
                Text(m.cat.storageTitle(group)).font(KeptUI.section)
                if sources.count == 1, let source = sources.first, source.inventory == nil,
                   group.scope != .phone, source.backupFolder == true || (source.medium == .network && (m.demo || !source.path.isEmpty)) {
                    BackupControls(m:m,source:source)
                } else {
                    Text("仅核对 · "+group.summary(m.current)).foregroundStyle(Color.muted)
                }
            }
        }
    }
}

struct BackupControls:View {
    @ObservedObject var m:Model
    let source:Source
    @State private var history = false

    private var reconnect:Binding<Bool> {
        Binding(get:{ m.grant(source)?.nas != nil },set:{ enabled in
            guard !m.busy else { return }
            m.perform {
                if !enabled { try m.setNASReconnect(source,enabled:false); return }
                let alert = NSAlert()
                alert.messageText = "自动重新挂载这个 NAS？"
                let field = NSSecureTextField(frame:NSRect(x:0,y:0,width:300,height:26))
                if m.demo {
                    alert.informativeText = "将在演示库中模拟重连和补备，不访问真实共享。"
                } else {
                    guard let grant = m.grant(source) else { return }
                    let origin = try NASLogin.capture(grant)
                    alert.informativeText = "smb:" + origin + "\n在册运行时，即使手动推出也会尝试重连并补备。留空使用 macOS 已有登录，填写密码将保存到本机钥匙串，关闭重连时移除。"
                    field.placeholderString = "NAS 密码（可选）"
                    field.setAccessibilityLabel("NAS 密码（可选）")
                    alert.accessoryView = field
                    alert.window.initialFirstResponder = field
                }
                alert.addButton(withTitle:"开启")
                alert.addButton(withTitle:"取消")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                try m.setNASReconnect(source,enabled:true,password:field.stringValue)
            }
        })
    }

    private func option(_ path:WritableKeyPath<BackupGrant,Bool>) -> Binding<Bool> {
        Binding(get:{ m.grant(source)?[keyPath:path] ?? false },set:{ on in
            guard var grant = m.grant(source), !m.busy else { return }
            if on && path == \BackupGrant.automatic {
                guard m.confirm("开启自动备份？",detail,"开启") else { return }
            }
            if on && path == \BackupGrant.snapshots {
                guard m.confirm("同时保存管理快照？","未加密快照包含图库记录及原件路径，每次备份都会保留新版本。","保存快照") else { return }
            }
            grant[keyPath:path] = on
            m.saveGrant(grant,for:source)
            if path == \BackupGrant.automatic && on { m.scheduleBackups(\.onLaunch) }
        })
    }
    private var detail:String {
        (m.demo ? "模拟备份" : source.path)+"\n"+m.backupEstimate(source)+"\n仅补齐完整来源，保留冲突文件，不同步删除。"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(source.path.isEmpty ? source.name : source.path).lineLimit(1).truncationMode(.middle).help(source.path)
                Spacer()
                if m.activeBackup == source.id {
                    Text(m.progress)
                    Button("停止") { m.job?.cancel() }.buttonStyle(ActionStyle())
                } else if m.grant(source) != nil {
                    Button("立即备份…") {
                        if m.confirm("开始备份？",detail,"开始备份") { m.startBackup(source,automatic:false) }
                    }.buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
                } else {
                    Button("允许写入…") {
                        m.perform {
                            let grant = try BackupGrant.identify(source,demo:m.demo)
                            if m.confirm("允许在这个目录补齐原件？",detail,"允许写入") { m.saveGrant(grant,for:source) }
                        }
                    }.buttonStyle(ActionStyle()).disabled(m.busy)
                }
            }
            if let grant = m.grant(source) {
                Text(m.backupEstimate(source)+" · "+(grant.lastSuccess.map { "上次成功 "+$0.formatted(date:.numeric,time:.shortened) } ?? "尚未成功执行"))
                    .foregroundStyle(Color.muted)
                VStack(alignment:.leading,spacing:10) {
                    Toggle("自动备份（在册运行期间）",isOn:option(\.automatic)).toggleStyle(.switch)
                    if source.medium == .network && (grant.automatic || grant.nas != nil) {
                        Toggle("NAS 自动重连并补齐备份",isOn:reconnect).toggleStyle(.switch)
                        if grant.nas != nil {
                            Text(!grant.automatic ? "自动备份已关闭，重连已暂停。" :
                                m.nasStatus[source.id] ?? "共享卸载后会尝试重新挂载，包括手动推出。")
                                .font(KeptUI.caption).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    if grant.automatic {
                        HStack(spacing:18) {
                            Toggle("接入时",isOn:option(\.onMount))
                            Toggle("启动时",isOn:option(\.onLaunch))
                            Toggle("导入完成",isOn:option(\.onImport))
                            Toggle("原地建库更新",isOn:option(\.onIndex))
                        }
                    }
                    HStack(spacing:18) {
                        Toggle("同时保存管理快照",isOn:option(\.snapshots))
                        Toggle("同时保存离线预览",isOn:option(\.previews))
                    }
                }.toggleStyle(.checkbox).disabled(m.busy)
                if !grant.history.isEmpty {
                    DisclosureGroup("最近备份记录",isExpanded:$history) {
                        ForEach(grant.history.indices,id:\.self) { i in
                            Text(grant.history[i]).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                        }
                    }
                }
            } else {
                Text("仅核对。授权后才可向本目录写入原件。").foregroundStyle(Color.muted)
            }
        }.padding(16).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
    }
}
