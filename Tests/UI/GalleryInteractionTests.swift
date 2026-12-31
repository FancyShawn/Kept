import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Run separately from test.sh. This hosts the real gallery in an isolated
// offscreen window, without access to the user's workspace or preferences.
@main @MainActor struct GalleryInteractionTests {
    struct Failure:Error { let message:String; let line:Int }
    static func check(_ success:Bool,_ message:String = "unexpected gallery state",line:Int = #line) throws {
        if !success { throw Failure(message:message,line:line) }
    }
    static func require<T>(_ value:T?,line:Int = #line) throws -> T {
        guard let value else { throw Failure(message:"missing test input or view",line:line) }
        return value
    }
    static func main() {
        let app = NSApplication.shared
        Task {
            do { try await run(); exit(0) }
            catch { print("FAIL · \(error)"); exit(1) }
        }
        app.run()
        exit(1)
    }
    // Check the actual menu tracking event. A visible chevron can still fail
    // hit testing if a transparent control sits underneath it.
    static func testImportMenu(_ model:Model) async throws {
        let library = model.store.root.appendingPathComponent("Photos Library.photoslibrary",isDirectory:true)
        try FileManager.default.createDirectory(at:library,withIntermediateDirectories:false)
        let type = try require(library.resourceValues(forKeys:[.contentTypeKey]).contentType)
        let panel = ApplePackage.makeOpenPanel()
        try check(panel.canChooseFiles && !panel.treatsFilePackagesAsDirectories,"picker must select packages as files")
        try check(panel.allowedContentTypes.contains { type.conforms(to:$0) },"Photos Library.photoslibrary was filtered out")
        try check(!panel.allowedContentTypes.contains { UTType.jpeg.conforms(to:$0) },"individual images should stay disabled")
        _ = try ApplePackage.draft(library,group:.local)
        print("PASS · Photos library picker accepts a real package URL and filters out individual images")
        let host = NSHostingView(rootView:ImportButton(m:model).buttonStyle(.plain))
        let size = host.fittingSize
        let window = NSWindow(contentRect:NSRect(origin:NSPoint(x:-5000,y:-5000),size:size),
                              styleMask:[.borderless],backing:.buffered,defer:false)
        window.isMovableByWindowBackground = true
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        var titles = [String]()
        let token = NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu else { return }
                titles = menu.items.filter { !$0.title.isEmpty }.map(\.title)
                RunLoop.main.perform(inModes:[.eventTracking,.default]) { menu.cancelTracking() }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        func click(_ x:CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event = try require(NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:size.height/2),modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                    context:nil,eventNumber:1,clickCount:1,pressure:1))
                window.sendEvent(event)
            }
            try await Task.sleep(for:.milliseconds(250))
        }
        try await Task.sleep(for:.milliseconds(250))
        try await click(size.width-15)
        try check(!model.importing && titles == ["从文件夹导入","接入 Apple 照片","同步 Apple 照片"],"import menu did not open")
        titles = []
        try await click(25)
        try check(model.importing && titles.isEmpty,"primary import action was intercepted")
        print("PASS · import arrow opens menu and main button starts folder import")
    }

    static func run() async throws {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named:.darkAqua)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "Kept-GalleryTests-"+UUID().uuidString
        let prefs = try require(UserDefaults(suiteName:suite))
        defer {
            try? FileManager.default.removeItem(at:root)
            prefs.removePersistentDomain(forName:suite)
        }
        let m = try Model(Storage(root:root),sample:true,defaults:prefs)
        if CommandLine.arguments.contains("--import-menu") { return try await testImportMenu(m) }
        let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:1290,height:825),
                              styleMask:[.borderless],backing:.buffered,defer:false)
        let host = NSHostingView(rootView:RootView(m:m).defaultAppStorage(prefs))
        host.sizingOptions = []
        window.isMovableByWindowBackground = true
        window.contentView = host
        window.orderBack(nil)
        func settle() async throws {
            try await Task.sleep(for:.milliseconds(230))
            host.layoutSubtreeIfNeeded()
        }
        func find(_ parent:NSView) -> MarqueeView? {
            if let view = parent as? MarqueeView { return view }
            return parent.subviews.compactMap { find($0) }.first
        }
        func capture(_ key:String) throws {
            guard CommandLine.arguments.contains("--snapshots") else { return }
            let rep = try require(host.bitmapImageRepForCachingDisplay(in:host.bounds))
            host.cacheDisplay(in:host.bounds,to:rep)
            try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:"build/qa-grid-"+key+".png"))
        }
        func send(_ type:NSEvent.EventType,_ point:CGPoint,_ flags:NSEvent.ModifierFlags = []) throws {
            let event = try require(NSEvent.mouseEvent(with:type,location:point,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1))
            window.sendEvent(event)
        }
        try await settle()
        if CommandLine.arguments.contains("--photo-storage") {
            var mac = Source(name:"Mac 本机",groupID:.local,path:m.store.originals.path,medium:.mac,managedLocation:.app)
            mac.copies = (1...5).map { index in
                CopyInfo(day:"2025-04-06",files:[Component(ext:"JPG",size:3_435_563,hash:String(repeating:String(index),count:64),file:"IMG_\(index).JPG")])
            }
            var photos = Source(name:"Photos Library",groupID:.local,path:root.appendingPathComponent("Photos.photoslibrary").path,
                                medium:.mac,appleLibraryID:UUID().uuidString)
            var item = CopyInfo(day:"2025-05-01",files:[Component(ext:"JPG",size:3_435_122,hash:String(repeating:"a",count:64),file:"IMG.JPG")])
            item.applePhoto = ApplePhoto(uuid:UUID().uuidString,favorite:true,albums:[],local:true,originalExtension:"jpg")
            photos.copies = (10...15).map { index in
                var copy = item
                copy.files[0].hash = String(repeating:String(index,radix:16),count:64)
                copy.files[0].file = "IMG_\(index).JPG"
                return copy
            }
            photos.scanned = Date().addingTimeInterval(-7200)
            var disk = photos
            disk.id = UUID().uuidString
            disk.appleLibraryID = UUID().uuidString
            disk.diskUUID = "other-disk"
            disk.name = "旅行图库"
            disk.path = "/Volumes/旅行归档盘/旅行.photoslibrary"
            disk.medium = .disk
            var external = Catalog(demo:false,sources:[mac,photos,disk])
            external.libraries[0].hotStorage = HotSettings(macID:mac.id)
            try m.commit(external)
            m.go(.all)
            m.managing = true
            m.expandedGroups = [.local]
            try await settle()
            let devices = StorageDeviceSection.sections(in:m.cat,disks:m.disks,group:.local)
            try check(devices.first?.name == MacModel.current.rawValue && devices.last?.name == "旅行归档盘")
            for family in MacModel.allCases {
                try check(NSImage(systemSymbolName:family.symbol,accessibilityDescription:nil) != nil)
            }
            print("PASS · local hardware label, system device icons and separate external volume")
            try capture("storage")
            window.setContentSize(NSSize(width:1050,height:660))
            try await settle()
            try capture("storage-small")
            try check(m.cat.visibleBackups.isEmpty)
            for step in 0...2 {
                let cloudID = step == 2 ? m.cat.visibleBackups.last?.id : nil
                let setup = NSHostingView(rootView:BackupSetup(m:m,joining:cloudID))
                let sheet = NSWindow(contentRect:NSRect(origin:CGPoint(x:-5000,y:-5000),size:setup.fittingSize),
                                     styleMask:[.borderless],backing:.buffered,defer:false)
                sheet.contentView = setup
                sheet.orderBack(nil)
                try await settle()
                func snapshot(_ stage:String) throws {
                    guard CommandLine.arguments.contains("--snapshots") else { return }
                    setup.layoutSubtreeIfNeeded()
                    let rep = try require(setup.bitmapImageRepForCachingDisplay(in:setup.bounds))
                    setup.cacheDisplay(in:setup.bounds,to:rep)
                    try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:"build/qa-backup-\(step)-"+stage+".png"))
                }
                func clickSetup(_ x:CGFloat,_ y:CGFloat) async throws {
                    for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                        sheet.sendEvent(try require(NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:setup.bounds.height-y),modifierFlags:[],
                            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:sheet.windowNumber,
                            context:nil,eventNumber:1,clickCount:1,pressure:1)))
                    }
                    try await settle()
                    sheet.setContentSize(setup.fittingSize)
                    try await settle()
                }
                try snapshot("initial")
                if step == 0 {
                    try await clickSetup(60,setup.bounds.height-41)
                    try snapshot("advanced")
                    try await clickSetup(60,setup.bounds.height-41)
                    sheet.appearance = NSAppearance(named:.aqua)
                    try await settle()
                    try snapshot("light")
                    sheet.appearance = NSAppearance(named:.darkAqua)
                    try await settle()
                }
                let count = m.cat.groups.count
                try await clickSetup(466,setup.bounds.height-41)
                try check(m.cat.groups.count == count,"no empty group before a folder has been chosen")
                try await clickSetup([462,208,336][step],108)
                try snapshot("chosen")
                try await clickSetup(466,setup.bounds.height-41)
                try snapshot("saved")
                try check(m.cat.groups.count == count+(step == 2 ? 0 : 1) && !m.busy,"save without probing network")
                try check(m.cat.visibleBackups.count == min(step+1,2))
                if step == 0 {
                    var nas = m.cat
                    let index = try require(nas.sources.indices.last)
                    nas.sources[index].name = "绿联 NAS"
                    nas.sources[index].path = root.appendingPathComponent("TestArchive").path
                    nas.sources[index].copies = mac.copies + [CopyInfo(day:"2025-04-06",files:[
                        Component(ext:"JPG",size:321_678,hash:String(repeating:"7",count:64),file:"仅 NAS_街景.jpg")])]
                    try m.commit(nas)
                    try await settle()
                    try check(m.cat.visibleBackups.first?.scope == .all)
                    try capture("one-backup")
                }
                sheet.orderOut(nil)
            }
            let shared = try require(m.cat.visibleBackups.last)
            try check(m.cat.backupTitle(shared.id) == "阿里云盘 + 百度网盘")
            try check(m.cat.sources.last?.listingOnly == true)
            try check(m.cat.sources.filter { $0.groupID == shared.id }.count == 2)
            print("PASS · one independent NAS, two cloud locations sharing another backup, no automatic network use")
            window.setContentSize(NSSize(width:1150,height:865))
            try await settle()
            try capture("storage-verified")
            func clickHeader() async throws {
                let point = CGPoint(x:window.frame.width-93,y:window.frame.height-98)
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
            }
            try await clickHeader()
            try check(m.managing && m.groupFilter == nil && !m.importing)
            try capture("original-details")
            try await clickHeader()
            try check(m.managing && m.groupFilter == nil && !m.importing)
            print("PASS · local file details stay in storage management")
            prefs.set(KeptAppearance.light.rawValue,forKey:KeptAppearance.key)
            try await settle()
            try capture("storage-light")
            prefs.set(KeptAppearance.dark.rawValue,forKey:KeptAppearance.key)
            try await settle()
            let row = NSHostingView(rootView:LocalLocationRow(m:m,source:photos).buttonStyle(.plain).frame(width:680,height:48))
            let rowWindow = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:680,height:48),styleMask:[.borderless],backing:.buffered,defer:false)
            rowWindow.contentView = row
            rowWindow.makeKeyAndOrderFront(nil)
            try await settle()
            var titles = [String]()
            let token = NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main) { note in
                MainActor.assumeIsolated {
                    guard let menu = note.object as? NSMenu else { return }
                    titles = menu.items.filter { !$0.title.isEmpty }.map(\.title)
                    RunLoop.main.perform(inModes:[.eventTracking,.default]) { menu.cancelTracking() }
                }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                rowWindow.sendEvent(try require(NSEvent.mouseEvent(with:type,location:CGPoint(x:666,y:24),modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:rowWindow.windowNumber,
                    context:nil,eventNumber:1,clickCount:1,pressure:1)))
            }
            try await settle()
            try check(titles == ["同步","迁移到在册","解除关联"],"menu did not open in order: \(titles)")
            rowWindow.orderOut(nil)
            m.migrateApplePhotos(disk)
            try check(!m.importing,"offline Photos must not open the import sheet")
            m.migrateApplePhotos(photos)
            try check(m.importing && m.appleMigrationID == photos.id)
            m.importing = false
            try check(m.appleMigrationID == nil)
            window.orderOut(nil)
            print("PASS · Photos migration routing, offline guard and dismissal")
            return
        }
        if CommandLine.arguments.contains("--trash-tabs") {
            var sample = m.cat
            sample.deleted["32"] = Date()
            sample.deleted["405"] = Date()
            let plan = try TrashPlan(["32"],in:sample)
            try m.commit(plan.result())
            m.go(.trash)
            try await settle()
            try check(m.trashCount == 1 && m.cat.current.pendingCleanup?.count == 1)
            try check(find(host) != nil,"gallery missing on trash tab")
            let revision = m.cat.current.revision
            func press(_ x:CGFloat,_ y:CGFloat = 52) async throws {
                let point = CGPoint(x:x,y:window.frame.height-y)
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
            }
            try check(m.selected == nil,"trash should open without preselecting an item")
            try capture("recycle")
            try await press(367)
            try capture("pending")
            try check(find(host) == nil,"pending tab did not replace the gallery")
            try await press(420,134)
            try capture("pending-open")
            try check(m.cat.current.revision == revision && m.cat.current.pendingCleanup?.count == 1,"disclosure cannot resolve a location")
            try await press(255)
            try check(find(host) != nil && m.trashPlan == nil,"trash tab did not restore the gallery")
            try check(m.cat.current.revision == revision && m.visible.map(\.id) == ["405"])
            let surface = try require(find(host))
            let cell = try require(surface.cells["405"])
            let point = surface.convert(CGPoint(x:cell.midX,y:cell.midY),to:nil)
            try await press(point.x,window.frame.height-point.y)
            try check(m.selected == "405" && m.trashPlan == nil,"click selects without purging")
            try capture("recycle-selected")
            try await press(window.frame.width-115,window.frame.height-34)
            try check(m.cat.deleted.isEmpty && m.cat.current.pendingCleanup?.count == 1,"restore only selected local item")
            m.status = ""
            try await settle()
            try capture("recycle-empty")
            var many = m.cat
            for id in ["33","34","35","36","37","38","39","40","41","42"] {
                many.deleted[id] = Date()
            }
            try m.commit(many)
            try await settle()
            try capture("recycle-many")
            window.setContentSize(NSSize(width:1050,height:660))
            try await settle()
            try capture("recycle-small")
            let mac = Source(name:"Mac",groupID:.local,path:m.store.originals.path,medium:.mac,managedLocation:.app)
            let entry = AppleTrashItem(uuid:UUID().uuidString,hash:String(repeating:"a",count:64),name:"IMG_7284.HEIC")
            let photos = Source(name:"旅行图库",groupID:.local,path:root.appendingPathComponent("旅行.photoslibrary").path,
                                medium:.mac,appleLibraryID:UUID().uuidString,appleTrash:[entry])
            var external = Catalog(demo:false,sources:[mac,photos])
            external.libraries[0].hotStorage = HotSettings(macID:mac.id)
            try m.commit(external)
            m.go(.trash)
            try await settle()
            try check(!m.hotSetupRequired && m.trashCount == 1 && m.visible.isEmpty,"external items must stay read-only")
            try capture("recycle-apple")
            window.orderOut(nil)
            print("PASS · trash and cleanup tabs, safe disclosure, explicit selection, restore and read-only Photos")
            return
        }
        if CommandLine.arguments.contains("--appearance") {
            try check(KeptAppearance.saved(in:prefs) == .system)
            let selected = try require(m.visible.last).id
            m.selected = selected
            m.settingsPage = .previews
            try await settle()
            let revision = m.cat.current.revision
            for mode in [KeptAppearance.light,.dark,.system] {
                prefs.set(mode.rawValue,forKey:KeptAppearance.key)
                try await settle()
                try check(KeptAppearance.saved(in:prefs) == mode)
                let actual = host.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua])
                switch mode {
                case .light: try check(actual == .aqua,"light override was not applied")
                case .dark: try check(actual == .darkAqua,"dark override was not applied")
                case .system: try check(app.appearance == nil,"system appearance should remove the override")
                }
                try check(m.selected == selected && m.settingsPage == .previews && m.cat.current.revision == revision)
                try capture("appearance-"+mode.rawValue)
            }
            m.settingsPage = nil
            prefs.set(KeptAppearance.light.rawValue,forKey:KeptAppearance.key)
            try await settle()
            try capture("light")
            m.go(.smart)
            try await settle()
            try capture("light-smart")
            m.managing = true
            try await settle()
            try capture("light-storage")
            window.orderOut(nil)
            print("PASS · live day, night and system appearance, settings and selection preserved")
            return
        }
        if CommandLine.arguments.contains("--navigation") {
            m.go(.smart)
            try await settle()
            try capture("smart")
            try check(m.reviewItems.isEmpty,"missing backup components stay in storage")
            let demo = m.cat
            var disputed = demo
            for i in disputed.sources.indices {
                for j in disputed.sources[i].copies.indices where disputed.sources[i].copies[j].id == "0" {
                    disputed.sources[i].copies[j].dateEvidence = "拍摄年份待核对"
                }
            }
            m.apply(disputed)
            m.go(.issues)
            try await settle()
            try check(m.visible.map(\.id) == ["0"])
            try capture("issues")
            m.apply(demo)
            try check(m.section == .smart)
            m.managing = true
            try await settle()
            try capture("storage")
            // Click the NAS count, then its recheck action in the fixed-size test window.
            func clickNAS(_ y:CGFloat) async throws {
                let point = CGPoint(x:window.frame.width-172,y:window.frame.height-y)
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
            }
            try await clickNAS(471)
            try check(m.managing && !m.previewing && m.groupFilter == nil)
            try capture("nas")
            try await clickNAS(495)
            try check(m.status.contains("NAS") && m.job == nil && m.demo,"only recheck the demo catalog")
            try capture("rechecked")
            window.orderOut(nil)
            print("PASS · navigation, review gallery and backup location filters")
            return
        }
        let surface = try require(find(host))
        let items = m.visible
        try check(items.count >= 9,"need sample items")
        if CommandLine.arguments.contains("--preview") {
            try await testPreview(m,window:window,surface:surface)
            window.orderOut(nil)
            return
        }
        func firstWidth() throws -> CGFloat { try require(surface.cells[items[0].id]).width }
        let first = try require(surface.cells[items[0].id]), second = try require(surface.cells[items[1].id])
        let start = surface.convert(CGPoint(x:first.minX-6,y:first.minY-5),to:nil)
        let end = surface.convert(CGPoint(x:second.midX,y:second.midY),to:nil)
        let later = try require(surface.cells[items[6].id])
        let nextDay = surface.convert(CGPoint(x:try require(surface.cells[items[2].id]).midX,y:later.minY+6),to:nil)
        try capture("default")
        try check(host.hitTest(host.convert(start,from:nil)) === surface,"blank area must accept a marquee")
        try check(host.hitTest(host.convert(end,from:nil)) !== surface,"tile must keep its drag and click handlers")
        try send(.leftMouseDown,start)
        try send(.leftMouseDragged,nextDay)
        try send(.leftMouseUp,nextDay)
        try await settle()
        try check(surface.batch == Set(items.prefix(9).map(\.id)),"cross date headers")
        try send(.leftMouseDown,start)
        try send(.leftMouseDragged,end)
        try await settle()
        try capture("drag")
        try send(.leftMouseUp,end)
        try await settle()
        let pair = Set(items.prefix(2).map(\.id))
        try check(surface.batch == pair,"expected first two items")
        if CommandLine.arguments.contains("--menus") {
            var titles = [String]()
            let token = NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,
                                                               object:nil,queue:.main) { notification in
                MainActor.assumeIsolated {
                    guard let menu = notification.object as? NSMenu else { return }
                    titles = menu.items.map(\.title)
                    // AppKit may run a nested tracking loop before returning from sendEvent.
                    let timer = Timer(timeInterval:0.05,repeats:false) { _ in
                        MainActor.assumeIsolated { menu.cancelTracking() }
                    }
                    RunLoop.main.add(timer,forMode:.eventTracking)
                    RunLoop.main.add(timer,forMode:.default)
                }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            try send(.rightMouseDown,end)
            try send(.rightMouseUp,end)
            try await settle()
            try check(titles.contains("将 2 项移入回收站…"),"batch trash menu")
            let unselected = try require(surface.cells[items[2].id])
            let point = surface.convert(CGPoint(x:unselected.midX,y:unselected.midY),to:nil)
            try send(.rightMouseDown,point)
            try send(.rightMouseUp,point)
            try await settle()
            try check(titles.contains("移入回收站…") && !titles.contains("将 2 项移入回收站…"),"single trash menu")
            print("PASS · context menu targets checked batch or unselected item")
        }
        let third = try require(surface.cells[items[2].id])
        let right = surface.convert(CGPoint(x:third.maxX+4,y:third.maxY+2),to:nil)
        let mid = surface.convert(CGPoint(x:third.midX,y:third.midY),to:nil)
        try send(.leftMouseDown,right,.shift)
        try send(.leftMouseDragged,mid,.shift)
        try send(.leftMouseUp,mid,.shift)
        try await settle()
        try check(surface.batch == pair.union([items[2].id]),"reverse and additive selection")
        try send(.leftMouseDown,right,.command)
        try send(.leftMouseDragged,mid,.command)
        try send(.leftMouseUp,mid,.command)
        try await settle()
        try check(surface.batch == pair,"toggle a subset")
        func shortcut(_ key:String,_ code:UInt16,shift:Bool = false) throws -> Bool {
            let event = try require(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:shift ? [.command,.shift] : .command,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code))
            return host.performKeyEquivalent(with:event)
        }
        try check(shortcut("-",27),"zoom out shortcut")
        try await settle()
        try check(try firstWidth() < first.width && prefs.integer(forKey:"galleryColumns") == 4,
                     "out: \(try firstWidth()) from \(first.width), \(prefs.integer(forKey:"galleryColumns")) columns")
        try check(shortcut("=",24),"zoom in shortcut")
        try await settle()
        // A transient scrollbar can take width away from the grid. Verify the
        // actual row break, not a pixel count that depends on system settings.
        let rowStart = try require(surface.cells[items[0].id]).minY
        try check(try require(surface.cells[items[2].id]).minY == rowStart &&
                  require(surface.cells[items[3].id]).minY > rowStart && prefs.integer(forKey:"galleryColumns") == 3,
                     "in: \(try firstWidth()) vs \(first.width), \(prefs.integer(forKey:"galleryColumns")) columns")
        try check(shortcut("+",24,shift:true),"shifted plus shortcut")
        try await settle()
        try check(prefs.integer(forKey:"galleryColumns") == 2,"expected two columns after shifted plus")
        try check(shortcut("0",29),"reset shortcut")
        try await settle()
        try check(prefs.integer(forKey:"galleryColumns") == 0)
        prefs.set(8,forKey:"galleryColumns")
        try await settle()
        try check(try firstWidth() < first.width && surface.batch == pair)
        try capture("dense")
        prefs.set(2,forKey:"galleryColumns")
        try await settle()
        try check(try firstWidth() > first.width && surface.batch == pair)
        try capture("large")
        window.setContentSize(NSSize(width:1050,height:660))
        try await settle()
        try capture("narrow")
        let edge = surface.convert(CGPoint(x:surface.visibleRect.maxX-20,y:surface.visibleRect.maxY+28),to:nil)
        let top = surface.convert(CGPoint(x:6,y:surface.visibleRect.minY+15),to:nil)
        try send(.leftMouseDown,top)
        try send(.leftMouseDragged,edge)
        try await settle()
        try await settle()
        try send(.leftMouseUp,edge)
        try await settle()
        print("Scrolled",surface.visibleRect.minY,"selected",surface.batch.count)
        try check(surface.visibleRect.minY > 0 && surface.batch.contains(items[0].id),"scroll and keep previous rows")
        // A lazy stack can refine its estimated document height without moving
        // the visible photos. Compare a visible tile in window coordinates.
        let anchor = try require(surface.cells.filter { surface.visibleRect.intersects($0.value) }
            .min { ($0.value.minY,$0.value.minX) < ($1.value.minY,$1.value.minX) })
        let beforeSettings = (surface.batch,surface.convert(anchor.value,to:nil).minY,m.selected)
        m.settingsPage = .previews
        try await settle()
        try check(window.attachedSheet == nil,"Settings should use the main page")
        m.settingsPage = .maintenance
        try await settle()
        m.settingsPage = nil
        try await settle()
        let afterSettings = try require(find(host))
        try check(afterSettings.batch == beforeSettings.0 && m.selected == beforeSettings.2,
                  "Settings changed selection \(beforeSettings.0.count) to \(afterSettings.batch.count)")
        let position = afterSettings.convert(try require(afterSettings.cells[anchor.key]),to:nil).minY
        try check(abs(position - beforeSettings.1) < 1,
                  "Settings moved visible tile from \(beforeSettings.1) to \(position)")
        print("PASS · settings navigation preserves gallery selection and scroll")
        let visibleItem = try require(afterSettings.cells.first {
            afterSettings.batch.contains($0.key) && afterSettings.visibleRect.contains($0.value)
        })
        let y = afterSettings.convert(visibleItem.value,to:nil).midY
        m.selected = visibleItem.key
        m.panel = .preview(items.compactMap { afterSettings.batch.contains($0.id) ? $0.id : nil })
        try await settle()
        try check(window.attachedSheet == nil && m.previewing,"selection preview is inline")
        try capture("selection-preview")
        let escape = try require(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
            characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
        if !window.performKeyEquivalent(with:escape) { window.sendEvent(escape) }
        try await settle()
        let returned = try require(find(host))
        try check(m.panel == nil && returned.batch == beforeSettings.0,"Esc leaves preview without clearing the batch")
        let restoredY = returned.convert(try require(returned.cells[visibleItem.key]),to:nil).midY
        try check(abs(restoredY-y) < 1,"restore scroll after selection preview at \(y), got \(restoredY)")
        print("PASS · back from inline preview preserves scroll and selected items")
        m.search = "nothing matches this"
        try await settle()
        m.search = ""
        m.grid = false
        try await settle()
        let list = try require(find(host))
        try check(list.batch.isEmpty)
        let one = try require(list.cells[items[0].id]), two = try require(list.cells[items[1].id])
        let a = list.convert(CGPoint(x:one.minX-5,y:one.midY),to:nil)
        let b = list.convert(CGPoint(x:two.midX,y:two.midY),to:nil)
        try send(.leftMouseDown,a)
        try send(.leftMouseDragged,b)
        try send(.leftMouseUp,b)
        try await settle()
        try check(list.batch == pair)
        try send(.leftMouseDown,a)
        try send(.leftMouseUp,a)
        try await settle()
        try check(list.batch.isEmpty)
        func click(_ point:CGPoint) async throws {
            try send(.leftMouseDown,point)
            try send(.leftMouseUp,point)
            try await settle()
        }
        func center(_ rect:CGRect,in surface:MarqueeView) -> CGPoint {
            surface.convert(CGPoint(x:rect.midX,y:rect.midY),to:nil)
        }
        // Enter selection with the toolbar button. No item is implicitly checked.
        try await click(CGPoint(x:window.frame.width-281-24-125,y:window.frame.height-51))
        try check(list.batch.isEmpty && !list.controls.isEmpty,"enter selection mode")
        try capture("select")
        try await click(center(one,in:list))
        try await click(center(two,in:list))
        try check(list.batch == pair,"two ordinary clicks must select both rows")
        try await click(center(two,in:list))
        try check(list.batch == [items[0].id],"click again to deselect")
        let group = Set(items.filter { $0.day == items[0].day }.map(\.id))
        try await click(center(try require(list.controls.min { $0.minY < $1.minY }),in:list))
        try check(list.batch == group,"select date group")
        try await click(center(try require(list.controls.min { $0.minY < $1.minY }),in:list))
        try check(list.batch.isEmpty && !list.controls.isEmpty,"clear group and remain in selection mode")
        try check(shortcut("a",0),"select all shortcut")
        try await settle()
        try check(list.batch == Set(items.map(\.id)),"select offscreen rows too")
        m.grid = true
        try await settle()
        try check(try require(find(host)).batch.count == items.count,"keep selection on grid switch")
        m.search = items[0].day
        try await settle()
        let filtered = try require(find(host))
        try check(filtered.batch.isEmpty && filtered.controls.isEmpty,"search starts with a clean selection")
        try check(shortcut("a",0))
        try await settle()
        try capture("filtered")
        try check(try require(find(host)).batch == group,
                  "select only search results: \(filtered.batch) vs \(group), shown \(m.visible.count)")

        let revision = m.cat.current.revision
        let previous = m.cat.favorites
        m.setFavorite(true,for:Set(items.map(\.id)))
        try check(m.cat.current.revision == revision,"reject stale selection")
        m.setFavorite(true,for:group)
        try await settle()
        try check(m.cat.favorites == previous.union(group) && m.cat.current.revision == revision+1)
        m.setFavorite(false,for:group)
        try check(m.cat.favorites == previous.subtracting(group))
        try await settle()
        try check(filtered.batch.isEmpty && filtered.controls.isEmpty)
        try check(shortcut("a",0))
        try await settle()
        func deleteSelection(_ response:NSApplication.ModalResponse) async throws {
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
            try check(shortcut("\u{7f}",51),"move selection to trash shortcut")
            // Keyboard shortcuts may be dispatched on a subsequent AppKit turn.
            // Keep the modal observer alive until the alert actually appears.
            let deadline = ContinuousClock.now + .seconds(2)
            while !presented && ContinuousClock.now < deadline { try await Task.sleep(for:.milliseconds(25)) }
            try check(presented,"deletion requires confirmation")
            try await settle()
        }
        try await deleteSelection(.alertSecondButtonReturn)
        try check(filtered.batch == group && m.cat.deleted.isEmpty,"cancel preserves selection")
        try await deleteSelection(.alertFirstButtonReturn)
        try check(m.visible.isEmpty && Set(m.cat.deleted.keys) == group)
        try check(m.cat.current.revision == revision+3,"one revision per batch")
        m.go(.trash)
        try await settle()
        let trash = try require(find(host))
        try check(shortcut("a",0))
        try await settle()
        try check(trash.batch == group)
        try capture("trash")
        try await click(CGPoint(x:window.frame.width-140,y:35))
        try check(m.visible.isEmpty && m.cat.deleted.isEmpty && m.all.count == items.count)
        try check(try require(m.store.load(true)).deleted.isEmpty,"restore persisted")
        print("PASS · explicit selection, date groups, filtered select all, batch favorites, cancel, trash and restore")
        window.orderOut(nil)
        print("PASS · grid and list marquee, reverse, additive, toggle, dense and large zoom, filter reset")
    }
}

