import SwiftUI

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

extension Catalog {
    // One row represents one independently checked copy. Its locations share a
    // scope, irrespective of which service was connected first.
    var visibleBackups:[StorageGroup] {
        let indexed = Dictionary(grouping:sources,by:\.groupID)
        return groups.filter { group in
            guard let locations = indexed[group.id] else { return false }
            return locations.allSatisfy { $0.remote && !$0.isManagedOriginals && !$0.isApplePhotos }
        }
    }
    var shareableBackups:[StorageGroup] {
        visibleBackups.filter { backupLayer($0) != nil && $0.scope != .optional }
    }
    func storageTitle(_ group:StorageGroup) -> String {
        guard photoLibrary, !demo else { return group.name }
        if group.id == hotGroup?.id { return "原件" }
        if visibleBackups.contains(where:{ $0.id == group.id }) { return backupTitle(group.id) }
        return group.name
    }
    func backupTitle(_ id:GroupID) -> String {
        sources.filter { $0.groupID == id }.map(\.name).joined(separator:" + ")
    }
}

struct BackupSetup:View {
    enum Method:String,CaseIterable {
        case folder = "NAS / 共享目录", ali = "阿里云盘", baidu = "百度网盘", listing = "其他清单"
    }
    @ObservedObject var m:Model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = StorageGroup(tier:.disaster,scope:.all,medium:.network)
    @State private var method = Method.folder
    @State private var folder = ""
    @State private var name = ""
    @State private var deviceID:UUID?
    @State private var advanced = false
    @State private var failure = ""
    @State private var inventory:Source?
    private var sharing:Bool { selected != nil }
    @State private var selected:GroupID?
    private let options:[StorageGroup]
    private let libraryID:UUID

    init(m:Model,joining:GroupID? = nil) {
        self.m = m
        libraryID = m.cat.current.id
        let existing = m.cat.shareableBackups
        options = existing
        _selected = State(initialValue:joining)
    }

    private var shared:StorageGroup? {
        sharing ? options.first { $0.id == selected } : nil
    }
    private var canSave:Bool {
        (method != .folder || !folder.isEmpty) && (!sharing || shared != nil)
    }
    private var locationName:String {
        switch method {
        case .folder: return folder.isEmpty ? "使用文件夹名称" : (folder as NSString).lastPathComponent
        case .ali,.baidu: return method.rawValue
        case .listing: return "备份清单"
        }
    }

    var body:some View {
        if let inventory {
            InventoryEditor(m:m,source:inventory,direct:method == .ali)
        } else {
            VStack(alignment:.leading,spacing:18) {
                HStack(alignment:.firstTextBaseline) {
                    Text("添加备份").font(.system(size:21,weight:.semibold))
                    Spacer()
                    Label("只检查已有文件，不会自动上传",systemImage:"lock")
                        .font(.system(size:12)).foregroundStyle(Color.muted)
                }
                HStack(spacing:10) {
                    ForEach(Method.allCases,id:\.self) { item in
                        BackupDestination(item:item,selected:item == method) {
                            guard method != item else { return }
                            method = item
                            failure = ""
                            deviceID = nil
                            name = ""
                            draft.medium = item == .ali || item == .baidu ? .cloud : .network
                        }
                    }
                }.accessibilityElement(children:.contain).accessibilityLabel("备份位置")
                VStack(alignment:.leading,spacing:0) {
                    connection.padding(.vertical,14)
                    if !options.isEmpty {
                        Divider()
                        destination
                    }
                    Divider()
                    scope
                    if advanced {
                        Divider()
                        advancedOptions
                    }
                }.padding(.horizontal,16)
                    .background(Color.plane.opacity(0.72),in:RoundedRectangle(cornerRadius:14))
                    .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(Color.edge).allowsHitTesting(false) }
                if !failure.isEmpty {
                    Label(failure,systemImage:"exclamationmark.circle").foregroundStyle(Color.warn)
                        .fixedSize(horizontal:false,vertical:true)
                }
                HStack(spacing:10) {
                    Button { advanced.toggle() } label:{
                        HStack(spacing:6) {
                            Image(systemName:advanced ? "chevron.up" : "chevron.down").font(.caption.bold())
                            Text(advanced ? "收起设置" : "更多设置")
                        }.foregroundStyle(Color.muted).frame(height:34).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("自定义位置名称、介质和校验选项")
                    Spacer()
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                    Button("保存并继续") { save() }.buttonStyle(ActionStyle(primary:canSave))
                        .disabled(!canSave).opacity(canSave ? 1 : 0.55)
                }
            }.font(.system(size:13)).foregroundStyle(Color.ink)
                .padding(24).frame(width:544).background(Color.shelf).tint(.accentInk)
        }
    }

