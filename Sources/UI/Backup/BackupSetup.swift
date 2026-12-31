import SwiftUI
import UniformTypeIdentifiers

extension StorageGroup {
    var rangeLabel:String {
        switch scope {
        case .all: return "全部原件"
        case .recent: return "近 \(years) 年"
        case .phone: return "手机图库"
        case .tagged: return tags.joined(separator:"、")
        case .optional: return "仅记录"
        }
    }
}

struct BackupSetup:View {
    enum Method:String,CaseIterable {
        case folder = "NAS 或共享目录", ali = "阿里云盘", baidu = "百度网盘", listing = "其他位置"
        var action:String {
            switch self {
            case .folder: return "选择文件夹"
            case .ali: return "扫码登录"
            case .baidu,.listing: return "选择 JSON 清单"
            }
        }
    }
    private enum Page { case locations, server, login, review }
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    @State private var page = Page.locations
    @State private var draft = StorageGroup(tier:.disaster,scope:.all,medium:.network)
    @State private var method = Method.folder
    @State private var file:URL?
    @State private var cloud:InventoryRequest?
    @State private var relative = false
    @State private var full = false
    @State private var name = ""
    @State private var deviceID:UUID?
    @State private var advanced = false
    @State private var failure = ""
    @State private var operation:Task<Void,Never>?
    @State private var selected:GroupID?
    private let options:[StorageGroup]
    private let libraryID:UUID
    private let choose:(Method)->URL?

    init(m:Model,joining:GroupID? = nil,choose:((Method)->URL?)? = nil) {
        self.m = m
        libraryID = m.cat.current.id
        options = m.cat.shareableBackups
        _selected = State(initialValue:joining)
        self.choose = choose ?? { BackupSetup.pick($0) }
    }

    private var shared:StorageGroup? { options.first { $0.id == selected } }
    private var sharing:Bool { selected != nil }
    private var heading:String {
        switch page {
        case .locations: return "接入已有备份"
        case .server: return "连接 NAS"
        case .login: return "连接阿里云盘"
        case .review: return "确认备份位置"
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:12) {
                if page != .locations {
                    Button { back() } label:{
                        Image(systemName:"chevron.left").font(.system(size:14,weight:.semibold))
                            .frame(width:30,height:30).background(Color.surface,in:Circle())
                    }.buttonStyle(.plain).accessibilityLabel("返回").help("返回选择位置")
                        .keyboardShortcut("[",modifiers:.command).disabled(operation != nil)
                }
                Text(heading).font(.system(size:21,weight:.semibold))
                Spacer()
            }.frame(height:32)
            switch page {
            case .locations: locations
            case .server:
                BackupServer(failure:$failure,simulated:m.demo) { select(.folder) }
            case .login:
                AliPanel(m:m,source:Source(name:"阿里云盘",groupID:draft.id,medium:.cloud),start:acceptCloud,adding:true)
            case .review:
                review.disabled(operation != nil)
            }
            if !failure.isEmpty {
                Label(failure,systemImage:"exclamationmark.circle").foregroundStyle(Color.warn)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
            footer
        }.font(KeptUI.body).foregroundStyle(Color.ink)
            .padding(24).frame(width:528).background(Color.shelf).tint(.accentInk)
            .interactiveDismissDisabled(operation != nil)
            .onDisappear { operation?.cancel() }
    }

