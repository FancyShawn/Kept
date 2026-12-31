import SwiftUI

// Credentials belong to one sheet and its explicitly started inventory job.
// Switching tabs, cancelling or closing the sheet stops any pending login.
struct AliPanel:View {
    @ObservedObject var m:Model
    let source:Source
    let start:(InventoryRequest)->Void
    var adding = false
    @State private var appID = ""
    @State private var stored = ""
    @State private var manual = false
    @State private var token = ""
    @State private var task:Task<Void,Never>?
    @State private var status = ""
    @State private var failure = ""
    @State private var qr:NSImage?
    @State private var connection:AliInventory.Connection?
    @State private var drive = AliInventory.Drive.standard
    @State private var folder = ""
    @State private var folders:[String]?
    private var previous:AliInventory.Scope? { source.inventory?.aliScope }
    private var cleanID:String { appID.trimmingCharacters(in:.whitespacesAndNewlines) }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            if let connection {
                selection(connection)
            } else if task != nil {
                HStack(spacing:20) {
                    if let qr {
                        Image(nsImage:qr).interpolation(.none).resizable().scaledToFit()
                            .frame(width:164,height:164).padding(8).background(.white,in:RoundedRectangle(cornerRadius:10))
                            .accessibilityLabel("阿里云盘授权二维码")
                    } else { ProgressView().controlSize(.small) }
                    VStack(alignment:.leading,spacing:12) {
                        Text(status).font(.headline)
                        if qr != nil {
                            Text("请核对手机上的应用名称与权限。\n二维码约 3 分钟有效，请勿转发。")
                                .foregroundStyle(Color.muted)
                        }
                        Button("取消授权") { reset() }.buttonStyle(ActionStyle())
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            } else {
                setup
            }
            if !failure.isEmpty {
                Text(failure).foregroundStyle(Color.warn).fixedSize(horizontal:false,vertical:true)
            }
        }
        .onAppear {
            stored = m.aliAppID
            appID = stored
            drive = previous?.drive ?? .standard
            folder = previous?.folder ?? ""
        }
        .onDisappear { reset() }
    }