    @ViewBuilder private var connection:some View {
        if method == .folder {
            BackupFolderPicker(path:$folder,failure:$failure,cloud:draft.medium == .cloud,compact:true)
        } else {
            VStack(alignment:.leading,spacing:5) {
                Text(method == .ali ? "扫码连接" : "导入文件清单").fontWeight(.medium)
                Text(method == .ali ? "保存后填写开放平台 App ID，扫码登录并选择目录。" :
                     method == .baidu ? "保存后选择百度网盘的 JSON 清单，无需登录网盘。" :
                     "保存后选择从备份位置导出的 JSON 清单。")
                    .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            }
        }
    }

    private var destination:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("存放方式").fixedSize()
                Spacer(minLength:24)
                Menu {
                    Button { selected = nil } label:{
                        Label("单独备份一份",systemImage:sharing ? "square" : "checkmark")
                    }
                    Divider()
                    ForEach(options) { group in
                        Button { selected = group.id } label:{
                            Label("与「"+m.cat.backupTitle(group.id)+"」合存",systemImage:selected == group.id ? "checkmark" : "square.stack")
                        }
                    }
                } label:{
                    choice(shared.map { "与「"+shortName(m.cat.backupTitle($0.id))+"」合存" } ?? "单独备份一份")
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("存放方式")
            }.frame(minHeight:46)
            if sharing {
                Text("合存算一份备份，每项存一处即可。")
                    .font(.callout).foregroundStyle(Color.muted).padding(.bottom,12)
            }
        }
    }

    private func shortName(_ name:String) -> String {
        name.count > 20 ? String(name.prefix(12))+"…"+String(name.suffix(6)) : name
    }

    private func choice(_ title:String) -> some View {
        HStack(spacing:7) {
            Text(title).lineLimit(1).truncationMode(.middle).help(title)
            Image(systemName:"chevron.up.chevron.down").font(.system(size:10,weight:.medium)).foregroundStyle(Color.muted)
        }.foregroundStyle(Color.ink).frame(height:34).contentShape(Rectangle())
    }

    private var scope:some View {
        HStack(spacing:10) {
            Text("备份范围").fixedSize()
            Spacer(minLength:12)
            if let shared {
                Text(shared.rangeLabel).lineLimit(1).foregroundStyle(Color.muted).help("沿用已有备份的范围")
            } else {
                if draft.scope == .recent {
                    Stepper("年份范围",value:$draft.years,in:1...100).labelsHidden()
                }
                Menu {
                    Picker("备份范围",selection:$draft.scope) {
                        Text("全部原件").tag(Scope.all)
                        Text("最近几年").tag(Scope.recent)
                        Text("手机图库").tag(Scope.phone)
                    }.pickerStyle(.inline)
                } label:{ choice(draft.rangeLabel) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("备份范围").accessibilityValue(draft.rangeLabel)
            }
        }.frame(minHeight:46)
    }

    private var advancedOptions:some View {
        let devices = m.cat.devices.filter { $0.medium == draft.medium }
        return Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:12) {
            GridRow {
                Text("位置名称")
                TextField("位置名称",text:$name,prompt:Text(locationName)).labelsHidden().textFieldStyle(.roundedBorder)
            }
            if method == .folder || method == .listing {
                GridRow {
                    Text("位置类型")
                    Picker("位置类型",selection:$draft.medium) {
                        Text("NAS").tag(Medium.network)
                        Text("网盘").tag(Medium.cloud)
                        Text("手机自动备份目录").tag(Medium.phone)
                    }.labelsHidden().onChange(of:draft.medium) { _,_ in deviceID = nil }
                }
            }
            if !devices.isEmpty && draft.medium != .phone {
                GridRow {
                    Text("存储介质")
                    Picker("存储介质",selection:$deviceID) {
                        Text("暂不关联").tag(nil as UUID?)
                        ForEach(devices) { device in Text(device.name).tag(Optional(device.id)) }
                    }.labelsHidden()
                }
            }
            if !sharing {
                Toggle("校验时包含已有的 XMP 文件",isOn:$draft.requireXMP)
            }
        }.padding(.vertical,14)
    }

    private func save() {
        do {
            var value = m.cat
            guard canSave, !m.busy, !m.importWorking, !m.demo, value.photoLibrary, value.current.id == libraryID else {
                throw CatalogError("当前图库已变化，请返回存储管理核对。")
            }
            let path = method == .folder ? folder : ""
            let entered = name.trimmingCharacters(in:.whitespacesAndNewlines)
            let label = entered.isEmpty ? locationName : entered
            var group = draft
            if sharing {
                guard let shared, value.shareableBackups.contains(shared) else {
                    throw CatalogError("原有备份已变化，请重新选择。")
                }
                group = shared
            } else {
                group.name = label
                var suffix = 2
                while value.groups.contains(where:{ $0.name.lowercased() == group.name.lowercased() }) {
                    group.name = label+" \(suffix)"
                    suffix += 1
                }
                value.groups.append(group)
            }
            var source = Source(name:label,groupID:group.id,path:path,
                                connected:false,medium:draft.medium,deviceID:deviceID)
            if method == .baidu || method == .listing { source.listingOnly = true }
            if method == .folder {
                guard !path.isEmpty, !PreviewMounts().allows(path) else {
                    throw CatalogError("请选择访达中已连接的共享文件夹。")
                }
                try m.validateDirectory(source)
            }
            value.sources.append(source)
            try m.commit(value)
            inventory = source
        } catch { failure = error.localizedDescription }
    }
}

