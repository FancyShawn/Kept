import SwiftUI
import AppKit

// A separate executable and preferences domain. Use re-encoded sample fixtures
// so the real gallery can demonstrate ranking without a user's photo library.
@main @MainActor final class SmartPreview:NSObject,NSApplicationDelegate {
    var window:NSWindow!
    static func main() {
        let app = NSApplication.shared
        let delegate = SmartPreview()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification:Notification) {
        let verifying = CommandLine.arguments.contains("--verify")
        let fm = FileManager.default
        let root = verifying ? fm.temporaryDirectory.appendingPathComponent(UUID().uuidString) :
            fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Kept-SmartPreview")
        do {
            let store = try Storage(root:root)
            if verifying { try store.save(Catalog.example(year:2026)) }
            let model = try Model(store,sample:true)
            model.go(.smart)
            let app = NSApplication.shared
            let menu = NSMenu()
            let actions = NSMenu()
            actions.addItem(withTitle:"退出智能整理体验版",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
            let main = NSMenuItem()
            main.submenu = actions
            menu.addItem(main)
            let edit = NSMenuItem()
            let editMenu = NSMenu(title:"编辑")
            for (name,selector,key) in [("剪切","cut:","x"),("拷贝","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
                editMenu.addItem(withTitle:name,action:Selector(selector),keyEquivalent:key)
            }
            edit.submenu = editMenu
            menu.addItem(edit)
            app.mainMenu = menu
            let size = NSSize(width:1250,height:795)
            window = NSWindow(contentRect:NSRect(origin:.zero,size:size),
                styleMask:[.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
            window.title = "在册 · 智能整理体验版"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.minSize = NSSize(width:1050,height:660)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView:RootView(m:model))
            host.sizingOptions = []
            window.contentView = host
            if verifying {
                window.setFrameOrigin(NSPoint(x:-5000,y:-5000))
                window.orderBack(nil)
                Task {
                    defer { try? fm.removeItem(at:root) }
                    do {
                        for _ in 0..<300 {
                            try await Task.sleep(for:.milliseconds(100))
                            if model.photoIndex.photos.count == model.photoIDs.count { break }
                        }
                        try await Task.sleep(for:.milliseconds(420))
                        host.layoutSubtreeIfNeeded()
                        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                        host.cacheDisplay(in:host.bounds,to:rep)
                        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/smart-preview.png"))
                        model.smartPage = .cleanup
                        try await Task.sleep(for:.milliseconds(450))
                        host.layoutSubtreeIfNeeded()
                        let cleanup = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                        host.cacheDisplay(in:host.bounds,to:cleanup)
                        try cleanup.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/insights-cleanup.png"))
                        let index = model.photoIndex
                        print("Analyzed",index.photos.count,"groups",index.groups,"missing",index.missing,"failed",index.failed)
                        for group in index.groups {
                            print(group.map { ($0,index.photos[$0]!.sharpness,index.photos[$0]!.clipping) })
                        }
                        let photos = Dictionary(uniqueKeysWithValues:model.visible.map { ($0.id,$0) })
                        let sets = index.groups.compactMap { ids in PhotoComparison(ids.compactMap { photos[$0] },index:index) }
                        let tags = Set(index.photos.values.flatMap(\.tags))
                        print("Tags",tags.count,tags.sorted(),"bursts",sets.filter(\.burst).count,
                              "compressed",sets.filter { !$0.compressed.isEmpty }.count,"unpicked",sets.filter(\.unpicked).count)
                        guard model.all.count == 109, index.photos.count == 103, index.failed == 0, index.missing == 0,
                              index.groups.count == 19, index.members.count == 43,
                              sets.filter(\.burst).count == 4, sets.filter({ !$0.compressed.isEmpty }).count == 15,
                              Set(["0","3","14","6"]).isSubset(of:index.groups.compactMap(\.first)),
                              let tag = index.photos["0"]?.tags.first else { throw CatalogError("分析或推荐结果不符") }
                        guard let pick = sets.first(where:\.unpicked)?.items.first else { throw CatalogError("缺少待选片组") }
                        model.toggleStar(pick)
                        let freshAssets = Dictionary(uniqueKeysWithValues:model.visible.map { ($0.id,$0) })
                        let remaining = index.groups.compactMap { ids in PhotoComparison(ids.compactMap { freshAssets[$0] },index:index) }
                        guard remaining.filter(\.unpicked).count == sets.filter(\.unpicked).count-1 else {
                            throw CatalogError("收藏后尚未收藏的组数未更新")
                        }
                        model.showTag(tag)
                        model.search += " 2026"
                        guard model.visible.contains(where:{ $0.id == "0" }),model.visible.allSatisfy({ $0.year == 2026 }) else {
                            throw CatalogError("标签筛选失败")
                        }
                        try await Task.sleep(for:.milliseconds(400))
                        host.layoutSubtreeIfNeeded()
                        let search = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                        host.cacheDisplay(in:host.bounds,to:search)
                        try search.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/smart-search.png"))
                        for (page,ids) in [(SectionID.screenshots,400...403),(.stickers,404...407)] {
                            model.go(page)
                            print(page.rawValue, model.visible.map(\.id))
                            guard Set(model.visible.map(\.id)) == Set(ids.map(String.init)) else {
                                throw CatalogError("分类不符 "+page.rawValue)
                            }
                            try await Task.sleep(for:.milliseconds(420))
                            host.layoutSubtreeIfNeeded()
                            let frame = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                            host.cacheDisplay(in:host.bounds,to:frame)
                            try frame.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/demo-"+page.rawValue+".png"))
                        }
                        print("PASS · screen captures and reactions, including unnamed fixtures")
                        let reopened = try Model(store,sample:true)
                        await reopened.analyzePhotos()
                        guard reopened.photoIndex.groups == index.groups, !reopened.photoIndex.saveFailed else {
                            throw CatalogError("重启后索引不一致")
                        }
                        print("PASS · Vision labels, comparison, recommended original and compound search")
                        var trash = model.cat
                        trash.deleted["404"] = Date()
                        trash.deleted["405"] = Date()
                        try model.commit(trash)
                        model.go(.trash)
                        try await Task.sleep(for:.milliseconds(350))
                        host.layoutSubtreeIfNeeded()
                        let bin = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                        host.cacheDisplay(in:host.bounds,to:bin)
                        try bin.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/demo-trash.png"))
                        model.reviewTrash(["404","405"])
                        try await Task.sleep(for:.milliseconds(500))
                        guard let dialog = window.attachedSheet?.contentView, model.trashPlan?.ids.count == 2 else {
                            throw CatalogError("彻底删除确认页未打开")
                        }
                        let review = dialog.bitmapImageRepForCachingDisplay(in:dialog.bounds)!
                        dialog.cacheDisplay(in:dialog.bounds,to:review)
                        try review.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/demo-purge.png"))
                        model.trashPlan = nil
                        guard model.visible.count == 2 else { throw CatalogError("取消后回收站内容有变化") }
                        print("PASS · trash and permanent deletion review, cancel preserves the selection")
                        var remote = model.cat
                        remote.deleted["32"] = Date()
                        try model.commit(remote)
                        let purge = try TrashPlan(["32","405"],in:model.cat)
                        try model.commit(purge.result())
                        let history = NSHostingView(rootView:PendingCleanupView(m:model,pending:.constant(true)))
                        history.frame = NSRect(x:0,y:0,width:670,height:500)
                        window.contentView = history
                        try await Task.sleep(for:.milliseconds(360))
                        history.layoutSubtreeIfNeeded()
                        let list = history.bitmapImageRepForCachingDisplay(in:history.bounds)!
                        history.cacheDisplay(in:history.bounds,to:list)
                        try list.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/demo-cleanup.png"))
                        let flow = ImportFlow()
                        flow.sample(model)
                        guard let item = flow.rows.first(where:{ $0.incoming.id == "405" }),
                              item.allowed, item.previouslyDeleted, !flow.selected.contains(item.id),
                              let record = model.cat.current.pendingCleanup?["32"],
                              record.locations.values.contains(where:{ !$0.paths.isEmpty }) else {
                            throw CatalogError("待清理或再导入状态有误")
                        }
                        flow.toggleSuggested()
                        guard !flow.selected.contains(item.id) else { throw CatalogError("全选不应包含曾删除的素材") }
                        flow.toggle(item)
                        flow.run(model)
                        guard !model.cat.current.suppressedIDs.contains("405"),
                              model.all.contains(where:{ $0.id == "405" }) else { throw CatalogError("手动重新导入失败") }
                        print("PASS · pending copies, safe select-all and explicit reimport")
                        try fm.removeItem(at:root)
                        exit(0)
                    } catch { print(error); exit(1) }
                }
            } else {
                window.center()
                window.makeKeyAndOrderFront(nil)
                app.activate(ignoringOtherApps:true)
            }
        } catch { print(error); exit(1) }
    }
}