    private var setup:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label(manual ? "使用已有授权" : "扫码授权",systemImage:manual ? "key" : "qrcode.viewfinder")
                    .font(.headline)
                Spacer()
                Button(manual ? "改用扫码" : "已有访问令牌") {
                    manual.toggle()
                    failure = ""
                    token = ""
                }.buttonStyle(.plain).foregroundStyle(Color.accentInk)
            }
            if manual {
                BackupInput("Access Token（仅本次使用）",text:$token,secure:true,autofocus:true)
                Text("仅限官方开放平台访问令牌。请勿填写密码、密钥或刷新令牌。")
                    .font(.callout).foregroundStyle(Color.muted)
            } else {
                Text("需要已获准的阿里云盘开放平台应用。这里只填公开的 App ID，勿填账号、App Secret 或令牌。")
                    .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                HStack {
                    BackupInput("开放平台 App ID",text:$appID,autofocus:stored.isEmpty)
                    if !stored.isEmpty && stored == cleanID {
                        Button("清除配置") {
                            do { try m.saveAliAppID(""); appID = ""; stored = ""; failure = "" }
                            catch { failure = error.localizedDescription }
                        }.buttonStyle(ActionStyle())
                    } else {
                        Button("保存到本机") { save() }.buttonStyle(ActionStyle()).disabled(cleanID.isEmpty)
                    }
                }
                HStack {
                    Link("查看开发者接入指南 ↗",destination:URL(string:"https://www.yuque.com/aliyundrive/zpfszx/tyzl591kxmft4e81")!)
                        .foregroundStyle(Color.accentInk)
                    Spacer()
                    Text(stored.isEmpty || stored != cleanID ? "保存配置不会联网" : "已保存到本机")
                        .foregroundStyle(Color.muted)
                }.font(.callout)
            }
            Divider()
            Label("仅查询账号空间与文件清单，不下载原片",systemImage:"lock.shield").foregroundStyle(Color.accentInk)
            Text("扫码将申请基本信息与全部文件读取权限。授权后再选盘点目录。令牌仅用于本次操作，下次需重新授权。")
                .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button(manual ? "验证令牌" : "生成授权二维码") { login() }
                    .buttonStyle(ActionStyle(primary:true))
                    .disabled(manual ? token.isEmpty : cleanID.isEmpty)
            }
        }.padding(16).background(Color.plane,in:RoundedRectangle(cornerRadius:12))
    }

    @ViewBuilder private func selection(_ connection:AliInventory.Connection) -> some View {
        HStack {
            Label(connection.account.name ?? "阿里云盘已授权",systemImage:"checkmark.circle.fill")
                .foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("断开并换账号") { reset() }.buttonStyle(ActionStyle())
        }
        ChoiceSegments("盘点空间",selection:$drive,showLabel:true,options:AliInventory.Drive.allCases.map { d in
            Choice(d,d.rawValue,enabled:connection.account.driveID(d)?.isEmpty == false)
        }).disabled(task != nil).onChange(of:drive) { _,_ in
            folder = ""; folders = nil; failure = ""
        }
        HStack {
            BackupInput("目录路径，如 照片/归档（留空为整个空间）",text:Binding(get:{ folder },set:{ folder = $0; folders = nil; failure = "" }))
                .disabled(task != nil)
            if task != nil {
                ProgressView().controlSize(.small)
                Button("取消读取") { cancel() }.buttonStyle(ActionStyle())
            } else {
                Button("浏览目录") { browse(connection,folder) }.buttonStyle(ActionStyle())
            }
        }
        if let folders {
            HStack {
                Button("上一级") { browse(connection,folder.split(separator:"/").dropLast().joined(separator:"/")) }
                    .disabled(folder.split(separator:"/").isEmpty)
                Text("/"+folder).lineLimit(1).truncationMode(.middle).help("/"+folder).textSelection(.enabled)
                Spacer()
                Text("\(folders.count) 个子目录").foregroundStyle(Color.muted)
            }
            KeptScrollView(gutter:.panel) {
                LazyVStack(alignment:.leading,spacing:7) {
                    ForEach(folders,id:\.self) { name in
                        Button {
                            browse(connection,folder.isEmpty ? name : folder+"/"+name)
                        } label:{
                            HStack {
                                Label(name,systemImage:"folder").lineLimit(1).truncationMode(.middle).help(name)
                                Spacer()
                                Image(systemName:"chevron.right").font(.caption)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(10)
            }.frame(height:112).background(Color.plane,in:RoundedRectangle(cornerRadius:8))
        }
        HStack {
            Text("仅列出所选目录及子目录中的素材。").font(.callout).foregroundStyle(Color.muted)
            Spacer()
            Button(adding ? "使用此目录" : "开始只读盘点") { inventory(connection) }.buttonStyle(ActionStyle(primary:true)).disabled(task != nil)
        }
    }

    private func save() {
        do {
            try m.saveAliAppID(cleanID)
            stored = cleanID
            failure = ""
        } catch { failure = error.localizedDescription }
    }
    private func cancel() {
        task?.cancel()
        task = nil
        qr = nil
        failure = ""
        status = ""
    }
    private func reset() {
        cancel()
        token = ""
        connection = nil
        folders = nil
    }
    private func login() {
        let id = cleanID
        let existing = manual ? token.trimmingCharacters(in:.whitespacesAndNewlines) : nil
        token = ""
        failure = ""
        status = existing == nil ? "正在申请二维码…" : "正在读取账号空间…"
        task = Task { @MainActor in
            do {
                let api = AliAPI()
                let credential:String
                if let existing { credential = existing }
                else {
                    credential = try await api.authorize(appID:id) { update in
                        try Task.checkCancellation()
                        switch update {
                        case .image(let data):
                            guard let image = NSImage(data:data), image.isValid else { throw CatalogError("无法显示二维码，请重试。") }
                            qr = image
                            status = "用阿里云盘 App 扫码"
                        case .scanned: status = "请在手机上确认授权"
                        case .confirmed: qr = nil; status = "正在读取账号空间…"
                        }
                    }
                }
                let result = try await api.connect(credential,previous:previous)
                try Task.checkCancellation()
                connection = result
            } catch {
                if Task.isCancelled { return }
                failure = error.localizedDescription
            }
            qr = nil
            task = nil
        }
    }
    private func browse(_ connection:AliInventory.Connection,_ input:String) {
        folders = nil
        failure = ""
        task = Task { @MainActor in
            do {
                let path = try AliInventory.normalized(input)
                let values = try await connection.folders(drive,path:path)
                try Task.checkCancellation()
                folder = path
                folders = values
            } catch {
                if Task.isCancelled { return }
                failure = error.localizedDescription
            }
            task = nil
        }
    }
    private func inventory(_ connection:AliInventory.Connection) {
        do {
            let path = try AliInventory.normalized(folder)
            let changed = previous.map { $0.drive != drive || $0.folder != path } ?? (source.inventory != nil || !source.copies.isEmpty)
            if !adding && (path.isEmpty || changed) {
                let target = path.isEmpty ? "整个\(drive.rawValue)" : "\(drive.rawValue) /\(path)"
                guard m.confirm("盘点\(target)？","将遍历所有子目录，成功后会替换此位置上次的盘点结果。若要分别保留多个目录，请为每个目录添加一个位置。","开始盘点") else { return }
            }
            start(.ali(connection,drive,path))
        } catch { failure = error.localizedDescription }
    }
}