extension GalleryInteractionTests {
    static func testPreview(_ m:Model,window:NSWindow,surface:MarqueeView) async throws {
        func settle() async throws {
            try await Task.sleep(for:.milliseconds(320))
            window.contentView?.layoutSubtreeIfNeeded()
            try check(window.attachedSheet == nil && NSApp.modalWindow == nil,"preview stays inside the main window")
        }
        func canvas(_ parent:NSView?) -> PreviewCanvas? {
            if let view = parent as? PreviewCanvas { return view }
            return parent?.subviews.compactMap { canvas($0) }.first
        }
        func key(_ text:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags = []) async throws {
            let event = try require(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code))
            let handled = window.performKeyEquivalent(with:event)
            if !handled { window.sendEvent(event) }
            try await settle()
        }
        func capture(_ name:String) throws {
            guard CommandLine.arguments.contains("--snapshots") else { return }
            let view = try require(window.contentView)
            let rep = try require(view.bitmapImageRepForCachingDisplay(in:view.bounds))
            view.cacheDisplay(in:view.bounds,to:rep)
            try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:"build/qa-preview-"+name+".png"))
        }
        func mouse(_ type:NSEvent.EventType,_ target:NSWindow,_ point:CGPoint,count:Int = 1) throws -> NSEvent {
            try require(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:target.windowNumber,
                context:nil,eventNumber:1,clickCount:count,pressure:1))
        }
        let items = m.visible
        let frame = try require(surface.cells[items[1].id])
        let point = surface.convert(CGPoint(x:frame.midX,y:frame.midY),to:nil)
        for count in 1...2 {
            window.sendEvent(try mouse(.leftMouseDown,window,point,count:count))
            window.sendEvent(try mouse(.leftMouseUp,window,point,count:count))
            try await Task.sleep(for:.milliseconds(65))
        }
        try await settle()
        try await settle()
        try check(m.selected == items[1].id,"double click opens the requested item")
        let photo = try require(canvas(window.contentView))
        try check(photo.window === window && photo.convert(photo.bounds,to:nil).minX > 200,"sidebar stays visible")
        try capture("open")
        if CommandLine.arguments.contains("--snapshots") {
            NSApp.appearance = NSAppearance(named:.aqua)
            try await settle()
            try capture("light")
            NSApp.appearance = NSAppearance(named:.darkAqua)
            try await settle()
        }
        let focus = CGPoint(x:photo.bounds.midX+40,y:photo.bounds.midY+20)
        let before = photo.imageRect
        photo.zoom(to:2,at:focus)
        try check(abs((focus.x-before.minX)*2-(focus.x-photo.imageRect.minX)) < 0.1,"cursor anchor")
        let origin = photo.convert(focus,to:nil)
        let end = CGPoint(x:origin.x+50,y:origin.y+20)
        let startX = photo.imageRect.minX
        photo.mouseDown(with:try mouse(.leftMouseDown,window,origin))
        photo.mouseDragged(with:try mouse(.leftMouseDragged,window,end))
        photo.mouseUp(with:try mouse(.leftMouseUp,window,end))
        try check(abs(photo.imageRect.minX-startX-50) < 0.1,"drag moved \(photo.imageRect.minX-startX), bounds \(photo.bounds), starting \(origin)")
        photo.mouseDown(with:try mouse(.leftMouseDown,window,end,count:2))
        photo.mouseUp(with:try mouse(.leftMouseUp,window,end,count:2))
        try check(photo.control.scale == 1,"double click resets zoom")
        let wheel = try require(CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:1,wheel2:0,wheel3:0))
        photo.scrollWheel(with:try require(NSEvent(cgEvent:wheel)))
        try check(photo.control.scale > 1,"scroll wheel zoom")
        try await key("0",29,.command)
        try check(photo.control.scale == 1,"reset zoom shortcut")
        try await key("=",24,.command)
        try check(photo.control.scale > 1,"zoom in shortcut")
        try capture("zoom")
        try await key("\u{f703}",124,[.function,.numericPad])
        try check(m.selected == items[2].id,"right arrow")
        try check(try require(canvas(window.contentView)).control.scale == 1,"reset on navigation")
        try await key("\u{f702}",123,[.function,.numericPad])
        try check(m.selected == items[1].id,"left arrow expected \(items[1].id), got \(m.selected ?? "nil")")
        try await key("f",3)
        try check(m.cat.favorites.contains(items[1].id) != items[1].favorite,"favorite current photo")
        try await key("f",3)
        try check(m.cat.favorites.contains(items[1].id) == items[1].favorite,"toggle favorite back")
        func click(_ x:CGFloat,_ y:CGFloat) async throws {
            let point = CGPoint(x:x,y:window.frame.height-y)
            window.sendEvent(try mouse(.leftMouseDown,window,point))
            window.sendEvent(try mouse(.leftMouseUp,window,point))
            try await settle()
        }
        func remove() async throws {
            let before = m.cat.deleted
            try await key("\u{7f}",51,.command)
            try check(m.cat.deleted == before && m.previewing,"require inline confirmation")
            try capture("confirm")
            try await click(window.frame.width-65,36)
        }
        try await key("\u{7f}",51,.command)
        try await key("\u{1b}",53)
        try check(m.previewing,"escape cancels the inline confirmation first")
        try check(m.selected == items[1].id && m.cat.deleted.isEmpty,"cancel keeps current photo")
        try await remove()
        try check(m.selected == items[2].id && Set(m.cat.deleted.keys) == [items[1].id],"delete advances")
        try await key("\u{1b}",53)
        try check(m.panel == nil,"escape closes preview")
        try await settle()
        m.go(.favorites)
        let group = Array(m.visible.prefix(2).map(\.id).reversed())
        try check(group.count == 2)
        m.selected = group[0]
        m.panel = .preview(group)
        try await settle()
        try await settle()
        try await key("\u{f703}",124,[.function,.numericPad])
        try check(m.selected == group[1],"use the supplied group order")
        try await key("f",3)
        try check(m.selected == group[0],"removing last favorite steps back")
        try await key("f",3)
        try check(m.panel == nil && !m.visible.isEmpty,"empty group dismisses without opening unrelated photos")
        try await settle()
        m.go(.all)
        let pair = [items[0].id,items[2].id]
        m.selected = pair[0]
        m.panel = .preview(pair)
        try await settle()
        try await settle()
        try await remove()
        try check(m.selected == pair[1] && Set(m.cat.deleted.keys) == [items[1].id,pair[0]],
                  "delete only the displayed member of a selection")
        try await key("\u{1b}",53)
        try await settle()
        m.go(.trash)
        m.selected = pair[0]
        m.panel = .preview(nil)
        try await settle()
        try await settle()
        try await click(window.frame.width-62,36)
        try check(m.selected == items[1].id && Set(m.cat.deleted.keys) == [items[1].id],"restore in preview")
        try await click(236,36)
        try check(m.panel == nil && m.section == .trash && m.selected == items[1].id,"back to the same gallery item")
        m.panel = .preview(nil)
        try await settle()
        try await click(103,149)
        try check(m.panel == nil && m.section == .all,"sidebar changes route during preview")
        print("PASS · inline preview navigation, wheel, pan, zoom reset, favorites, trash, group boundaries and dismissal")
    }
}