    private var locations:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(m.demo ? "在册只核对已有文件。演示库不会连接设备或登录账号。" : "选择已有备份的位置。在册只核对文件，不会自动上传。")
                .foregroundStyle(Color.muted)
            VStack(spacing:0) {
                ForEach(Method.allCases,id:\.self) { item in
                    if item != .folder { Divider().padding(.leading,72) }
                    BackupDestination(item:item,demo:m.demo) { select(item) }
                }
            }.backupSurface()
        }
    }

    private var footer:some View {
        HStack(spacing:12) {
            if let operation {
                ProgressView().controlSize(.small)
                Text(m.progress).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted)
                Spacer()
                Button("取消检查") { operation.cancel() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
            } else {
                if page == .locations {
                    Button { failure = ""; page = .server } label:{
                        Label("连接新的 NAS",systemImage:"network")
                            .foregroundStyle(Color.accentInk).frame(height:34).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else if page == .review {
                    Button { advanced.toggle() } label:{
                        Label(advanced ? "收起设置" : "更多设置",systemImage:"slider.horizontal.3")
                            .foregroundStyle(Color.muted).frame(height:34).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                if page == .review {
                    Button(method == .folder && full ? "接入并完整校验" : "接入并核对") { save() }
                        .keyboardShortcut(.defaultAction).buttonStyle(ActionStyle(primary:true))
                }
            }
        }
    }

    private var pathLabel:String {
        if m.demo { return "模拟位置 · 使用示例素材" }
        if case .ali(let connection,let drive,let path) = cloud {
            return [connection.account.name ?? "阿里云盘",drive.rawValue,path].filter { !$0.isEmpty }.joined(separator:" / ")
        }
        return method == .folder ? file?.path ?? "" : file?.lastPathComponent ?? ""
    }

    private var review:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:14) {
                StorageIdentityIcon(method:method).frame(width:42,height:38)
                VStack(alignment:.leading,spacing:5) {
                    Text(method.rawValue).font(.headline)
                    Text(pathLabel).font(.callout).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(Color.muted).help(file?.path ?? pathLabel).textSelection(.enabled)
                }
                Spacer()
                if method != .ali {
                    Button("重新选择") { select(method) }.buttonStyle(.plain).foregroundStyle(Color.accentInk)
                }
            }
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:18) {
                    Text("位置名称").fixedSize()
                    Spacer(minLength:0)
                    BackupInput("输入名称",text:$name).frame(width:316).onChange(of:name) { _,_ in failure = "" }
                }.padding(.vertical,10)
                if !options.isEmpty {
                    Divider()
                    row("存放方式") {
                        ChoiceField("存放方式",selection:$selected,options:
                            [Choice(nil,"单独备份一份")] + options.map { group in
                                Choice(Optional(group.id),"与「"+m.cat.backupTitle(group.id)+"」合存")
                            }).frame(width:316)
                    }
                }
                if let shared {
                    Text("共同保存「"+shared.rangeLabel+"」，每项存一处即可。重复素材只计一次。")
                        .font(.callout).foregroundStyle(Color.muted).padding(.leading,132).padding(.bottom,12)
                        .fixedSize(horizontal:false,vertical:true)
                } else {
                    Divider()
                    row("备份范围") {
                        if draft.scope == .recent {
                            Stepper("近 \(draft.years) 年",value:$draft.years,in:1...100)
                        }
                        ChoiceSegments("备份范围",selection:$draft.scope,options:[
                            Choice(.all,"全部原件"),Choice(.recent,"最近几年")
                        ]).frame(width:draft.scope == .recent ? 196 : 316)
                    }
                }
                if method == .folder {
                    Divider()
                    row("检查方式") {
                        ChoiceSegments("检查方式",selection:$full,options:[
                            Choice(false,"只核对清单"),Choice(true,"完整校验")
                        ]).frame(width:316)
                    }
                }
                if advanced {
                    Divider()
                    if method == .listing || method == .baidu {
                        row("清单起点") {
                            ChoiceField("清单起点",selection:$relative,options:[
                                Choice(false,"备份根目录"),Choice(true,m.cat.current.name)
                            ]).frame(width:316)
                        }
                    }
                    advancedOptions
                }
            }.padding(.horizontal,16).backupSurface()
            if m.demo {
                Label("只核对演示库中的记录，不会读取或上传原件。",systemImage:"lock")
                    .font(.callout).foregroundStyle(Color.muted)
            } else {
                Label(method == .folder && full ? "逐个读取文件，可能唤醒硬盘或下载云端原件。" :
                  "只核对文件名和大小，清单匹配不代表内容相同。",
                  systemImage:method == .folder && full ? "exclamationmark.triangle" : "lock")
                .font(.callout).foregroundStyle(method == .folder && full ? Color.warn : Color.muted)
            }
        }
    }

    private func row<Content:View>(_ label:String,@ViewBuilder content:()->Content) -> some View {
        HStack(spacing:10) {
            Text(label).fixedSize()
            Spacer()
            content()
        }.frame(minHeight:50)
    }

    @ViewBuilder private var advancedOptions:some View {
        let devices = m.cat.devices.filter { $0.medium == draft.medium }
        if method == .folder || method == .listing {
            row("位置类型") {
                ChoiceSegments("位置类型",selection:$draft.medium,options:[
                    Choice(.network,"NAS"),Choice(.cloud,"网盘")
                ]).frame(width:316).onChange(of:draft.medium) { _,_ in deviceID = nil }
            }
        }
        if !devices.isEmpty {
            row("存储介质") {
                ChoiceField("存储介质",selection:$deviceID,options:
                    [Choice(nil,"暂不关联")] + devices.map { Choice(Optional($0.id),$0.name) })
                    .frame(width:316)
            }
        }
        if !sharing {
            Toggle("校验时包含已有的 XMP 文件",isOn:$draft.requireXMP).frame(minHeight:44)
        }
    }

    private func back() {
        page = .locations
        cloud = nil
        failure = ""
        advanced = false
        full = false
    }

    static func pick(_ method:Method) -> URL? {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = method == .folder
        picker.canChooseFiles = method != .folder
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        if method == .folder {
            picker.title = "选择备份文件夹"
            picker.prompt = "选择文件夹"
            picker.directoryURL = URL(fileURLWithPath:"/Volumes",isDirectory:true)
        } else {
            picker.allowedContentTypes = [.json]
            picker.prompt = "选择清单"
            picker.message = "选择备份端导出的完整 JSON 清单，每项应包含相对路径 Path 和大小 Size。"
        }
        guard picker.runModal() == .OK else { return nil }
        return picker.url?.resolvingSymlinksInPath()
    }

    private func select(_ item:Method) {
        failure = ""
        if m.demo {
            prepare(item,title:"模拟"+(item == .folder ? " NAS" : item.rawValue))
            return
        }
        if item == .ali { page = .login; return }
        guard let url = choose(item) else { return }
        if item == .folder {
            guard !PreviewMounts().allows(url.path) else {
                failure = "请选择访达中已连接的 NAS 或网盘文件夹。"
                return
            }
            do { try m.validateDirectory(Source(name:"备份",groupID:draft.id,path:url.path)) }
            catch { failure = error.localizedDescription; return }
        }
        let base = item == .baidu ? item.rawValue : item == .folder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        prepare(item,title:base)
        file = url
    }

    private func acceptCloud(_ request:InventoryRequest) {
        guard case .ali(let connection,_,_) = request else { return }
        if let existing = m.cat.sources.first(where:{ $0.inventory?.aliScope?.account == connection.account.fingerprint }) {
            failure = "这个账号已关联「"+existing.name+"」，请直接检查已有备份。"
            return
        }
        prepare(.ali,title:"阿里云盘")
        cloud = request
    }

    private func prepare(_ item:Method,title:String) {
        if page != .review || method != item {
            draft.medium = item == .baidu || item == .ali ? .cloud : .network
            relative = false
            deviceID = nil
        }
        method = item
        file = nil
        name = m.cat.suggestedBackupName(title)
        failure = ""
        page = .review
    }

    private func save() {
        guard operation == nil else { return }
        let label = name.trimmingCharacters(in:.whitespacesAndNewlines)
        var group = shared ?? draft
        if !sharing {
            group.name = label
            var n = 2
            while m.cat.groups.contains(where:{ $0.name.lowercased() == group.name.lowercased() }) {
                group.name = label+" \(n)"
                n += 1
            }
        }
        var source = Source(name:label,groupID:group.id,path:method == .folder ? file?.path ?? "" : "",
                            connected:false,medium:draft.medium,deviceID:deviceID)
        let request:InventoryRequest?
        switch method {
        case _ where m.demo:
            request = nil
        case .folder:
            if full && draft.medium == .cloud && !m.confirm("完整读取云端原件？","可能下载所选目录的全部文件。","完整校验") { return }
            request = full ? nil : .folder
        case .ali:
            guard let cloud else { return }
            request = cloud
        case .baidu,.listing:
            guard let file else { return }
            source.listingOnly = true
            request = .json(file,relativeToLibrary:relative)
        }
        failure = ""
        operation = Task { @MainActor in
            defer { operation = nil }
            do {
                let check:SampleCheck = method == .folder && full ? .contents : .listing(relative:relative)
                try await m.addBackup(source,group:group,joining:sharing,library:libraryID,request:request,
                                      sampleCheck:m.demo ? check : nil)
                dismiss()
            } catch is CancellationError {
                failure = "已取消检查，未添加备份。"
            } catch is DecodingError {
                failure = "无法读取这份清单，请选择包含 Path 和 Size 的 JSON 文件。"
            } catch { failure = error.localizedDescription }
        }
    }
}

