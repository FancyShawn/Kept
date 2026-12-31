import Foundation

@main struct Smoke {
    static func main() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("kept-tests-"+UUID().uuidString)
        let dbRoot = temp.appendingPathComponent("app")
        let store = try Storage(root:dbRoot)
        defer { try? fm.removeItem(at:temp) }
        try exerciseExperience(temp)
        try exerciseUsage(temp)
        try exerciseBackupWriter(temp)
        try await exerciseBackupQueue(temp)
        try await exerciseInPlace(temp)
        exerciseMacModels()
        try exerciseCleanupEstimate()
        try exerciseCleanupDemo()
        try exerciseSmartCleanup(temp)
        try exerciseGallerySearch(temp)
        try exerciseCaptureRepair(temp)
        try await exerciseInsights(temp)
        try await exercisePhotoIndex(temp)
        try await exerciseApplePhotos(temp)
        try await exerciseTrashPurge(temp)
        try await exerciseNASCleanup(temp)
        try await exerciseReviewNavigation(temp)
        let sample = Catalog.example(year:2026)
        let assets = sample.assets()
        precondition(assets.count == 28)
        precondition(assets[0].locations.count == 4 && assets[0].files.count == 3)
        precondition(!assets[0].incomplete && assets[4].status(.nas) == .partial)
        precondition(!assets[12].expired(2026) && assets[12].expired(2027))
        precondition(assets.filter { $0.candidate(2026) }.map(\.year).sorted() == [2022,2023])
        precondition(!assets[19].candidate(2026) && !assets[22].candidate(2026))
        var example = sample
        example.simulateRelease([assets[18].id],now:2026)
        let released = example.assets()[18]
        precondition(released.status(.local) == .absent && released.status(.nas) == .full && !released.needsBackup(2026))
        try store.save(sample)
        print("PASS · 28 samples, annual retention, incomplete & offline copies, release simulation")

        let a = temp.appendingPathComponent("local/2021")
        let b = temp.appendingPathComponent("nas/2021")
        for folder in [a,b] { try fm.createDirectory(at:folder,withIntermediateDirectories:true) }
        let original = URL(fileURLWithPath:"Resources/Samples/0.jpg")
        let other = URL(fileURLWithPath:"Resources/Samples/1.jpg")
        try fm.copyItem(at:original,to:a.appendingPathComponent("IMG_01.JPG"))
        try fm.copyItem(at:original,to:b.appendingPathComponent("renamed.JPG"))
        try fm.copyItem(at:other,to:b.appendingPathComponent("IMG_01.JPG"))
        try Data("XMP example".utf8).write(to:a.appendingPathComponent("IMG_01.xmp"))
        try Data("simulated MOV".utf8).write(to:a.appendingPathComponent("IMG_01.mov"))
        try fm.createSymbolicLink(at:a.appendingPathComponent("symlink.jpg"),withDestinationURL:other)
        let source1 = Source(name:"local",groupID:.local,path:a.deletingLastPathComponent().path)
        let source2 = Source(name:"nas",groupID:.nas,path:b.deletingLastPathComponent().path)
        let local = try await ScannerEngine.scan(source1,cache:store.cache) { _ in }
        let nas = try await ScannerEngine.scan(source2,cache:store.cache) { _ in }
        var library = Catalog(demo:false,sources:[local,nas])
        let items = library.assets()
        precondition(items.count == 2)
        let first = items.first { $0.kind == .live }!
        precondition(first.year == 2021 && first.files.count == 3 && first.locations.count == 2 && first.conflict)
        precondition(fm.fileExists(atPath:store.cache.appendingPathComponent(first.id+".jpg").path))
        let path = a.appendingPathComponent("IMG_01.JPG")
        let hash = try ScannerEngine.digest(path)
        precondition(hash == first.id)
        print("PASS · read-only scan, SHA-256, rename, same-name collision, companion files, cached thumbnail")

        try store.save(library)
        let before = store.list(false)[0]
        let mirror = temp.appendingPathComponent("backup")
        do {
            try Storage.copyVerified(before,to:mirror)
            preconditionFailure("Missing backup folder was recreated")
        } catch {}
        try fm.createDirectory(at:mirror,withIntermediateDirectories:false)
        try Storage.copyVerified(before,to:mirror)
        try Storage.copyVerified(before,to:mirror)
        let remote = try store.decode(Data(contentsOf:mirror.appendingPathComponent(before.lastPathComponent)))
        precondition(remote.assets().count == 2)
        print("PASS · external backup, offline target, retry and readback")
        library.deleted[first.id] = Date()
        library.favorites.insert(first.id)
        try store.save(library)
        let reopened = try Storage(root:dbRoot)
        var loaded = try reopened.load(false)!
        loaded.sources = [try await ScannerEngine.scan(source2,cache:store.cache) { _ in }]
        let found = loaded.assets().first { $0.id == first.id }!
        precondition(found.deleted != nil && found.favorite)
        precondition(fm.fileExists(atPath:path.path))
        let restored = try store.decode(Data(contentsOf:before))
        precondition(restored.deleted.isEmpty && restored.assets().count == 2)
        try store.save(restored)
        let check = try reopened.load(false)!
        precondition(check.deleted.isEmpty)
        let stillSample = try reopened.load(true)!
        precondition(stillSample.assets().count == 28)
        for _ in 0..<13 { try store.save(check) }
        precondition(store.list(false).count == 12)
        var broken = try store.snapshot(check)
        broken[0] = 0
        precondition((try? store.decode(broken)) == nil)
        print("PASS · persistent deletion, rescan, SQLite reopen, rollback, library isolation, retention, invalid snapshot")
        try await exerciseExports(temp)
        try await exerciseImports(temp,store.cache)
        exerciseImportSummary()
        exerciseHotAllocator()
        try await exerciseHotMigration(temp)
        try await exerciseHotStorage(temp)
        try await exerciseManagedLibrary(temp)
        try await exerciseHotPreview(temp)
        try exerciseImportResume(temp)
        try await exerciseAutomaticImport(temp)
        try exercisePolicies(store)
        try await exerciseSampleStorage(temp)
        try exerciseBackupLayers(temp)
        try await exerciseInventory(temp,store)
        try await exerciseAliAPI(temp)
        try exerciseManualSync(temp)
        try await exerciseOnDemand(temp)
        try await exerciseWorkspace(temp)
        try await exercisePreview(temp)
        try await exercisePreviewHistory(temp)
        try await exerciseFolders(temp)
        try await exerciseBatchUndo(temp)
        try await exerciseReimport(temp)
        try await exerciseCaptureDates(temp)
        try await exerciseProjects(temp)
        try await exerciseProjectArchive(temp)
        try await exerciseProjectBackup(temp)
        try await exerciseFolderMetadata(temp)
        try await exerciseFolderReview(temp)
    }
}
