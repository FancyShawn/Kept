import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor final class Updates:NSObject,ObservableObject {
    static let shared = Updates()
    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck:Date?
    @Published private(set) var automatic = false
    @Published private(set) var downloads = false
    @Published private(set) var beta = false
    @Published private(set) var status = "本地构建未配置签名更新源。请获取新源码并重新构建应用。"
    private weak var model:Model?
    #if canImport(Sparkle)
    private var controller:SPUStandardUpdaterController?
    private var observations = [NSKeyValueObservation]()
    #endif

    func start(_ model:Model) {
        self.model = model
        #if canImport(Sparkle)
        guard controller == nil else { return }
        beta = model.defaults.bool(forKey:"includeBeta")
        let driver = SPUStandardUpdaterController(startingUpdater:false,updaterDelegate:self,userDriverDelegate:nil)
        let updater = driver.updater
        do { try updater.start() }
        catch { status = "更新服务无法启动。"+error.localizedDescription; return }
        controller = driver
        status = ""
        observations = [
            updater.observe(\.automaticallyChecksForUpdates,options:[.initial,.new]) { [weak self] item,_ in
                Task { @MainActor in self?.automatic = item.automaticallyChecksForUpdates }
            },
            updater.observe(\.automaticallyDownloadsUpdates,options:[.initial,.new]) { [weak self] item,_ in
                Task { @MainActor in self?.downloads = item.automaticallyDownloadsUpdates }
            },
            updater.observe(\.canCheckForUpdates,options:[.initial,.new]) { [weak self] item,_ in
                Task { @MainActor in self?.canCheck = item.canCheckForUpdates }
            },
            updater.observe(\.lastUpdateCheckDate,options:[.initial,.new]) { [weak self] item,_ in
                Task { @MainActor in self?.lastCheck = item.lastUpdateCheckDate }
            }
        ]
        #endif
    }
    func check() {
        #if canImport(Sparkle)
        guard canCheck, model?.updateBlocked == false else { return }
        controller?.updater.checkForUpdates()
        #endif
    }
    func setChecks(_ value:Bool) {
        #if canImport(Sparkle)
        guard let updater = controller?.updater else { return }
        if !value { setDownloads(false) }
        updater.automaticallyChecksForUpdates = value
        automatic = updater.automaticallyChecksForUpdates
        #endif
    }
    func setDownloads(_ value:Bool) {
        #if canImport(Sparkle)
        guard let updater = controller?.updater else { return }
        updater.automaticallyDownloadsUpdates = value
        downloads = updater.automaticallyDownloadsUpdates
        #endif
    }
    func setBeta(_ value:Bool) {
        #if canImport(Sparkle)
        beta = value
        model?.defaults.set(value,forKey:"includeBeta")
        controller?.updater.resetUpdateCycleAfterShortDelay()
        #endif
    }
}

#if canImport(Sparkle)
extension Updates:SPUUpdaterDelegate {
    func allowedChannels(for updater:SPUUpdater) -> Set<String> { beta ? ["beta"] : [] }

    func updater(_ updater:SPUUpdater,shouldPostponeRelaunchForUpdate item:SUAppcastItem,
                 untilInvokingBlock installHandler:@escaping ()->Void) -> Bool {
        guard model?.updateBlocked == true else { return false }
        model?.note("当前任务结束后，在册会重启并完成更新")
        Task { @MainActor in
            while model?.updateBlocked == true { try? await Task.sleep(for:.seconds(1)) }
            installHandler()
        }
        return true
    }
}
#endif

struct UpdatePanel:View {
    @ObservedObject var m:Model
    @ObservedObject private var updates = Updates.shared
    var body:some View {
        Text("软件更新").font(KeptUI.title).frame(height:34)
        HStack(spacing:18) {
            if let mark = GuideArtwork.mark {
                Image(nsImage:mark).resizable().scaledToFit().frame(width:68,height:68).accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:6) {
                Text("在册 · Kept").font(KeptUI.section)
                Text("当前版本  "+AppVersion.current.label).monospacedDigit().textSelection(.enabled)
                Button("查看更新日志") { m.settingsPage = .changes }.foregroundStyle(Color.accentInk)
            }
            Spacer()
            Button("检查更新…") { updates.check() }.buttonStyle(ActionStyle(primary:true))
                .disabled(!updates.canCheck || m.updateBlocked)
        }.padding(20).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
        if !updates.status.isEmpty {
            Label(updates.status,systemImage:"info.circle").foregroundStyle(Color.muted)
        } else if m.updateBlocked {
            Label("请先完成当前任务并关闭操作窗口。",systemImage:"clock")
        } else {
            Text("上次检查  "+(updates.lastCheck?.formatted(date:.abbreviated,time:.shortened) ?? "尚未检查"))
                .foregroundStyle(Color.muted)
        }
        VStack(alignment:.leading,spacing:16) {
            Toggle("自动检查更新",isOn:Binding(get:{ updates.automatic },set:updates.setChecks))
            Toggle("自动下载更新，退出时安装",isOn:Binding(get:{ updates.downloads },set:updates.setDownloads))
                .disabled(!updates.automatic)
            Toggle("接收测试版本",isOn:Binding(get:{ updates.beta },set:updates.setBeta))
        }.toggleStyle(.checkbox).disabled(!updates.status.isEmpty)
        Text("更新设置适用于整台 Mac 上的当前用户。测试版可能不稳定，关闭后将在有更新的正式版时切回。")
            .font(KeptUI.caption).foregroundStyle(Color.muted)
    }
}