private extension View {
    func backupSurface() -> some View {
        background(Color.plane.opacity(0.72),in:RoundedRectangle(cornerRadius:14))
            .clipShape(RoundedRectangle(cornerRadius:14))
            .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.edge).allowsHitTesting(false) }
    }
}

private struct BackupDestination:View {
    let item:BackupSetup.Method
    let demo:Bool
    let action:() -> Void
    @State private var hover = false
    var body:some View {
        Button(action:action) {
            HStack(spacing:14) {
                StorageIdentityIcon(method:item).frame(width:42,height:38)
                Text(item.rawValue).font(.system(size:14,weight:.medium))
                Spacer()
                Text(demo ? "模拟添加" : item.action).foregroundStyle(hover ? Color.accentInk : Color.muted)
                Image(systemName:"chevron.right").font(.system(size:11,weight:.semibold)).foregroundStyle(Color.muted)
            }.padding(.horizontal,18).frame(height:62).background(hover ? Color.surface : .clear).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct BackupFolderPicker:View {
    @Binding var path:String
    @Binding var failure:String
    var cloud:Bool
    var locked = false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:5) {
                    Text("备份文件夹").fontWeight(.medium)
                    Text(path.isEmpty ? (cloud ? "选择已挂载的网盘目录" : "在访达中选择已连接的 NAS 目录") : path)
                        .font(.callout).foregroundStyle(Color.muted)
                        .lineLimit(2).truncationMode(.middle).help(path)
                }
                Spacer()
                Button(path.isEmpty ? "选择文件夹" : "更改") { choose() }
                    .buttonStyle(ActionStyle(primary:path.isEmpty)).disabled(locked)
            }
            if !cloud && !locked && path.isEmpty {
                NASConnection(failure:$failure)
            }
        }.padding(13)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:10))
    }
    private func choose() {
        let picker = NSOpenPanel()
        picker.title = "选择备份文件夹"
        picker.prompt = "选择文件夹"
        picker.directoryURL = URL(fileURLWithPath:"/Volumes",isDirectory:true)
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = false
        guard picker.runModal() == .OK, let url = picker.url?.resolvingSymlinksInPath() else { return }
        guard !PreviewMounts().allows(url.path) else {
            failure = "这是本机或移动硬盘上的目录。请选择已连接的 NAS 或云盘文件夹。"
            return
        }
        failure = ""
        path = url.path
    }
}