private struct BackupDestination:View {
    let item:BackupSetup.Method
    let selected:Bool
    let action:() -> Void
    @State private var hovering = false

    var body:some View {
        Button(action:action) {
            VStack(spacing:8) {
                artwork.frame(height:34).shadow(color:.black.opacity(0.12),radius:2,y:2).accessibilityHidden(true)
                Text(item.rawValue).font(.system(size:13,weight:selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.accentInk : Color.ink)
            }.frame(maxWidth:.infinity).frame(height:88).contentShape(Rectangle())
                .background(selected ? Color.accentInk.opacity(0.08) : hovering ? Color.surface : Color.plane.opacity(0.6),
                            in:RoundedRectangle(cornerRadius:14))
                .overlay {
                    RoundedRectangle(cornerRadius:14).strokeBorder(selected ? Color.accentInk : Color.edge,lineWidth:selected ? 1.5 : 1)
                }
                .overlay(alignment:.topTrailing) {
                    if selected {
                        Image(systemName:"checkmark.circle.fill").font(.system(size:13))
                            .foregroundStyle(Color.onAccent,Color.accentInk).padding(8).accessibilityHidden(true)
                    }
                }
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var artwork:some View {
        switch item {
        case .folder:
            HStack(spacing:2) {
                ForEach(0..<3,id:\.self) { _ in
                    RoundedRectangle(cornerRadius:1.8)
                        .fill(LinearGradient(colors:[Color(white:0.36),Color(white:0.17)],startPoint:.top,endPoint:.bottom))
                        .frame(width:7,height:21)
                        .overlay(alignment:.bottom) { Circle().fill(Color.mint).frame(width:2,height:2).padding(.bottom,3) }
                }
            }.padding(4)
                .background(LinearGradient(colors:[Color(white:0.98),Color(white:0.65)],startPoint:.topLeading,endPoint:.bottomTrailing),
                            in:RoundedRectangle(cornerRadius:5))
                .overlay { RoundedRectangle(cornerRadius:5).strokeBorder(.white.opacity(0.38),lineWidth:0.8) }
        case .ali,.baidu:
            let colors:[Color] = item == .ali ? [.cyan,.blue,.purple] : [Color(red:0.49,green:0.83,blue:1),.blue]
            Image(systemName:"cloud.fill").font(.system(size:31,weight:.medium))
                .foregroundStyle(LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay {
                    Image(systemName:item == .ali ? "bolt.fill" : "infinity")
                        .font(.system(size:13,weight:.bold)).foregroundStyle(.white).offset(y:2)
                }
        case .listing:
            Image(systemName:"doc.text.fill").font(.system(size:30))
                .foregroundStyle(LinearGradient(colors:[Color.diskGold,Color.orange],startPoint:.top,endPoint:.bottom))
                .shadow(color:.black.opacity(0.14),radius:1)
        }
    }
}

struct BackupFolderPicker:View {
    @Binding var path:String
    @Binding var failure:String
    var cloud:Bool
    var locked = false
    var compact = false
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
        }.padding(compact ? 0 : 13)
            .background(compact ? Color.clear : Color.surface,in:RoundedRectangle(cornerRadius:10))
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

struct NASConnection:View {
    @Binding var failure:String
    @State private var connecting = false
    @State private var server = ""
    @State private var opened = false
    var body:some View {
        DisclosureGroup("连接 NAS",isExpanded:$connecting) {
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    TextField("smb://服务器地址/共享名",text:$server)
                    Button("在访达中连接") { connect() }.disabled(server.isEmpty)
                }
                Text(opened ? "连接成功后，回到这里点「选择文件夹」。" : "在访达中登录，连接成功后再选择文件夹。")
                    .font(.callout).foregroundStyle(Color.muted)
            }.padding(.top,8)
        }.font(.callout).foregroundStyle(Color.accentInk)
    }
    private func connect() {
        let address = server.trimmingCharacters(in:.whitespacesAndNewlines)
        let uri = address.hasPrefix("smb://") ? address : "smb://"+address
        guard let url = URL(string:uri), url.scheme == "smb", url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              NSWorkspace.shared.open(url) else {
            failure = "请输入 SMB 地址，账号和密码请在访达中填写。"
            return
        }
        failure = ""
        opened = true
    }
}

struct BackupScopeRows:View {
    @Binding var group:StorageGroup
    var files = false
    var layer = false
    var allowTagged = false
    private var scopes:[Scope] {
        if files { return [.all,.optional] }
        let choices:[Scope] = layer && group.scope != .optional ? [.all,.recent,.phone] : [.all,.recent,.phone,.optional]
        return allowTagged || group.scope == .tagged ? choices + [.tagged] : choices
    }
    var body:some View {
        GridRow {
            Text("备份范围")
            Picker("备份范围",selection:$group.scope) {
                ForEach(scopes,id:\.self) { scope in
                    Text(scope == .tagged ? "沿用原规则" : scope == .optional ? "仅记录" : scope == .all ? (files ? "所有文件" : "全部原件") : scope == .recent ? "最近几年" : scope.rawValue).tag(scope)
                }
            }.labelsHidden()
        }
        if group.scope == .recent {
            GridRow { Text("年份范围"); Stepper("近 \(group.years) 个自然年",value:$group.years,in:1...100) }
        }
    }
}

struct BackupRuleOptions:View {
    @Binding var group:StorageGroup
    var body:some View {
        Picker("用途",selection:$group.tier) {
            ForEach(Tier.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        Toggle("校验时包含已有的 XMP 文件",isOn:$group.requireXMP)
    }
}
