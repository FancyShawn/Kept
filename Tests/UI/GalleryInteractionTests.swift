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
        try check(!model.importing && titles == ["从文件夹导入","硬盘接入助手…","原地建库…","接入 Apple 照片","同步 Apple 照片","导入记录…"],"import menu did not open")
        titles = []
        try await click(25)
        try check(model.importing && titles.isEmpty,"primary import action was intercepted")
        print("PASS · import arrow opens menu and main button starts folder import")
    }

    static func testChoices() async throws {
        var months = 6
        var years:Int? = 7
        let controls = VStack(spacing:10) {
            ChoiceSegments("本机",selection:Binding(get:{ months },set:{ months = $0 }),options:[
                Choice(6,"半年"),Choice(9,"不可用",enabled:false),Choice(12,"一年")
            ])
            ChoiceField("保留范围",selection:Binding(get:{ years },set:{ years = $0 }),options:[
                Choice(nil,"全部年份"),Choice(7,"近 7 个自然年")
            ])
        }.frame(width:240).buttonStyle(.plain)
        let host = NSHostingView(rootView:controls)
        let size = host.fittingSize
        try check(size.height == 78,"selection controls should be 34 pt tall")
        let window = NSWindow(contentRect:NSRect(origin:CGPoint(x:-5000,y:-5000),size:size),
                              styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        func click(_ x:CGFloat,_ y:CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                window.sendEvent(try require(NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:y),modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                    context:nil,eventNumber:1,clickCount:1,pressure:1)))
            }
            // AppKit ignores immediate reopens while the previous menu fades out.
            try await Task.sleep(for:.milliseconds(650))
        }
        try await Task.sleep(for:.milliseconds(200))
        try await click(120,61)
        try check(months == 6,"disabled segment changed the binding")
        try await click(222,61)
        try check(months == 12,"segment padding was not clickable")
        var titles = [String]()
        var checked = [String]()
        var chooseAll = false
        let token = NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu else { return }
                titles = menu.items.map(\.title).filter { !$0.isEmpty }
                checked = menu.items.filter { $0.state == .on }.map(\.title)
                let select = chooseAll
                RunLoop.main.perform(inModes:[.eventTracking,.default]) {
                    menu.cancelTracking()
                    if select, let item = menu.items.firstIndex(where:{ $0.title == "全部年份" }) {
                        menu.performActionForItem(at:item)
                    }
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        for x:CGFloat in [18,150,225] {
            titles = []
            try await click(x,17)
            try check(titles == ["全部年份","近 7 个自然年"],"menu not reachable at \(x): \(titles)")
            try check(checked == ["近 7 个自然年"] && years == 7,"wrong checkmark or cancel changed the binding: \(checked)")
        }
        chooseAll = true
        try await click(150,17)
        try check(years == nil,"failed to select all years")
        print("PASS · whole-field menu, optional choice, checkmark, cancel and disabled segment")
    }

    static func testBackupRemoval(_ request:BackupRemoval) async throws {
        try check(request.code.count == 6 && request.code.allSatisfy(\.isNumber))
        var confirmations = 0
        let view = NSHostingView(rootView:BackupRemovalSheet(request:request) { confirmations += 1 })
        let window = NSWindow(contentRect:NSRect(origin:CGPoint(x:-5000,y:-5000),size:view.fittingSize),
                              styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for:.milliseconds(300))
        let input = try require(window.firstResponder as? NSTextView)
        func submit(_ value:String) async throws {
            input.selectAll(nil)
            input.insertText(value,replacementRange:input.selectedRange())
            try await Task.sleep(for:.milliseconds(160))
            if CommandLine.arguments.contains("--snapshots") {
                view.layoutSubtreeIfNeeded()
                let rep = try require(view.bitmapImageRepForCachingDisplay(in:view.bounds))
                view.cacheDisplay(in:view.bounds,to:rep)
                let name = value == request.code ? "valid" : "invalid"
                try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:"build/qa-remove-"+name+".png"))
            }
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                window.sendEvent(try require(NSEvent.mouseEvent(with:type,location:CGPoint(x:view.bounds.width-62,y:41),modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                    context:nil,eventNumber:1,clickCount:1,pressure:1)))
            }
            try await Task.sleep(for:.milliseconds(120))
        }
        try await submit("000000")
        try check(confirmations == 0,"wrong removal code was accepted")
        window.appearance = NSAppearance(named:.aqua)
        try await submit(request.code)
        try check(confirmations == 1,"correct removal code did not enable confirmation")
        print("PASS · backup removal requires a matching six-digit code and explicit click")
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
        // Legacy marquee fixtures rely on fixed day lengths while Vision runs.
        if !CommandLine.arguments.contains("--gallery-search") { m.foldSimilar = false }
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
        func setAppearance(_ mode:KeptAppearance) async throws {
            prefs.set(mode.rawValue,forKey:KeptAppearance.key)
            try await settle()
            try check(KeptAppearance.saved(in:prefs) == mode)
            // AppStorage and AppKit update on separate turns. Assert the
            // effective appearance of the host, not just the saved value.
            for _ in 0..<30 {
                let actual = host.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua])
                if mode == .system ? app.appearance == nil : actual == (mode == .light ? .aqua : .darkAqua) { break }
                try await Task.sleep(for:.milliseconds(50))
            }
            let actual = host.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua])
            switch mode {
            case .light: try check(actual == .aqua,"light override was not applied · app \(String(describing:app.appearance)) · host \(String(describing:actual))")
            case .dark: try check(actual == .darkAqua,"dark override was not applied")
            case .system: try check(app.appearance == nil,"system appearance should remove the override")
            }
        }
        func scrolls(_ view:NSView) -> [NSScrollView] {
            let children = view.subviews.flatMap { scrolls($0) }
            guard let scroll = view as? NSScrollView else { return children }
            return [scroll] + children
        }
        func checkScrolls(_ page:String) throws {
            let views = scrolls(host)
            try check(!views.isEmpty,"missing scroll view on "+page)
            for view in views {
                try check(view.scrollerStyle == .overlay && view.autohidesScrollers,
                          "permanent scroll track on \(page) at \(view.frame)")
                try check(abs(view.contentSize.width-view.bounds.width) < 1,"scrollbar reduced width on "+page)
            }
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
        if CommandLine.arguments.contains("--onboarding") {
            try check(GuideArtwork.gallery != nil && GuideArtwork.mark != nil,"missing welcome artwork")
            let manual = try HelpArticle.read("Manual")
            try check(manual.contains { $0.matches("恢复") } && !manual.contains { $0.matches("NoMatchingHelpTopic") })
            try check(try HelpArticle.read("CHANGELOG").first?.title == AppVersion.current.label)
            window.setContentSize(NSSize(width:1050,height:660))
            try m.openLibrary(false,rememberSelection:false)
            m.startExperience()
            try check(m.guide == .welcome && m.settingsPage == nil)
            try await setAppearance(.light)
            try capture("guide-welcome")
            m.guide = .sources
            m.origins = [.mac,.card,.apple,.backup]
            try await setAppearance(.dark)
            try capture("guide-sources")
            m.continueGuide()
            try await settle()
            try capture("guide-storage")
            try check(m.guide == .storage && m.cat.sources.isEmpty)
            m.guide = .sources
            m.continueGuide()
            try m.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
            m.guide = .ready
            try await setAppearance(.light)
            try capture("guide-ready")
            m.closeGuide()
            try await settle()
            try capture("guide-empty")
            let id = m.cat.workspaceID
            for demo in [true,false] {
                try m.openLibrary(demo,rememberSelection:false)
                try check(m.guide == nil && (m.cat.workspaceID == id) != demo)
                try await setAppearance(demo ? .dark : .light)
                m.status = ""
                for page in [SettingsPage.help,.changes,.updates] {
                    m.settingsPage = page
                    try await settle()
                    try checkScrolls(page.rawValue)
                    try capture("guide-"+(demo ? "dark-" : "light-")+page.rawValue)
                }
                m.replayGuide()
                try check(m.guide == .welcome && m.settingsPage == nil)
                m.origins = [.backup]
                m.continueGuide()
                try check(m.guide == .ready && m.startActions == [.backup])
                m.begin(.backup)
                try await settle()
                try check(m.startingBackup && window.attachedSheet != nil && m.guide == nil)
                m.startingBackup = false
                try await Task.sleep(for:.milliseconds(550))
                try check(window.attachedSheet == nil && m.origins.isEmpty && m.demo == demo)
            }
            window.orderOut(nil)
            print("PASS · first launch, minimum window, setup, help, version, replay and cancel backup in both libraries")
            return
        }
        if CommandLine.arguments.contains("--projects") {
            window.setContentSize(NSSize(width:1050,height:660))
            try m.store.prepareOriginals()
            let input = m.store.originals
            for id in 1...2 {
                try FileManager.default.copyItem(at:URL(fileURLWithPath:"Resources/Samples/\(id).jpg"),to:input.appendingPathComponent("\(id).jpg"))
            }
            let source = Source(name:"Mac 本机",groupID:.local,path:input.path,medium:.mac,managedLocation:.app)
            let mac = try await ScannerEngine.scan(source,cache:m.store.cache) { _ in }
            var cat = Catalog(demo:false,sources:[mac])
            cat.libraries[0].hotStorage = HotSettings(macID:mac.id)
            try m.store.save(cat)
            for demo in [true,false] {
                try m.openLibrary(demo,rememberSelection:false)
                try check(m.exportRequest == nil && m.cat.projects.allSatisfy { $0.name != "跨年精选" })
                try await setAppearance(demo ? .dark : .light)
                let key = demo ? "demo" : "personal"
                let ids = Set(m.visible.prefix(2).map(\.id))
                let project = MediaProject(name:"跨年精选",keepLocal:false)
                let other = MediaProject(name:"家庭影片")
                try m.saveProject(project,adding:ids)
                try m.saveProject(other)
                try check(ProjectDrag(m:m,ids:ids).add(to:other.id,in:m))
                m.openProject(project.id)
                try await settle()
                try check(m.visible.count == 2 && m.visible.allSatisfy { $0.belongs(to:other.id) && $0.retainedBy != nil })
                try check(m.visible.allSatisfy { $0.archiveProject == nil })
                let home = try ProjectArchive(m.cat,assets:m.all,ids:ids,project:project.id)
                try check(m.visible.allSatisfy { $0.archiveProject == nil })
                try m.commit(home.recorded)
                try check(m.visible.allSatisfy { $0.archiveProject == project.name })
                m.selected = ids.sorted().first
                try await settle()
                try capture("projects-"+key)
                for whole in [true,false] {
                    m.openExport([try require(ids.first)],project:whole ? project.id : nil)
                    try await Task.sleep(for:.milliseconds(540))
                    let view = try require(window.attachedSheet?.contentView)
                    try check(m.exportRequest?.items.count == (whole ? 2 : 1))
                    if CommandLine.arguments.contains("--snapshots") {
                        let rep = try require(view.bitmapImageRepForCachingDisplay(in:view.bounds))
                        view.cacheDisplay(in:view.bounds,to:rep)
                        let name = "build/qa-grid-export-"+key+(whole ? "-all" : "-picked")+".png"
                        try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:name))
                    }
                    m.exportRequest = nil
                    try await Task.sleep(for:.milliseconds(430))
                }
                try m.assignProject(other.id,to:ids,removing:true)
                try check(m.visible.count == 2 && m.visible.allSatisfy { !$0.belongs(to:other.id) && $0.archiveProject == project.name })
            }
            window.orderOut(nil)
            print("PASS · multiple projects, independent removal, export scopes, cancellation and library isolation")
            return
        }
        if CommandLine.arguments.contains("--workbench") {
            let revision = m.cat.current.revision
            let items = m.visible
            let original = m.cat.current.id
            let space = StorageCapacity(sampleMac:true)
            try check(space.room(after:50_000_000_000) == sizeText(78_000_000_000))
            try check(space.room(after:200_000_000_000) == "0 GB")
            func click(_ point:CGPoint) async throws {
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
            }
            func press(_ code:UInt16,_ chars:String,flags:NSEvent.ModifierFlags = []) async throws {
                let event = try require(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                    characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code))
                if !host.performKeyEquivalent(with:event) { window.sendEvent(event) }
                try await settle()
            }
            let surface = try require(find(host))
            let cell = try require(surface.cells[items[0].id])
            let firstPhotoTop = window.frame.height-surface.convert(cell,to:nil).maxY
            try check((120...200).contains(firstPhotoTop),"a separate top toolbar displaced the gallery: \(firstPhotoTop)")
            try await click(surface.convert(CGPoint(x:cell.midX,y:cell.midY),to:nil))
            try check(m.selected == items[0].id,"click selects the first item")
            try await press(124,"\u{f703}",flags:[.function,.numericPad])
            try check(m.selected == items[1].id,"arrow moves the active gallery item")
            try await press(49," ")
            try check(m.previewing,"space opens inline preview")
            try await press(53,"\u{1b}")
            try check(!m.previewing && m.selected == items[1].id,"return to same item")
            try await click(CGPoint(x:165,y:26))
            try check(m.settingsPage == .previews,"sidebar opens offline previews")
            m.settingsPage = nil
            try await settle()
            try await click(CGPoint(x:134,y:26))
            try check(KeptAppearance.saved(in:prefs) == .light,"sidebar appearance button")
            try await setAppearance(.dark)
            window.setContentSize(NSSize(width:1050,height:660))
            try await settle()
            try await click(CGPoint(x:window.frame.width-KeptUI.inspectorWidth-24-128,y:window.frame.height-47))
            try check(!surface.controls.isEmpty && surface.batch.isEmpty,"compact selection button")
            try await press(53,"\u{1b}")
            try check(surface.controls.isEmpty && m.selected == items[1].id,"cancel compact selection")
            window.setContentSize(NSSize(width:1290,height:825))
            try await settle()
            let toggle = CGPoint(x:window.frame.width-KeptUI.inspectorWidth-40,y:window.frame.height-95)
            try await click(toggle)
            try check(prefs.object(forKey:"galleryInspector") as? Bool == false && m.selected == items[1].id,"hide inspector")
            try capture("workbench-wide")
            prefs.set(true,forKey:"galleryInspector")
            prefs.set(true,forKey:"galleryFileInfo")
            try await settle()
            try capture("workbench-files")
            m.grid = false
            m.search = "8464"
            try await settle()
            let live = try require(m.visible.first { $0.stem == "IMG_8464" && $0.kind == .live })
            let list = try require(find(host))
            let row = try require(list.cells[live.id])
            try await click(list.convert(CGPoint(x:row.midX,y:row.midY),to:nil))
            try capture("workbench-list")
            try check(m.chosen?.stem == "IMG_8464" && m.chosen.flatMap { GalleryEvidence($0,year:m.current).warning } == "缺实况视频",
                      "list and inspector share missing video evidence")
            try await press(3,"f",flags:.command)
            try await press(124,"\u{f703}",flags:[.function,.numericPad])
            try check(m.search == "8464" && !m.previewing && m.selected == live.id,"search field keeps navigation keys")
            m.grid = true
            m.go(.favorites)
            try await settle()
            try await press(33,"[",flags:.command)
            try check(m.section == .all && m.search == "8464","back restores the query")
            try await press(30,"]",flags:.command)
            try check(m.section == .favorites,"forward restores favorites")
            m.go(.smart)
            try await settle()
            try await press(33,"[",flags:.command)
            try check(m.section == .favorites,"back from discovery")
            try await press(30,"]",flags:.command)
            try check(m.section == .smart,"forward to discovery")
            try await click(CGPoint(x:85,y:window.frame.height-94))
            try capture("workbench-libraries")
            try await press(53,"\u{1b}")
            try check(m.cat.current.id == original && m.cat.current.revision == revision,"browsing never changes library data")
            try m.openLibrary(false)
            try await settle()
            try check(!m.demo && m.selected == nil && m.search.isEmpty && m.all.isEmpty)
            try m.openLibrary(true)
            try await settle()
            try check(m.demo && m.cat.current.id == original && m.cat.current.revision == revision && m.section == .all)
            try await press(33,"[",flags:.command)
            try check(m.section == .all && m.search.isEmpty,"switching library discards history")
            window.orderOut(nil)
            print("PASS · gallery keyboard, inspector, evidence, navigation, library isolation")
            return
        }
        if CommandLine.arguments.contains("--video-skim") {
            window.acceptsMouseMovedEvents = true
            func exercise(_ key:String) async throws {
                m.go(.all)
                m.kind = .video
                try await settle()
                let id = try require(m.visible.first?.id)
                let surface = try require(find(host))
                let cell = try require(surface.cells[id])
                let rev = m.cat.current.revision
                let selection = m.selected
                func tracker(_ view:NSView) -> VideoTrackingView? {
                    if let t = view as? VideoTrackingView, t.convert(t.bounds,to:surface).intersects(cell) { return t }
                    return view.subviews.compactMap { tracker($0) }.first
                }
                let tracking = try require(tracker(host))
                try check(tracking.trackingAreas.count > 0 && tracking.hitTest(.zero) == nil)
                func move(_ x:CGFloat,_ stage:String) async throws -> Data {
                    // WindowServer doesn't generate tracking events off-screen.
                    // Deliver them directly to the thumbnail's installed owner.
                    let p = tracking.convert(CGPoint(x:tracking.bounds.width*x,y:tracking.bounds.midY),to:nil)
                    let movement = try require(NSEvent.mouseEvent(with:.mouseMoved,location:p,modifierFlags:[],
                        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                        context:nil,eventNumber:1,clickCount:0,pressure:0))
                    if x < 0 { tracking.mouseExited(with:movement) }
                    else { tracking.mouseMoved(with:movement) }
                    try await Task.sleep(for:.milliseconds(450))
                    try capture("skim-"+key+"-"+stage)
                    let rect = surface.convert(CGRect(x:cell.midX-24,y:cell.midY-15,width:48,height:30),to:host)
                    let rep = try require(host.bitmapImageRepForCachingDisplay(in:rect))
                    host.cacheDisplay(in:rect,to:rep)
                    return try require(rep.representation(using:.png,properties:[:]))
                }
                let before = try await move(-0.04,"cover")
                let left = try await move(0.08,"left")
                let right = try await move(0.89,"right")
                let end = try await move(-0.04,"exit")
                try check(left != right && end == before,"skim must change the picture and restore the cover")
                try check(m.selected == selection && m.panel == nil && m.cat.current.revision == rev)
                let p = surface.convert(CGPoint(x:cell.midX,y:cell.midY),to:nil)
                try send(.leftMouseDown,p)
                try send(.leftMouseUp,p)
                try await settle()
                try check(m.chosen?.id == id)
            }
            do {
                let videos = m.all.filter { $0.kind == .video }
                try check(videos.count == 6)
                for item in videos {
                    let preview = await VideoStrip.read(item,cache:m.store.cache,knownDuration:nil)
                    try check(preview?.frames.count == 40)
                }
            }
            try await exercise("demo")
            let sample = try require(Bundle.main.url(forResource:"13",withExtension:"mp4",subdirectory:"Samples"))
            let hash = try ScannerEngine.digest(sample)
            try FileManager.default.createDirectory(at:m.store.cache,withIntermediateDirectories:true)
            try FileManager.default.copyItem(at:sample,to:LocalPreview.movie(hash,in:m.store.cache))
            let still = try require(Bundle.main.url(forResource:"13",withExtension:"jpg",subdirectory:"Samples"))
            try FileManager.default.copyItem(at:still,to:LocalPreview.poster(hash,in:m.store.cache))
            var local = Source(name:"离线测试",groupID:.local,path:root.appendingPathComponent("offline").path,connected:false)
            local.copies = [CopyInfo(day:"2025-01-01",files:[Component(ext:"MOV",size:500000,hash:hash,file:"test.mov")])]
            let mac = Source(name:"Mac 本机",groupID:.local,path:m.store.originals.path,medium:.mac,managedLocation:.app)
            var library = Catalog(demo:false,sources:[mac,local])
            library.libraries[0].hotStorage = HotSettings(macID:mac.id)
            try m.store.save(library)
            try m.openLibrary(false)
            try await setAppearance(.light)
            window.setContentSize(NSSize(width:1050,height:660))
            try await exercise("personal")
            try m.openLibrary(true)
            try check(m.demo && m.all.allSatisfy { $0.id != hash })
            window.orderOut(nil)
            print("PASS · gallery mouse skimming, cover restore and no selection changes in both libraries")
            return
        }
        if CommandLine.arguments.contains("--gallery-search") {
            for _ in 0..<300 {
                if m.photoIndex.photos.count == m.photoIDs.count { break }
                try await Task.sleep(for:.milliseconds(100))
            }
            try await settle()
            let revision = m.cat.current.revision
            let folded = m.galleryResults
            print("Stacks",folded.stacks.count,"shown",folded.items.count,"total",folded.count)
            try check(folded.stacks.count == 19 && folded.items.count == 85 && folded.count == 109)
            try capture("search-stacks")
            prefs.set(24,forKey:"galleryColumns")
            try await settle()
            try capture("marks-compact")
            prefs.set(0,forKey:"galleryColumns")
            try await settle()
            let surface = try require(find(host))
            let cover = try require(folded.items.first { folded.stacks[$0.id] != nil && surface.cells[$0.id] != nil })
            let meta = try require(folded.stacks[cover.id])
            let cell = try require(surface.cells[cover.id])
            let hit = surface.convert(CGPoint(x:cell.minX+20,y:cell.maxY-18),to:nil)
            try send(.leftMouseDown,hit)
            try send(.leftMouseUp,hit)
            try await settle()
            try capture("search-expanded")
            try check(m.visible.count == 85+meta.count-1,"click the stack count")
            try await Task.sleep(for:.milliseconds(500))
            try send(.leftMouseDown,hit)
            try send(.leftMouseUp,hit)
            try await settle()
            try check(m.visible.count == 85 && m.panel == nil,"collapse a stack")
            let event = try require(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0))
            try check(host.performKeyEquivalent(with:event))
            try await settle()
            try check(surface.batch == Set(folded.items.map(\.id)),"hidden siblings cannot be selected")
            m.search = "今年的连拍"
            try await settle()
            let searched = try require(find(host))
            print("Search",m.visible.map(\.id),searched.batch.count,"selected")
            try check(m.visible.count == 6 && m.galleryResults.stacks.isEmpty && searched.batch.isEmpty,"Chinese query and selection reset")
            try capture("search-bursts")
            m.search = "没有备份的截图"
            try await settle()
            try check(m.visible.count == 4)
            try await setAppearance(.light)
            window.setContentSize(NSSize(width:1050,height:660))
            try await settle()
            try capture("search-narrow")
            let example = try require(m.compressedExample)
            m.findVersions(example)
            for _ in 0..<100 where m.pictureRequest != nil { try await Task.sleep(for:.milliseconds(50)) }
            try await settle()
            print("Matches",m.visible.map(\.id))
            let group = try require(m.photoIndex.groups.first { $0.contains(example.id) })
            try check(m.visible.first?.id == group.first && m.visible.contains { $0.id == example.id },"rank a compressed demo image")
            try capture("search-image")
            let query = m.pictureQuery?.id
            let url = try require(Bundle.main.url(forResource:"90",withExtension:"jpg",subdirectory:"Samples"))
            try check(m.acceptPicture([try require(NSItemProvider(contentsOf:url))]))
            for _ in 0..<100 where m.pictureRequest != nil { try await Task.sleep(for:.milliseconds(50)) }
            try await settle()
            try check(query != m.pictureQuery?.id && m.visible.contains { $0.id == "0" },"Finder provider reads local query")
            let ref = try require(m.visible.first { $0.id == "90" })
            m.findVersions(ref)
            for _ in 0..<100 where m.pictureRequest != nil { try await Task.sleep(for:.milliseconds(50)) }
            try check(m.pictureQuery?.assetID == "90" && m.visible.contains { $0.id == "91" })
            m.go(.all)
            try await settle()
            try check(m.visible.count == 85 && m.pictureQuery == nil && m.cat.current.revision == revision)
            try capture("search-narrow-stacks")
            let boat = try require(m.visible.first { $0.stem == "IMG_8515" })
            let grid = try require(find(host))
            let boatCell = try require(grid.cells[boat.id])
            let mark = grid.convert(CGPoint(x:boatCell.maxX-22,y:boatCell.maxY-17),to:nil)
            try send(.leftMouseDown,mark)
            try send(.leftMouseUp,mark)
            try await settle()
            try check(m.selected == boat.id && m.cat.current.revision == revision && !m.previewing,
                      "storage markers must not block thumbnail selection or change the library")
            try await setAppearance(.dark)
            try capture("marks-favorite")
            try await setAppearance(.light)
            func testRelations(_ original:String,_ small:String,_ key:String) async throws {
                func sheet(_ content:PhotoReviewRequest.Content,_ name:String) async throws {
                    m.openReview(content)
                    try await Task.sleep(for:.milliseconds(520))
                    let view = try require(window.attachedSheet?.contentView)
                    if CommandLine.arguments.contains("--snapshots") {
                        let rep = try require(view.bitmapImageRepForCachingDisplay(in:view.bounds))
                        view.cacheDisplay(in:view.bounds,to:rep)
                        try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:"build/qa-grid-review-"+key+"-"+name+".png"))
                    }
                    m.photoReview = nil
                    try await Task.sleep(for:.milliseconds(420))
                }
                m.go(.smart)
                m.smartPage = .discover
                try await settle()
                try capture("review-"+key+"-discover")
                let pair = try require(m.relations.pairs.first { $0.source == original && $0.variant == small })
                let item = try require(m.relations.items[small])
                try await sheet(.versions([pair]),"pair")
                try m.decideVersion(source:original,variant:small,linked:true,token:LibraryEditToken(m.cat))
                let hint = try require(m.relations.suggestions[small])
                try await sheet(.time(m.relations.repairs.compactMap { m.relations.items[$0.id] },suggestions:true),"repair")
                try await sheet(.time([item],suggestions:false),"manual")
                try await sheet(.time([item,try require(m.relations.items[original])],suggestions:false),"batch")
                try m.editCaptures([small:hint.value],token:LibraryEditToken(m.cat))
                try check(m.relations.items[small]?.stamp == hint.value && m.relations.suggestions[small] == nil)
                try m.undoCaptureEdit(LibraryEditToken(m.cat))
                try check(m.relations.items[small]?.stamp == item.stamp && m.relations.confirmed.contains(original))
                m.go(.all)
            }
            try await testRelations("73","317","demo")
            // Reuse the same artwork under non-sample IDs in an offline personal library.
            let original = String(repeating:"a",count:64), small = String(repeating:"b",count:64)
            var local = Source(name:"测试图库",groupID:.local,path:root.appendingPathComponent("offline").path,connected:false)
            try FileManager.default.createDirectory(at:m.store.cache,withIntermediateDirectories:true)
            for (id,photo) in [(original,"73"),(small,"317")] {
                let file = try require(Bundle.main.url(forResource:photo,withExtension:"jpg",subdirectory:"Samples"))
                try FileManager.default.copyItem(at:file,to:LocalPreview.poster(id,in:m.store.cache))
                let component = Component(ext:"JPG",size:id == original ? 900_000 : 90_000,hash:id,file:"IMG_"+photo+".jpg")
                local.copies.append(CopyInfo(day:"2025-07-02",files:[component],captureClock:id == original ? "08:15:46" : nil))
            }
            let mac = Source(name:"Mac 本机",groupID:.local,path:m.store.originals.path,medium:.mac,managedLocation:.app)
            var personal = Catalog(demo:false,sources:[mac,local])
            personal.libraries[0].hotStorage = HotSettings(macID:mac.id)
            try m.store.save(personal)
            try m.openLibrary(false)
            for _ in 0..<100 where m.photoIndex.photos.count != 2 { try await Task.sleep(for:.milliseconds(100)) }
            try await settle()
            try check(!m.demo && !m.hotSetupRequired && m.visible.map(\.id) == [original] && m.compressedExample?.id == small,"offline personal stack")
            let personalGrid = try require(find(host))
            let first = try require(personalGrid.cells[original])
            let badge = personalGrid.convert(CGPoint(x:first.minX+20,y:first.maxY-18),to:nil)
            try send(.leftMouseDown,badge)
            try send(.leftMouseUp,badge)
            try await settle()
            try check(m.visible.count == 2)
            m.search = "2025年夏天的照片"
            try await settle()
            try check(m.visible.count == 2 && m.galleryResults.stacks.isEmpty)
            m.findVersions(try require(m.compressedExample))
            for _ in 0..<100 where m.pictureRequest != nil { try await Task.sleep(for:.milliseconds(50)) }
            try await settle()
            try check(m.pictureQuery?.assetID == small && m.visible.map(\.id) == [original,small])
            try capture("search-personal")
            try check(m.relations.confirmed.isEmpty)
            try await setAppearance(.dark)
            try await testRelations(original,small,"personal")
            try m.openLibrary(true)
            try check(m.relations.confirmed == ["73","317"] && m.photoReview == nil)
            try check(m.demo && m.pictureQuery == nil && m.search.isEmpty && m.expandedStacks.isEmpty && m.all.count == 109)
            window.orderOut(nil)
            print("PASS · stacks and visible selection, Chinese filters, demo, Finder and library picture lookups without imports")
            return
        }
        if CommandLine.arguments.contains("--scrollbars") {
            try checkScrolls("gallery")
            m.go(.smart)
            if CommandLine.arguments.contains("--snapshots") {
                for _ in 0..<120 {
                    if m.photoIndex.photos.count == m.photoIDs.count { break }
                    try await Task.sleep(for:.milliseconds(150))
                }
            }
            window.setContentSize(NSSize(width:1050,height:660))
            try await settle()
            try checkScrolls("discover")
            let main = try require(scrolls(host).max { $0.bounds.width < $1.bounds.width })
            try check(main.hasVerticalScroller && main.verticalScroller?.controlSize == .small,"missing draggable scroller")
            try capture("scroll-discover")
            let width = main.contentSize.width
            main.contentView.scroll(to:NSPoint(x:0,y:120))
            main.reflectScrolledClipView(main.contentView)
            try await settle()
            try check(main.documentVisibleRect.minY > 0 && abs(width-main.contentSize.width) < 1,"scroll or layout shift")
            try capture("scroll-moving")
            // Simulate AppKit resetting styles when a pointing device changes.
            main.scrollerStyle = .legacy
            NotificationCenter.default.post(name:NSScroller.preferredScrollerStyleDidChangeNotification,object:nil)
            try await settle()
            try checkScrolls("input change")
            try await setAppearance(.light)
            m.smartPage = .cleanup
            try await settle()
            try checkScrolls("cleanup")
            try capture("scroll-cleanup")
            m.managing = true
            try await settle()
            try checkScrolls("storage")
            m.settingsPage = .previews
            try await settle()
            try checkScrolls("settings")
            window.orderOut(nil)
            print("PASS · overlay scrollers, available width, scrolling and input changes")
            return
        }
        if CommandLine.arguments.contains("--choices") {
            try await testChoices()
            let mac = Source(name:"Mac 本机",groupID:.local,path:m.store.originals.path,medium:.mac,managedLocation:.app)
            var library = Catalog(demo:false,sources:[mac])
            try m.commit(library)
            try await settle()
            try capture("choice-setup")
            library.libraries[0].hotStorage = HotSettings(macID:mac.id)
            try m.commit(library)
            m.settingsPage = .storage
            for mode in [KeptAppearance.dark,.light] {
                if mode == .light { window.setContentSize(NSSize(width:1050,height:660)) }
                try await setAppearance(mode)
                try capture("choices-"+mode.rawValue)
            }
            window.orderOut(nil)
            return
        }
        func checkStorageLinks() async throws {
            let revision = m.cat.current.revision
            m.managing = false
            m.organizing = true
            try await settle()
            m.settingsPage = .storage
            try await settle()
            let point = CGPoint(x:1096,y:window.frame.height-61)
            try send(.leftMouseDown,point)
            try send(.leftMouseUp,point)
            try await settle()
            try check(m.settingsPage == nil && m.managing && !m.organizing,"settings should open storage over workspace")
            // A saved, due audit is handled by the scheduler. Showing the report
            // should only read its state, without simulating a click on the toggle.
            let token = m.auditToken
            prefs.set(true,forKey:m.auditKey)
            let report = NSHostingView(rootView:StorageInsightView(m:m).buttonStyle(.plain))
            let sheet = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:720,height:550),
                                 styleMask:[.borderless],backing:.buffered,defer:false)
            sheet.appearance = NSAppearance(named:m.demo ? .darkAqua : .aqua)
            sheet.contentView = report
            sheet.orderBack(nil)
            try await settle()
            var seen = Set<Data>()
            try check(StorageInsightView.Page.allCases.map(\.rawValue) == ["待处理","空间建议","原件校验"],
                      "storage check tasks and order")
            let pages = ["risks","space","verify"]
            let segmentWidth = (report.bounds.width - 48) / CGFloat(pages.count)
            for (index,key) in pages.enumerated() {
                if index > 0 {
                    let center = CGPoint(x:24 + (CGFloat(index) + 0.5) * segmentWidth,y:459)
                    for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                        sheet.sendEvent(try require(NSEvent.mouseEvent(with:type,location:center,
                            modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:sheet.windowNumber,
                            context:nil,eventNumber:1,clickCount:1,pressure:1)))
                    }
                    try await settle()
                }
                // The content below the tab bar, not just the active segment, has to change.
                let rect = NSRect(x:0,y:150,width:720,height:230)
                let crop = try require(report.bitmapImageRepForCachingDisplay(in:rect))
                report.cacheDisplay(in:rect,to:crop)
                seen.insert(try require(crop.representation(using:.png,properties:[:])))
                if CommandLine.arguments.contains("--snapshots") {
                    let rep = try require(report.bitmapImageRepForCachingDisplay(in:report.bounds))
                    report.cacheDisplay(in:report.bounds,to:rep)
                    let file = "build/qa-check-"+(m.demo ? "demo-" : "personal-")+key+".png"
                    try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:file))
                }
            }
            try check(seen.count == pages.count,"storage check separates risks, space and audit")
            try check(m.auditToken == token && m.cat.current.revision == revision && prefs.bool(forKey:m.auditKey),
                      "displaying storage report must not start an audit or change settings")
            sheet.orderOut(nil)
            prefs.removeObject(forKey:m.auditKey)
            print("PASS · workspace to storage via settings, passive audit report")
        }
        func checkOfflineBackup(_ group:GroupID,_ key:String) async throws {
            let saved = m.cat
            let mounts = m.backupMounts
            let size = host.bounds.size
            let index = try require(saved.sources.firstIndex { $0.groupID == group })
            var sample = saved
            let root = "/Volumes/Kept-QA-Share"
            if sample.demo {
                sample.sources[index].connected = false
            } else {
                sample.sources[index].path = root+"/Album"
                sample.sources[index].connected = true
                m.backupMounts = PreviewMounts(entries:[.init(root:"/",local:true),.init(root:root,local:false)])
                let cloud = BackupLayer.cold.draft(.cloud)
                sample.groups.append(cloud)
                for _ in 0..<2 {
                    sample.sources.append(Source(name:"阿里云盘",groupID:cloud.id,connected:false,medium:.cloud))
                }
            }
            m.apply(sample)
            window.setContentSize(NSSize(width:1050,height:660))
            try await settle()
            func state() -> BackupConnection { BackupConnection(m.cat.sources[index],demo:m.demo,mounts:m.backupMounts) }
            if !m.demo {
                try check(state() == .mounted)
                try capture(key+"-mounted")
                m.volumeRemoved(root)
                try await settle()
            }
            try check(state() == .offline && m.cat.sources[index].hasCheckRecord)
            try capture(key+"-offline")
            try await setAppearance(.light)
            try capture(key+"-offline-light")
            try await setAppearance(.dark)
            if m.demo {
                sample.sources[index].connected = true
                m.apply(sample)
            } else {
                m.backupMounts = PreviewMounts(entries:[.init(root:"/",local:true),.init(root:root,local:false)])
            }
            try await settle()
            try check(state() == (m.demo ? .simulatedOnline : .mounted) && m.job == nil &&
                      m.cat.current.revision == saved.current.revision,"mount changes must not start a check")
            m.apply(saved)
            m.backupMounts = mounts
            window.setContentSize(size)
            try await settle()
            print("PASS · offline and remounted backup with previous check retained")
        }
        func checkBackupPages(_ name:String) async throws {
            // Let the preceding add-location notice expire before checking for
            // status changes caused by navigation itself.
            for _ in 0..<16 {
                if m.status.isEmpty { break }
                try await settle()
            }
            try check(m.status.isEmpty,"expected the preceding notice to expire")
            let revision = m.cat.current.revision
            let status = m.status
            let token = m.auditToken
            var pages = Set<Data>()
            for (x,y,key) in [(535.0,557.0,name),(393.0,185.0,name+"-tools"),(503.0,185.0,name+"-settings"),(271.0,185.0,name)] {
                let point = CGPoint(x:x,y:window.frame.height-y)
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
                try check(m.managing && !m.previewing && m.groupFilter == nil && !m.importing)
                try check(m.status == status && m.job == nil && m.cat.current.revision == revision && m.auditToken == token,
                          "backup navigation cannot trigger a scan or alter records")
                try capture(key)
                if x != 271 {
                    let rect = NSRect(x:230,y:window.frame.height/2-100,width:500,height:180)
                    let rep = try require(host.bitmapImageRepForCachingDisplay(in:rect))
                    host.cacheDisplay(in:rect,to:rep)
                    pages.insert(try require(rep.representation(using:.png,properties:[:])))
                }
            }
            try check(pages.count == 3,"backup results, tools, and settings must be separate pages")
        }
        func checkLocationRows(_ group:GroupID,_ name:String) async throws {
            let saved = m.cat
            var fixture = saved
            let first = try require(fixture.sources.first { $0.groupID == group })
            if fixture.sources.filter({ $0.groupID == group }).count == 1 {
                fixture.sources.append(Source(name:first.name,groupID:group,connected:false,medium:first.medium))
            }
            let second = try require(fixture.sources.lastIndex { $0.groupID == group })
            fixture.sources[second].name = first.name
            m.apply(fixture)
            try await settle()
            try check(m.cat.backupLocationName(fixture.sources[second]) == first.name+"（2）")
            func click(_ x:CGFloat,_ y:CGFloat) async throws {
                let point = CGPoint(x:x,y:window.frame.height-y)
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
            }
            let size = host.bounds.size
            try await click(503,185)
            window.setContentSize(NSSize(width:1050,height:660))
            try await settle()
            try capture(name+"-locations")
            // Both location actions must work directly, without opening a picker.
            for (index,y) in [312.0,385.0].enumerated() {
                try await click(window.frame.width-100,y)
                try await settle()
                let sheet = try require(window.attachedSheet)
                let view = try require(sheet.contentView)
                try check(sheet.firstResponder is NSTextView,"location removal must require confirmation")
                if CommandLine.arguments.contains("--snapshots") {
                    let rep = try require(view.bitmapImageRepForCachingDisplay(in:view.bounds))
                    view.cacheDisplay(in:view.bounds,to:rep)
                    let file = "build/qa-grid-\(name)-remove-\(index+1).png"
                    try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:file))
                }
                for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                    sheet.sendEvent(try require(NSEvent.mouseEvent(with:type,location:CGPoint(x:view.bounds.width-162,y:41),
                        modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:sheet.windowNumber,
                        context:nil,eventNumber:1,clickCount:1,pressure:1)))
                }
                try await settle()
                try await settle()
                try check(window.attachedSheet == nil && m.cat.current.revision == saved.current.revision &&
                          m.cat.sources.map(\.id) == fixture.sources.map(\.id),"cancel must keep both locations")
            }
            window.setContentSize(size)
            try await click(271,185)
            m.apply(saved)
            try await settle()
            print("PASS · same-name location rows, separate removal prompts and cancellation")
        }
        func checkBackupRename(_ group:GroupID,_ key:String) async throws {
            let before = m.cat
            let title = before.backupTitle(group)
            let count = before.sources.filter { $0.groupID == group }.count
            let updated = count == 1 ? "家庭 NAS" : "家庭影像"
            func click(_ x:CGFloat,_ y:CGFloat) async throws {
                let point = CGPoint(x:x,y:window.frame.height-y)
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
            }
            try await click(503,185)
            for save in [false,true] {
                try await click(510,433+CGFloat(count-1)*73)
                try await settle()
                let sheet = try require(window.attachedSheet)
                let field = try require(sheet.firstResponder as? NSTextView)
                try check(field.string == title,"rename should start with the backup title")
                field.selectAll(nil)
                field.insertText(updated,replacementRange:field.selectedRange())
                try await settle()
                if save && CommandLine.arguments.contains("--snapshots") {
                    let view = try require(sheet.contentView)
                    let rep = try require(view.bitmapImageRepForCachingDisplay(in:view.bounds))
                    view.cacheDisplay(in:view.bounds,to:rep)
                    let file = "build/qa-grid-\(key)-rename.png"
                    try require(rep.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:file))
                }
                let button = CGPoint(x:sheet.frame.width-(save ? 50 : 112),y:41)
                for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                    sheet.sendEvent(try require(NSEvent.mouseEvent(with:type,location:button,modifierFlags:[],
                        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:sheet.windowNumber,
                        context:nil,eventNumber:1,clickCount:1,pressure:1)))
                }
                try await settle()
                try await settle()
                try check(window.attachedSheet == nil && m.cat.backupTitle(group) == (save ? updated : title))
                try check(m.cat.current.revision == before.current.revision+(save ? 1 : 0) &&
                          m.cat.sources.map(\.name) == before.sources.map(\.name) && m.job == nil)
            }
            try capture(key+"-renamed")
            try await click(271,185)
            print("PASS · backup rename, cancel, save and unchanged locations")
        }
        func checkStorageRisk(_ name:String) async throws {
            let before = m.storageSafety.count
            try check(before > 0 && m.storageSafety.total == m.all.filter { $0.deleted == nil }.count)
            for (x,y) in [(window.frame.width-100,131.0),(270.0,42.0)] {
                let point = CGPoint(x:x,y:window.frame.height-y)
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
                try check(m.managing && m.storageSafety.count == before && !m.importing)
                if y > 50 { try capture(name+"-risks") }
            }
        }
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
            try await checkStorageLinks()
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
            try await checkStorageRisk("personal")
            let saved = m.cat
            var healthy = saved
            let target = BackupLayer.backup.draft(.network)
            healthy.groups.append(target)
            healthy.sources = [mac,Source(name:"独立备份",groupID:target.id,path:"/Volumes/QA-Only/Album",
                                         connected:false,copies:mac.copies,medium:.network)]
            m.apply(healthy)
            try await settle()
            try check(m.storageSafety.count == 0 && m.storageSafety.protected == 5)
            try capture("storage-safe")
            try await checkOfflineBackup(target.id,"personal")
            m.apply(saved)
            try await settle()
            try check(m.storageSafety.count == 11 && m.storageSafety.groups[.review]?.count == 6)
            print("PASS · compact safety status with an offline verified copy and refreshed risks after switching")
            m.settingsPage = .storage
            try check(Set(m.existingLocations.map(\.id)) == [photos.id,disk.id])
            try m.withdrawDirectory(disk.id)
            try check(m.undoDirectory?.id == disk.id && m.existingLocations.map(\.id) == [photos.id])
            try await settle()
            try capture("storage-paths-small")
            try m.restoreDirectory()
            try check(m.undoDirectory == nil && m.existingLocations.count == 2)
            window.setContentSize(NSSize(width:1050,height:890))
            try await settle()
            try capture("storage-paths")
            m.settingsPage = nil
            window.setContentSize(NSSize(width:1050,height:660))
            try await settle()
            print("PASS · storage settings preserve linked library paths and undo removal")
            try check(m.cat.visibleBackups.isEmpty)
            for step in 0...2 {
                let cloudID = step == 2 ? m.cat.visibleBackups.last?.id : nil
                let file = root.appendingPathComponent(["绿联 NAS.json","阿里云盘.json","百度网盘.json"][step])
                let valid = Data(#"[{"Path":"album/test.jpg","Size":888}]"#.utf8)
                try valid.write(to:file)
                let setup = NSHostingView(rootView:BackupSetup(m:m,joining:cloudID,choose:{ _ in file }))
                let sheet = NSWindow(contentRect:NSRect(origin:CGPoint(x:-5000,y:-5000),size:setup.fittingSize),
                                     styleMask:[.borderless],backing:.buffered,defer:false)
                sheet.isReleasedWhenClosed = false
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
                    guard sheet.isVisible else { return }
                    sheet.setContentSize(setup.fittingSize)
                    try await settle()
                }
                try snapshot("initial")
                let count = m.cat.groups.count
                if step == 0 {
                    try check(BackupServer.address("192.168.0.2/Photos")?.host == "192.168.0.2")
                    try check(BackupServer.address("smb://user:pass@host/share") == nil)
                    try check(BackupServer.address("https://host") == nil)
                    try await clickSetup(88,setup.bounds.height-41)
                    try snapshot("server")
                    try await clickSetup(38,40)
                    sheet.appearance = NSAppearance(named:.aqua)
                    try await settle()
                    try snapshot("light")
                    sheet.appearance = NSAppearance(named:.darkAqua)
                    try await settle()
                    try await clickSetup(100,196)
                    try snapshot("login")
                    try await clickSetup(38,40)
                    try check(m.cat.groups.count == count && m.cat.visibleBackups.isEmpty,"back from login leaves no cloud placeholder")
                }
                try await clickSetup(100,step == 2 ? 259 : 321)
                try snapshot("chosen")
                try check(m.cat.groups.count == count,"no registration before the first check")
                if step == 0 {
                    try await clickSetup(67,setup.bounds.height-41)
                    try snapshot("advanced")
                    try await clickSetup(67,setup.bounds.height-41)
                    try Data("bad listing".utf8).write(to:file)
                    try await clickSetup(452,setup.bounds.height-41)
                    try snapshot("failure")
                    try check(m.cat.visibleBackups.isEmpty && !m.busy,"failed reads leave no backup")
                    try valid.write(to:file)
                }
                try await clickSetup(452,setup.bounds.height-41)
                try check(!sheet.isVisible,"successful first check closes the form")
                try check(m.cat.groups.count == count+(step == 2 ? 0 : 1) && !m.busy,"register after reading the isolated inventory")
                try check(m.cat.visibleBackups.count == min(step+1,2))
                if step == 0 {
                    var nas = m.cat
                    let index = try require(nas.sources.indices.last)
                    nas.sources[index].name = "绿联 NAS"
                    nas.sources[index].inventory = nil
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
                let point = CGPoint(x:window.frame.width-93,y:window.frame.height-204)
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
            try await setAppearance(.light)
            try await settle()
            try capture("storage-light")
            try await checkBackupPages("shared")
            try await checkLocationRows(shared.id,"personal")
            try await checkBackupRename(shared.id,"personal")
            let back = CGPoint(x:260,y:window.frame.height-47)
            try send(.leftMouseDown,back)
            try send(.leftMouseUp,back)
            try await settle()
            try check(m.managing && !m.importing && m.cat.visibleBackups.count == 2)
            try capture("personal-renamed-overview")
            try await setAppearance(.dark)
            try await settle()
            try await testBackupRemoval(BackupRemoval(title:m.cat.backupTitle(shared.id),
                sources:m.cat.sources.filter { $0.groupID == shared.id },library:m.cat.current.id,
                revision:m.cat.current.revision,whole:true,disappearing:2))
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
        if CommandLine.arguments.contains("--usage") {
            window.setContentSize(NSSize(width:1050,height:660))
            for demo in [true,false] {
                try m.openLibrary(demo,rememberSelection:false)
                if !demo { try m.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3) }
                try await setAppearance(demo ? .dark : .light)
                m.search = "test"
                m.search = "tests"
                let dir = m.store.root.deletingLastPathComponent().appendingPathComponent("in-place-"+UUID().uuidString)
                defer { if !demo { try? FileManager.default.removeItem(at:dir) } }
                if !demo {
                    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                    try FileManager.default.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:dir.appendingPathComponent("1.jpg"))
                }
                let draft = try m.referenceDraft(dir)
                let review = try await FolderReview.prepare(draft,projects:[],catalog:m.cat,existing:m.all,cache:m.store.cache) { _ in }
                try m.confirmFolder(review)
                try check(m.existingLocations.contains { $0.id == draft.id } && !m.cat.acceptsImport(draft))
                try m.withdrawDirectory(draft.id)
                if !demo { try check(FileManager.default.fileExists(atPath:dir.appendingPathComponent("1.jpg").path)) }
                m.track(.transfer,.imports,.failed)
                m.settingsPage = .usage
                try await settle()
                try check(m.usage.rows.filter { $0.feature == .search }.first?.count == 1)
                try capture(demo ? "usage-demo" : "usage-personal")
                // Exercise the same opt-in switch without contacting a server.
                var automation = m.cat
                let nasGroup = StorageGroup(name:"家庭 NAS",tier:.disaster,scope:.all,medium:.network)
                let nasSource = Source(name:"家庭 NAS",groupID:nasGroup.id,path:"/Volumes/Kept-UI-\(UUID().uuidString)/照片",medium:.network,backupFolder:true)
                automation.groups.insert(nasGroup,at:0)
                automation.sources.append(nasSource)
                try m.commit(automation)
                var binding = BackupGrant(path:nasSource.path,volume:nasSource.id,inode:0)
                binding.automatic = true
                m.saveGrant(binding,for:nasSource)
                m.settingsPage = .automation
                try await settle()
                try check(m.grant(nasSource)?.nas == nil && m.nasMounts.isEmpty)
                try capture(demo ? "automation-demo" : "automation-personal")
                m.settingsPage = nil
            }
            window.orderOut(nil)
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
                try await setAppearance(mode)
                try check(m.selected == selected && m.settingsPage == .previews && m.cat.current.revision == revision)
                try capture("appearance-"+mode.rawValue)
            }
            m.settingsPage = nil
            try await setAppearance(.light)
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
            try await checkStorageLinks()
            try await settle()
            try capture("storage")
            let devices = StorageDeviceSection.sections(in:m.cat,disks:[],group:.local)
            try check(devices.count == 2 && devices[0].mac && devices[0].online && !devices[1].online)
            try check(m.cat.hotSettings == nil && m.cat.visibleBackups.map(\.id) == [.cloud,.nas])
            func clickStorage(_ x:CGFloat,_ y:CGFloat) async throws {
                let point = CGPoint(x:x,y:window.frame.height-y)
                try send(.leftMouseDown,point)
                try send(.leftMouseUp,point)
                try await settle()
            }
            try capture("demo-overview")
            try await checkOfflineBackup(.nas,"demo")
            try await checkStorageRisk("demo")
            try await clickStorage(1160,345)
            try check(StorageDeviceSection.sections(in:m.cat,disks:[],group:.local).last?.online == true,
                      "the sample disk must be a separate, interactive device card")
            try check(m.demo && m.disks.isEmpty && m.cat.hotSettings == nil)
            try await clickStorage(1210,46)
            try check(m.settingsPage == .storage,"both libraries open daily storage settings")
            try capture("demo-storage-settings")
            m.settingsPage = nil
            window.setContentSize(NSSize(width:1050,height:660))
            try await setAppearance(.light)
            try await settle()
            try checkScrolls("resized storage")
            try capture("demo-storage-small")
            window.setContentSize(NSSize(width:1290,height:825))
            try await setAppearance(.dark)
            try await settle()
            try await checkBackupPages("nas")
            try await checkLocationRows(.nas,"demo")
            try await checkBackupRename(.nas,"demo")
            try await clickStorage(1205,116)
            try check(m.status.contains("NAS") && m.job == nil && m.demo,"only recheck the demo catalog")
            try capture("rechecked")
            try await clickStorage(260,47)
            try capture("backup-return")
            try check(m.managing && m.groupFilter == nil && !m.importing)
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
            try check(titles.contains("导出所选原片…") && titles.contains("将 2 项移入回收站…"),"batch trash menu")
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
        try await click(CGPoint(x:window.frame.width-KeptUI.inspectorWidth-24-135,y:window.frame.height-47))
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
        try check(photo.window === window && photo.convert(photo.bounds,to:nil).minX >= KeptUI.sidebarWidth,"sidebar stays visible")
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
        if items[2].kind == .video {
            try await settle()
            try check(canvas(window.contentView) == nil,"a playable video replaces the photo canvas")
        } else {
            try check(try require(canvas(window.contentView)).control.scale == 1,"reset on navigation")
        }
        try await key("\u{f702}",123,[.function,.numericPad])
        try check(m.selected == items[1].id,"left arrow expected \(items[1].id), got \(m.selected ?? "nil")")
        try check(try require(canvas(window.contentView)).control.scale == 1,"restore photo at fit after navigation")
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