struct BackupInput:View {
    let placeholder:String
    @Binding var text:String
    var secure = false
    var autofocus = false
    @FocusState private var focused:Bool
    init(_ placeholder:String,text:Binding<String>,secure:Bool = false,autofocus:Bool = false) {
        self.placeholder = placeholder
        self._text = text
        self.secure = secure
        self.autofocus = autofocus
    }
    var body:some View {
        HStack(spacing:8) {
            Group {
                if secure { SecureField(placeholder,text:$text) }
                else { TextField(placeholder,text:$text) }
            }.textFieldStyle(.plain).focused($focused).foregroundStyle(Color.ink).accessibilityLabel(placeholder)
            if !text.isEmpty && focused {
                Button { text = ""; focused = true } label:{
                    Image(systemName:"xmark.circle.fill").foregroundStyle(Color.muted)
                }.buttonStyle(.plain).accessibilityLabel("清空"+placeholder)
            }
        }.padding(.horizontal,11).frame(height:KeptUI.controlHeight)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius))
            .overlay { RoundedRectangle(cornerRadius:KeptUI.controlRadius).strokeBorder(focused ? Color.accentInk : Color.edge,lineWidth:focused ? 1.5 : 1).allowsHitTesting(false) }
            .task { if autofocus { await Task.yield(); focused = true } }
    }
}

