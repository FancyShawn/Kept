import AppKit
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    var window:NSWindow!
    var model:Model!
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let app = NSApplication.shared
        KeptAppearance.saved(in:.standard).apply(to:app)
        let preview = CommandLine.arguments.contains("--sample-preview")
        do {
            let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            let root = preview ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : Storage.applicationRoot(in:support)
            let storage = try Storage(root:root)
            let demoChosen = (UserDefaults.standard.object(forKey:"personal") as? Bool) == false
            let cleanupDemo = CommandLine.arguments.contains("--cleanup-demo")
            let galleryDemo = CommandLine.arguments.contains("--gallery-demo")
            let reviewDemo = CommandLine.arguments.contains("--photo-review-demo")
            let videoDemo = CommandLine.arguments.contains("--video-demo")
            let demoOverride = cleanupDemo || galleryDemo || reviewDemo || videoDemo
            model = try Model(storage,sample:preview || demoOverride || demoChosen,rememberSelection:!demoOverride)
            if !preview && !demoOverride {
                model.startExperience()
                Updates.shared.start(model)
            }
            if galleryDemo { model.foldSimilar = true }
            if videoDemo { model.go(.all); model.kind = .video; model.grid = true }
            if reviewDemo { model.go(.smart); model.smartPage = .discover }
            if cleanupDemo {
                model.go(.smart)
                model.smartPage = .cleanup
            }
            if CommandLine.arguments.contains("--import-center") { model.importing = true }
            if CommandLine.arguments.contains("--storage") { model.managing = true }
            if preview && CommandLine.arguments.contains("--expanded") {
                model.expandedGroups.insert(model.cat.firstGroup.id)
            }
        } catch {
            NSAlert(error:error).runModal()
            app.terminate(nil)
            return
        }
        let main = NSMenu()
        let menu = NSMenu()
        menu.addItem(withTitle:"关于在册 · Kept",action:#selector(showAbout),keyEquivalent:"").target = self
        menu.addItem(withTitle:"检查更新…",action:#selector(checkUpdates),keyEquivalent:"").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle:"设置…",action:#selector(showSettings),keyEquivalent:",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle:"隐藏在册",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        menu.addItem(withTitle:"退出在册",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = NSMenu(title:"编辑")
        for (name,selector,key) in [("剪切","cut:","x"),("拷贝","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(selector),keyEquivalent:key)
        }
        let windows = NSMenu(title:"窗口")
        windows.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windows.addItem(withTitle:"关闭",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let help = NSMenu(title:"帮助")
        help.addItem(withTitle:"帮助中心",action:#selector(showManual),keyEquivalent:"?").target = self
        help.addItem(withTitle:"重新查看使用引导",action:#selector(showGuide),keyEquivalent:"").target = self
        help.addItem(withTitle:"更新日志",action:#selector(showChanges),keyEquivalent:"").target = self
        for submenu in [menu,edit,windows,help] {
            let entry = NSMenuItem()
            main.addItem(entry)
            entry.submenu = submenu
        }
        app.mainMenu = main
        app.helpMenu = help
        let frame = NSScreen.main?.visibleFrame.size ?? NSSize(width:1320,height:860)
        let size = preview ? NSSize(width:1290,height:825) : NSSize(width:min(1340,frame.width-50),height:min(876,frame.height-36))
        window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.minSize = NSSize(width:1050,height:660)
        window.title = "在册 · Kept"
        window.delegate = self
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        let host = NSHostingView(rootView:RootView(m:model))
        host.sizingOptions = []
        window.contentView = host
        window.center()
        if !preview { window.setFrameAutosaveName("KeptMain") }
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps:true)
        if preview {
            DispatchQueue.main.asyncAfter(deadline:.now()+1.1) {
                let view = self.window.attachedSheet?.contentView ?? host
                if let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                    view.cacheDisplay(in:view.bounds,to:rep)
                    try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:CommandLine.arguments.last!))
                }
                // The isolated snapshot process can have a modal sheet open.
                exit(EXIT_SUCCESS)
            }
        }
    }
    @objc private func showAbout() {
        NSApplication.shared.orderFrontStandardAboutPanel(options:[.applicationName:"在册 · Kept"])
    }
    private var canShowSettings:Bool {
        guard let window, let model else { return false }
        return window.attachedSheet == nil && model.panel == nil && model.settingsPage == nil && !model.importing &&
            !model.importWorking && !model.busy
    }
    func validateMenuItem(_ menuItem:NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(showGuide): return canShowSettings && model.cat.isMainLibrary && !model.updateBlocked
        case #selector(showSettings),#selector(showManual),#selector(showChanges): return canShowSettings
        case #selector(checkUpdates): return canShowSettings && !model.updateBlocked
        default: return true
        }
    }
    @objc private func showGuide() { model.replayGuide() }
    @objc private func showManual() { model.settingsPage = .help }
    @objc private func showChanges() { model.settingsPage = .changes }
    @objc private func checkUpdates() {
        if Updates.shared.canCheck { Updates.shared.check() }
        else { model.settingsPage = .updates }
    }
    @objc private func showSettings() {
        guard canShowSettings else { return }
        window.makeKeyAndOrderFront(nil)
        model.settingsPage = model.hotSetupRequired ? .maintenance : model.settingsPages.first
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if model?.activeBackup != nil { model.note("正在备份原件，请先停止或等待完成"); return false }
        if model?.purging == true { model.note("正在处理回收站，请等待完成"); return false }
        if model?.writingMetadata == true { model.note("正在更新介质元数据"); return false }
        if model?.backingUp == true { model.note("正在备份管理快照，请等待完成"); return false }
        guard model?.importWorking == true else { return true }
        model.note("正在导入，请等待完成或先取消任务")
        return false
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if model?.activeBackup != nil { model.note("正在备份原件，请先停止或等待完成"); return .terminateCancel }
        if model?.exporting == true { model.note("正在导出原片，请等待完成"); return .terminateCancel }
        if model?.purging == true { model.note("正在处理回收站，请等待完成"); return .terminateCancel }
        if model?.writingMetadata == true { model.note("正在更新介质元数据"); return .terminateCancel }
        if model?.backingUp == true { model.note("正在备份管理快照，请等待完成"); return .terminateCancel }
        guard model?.importWorking == true else { return .terminateNow }
        model.note("正在导入，请等待完成或先取消任务")
        return .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
