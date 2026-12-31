import AppKit
import SwiftUI

// Run Tests/UI/run-import-grid.sh --output build/import-screens to retain snapshots.
@main @MainActor struct ImportGridTests {
    static func main() async throws {
        let mode:KeptAppearance = CommandLine.arguments.contains("--light") ? .light : .dark
        mode.apply(to:NSApplication.shared)
        let fm = FileManager.default
        let suite = "Kept-ImportGrid-"+UUID().uuidString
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

        let model = try Model(Storage(root:root.appendingPathComponent("library")),sample:true,defaults:defaults)
        model.importing = false
        let window = NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:990,height:690),
                              styleMask:[.borderless],backing:.buffered,defer:false)
        defer { window.orderOut(nil) }
        @MainActor func capture(_ flow:ImportFlow,_ name:String) async throws {
            precondition(!model.importing)
            let host = NSHostingView(rootView:ImportCenter(m:model,flow:flow)
                .frame(width:990,height:690).defaultAppStorage(defaults)
                .buttonStyle(.plain).tint(.accentInk))
            host.sizingOptions = []
            window.contentView = host
            window.orderBack(nil)
            defer { window.contentView = nil }
            try await Task.sleep(for:.milliseconds(450))
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
        }
        let demo = ImportFlow()
        demo.sample(model)
        precondition(demo.rows.count == 9 && demo.selected.count == 4)
        try await capture(demo,"demo")
        precondition(demo.allocation != nil && demo.distribution?.unplaced.isEmpty == true)
        model.chooseApplePhotos()
        guard let sample = model.appleRequest?.newSource else { throw CatalogError("演示 Apple 照片入口不可用") }
        model.appleRequest = nil
        var catalog = model.cat
        try catalog.mergeApplePhotos(sample)
        try model.commit(catalog)
        try model.openLibrary(true)
        precondition(model.cat.appleSources.count == 1 && model.cat.appleSources[0].path.isEmpty)
        let devices = StorageDeviceSection.sections(in:model.cat,disks:[],group:.local)
        precondition(devices[0].rows.count == 2 && devices[0].rows.last?.isApplePhotos == true)
        model.showPhotoSync()
        precondition(model.appleRequest != nil)
        model.appleRequest = nil
        model.migrateApplePhotos(sample)
        let migration = ImportFlow()
        migration.sample(model)
        precondition(migration.selected.count == 2)
        migration.run(model)
        precondition(migration.report?.finished.count == 2 && model.cat.appleSources.count == 1)
        model.importing = false
        try model.withdrawDirectory(sample.id)
        precondition(model.cat.appleSources.isEmpty && model.all.contains(where:{ $0.id == "30" && !$0.appleControlled }))
        print("PASS · demo Photos link, sync selection, migration through normal allocation and unlink")

        try model.openLibrary(false)
        try model.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
        let card = root.appendingPathComponent("01 首次导入")
        try fm.createDirectory(at:card,withIntermediateDirectories:false)
        for (index,sample) in [0,7,9,11,15,17,25,5,22,24,2,6].enumerated() {
            let name = String(format:"2026-10-%02d.jpg",index+1)
            try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/\(sample).jpg"),to:card.appendingPathComponent(name))
        }
        let flow = ImportFlow()
        @MainActor func waitUntilIdle() async throws {
            let limit = ContinuousClock.now.advanced(by:.seconds(30))
            while flow.busy {
                guard ContinuousClock.now < limit else { flow.cancel(); throw CatalogError(flow.progress) }
                try await Task.sleep(for:.milliseconds(20))
            }
            precondition(flow.notice.isEmpty && !model.importWorking,flow.notice)
        }
        flow.useSource(card,model:model)
        try await waitUntilIdle()
        let rows = flow.sections.flatMap(\.rows)
        precondition(rows.count == 12 && flow.selected.count == 12 && model.all.isEmpty)
        try await capture(flow,"personal")
        let omitted = rows[4]
        flow.toggle(omitted)
        precondition(flow.sections.flatMap(\.rows).map(\.id) == rows.map(\.id) && flow.selected.count == 11)
        try await capture(flow,"selection")
        model.importing = true
        flow.run(model)
        try await waitUntilIdle()
        precondition(flow.report?.finished == flow.selected && flow.report?.files == 11)
        precondition(model.all.count == 11 && !model.all.contains { $0.id == omitted.incoming.id })
        guard let toast = model.importNotice else { preconditionFailure("Missing import undo") }
        precondition(!model.importing && toast.count == 11 && toast.batchID == flow.batchID)
        @MainActor func captureToast(_ notice:Model.ImportNotice,_ name:String) async throws {
            let toastHost = NSHostingView(rootView:ImportNoticeView(m:model,notice:notice)
                .frame(width:360,height:88).background(Color.plane))
            toastHost.sizingOptions = []
            window.contentView = toastHost
            defer { window.contentView = nil }
            toastHost.frame = NSRect(x:0,y:0,width:360,height:88)
            window.orderBack(nil)
            try await Task.sleep(for:.milliseconds(180))
            let toRep = toastHost.bitmapImageRepForCachingDisplay(in:toastHost.bounds)!
            toastHost.cacheDisplay(in:toastHost.bounds,to:toRep)
            try toRep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
        }
        precondition(!toast.restored)
        try await captureToast(toast,"toast")
        model.toggleImported(toast)
        precondition(model.all.isEmpty && model.importNotice?.withdrawn == true)
        try await captureToast(model.importNotice!,"toast-withdrawn")
        model.toggleImported(model.importNotice!)
        precondition(model.all.count == 11 && model.importNotice?.withdrawn == false && model.importNotice?.restored == true)
        try await captureToast(model.importNotice!,"toast-restored")
        model.dismissImportNotice()
        precondition(model.importNotice == nil)
        print("PASS · success closes the import view and the notice undoes and restores the batch")
        flow.useSource(card,model:model)
        try await waitUntilIdle()
        precondition(flow.rows.filter { $0.kind == .duplicate && !$0.allowed }.count == 11)
        let fresh = flow.rows.filter { $0.kind == .fresh }
        precondition(fresh.count == 1 && fresh[0].incoming.id == omitted.incoming.id && flow.selected == [fresh[0].id])
        let duplicate = flow.rows.first { $0.kind == .duplicate }!
        flow.toggle(duplicate)
        precondition(flow.selected == [fresh[0].id])
        flow.toggleSuggested()
        precondition(flow.selected.isEmpty && flow.allocation == nil)
        flow.toggleSuggested()
        precondition(flow.selected == [fresh[0].id] && flow.allocation?.ids == flow.selected)
        try await capture(flow,"replay")
        print("PASS · import grid previews 12 photos, writes only the 11 selected and detects them on replay")
        flow.run(model)
        try await waitUntilIdle()
        try model.setBatch(flow.batchID!,withdrawn:true)
        try model.setBatch(toast.batchID,withdrawn:true)
        flow.useSource(card,model:model)
        try await waitUntilIdle()
        precondition(model.all.isEmpty && flow.selected.count == 12 && flow.rows.allSatisfy { $0.kind == .restore })
        try await capture(flow,"restore")
        model.importing = true
        flow.run(model)
        try await waitUntilIdle()
        precondition(flow.report?.files == 0 && flow.report?.finished.count == 12 && model.all.count == 12)
        precondition(!model.importing && model.importNotice?.count == 12)
        print("PASS · grid restores twelve items withdrawn across two batches with zero file copies")
    }
}
