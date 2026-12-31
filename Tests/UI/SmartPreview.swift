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

    // Reading evidence must work from the saved index alone. In particular,
    // opening a personal catalog resets connection flags without invalidating
    // the last verified contents and without mounting the configured shares.
    private func checkEvidence(_ catalog:Catalog) throws {
        for sample in [true,false] {
            var fixture = catalog
            fixture.demo = sample
            if !sample { fixture.resetConnections() }
            guard let item = fixture.assets().first(where:{ $0.stem == "IMG_8464" }) else {
                throw CatalogError("缺少实况照片样例")
            }
            let rows = item.locations.map { LocationEvidence($0,asset:item,catalog:fixture,disks:[]) }
            guard let nas = rows.first(where:{ $0.location.source.medium == .network }),
                  nas.state == .incomplete("实况视频"), nas.missing.map(\.ext) == ["MOV"],
                  nas.result(nas.missing[0]) == "未找到",
                  let guide = CompanionRepair(target:nas,among:rows),
                  guide.destination.hasSuffix("IMG_8464.MOV"),
                  guide.from.source.medium == .mac else { throw CatalogError("未按校验记录列出实况视频缺口") }
            var conflict = item
            conflict.conflict = true
            let uncertain = LocationEvidence(nas.location,asset:conflict,catalog:fixture,disks:[])
            guard uncertain.state == .conflict, CompanionRepair(target:uncertain,among:rows) == nil else {
                throw CatalogError("冲突文件不应给出补齐路径")
            }
        }
        print("PASS · per-file evidence after reopening both profiles, missing MOV and conflict")
    }

    func applicationDidFinishLaunching(_ notification:Notification) {
        let verifying = CommandLine.arguments.contains("--verify")
        let fm = FileManager.default
        let root = verifying ? fm.temporaryDirectory.appendingPathComponent(UUID().uuidString) :
            fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Kept-SmartPreview")
        do {
            let store = try Storage(root:root)
            if verifying {
                let fixture = Catalog.example(year:2026)
                try checkEvidence(fixture)
                try store.save(fixture)
            }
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
                        @MainActor func click(_ x:CGFloat,_ y:CGFloat) async throws {
                            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                                guard let event = NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:y),modifierFlags:[],
                                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                                    context:nil,eventNumber:1,clickCount:1,pressure:1) else { throw CatalogError("未能构造鼠标事件") }
                                window.sendEvent(event)
                            }
                            try await Task.sleep(for:.milliseconds(220))
                            host.layoutSubtreeIfNeeded()
                        }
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
                        let plan = model.cleanupPlan
                        let comparisons = plan.rows(.similar,filter:nil)
                        var choice = CleanupSelection()
                        choice.recommend(comparisons)
                        let checked = choice.selected(comparisons)
                        let estimate = CleanupEstimate(items:model.visible.filter { checked.contains($0.id) },demo:true)
                        print("Cleanup",CleanupTopic.allCases.map { ($0.title,plan.rows($0,filter:nil).count) },
                              "suggested",checked.sorted(),"Mac",estimate.macBytes,"disk",estimate.diskBytes)
                        guard comparisons.count == 19, checked.count >= 6, plan.preservesCopies(checked),
                              plan.rows(.temporary,filter:"截图").count == 4, plan.rows(.temporary,filter:"表情包").count == 4,
                              plan.rows(.quality,filter:nil).contains(where:{ $0.ids.contains("52") }),
                              plan.rows(.video,filter:nil).count == 1, !plan.rows(.space,filter:"大文件").isEmpty,
                              checked.isDisjoint(with:plan.protection.keys), estimate.bytes > 0 else {
                            throw CatalogError("智能清理演示分类或保护规则不符")
                        }
                        @MainActor func confirmCleanup(_ response:NSApplication.ModalResponse) async throws {
                            var presented = false
                            let timer = Timer(timeInterval:0.1,repeats:true) { _ in
                                MainActor.assumeIsolated {
                                    if app.modalWindow != nil {
                                        presented = true
                                        app.stopModal(withCode:response)
                                    }
                                }
                            }
                            RunLoop.main.add(timer,forMode:.modalPanel)
                            defer { timer.invalidate() }
                            try await click(size.width-70,33)
                            guard presented else { throw CatalogError("未弹出智能清理确认") }
                        }
                        @MainActor func settleGroup() async throws {
                            for _ in 0..<300 {
                                try await Task.sleep(for:.milliseconds(100))
                                if model.photoIndex.groups == index.groups { break }
                            }
                            guard model.photoIndex.groups == index.groups else { throw CatalogError("恢复后相似组未更新") }
                            try await Task.sleep(for:.milliseconds(350))
                        }
                        @MainActor func captureGroup(_ name:String) async throws {
                            try await Task.sleep(for:.milliseconds(350))
                            host.layoutSubtreeIfNeeded()
                            let frame = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                            host.cacheDisplay(in:host.bounds,to:frame)
                            try frame.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/"+name+".png"))
                        }
                        window.appearance = NSAppearance(named:.darkAqua)
                        window.setContentSize(NSSize(width:1050,height:660))
                        try await captureGroup("cleanup-narrow-dark")
                        window.appearance = NSAppearance(named:.aqua)
                        try await captureGroup("cleanup-narrow-light")
                        window.setContentSize(size)
                        try await captureGroup("cleanup-light")
                        @MainActor func canvases(_ view:NSView) -> [PreviewCanvas] {
                            if let photo = view as? PreviewCanvas { return [photo] }
                            return view.subviews.flatMap { canvases($0) }
                        }
                        let pair = canvases(host).filter { $0.image != nil }
                        guard pair.count > 1, pair[0].control === pair[1].control else { throw CatalogError("缺少联动预览") }
                        let focus = CGPoint(x:pair[0].bounds.midX+20,y:pair[0].bounds.midY)
                        pair[0].zoom(to:2,at:focus)
                        guard pair[1].control.scale == 2,
                              abs(pair[1].imageRect.midX-pair[1].bounds.midX) > 1 else {
                            throw CatalogError("同步缩放没有保留比较焦点")
                        }
                        pair[0].control.set(1)
                        print("PASS · synchronized zoom and shared comparison focus")
                        let first = comparisons[0]
                        @MainActor func more(_ title:String) async throws {
                            var invoked = false
                            let token = NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main) { note in
                                MainActor.assumeIsolated {
                                    guard let menu = note.object as? NSMenu else { return }
                                    RunLoop.main.perform(inModes:[.eventTracking,.default]) {
                                        menu.cancelTracking()
                                        if let index = menu.items.firstIndex(where:{ $0.title == title }) {
                                            menu.performActionForItem(at:index)
                                            invoked = true
                                        }
                                    }
                                }
                            }
                            defer { NotificationCenter.default.removeObserver(token) }
                            try await click(size.width-325,33)
                            try await Task.sleep(for:.milliseconds(500))
                            guard invoked else { throw CatalogError("未能点击"+title) }
                        }
                        let initialRevision = model.cat.current.revision
                        try await more("稍后处理")
                        guard model.cat.current.revision == initialRevision else { throw CatalogError("稍后处理不应写入图库") }
                        try await more("全部保留")
                        guard model.cat.deleted.isEmpty, model.cleanupPlan.ignored[.similar]?.first?.ids == comparisons[1].ids else {
                            throw CatalogError("跳过后未保留正确的下一组")
                        }
                        model.setIgnored(comparisons[1].ids,topic:.similar,ignored:false)
                        model.smartPage = .discover
                        try await Task.sleep(for:.milliseconds(350))
                        model.smartPage = .cleanup
                        try await Task.sleep(for:.milliseconds(400))
                        try await click(size.width-68,154)
                        try await captureGroup("cleanup-changed")
                        // The click above selects the rightmost card, including in a three-shot burst.
                        guard first.items.count >= 2, let keeper = first.items.last else {
                            throw CatalogError("缺少可切换的保留项")
                        }
                        let removed = first.ids.subtracting([keeper.id])
                        print("PASS · defer without writes, keep all, restore and change keeper")
                        let beforeGroup = model.cat.current.revision
                        try await confirmCleanup(.alertSecondButtonReturn)
                        guard model.cat.deleted.isEmpty, model.cat.current.revision == beforeGroup else {
                            throw CatalogError("取消逐组选片改变了演示库")
                        }
                        try await confirmCleanup(.alertFirstButtonReturn)
                        guard Set(model.cat.deleted.keys) == removed, model.cat.current.revision == beforeGroup+1 else {
                            throw CatalogError("逐组选片未保留指定照片")
                        }
                        try await captureGroup("cleanup-next")
                        model.go(.trash)
                        model.mark(removed,restoring:true)
                        try await Task.sleep(for:.milliseconds(300))
                        model.go(.smart)
                        try await settleGroup()
                        print("PASS · one-group confirmation, cancel, keep one, restore and return")
                        let revision = model.cat.current.revision
                        try await click(size.width-398,33)
                        try await click(size.width-315,33)
                        let selectedFrame = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                        host.cacheDisplay(in:host.bounds,to:selectedFrame)
                        try selectedFrame.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/cleanup-selected.png"))
                        try await confirmCleanup(.alertSecondButtonReturn)
                        guard model.cat.deleted.isEmpty, model.cat.current.revision == revision else {
                            throw CatalogError("取消清理改变了演示库")
                        }
                        try await confirmCleanup(.alertFirstButtonReturn)
                        model.go(.trash)
                        guard Set(model.visible.map(\.id)) == checked, model.cat.current.revision == revision+1,
                              try TrashPlan(checked,in:model.cat).bytes == estimate.bytes else {
                            throw CatalogError("确认清理范围或预估空间与回收站不符")
                        }
                        model.mark(checked,restoring:true)
                        guard try store.load(true)?.deleted.isEmpty == true else { throw CatalogError("清理后恢复未持久化") }
                        model.go(.smart)
                        for _ in 0..<300 {
                            try await Task.sleep(for:.milliseconds(100))
                            if model.photoIndex.groups == index.groups { break }
                        }
                        guard model.photoIndex.groups == index.groups else { throw CatalogError("恢复后相似组未更新") }
                        print("PASS · smart cleanup, protected matches, cancel, batch trash, space estimate and persisted restore")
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
                        window.contentView = host
                        window.setContentSize(NSSize(width:1050,height:660))
                        window.appearance = NSAppearance(named:.darkAqua)
                        model.go(.all)
                        guard let live = model.all.first(where:{ $0.stem == "IMG_8464" }) else {
                            throw CatalogError("未能打开缺件样例")
                        }
                        model.selected = live.id
                        model.panel = .preview([live.id])
                        try await captureGroup("details-live")
                        guard let photo = canvases(host).first else { throw CatalogError("缺少大图预览") }
                        photo.control.set(2)
                        let width = photo.bounds.width
                        @MainActor func toggleDetails() async throws {
                            guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
                                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                                context:nil,characters:"i",charactersIgnoringModifiers:"i",isARepeat:false,keyCode:34)
                            else { throw CatalogError("未能构造详情快捷键") }
                            if !window.performKeyEquivalent(with:event) { window.sendEvent(event) }
                            try await Task.sleep(for:.milliseconds(300))
                            host.layoutSubtreeIfNeeded()
                        }
                        try await toggleDetails()
                        guard photo.bounds.width > width, photo.control.scale == 2,
                              canvases(host).first === photo, model.selected == live.id else {
                            throw CatalogError("收起详情未保留大图缩放或选择")
                        }
                        try await toggleDetails()
                        guard photo.bounds.width == width, photo.control.scale == 2 else {
                            throw CatalogError("展开详情未恢复大图布局")
                        }
                        print("PASS · live file detail and preview inspector shortcut preserve the zoom and selection")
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
