import AppKit
import SwiftUI

// Tests/UI/run-import-grouping.sh --output build/import-grouping
// The source, indexed files and posters are scanned in a temporary library.
// Only device metadata and capacities are simulated. No migration is executed.
@main @MainActor struct ImportGroupingTests {
    static func main() async throws {
        NSApplication.shared.appearance = NSAppearance(named:.darkAqua)
        let fm = FileManager.default
        let suite = "Kept-ImportGrouping-"+UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(suite)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer {
            try? fm.removeItem(at:root)
            defaults.removePersistentDomain(forName:suite)
        }
        let output:URL
        if let i = CommandLine.arguments.firstIndex(of:"--output") {
            guard i+1 < CommandLine.arguments.count else { throw CatalogError("请指定截图目录。") }
            output = URL(fileURLWithPath:CommandLine.arguments[i+1],isDirectory:true)
            try fm.createDirectory(at:output,withIntermediateDirectories:true)
        } else { output = root }

        let work = root.appendingPathComponent("Mac 本机")
        let disk = root.appendingPathComponent("移动硬盘 HD1")
        let card = root.appendingPathComponent("旅行照片")
        for dir in [work,disk,card] { try fm.createDirectory(at:dir,withIntermediateDirectories:false) }
        func copy(_ sample:Int,_ directory:URL,_ month:String,_ day:Int) throws {
            let file = directory.appendingPathComponent(month+String(format:"-%02d.jpg",day))
            try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/\(sample).jpg"),to:file)
        }
        try copy(26,work,"2022-01",1)
        let existing = [1,3,4,8,10,13,18,19,21,23,28,29,30,31]
        for (i,sample) in existing.enumerated() {
            try copy(sample,work,"2026-07",i+1)
            try copy(sample,card,"2026-07",i+1)
        }
        try copy(existing[7],card,"2026-08",1) // Also a repeat within this batch.
        for (i,sample) in [12,14,16].enumerated() {
            try copy(sample,work,"2026-09",i+1)
            try copy(sample,card,"2026-09",i+1)
        }
        for (i,sample) in [0,7,9,11,15,17,25,5,22,24,2,6].enumerated() {
            try copy(sample,card,i < 8 ? "2026-10" : "2024-05",i+1)
        }

        let store = try Storage(root:root.appendingPathComponent("library"))
        let staged = try StagedPreviews(cache:store.cache)
        func scan(_ directory:URL,_ medium:Medium) async throws -> Source {
            let source = Source(name:directory.lastPathComponent,groupID:.local,path:directory.path,medium:medium)
            return try await ScannerEngine.scan(source,cache:staged.root,forImport:true,localInputOnly:true) { _ in }
        }
        let mac = try await scan(work,.mac)
        let external = try await scan(disk,.disk)
        let input = try await scan(card,.disk)
        let recent = input.copies.filter { $0.day.hasPrefix("2026-10") }
        precondition(recent.count == 8)
        let reserve:Int64 = 50_000_000_000
        let settings = HotSettings(macID:mac.id,diskIDs:[external.id],recentMonths:6,reserveBytes:reserve)
        var catalog = Catalog(demo:false,sources:[mac,external])
        for copy in mac.copies where copy.day.hasPrefix("2026-09") { catalog.deleted[copy.id] = Date() }
        catalog.libraries[0].hotStorage = settings
        try store.save(catalog)
        let model = try Model(store,sample:false,defaults:defaults)

        // The Mac is short by exactly the smallest recent photo. Moving one
        // older original makes all eight fit. Unchecking one avoids the move.
        let sizes = recent.map { $0.files[0].size }
        let free = reserve + sizes.reduce(0,+) - sizes.min()!
        let targets = try [
            HotTarget(source:mac,identity:DirectoryIdentity(work.path),
                      volume:.init(id:mac.id,total:512_000_000_000,free:free,reserve:reserve)),
            HotTarget(source:external,identity:DirectoryIdentity(disk.path),
                      volume:.init(id:external.id,total:1_000_000_000_000,free:700_000_000_000,reserve:reserve))
        ]
        let session = try HotSession(catalog:model.cat,settings:settings,input:DirectoryIdentity(card.path),
                                     source:input,targets:targets,previews:staged,skipped:[],
                                     recentSince:"2026-06-01",project:nil)
        // The header lists registered packages. Present synthetic device names
        // in memory only, keeping the scanner and session on temporary paths.
        var display = model.cat
        display.sources[0].managedLocation = .app
        display.sources[0].path = store.originals.path
        display.sources[1].managedLocation = .package
        display.sources[1].diskUUID = UUID().uuidString
        display.sources[1].path = "/Volumes/"+suite+"/"+ManagedLocation.packageName
        model.apply(display)
        precondition(model.cat.hotSettings == settings)
        let flow = ImportFlow()
        flow.usePreview(session)
        precondition(flow.sections.map(\.id) == [.duplicates,.deleted,.suggested])
        let repeated = flow.sections[0].rows, deleted = flow.sections[1].rows, fresh = flow.sections[2].rows
        precondition(repeated.count == 15 && repeated.allSatisfy { $0.kind == .duplicate && !$0.allowed })
        precondition(deleted.count == 3 && Set(deleted.map { $0.incoming.id }) == Set(catalog.deleted.keys))
        precondition(deleted.allSatisfy { $0.kind == .removed && !$0.allowed })
        precondition(fresh.count == 12 && fresh.allSatisfy { $0.kind == .fresh })
        for row in repeated + deleted { flow.toggle(row) }
        precondition(flow.selected == Set(fresh.map(\.id)))
        print("PASS · duplicates and deleted photos lead the preview and stay excluded from the new photo grid")

        let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:990,height:690),
                              styleMask:[.borderless],backing:.buffered,defer:false)
        let host = NSHostingView(rootView:ImportCenter(m:model,flow:flow)
            .frame(width:990,height:690).defaultAppStorage(defaults)
            .preferredColorScheme(.dark).buttonStyle(.plain).tint(.accentInk))
        host.sizingOptions = []
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        @MainActor func capture(_ name:String) async throws {
            try await Task.sleep(for:.milliseconds(450))
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
        }
        @MainActor func checkAllocation(macCount:Int,diskCount:Int,moves:Int) {
            guard let plan = flow.distribution else { preconditionFailure("Missing storage allocation") }
            precondition(plan.unplaced.isEmpty && plan.moveCount == moves)
            precondition(plan.incoming[mac.id]?.count == macCount && plan.incoming[external.id]?.count == diskCount)
            let placed = plan.incoming.values.flatMap { $0 }
            precondition(Set(placed.map(\.id)) == flow.selected)
            precondition(HotDistribution.bytes(placed) == ImportSummary(rows:flow.rows,selected:flow.selected).bytes)
            for row in flow.rows {
                let place = flow.allocation?.placement(row.id,balance:flow.balance)
                if !flow.selected.contains(row.id) { precondition(place == nil); continue }
                guard let place else { preconditionFailure("Missing preview destination") }
                let actual = plan.incoming[place.target.id]?.first { $0.id == row.id }
                precondition(actual?.writes.map(\.relative) == place.row.writes.map(\.relative))
            }
            if moves > 0 { precondition(plan.moves[external.id]?.first?.incoming.day == "2022-01-01") }
        }
        let recentRow = fresh.first { $0.incoming.day.hasPrefix("2026-10") }!
        precondition(flow.balance && flow.allocation?.direct != nil)
        checkAllocation(macCount:8,diskCount:4,moves:1)
        try await capture("grouped")
        flow.balance = false
        checkAllocation(macCount:7,diskCount:5,moves:0)
        try await capture("no-migration")

        // Removing a photo temporarily eliminates the need to migrate. The
        // opt-out must survive both that recalculation and restoring the photo.
        flow.toggle(recentRow)
        precondition(!flow.balance && flow.allocation?.direct == nil)
        checkAllocation(macCount:7,diskCount:4,moves:0)
        flow.toggle(recentRow)
        precondition(!flow.balance && flow.allocation?.smart.moveCount == 1)
        checkAllocation(macCount:7,diskCount:5,moves:0)
        flow.balance = true
        checkAllocation(macCount:8,diskCount:4,moves:1)
        flow.toggle(recentRow)
        checkAllocation(macCount:7,diskCount:4,moves:0)
        try await capture("reduced-selection")
        flow.toggleSuggested()
        checkAllocation(macCount:8,diskCount:4,moves:1)
        flow.toggleSuggested()
        precondition(flow.selected.isEmpty && flow.distribution == nil)
        let contents = try fm.contentsOfDirectory(atPath:disk.path)
        precondition(contents.isEmpty && !model.importWorking && !model.importing)
        print("PASS · allocation updates across both destinations and a proposed migration disappears when unneeded or disabled")

        // Start another import in the same window using only temporary local
        // directories. An opt-out must not become a persistent preference.
        flow.toggleSuggested()
        flow.balance = false
        checkAllocation(macCount:7,diskCount:5,moves:0)
        let nextCard = root.appendingPathComponent("第二次导入")
        try fm.createDirectory(at:nextCard,withIntermediateDirectories:false)
        try copy(0,nextCard,"2026-11",1)
        try store.prepareOriginals()
        display.sources.removeLast()
        display.sources[0].copies = []
        display.libraries[0].hotStorage?.diskIDs = []
        model.apply(display)
        flow.useSource(nextCard,model:model)
        let deadline = ContinuousClock.now.advanced(by:.seconds(30))
        while flow.busy {
            guard ContinuousClock.now < deadline else { flow.cancel(); throw CatalogError(flow.progress) }
            try await Task.sleep(for:.milliseconds(20))
        }
        precondition(flow.balance && flow.from?.path == nextCard.path && flow.notice.isEmpty,flow.notice)
        precondition(flow.selected.count == 1 && flow.distribution?.moveCount == 0)
        let originals = try fm.contentsOfDirectory(atPath:store.originals.path)
        precondition(originals.isEmpty && !model.importWorking)
        print("PASS · opting out of migration lasts through selection changes and resets for the next source")
    }
}