struct BackupServer:View {
    @Binding var failure:String
    var simulated = false
    var chooseFolder:(()->Void)?
    @State private var server = ""
    @State private var opened = false
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            if opened {
                Text(simulated ? "已模拟连接，请选择备份文件夹。" : "在访达中登录后，选择 NAS 上的备份文件夹。").foregroundStyle(Color.muted)
                HStack {
                    Button("更改地址") { opened = false; failure = "" }.buttonStyle(.plain).foregroundStyle(Color.accentInk)
                    Spacer()
                    if let chooseFolder {
                        Button("选择文件夹",action:chooseFolder).buttonStyle(ActionStyle(primary:true))
                            .keyboardShortcut(.defaultAction)
                    }
                }
            } else {
                Text("服务器地址").fontWeight(.medium)
                BackupInput("例如 smb://192.168.1.10/Photos",text:$server,autofocus:true)
                    .onSubmit { connect() }.onChange(of:server) { _,_ in failure = "" }
                HStack {
                    Text(simulated ? "使用 nas.local 体验连接，不会访问网络。" : "可直接输入 IP 或主机名，账号和密码在访达中填写。")
                        .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Button(simulated ? "模拟连接" : "在访达中连接") { connect() }.buttonStyle(ActionStyle(primary:true))
                }
            }
        }.padding(16).backupSurface()
    }
    private func connect() {
        guard let url = Self.address(simulated && server.isEmpty ? "nas.local" : server) else {
            failure = "请输入 NAS 主机名、IP 或 SMB 地址，不要包含账号和密码。"
            return
        }
        guard simulated || NSWorkspace.shared.open(url) else { failure = "访达未能打开此地址，请检查后重试。"; return }
        opened = true
        failure = ""
    }
    static func address(_ input:String) -> URL? {
        let address = input.trimmingCharacters(in:.whitespacesAndNewlines)
        let uri = address.contains("://") ? address : "smb://"+address
        guard let url = URL(string:uri),url.scheme?.lowercased() == "smb", let host = url.host,!host.isEmpty,
              url.user == nil,url.password == nil,url.query == nil,url.fragment == nil,
              host.rangeOfCharacter(from:.whitespacesAndNewlines) == nil else { return nil }
        return url
    }
}

struct NASConnection:View {
    @Binding var failure:String
    var body:some View {
        DisclosureGroup("连接新的 NAS") { BackupServer(failure:$failure).padding(.top,8) }
    }
}

struct BackupScopeRows:View {
    @Binding var group:StorageGroup
    var files = false
    var layer = false
    var savedScope:Scope?
    private var scopes:[Scope] {
        if files { return [.all,.optional] }
        var choices:[Scope] = [.all,.recent]
        if !layer || savedScope == .optional { choices.append(.optional) }
        // Only an existing rule can keep a retired scope. Allow reverting before Save.
        if let savedScope, savedScope == .tagged || savedScope == .phone { choices.append(savedScope) }
        return choices
    }
    var body:some View {
        GridRow {
            Text("备份范围")
            let options = scopes.map { scope in
                let title = scope == .tagged ? "沿用原规则" : scope == .optional ? "仅记录" :
                    scope == .all ? (files ? "所有文件" : "全部原件") : scope == .recent ? "最近几年" : scope.rawValue
                return Choice(scope,title)
            }
            if options.count == 2 {
                ChoiceSegments("备份范围",selection:$group.scope,options:options)
            } else {
                ChoiceField("备份范围",selection:$group.scope,options:options)
            }
        }
        if group.scope == .recent {
            GridRow { Text("年份范围"); Stepper("近 \(group.years) 个自然年",value:$group.years,in:1...100) }
        }
    }
}

struct BackupRuleOptions:View {
    @Binding var group:StorageGroup
    var body:some View {
        ChoiceSegments("用途",selection:$group.tier,showLabel:true,options:Tier.allCases.map { Choice($0,$0.rawValue) })
        Toggle("校验时包含已有的 XMP 文件",isOn:$group.requireXMP)
    }
}
