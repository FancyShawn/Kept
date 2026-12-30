import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SectionID: String, CaseIterable {
    case all = "全部素材", favorites = "我的收藏", needs = "待备份", issues = "待核对", release = "可释放", trash = "回收站"
    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .favorites: return "heart"
        case .needs: return "icloud.and.arrow.up"
        case .issues: return "exclamationmark.circle"
        case .release: return "externaldrive.badge.minus"
        case .trash: return "trash"
        }
    }
}
enum Panel: String, Identifiable {
    case folder, backups, preview, years, cache
    var id: String { rawValue }
}
@MainActor
final class Model: ObservableObject {
    let store: Storage
    var current:Int { Calendar(identifier:.gregorian).component(.year,from:Date()) }
    @Published var cat = Catalog(demo:true)
    @Published var all = [Asset]()
    @Published var section = SectionID.all
    @Published var sourceID: String?
    @Published var selected: String?
    @Published var kind = Kind.all
    @Published var year = 0
    @Published var projectID:UUID?
    @Published var search = ""
    @Published var grid = true
    @Published var previewRevision = 0
    @Published var importing = false
    @Published var managing = false
    @Published var organizing = false
    @Published var writingMetadata = false
    @Published var groupFilter: (id:GroupID, gap:BackupGap)?
    @Published var expandedGroups = Set<GroupID>()
    @Published var importWorking = false
    @Published var panel: Panel?
    @Published var status = ""
    @Published var progress = ""
    @Published var disks = [MountedDisk]()
    @Published var proposed: Source?
    private let defaults:UserDefaults
    @Published private(set) var mirror:String?
    @Published private(set) var backingUp = false
    @Published private(set) var backupFailed = false
    @Published private(set) var lastBackup:Date?
    @Published private(set) var lastBackupFile:String?
    var backupSummary:String {
        if backingUp { return "正在复制并校验…" }
        if backupFailed { return "备份失败，本机快照已保留" }
        guard let lastBackup, let lastBackupFile else { return "尚无手动备份记录" }
        let current = store.list(false).first?.lastPathComponent == lastBackupFile
        return (current ? "已校验 · " : "有新变更 · 上次 ")+lastBackup.formatted(date:.numeric,time:.shortened)
    }
    var job: Task<Void,Never>?
    var demo: Bool { cat.demo }
    var source: Source? { cat.sources.first { $0.id == sourceID } }
    var busy: Bool { !progress.isEmpty || writingMetadata }
    var heading: String { activeProject?.name ?? groupFilter.flatMap { cat.group($0.id)?.name } ?? section.rawValue }
    var noticeTask: Task<Void,Never>?
    init(_ store:Storage, sample:Bool, defaults:UserDefaults = .standard) throws {
        self.store = store
        self.defaults = defaults
        mirror = defaults.string(forKey:"externalSnapshots")
        lastBackup = defaults.object(forKey:"lastExternalBackupDate") as? Date
        lastBackupFile = defaults.string(forKey:"lastExternalBackupFile")
        try openLibrary(sample)
    }
    func openLibrary(_ demo: Bool) throws {
        var value: Catalog
        if let saved = try store.load(demo) { value = saved }
        else {
            value = demo ? .example(year:current) : Catalog(demo:false)
            try store.save(value)
        }
        if !demo {
            // A saved connection flag is not evidence that a volume is still available.
            // The index is valid offline. Do not stat a source when opening the library.
            value.resetConnections()
        }
        value.activeIndex = 0
        expandedGroups.removeAll()
        apply(value)
        go(.all)
        if !CommandLine.arguments.contains("--sample-preview") { defaults.set(!demo,forKey:"personal") }
    }
    func apply(_ value: Catalog) {
        cat = value
        if sourceID != nil && source == nil { sourceID = nil }
        if projectID != nil && activeProject == nil { projectID = nil }
        all = cat.isMainLibrary ? cat.assets() : []
    }
    func switchLibrary(_ id:UUID) {
        guard !busy, !importWorking else { return }
        perform {
            var next = cat
            try next.selectLibrary(id)
            expandedGroups.removeAll()
            panel = nil
            proposed = nil
            go(.all)
            apply(next)
        }
    }
    func commit(_ value: Catalog,bump:Bool = true) throws {
        var value = value
        if bump { value.libraries[value.activeIndex].revision += 1 }
        if value.photoLibrary { value.rememberPhone() }
        try store.save(value)
        apply(value)
    }
    // External destinations are only accessed on explicit request.
    func chooseBackupDestination() {
        guard !demo, !backingUp else { return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        picker.prompt = "选择并备份"
        picker.message = "在选定目录创建专属文件夹，立即备份一次。后续备份需手动执行。"
        guard picker.runModal() == .OK, let root = picker.url?.resolvingSymlinksInPath() else { return }
        perform {
            guard !cat.allSources.contains(where:{ !$0.path.isEmpty && DirectoryIdentity.contains($0.path,root.path) }),
                  !DirectoryIdentity.contains(store.root.path,root.path) else {
                throw CatalogError("请在素材目录和应用数据之外选择备份位置。")
            }
            let folder = root.appendingPathComponent("在册备份-"+UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            forgetBackupDestination()
            mirror = folder.path
            defaults.set(folder.path,forKey:"externalSnapshots")
            backupNow()
        }
    }
    func forgetBackupDestination() {
        guard !backingUp else { return }
        mirror = nil
        backupFailed = false
        lastBackup = nil
        lastBackupFile = nil
        for key in ["externalSnapshots","lastExternalBackupFile","lastExternalBackupDate"] {
            defaults.removeObject(forKey:key)
        }
    }
    func backupNow() {
        guard !demo, !backingUp, let mirror else { return }
        guard let url = store.list(false).first else { backupFailed = true; return }
        backingUp = true
        backupFailed = false
        Task {
            defer { backingUp = false }
            do {
                try await Task.detached(priority:.utility) {
                    try Storage.copyVerified(url,to:URL(fileURLWithPath:mirror,isDirectory:true))
                }.value
                lastBackup = Date()
                lastBackupFile = url.lastPathComponent
                defaults.set(lastBackup,forKey:"lastExternalBackupDate")
                defaults.set(lastBackupFile,forKey:"lastExternalBackupFile")
                note("外部管理快照已备份并校验")
            } catch {
                backupFailed = true
                note("外部备份失败，请检查目标后手动重试")
            }
        }
    }

    func revealOriginal(_ location:Location) {
        revealFiles(source:location.source,paths:location.copy.files.map(\.file))
    }
    func revealFiles(source:Source,paths:[String],onFailure:((String)->Void)? = nil) {
        guard !demo, !source.path.isEmpty else { return }
        let root = URL(fileURLWithPath:source.path,isDirectory:true)
        let files = paths.map { root.appendingPathComponent($0,isDirectory:false) }
        guard let main = files.first else { return }
        let context = cat
        Task {
            let available:[URL]
            do {
                available = try await Task.detached(priority:.userInitiated) {
                    try DeviceMetadata.requireIdentity(for:root.path,catalog:context)
                    return files.filter { FileManager.default.fileExists(atPath:$0.path) }
                }.value
            } catch {
                if let onFailure { onFailure(error.localizedDescription) } else { note(error.localizedDescription) }
                return
            }
            if available.count != files.count, let onFailure {
                onFailure("找不到全部来源文件，请先接入对应介质并重新扫描。")
                return
            }
            guard available.contains(main) else { note("找不到原片，请连接对应位置后再试"); return }
            NSWorkspace.shared.activateFileViewerSelecting(available)
            if available.count != files.count { note("部分文件不可用，请重新盘点此位置") }
        }
    }
    func perform(_ block: () throws -> Void) {
        do { try block() } catch {
            let alert = NSAlert(error:error)
            alert.runModal()
        }
    }
    func confirm(_ title:String,_ detail:String,_ action:String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }
    func note(_ text:String) {
        status = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for:.seconds(3))
            if !Task.isCancelled { status = "" }
        }
    }
    func matches(_ asset:Asset,_ page:SectionID) -> Bool {
        if page == .trash { return asset.deleted != nil }
        if asset.deleted != nil { return false }
        switch page {
        case .all: return true
        case .favorites: return asset.favorite
        case .needs: return asset.groups.contains { BackupGap(asset,in:$0,year:current) == .missing }
        case .issues: return asset.incomplete
        case .release: return asset.candidate(current)
        case .trash: return false
        }
    }
    var visible: [Asset] {
        let now = current
        return all.filter { item in
            if let projectID, item.project?.id != projectID { return false }
            if let filter = groupFilter {
                guard let group = cat.group(filter.id), BackupGap(item,in:group,year:now) == filter.gap else { return false }
            } else if !matches(item,section) { return false }
            return (sourceID == nil || item.locations.contains {
                $0.source.id == sourceID && !item.releasedIDs.contains($0.source.id)
            } || sourceID.map { item.listedSources.contains($0) } == true) && (kind == .all || item.kind == kind) && (year == 0 || item.year == (year == -1 ? 0 : year)) &&
            (search.isEmpty || item.files.contains { $0.file.localizedCaseInsensitiveContains(search) } || item.locations.contains { loc in
                loc.copy.files.contains { $0.file.localizedCaseInsensitiveContains(search) }
            } || item.origin.localizedCaseInsensitiveContains(search) || item.place.localizedCaseInsensitiveContains(search) || item.day.contains(search))
        }
    }
    var chosen: Asset? {
        let items = visible
        return items.first { $0.id == selected } ?? items.first
    }
    func go(_ page: SectionID, source:String? = nil) {
        importing = false
        managing = false
        organizing = false
        groupFilter = nil
        projectID = nil
        section = page; sourceID = source; selected = nil
        search = ""; year = 0; kind = .all
    }
    func toggleStar(_ item: Asset) {
        var value = cat
        if item.favorite { value.favorites.remove(item.id) } else { value.favorites.insert(item.id) }
        perform { try commit(value) }
    }
    func mark(_ item:Asset) {
        let restoring = item.deleted != nil
        guard restoring || confirm("将「\(item.stem)」移入回收站？",
            "为 \(item.locations.count) 处副本记录全局删除标记。再次扫描时，内容相同的文件仍留在回收站。本版只更新管理记录，不会删除原件。","标记删除") else { return }
        var value = cat
        value.deleted[item.id] = restoring ? nil : Date()
        perform {
            try commit(value)
            selected = nil
            note(restoring ? "已恢复素材" : "已标记全局删除，可在回收站恢复")
        }
    }
    func release(_ ids: Set<String>) {
        guard demo else { return }
        let eligible = Set(all.filter { $0.deleted == nil && $0.candidate(current) }.map(\.id)).intersection(ids)
        guard !eligible.isEmpty,confirm("模拟释放 \(eligible.count) 项素材？","只更新演示库中过期的近年存储组副本，可在素材详情撤销。","模拟释放") else { return }
        var value = cat
        value.simulateRelease(eligible,now:current)
        perform { try commit(value); note("已模拟释放 \(eligible.count) 项") }
    }
    func undoRelease(_ item:Asset) {
        var value = cat
        value.releasedMedia.removeValue(forKey:item.id)
        perform { try commit(value); note("已恢复演示副本") }
    }
    func validateDirectory(_ proposed:Source) throws {
        let path = proposed.path
        if !path.isEmpty, let overlap = cat.allSources.first(where:{
            $0.id != proposed.id && !$0.path.isEmpty && (DirectoryIdentity.overlaps($0.path,path) || cat.sameDiskOverlap($0,proposed))
        }) {
            let library = cat.libraries.first { $0.sources.contains { $0.id == overlap.id } }?.name ?? cat.current.name
            throw CatalogError("目录已与「\(library)」中的「\(overlap.name)」重叠。\n\(overlap.path)\n可在原库的「存储管理」里查看。")
        }
        guard !path.isEmpty, path != "/", !DeviceMetadata.isReservedPath(path),
              proposed.isAppOriginals(in:store.root) || !DirectoryIdentity.overlaps(store.root.path,path),
              proposed.managedLocation == .package || !ManagedLocation.insidePackage(path),
              !(mirror.map { DirectoryIdentity.overlaps($0,path) } ?? false) else {
            throw CatalogError("请选择独立的素材目录，避免与已有来源或管理目录重叠。")
        }
    }
    func scan(_ proposed: Source) {
        guard !busy, cat.photoLibrary else { return }
        perform {
            if demo { try openLibrary(false) }
            try validateDirectory(proposed)
            guard cat.group(proposed.groupID) != nil else { throw CatalogError("请先选择有效的存储组。") }
            if proposed.medium == .cloud || cat.group(proposed.groupID)?.medium == .cloud {
                guard confirm("完整读取云盘原片？","完整校验可能下载整个目录的照片、视频和附件。只看文件名和大小，请在存储管理中选择「盘点」。","完整校验") else { return }
            }
            progress = "正在读取目录…"
            let cache = store.cache
            let context = cat
            job = Task.detached(priority:.userInitiated) { [weak self] in
                guard let model = self else { return }
                do {
                    try DeviceMetadata.requireIdentity(for:proposed.path,catalog:context)
                    let new = try await ScannerEngine.scan(proposed,cache:cache) { message in
                        Task { @MainActor in if model.busy { model.progress = message } }
                    }
                    try Task.checkCancellation()
                    await model.finish(new)
                } catch {
                    await model.failed(error,source:proposed)
                }
            }
        }
    }
    func failed(_ error:Error,source:Source,checkConnection:Bool = true) {
        progress = ""; job = nil
        if error is CancellationError { note("已取消，保留上次扫描结果"); return }
        if checkConnection, let i = cat.sources.firstIndex(where:{$0.id == source.id}) {
            var value = cat
            value.sources[i].connected = false
            apply(value)
        }
        perform { throw error }
    }
    func finish(_ new:Source) {
        defer { progress = ""; job = nil }
        if Task.isCancelled { note("已取消，保留上次记录"); return }
        var value = cat
        value.updateSource(new)
        perform {
            try commit(value)
            if !managing { go(.all) }
            if let list = new.inventory { note("清单包含 \(list.files.count) 个文件，未读取原片内容") }
            else { previewRevision += 1; note("已更新 \(new.catalogView.copies.count) 项") }
        }
    }
    private static let snapshotType = UTType(exportedAs:"local.shawn.kept.snapshot",conformingTo:.data)
    func exportCopy() {
        let picker = NSSavePanel()
        picker.allowedContentTypes = [Self.snapshotType]
        picker.nameFieldStringValue = (demo ? "演示库" : "个人库") + "-\(Int(Date().timeIntervalSince1970)).\(Snapshot.fileExtension)"
        picker.prompt = "导出快照"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        perform {
            guard !FileManager.default.fileExists(atPath:url.path) else { throw CatalogError("请使用新的 .kept 文件名，避免覆盖已有内容。") }
            try store.writeBackup(store.snapshot(cat), to:url)
            note("快照已导出并完成校验")
        }
    }
    func restore(_ specified:URL? = nil) {
        var target = specified
        if target == nil {
            let picker = NSOpenPanel()
            picker.canChooseDirectories = false
            picker.allowedContentTypes = [Self.snapshotType]
            guard picker.runModal() == .OK else { return }
            target = picker.url
        }
        guard let url = target else { return }
        perform {
            var value = try store.readBackup(at:url)
            guard value.demo == demo else { throw CatalogError("请切换到快照对应的图库后再恢复。") }
            guard confirm("恢复全部资产库？","将一起恢复 \(value.libraries.count) 个资产库和 \(value.devices.count) 个介质的管理记录。不会改动原件或介质上的元数据，当前记录会先备份。","恢复快照") else { return }
            if !demo {
                value.resetConnections()
            }
            try store.save(cat)
            value.activeIndex = 0
            try commit(value,bump:false)
            expandedGroups.removeAll()
            panel = nil; go(.all); note("已恢复管理数据")
        }
    }
}

enum InventoryRequest {
    case folder
    case json(URL,relativeToLibrary:Bool = false)
    case ali(AliInventory.Connection,AliInventory.Drive,String)
}

extension Model {
    // Ejection invalidates availability without probing the old path.
    func volumeRemoved(_ path:String) {
        guard !demo, !path.isEmpty else { return }
        disks.removeAll { $0.root == path }
        if cat.sources.contains(where:{ DirectoryIdentity.contains(path,$0.path) }) { previewRevision += 1 }
        var value = cat
        var changed = false
        for x in value.libraries.indices {
            for y in value.libraries[x].sources.indices where value.libraries[x].sources[y].connected &&
                DirectoryIdentity.contains(path,value.libraries[x].sources[y].path) {
                value.libraries[x].sources[y].connected = false
                changed = true
            }
        }
        if changed { apply(value) }
    }

    var aliAppID:String { defaults.string(forKey:"alipanPublicAppID") ?? "" }
    func saveAliAppID(_ input:String) throws {
        if input.isEmpty { defaults.removeObject(forKey:"alipanPublicAppID") }
        else { defaults.set(try AliAPI.appID(input),forKey:"alipanPublicAppID") }
    }

    func inventory(_ source:Source,request:InventoryRequest) {
        guard !demo, !busy, cat.sources.contains(where:{ $0.id == source.id }) else { return }
        let context = cat
        let ordinary = !cat.photoLibrary
        progress = "正在读取清单…"
        job = Task.detached(priority:.utility) { [weak self] in
            guard let model = self else { return }
            let update:@Sendable (String)->Void = { text in
                Task { @MainActor in if model.busy { model.progress = text } }
            }
            do {
                var result = source
                let snapshot:Inventory
                switch request {
                case .folder:
                    try DeviceMetadata.requireIdentity(for:source.path,catalog:context)
                    snapshot = try Inventory.folder(source,ordinary:ordinary,progress:update)
                    result.connected = true
                case .json(let url,let relativeToLibrary):
                    var listing = try Inventory.json(url,ordinary:ordinary)
                    if !ordinary && source.path.isEmpty && relativeToLibrary {
                        listing.listingLibrary = context.current.name
                    }
                    snapshot = listing
                case .ali(let connection,let drive,let path):
                    guard !ordinary else { throw CatalogError("文件库请使用目录或文件清单。") }
                    snapshot = try await connection.fetch(drive:drive,folder:path,progress:update)
                }
                try snapshot.validate()
                result.inventory = snapshot
                try Task.checkCancellation()
                await model.finish(result)
            } catch {
                await model.failed(Task.isCancelled ? CancellationError() : error,source:source,checkConnection:false)
            }
        }
    }
}

extension Model {
    func fillPreviews(_ summary:PreviewSummary,from source:Source) {
        guard !demo, !busy, let count = summary.candidates[source.id], count > 0 else { return }
        let warning = "仅从「"+source.name+"」读取缺少预览的原件并核对内容，可能唤醒硬盘或下载云端文件。不会修改原件或盘点记录。"
        guard confirm("补齐最多 \(count) 份预览？",warning,"读取并生成") else { return }
        let cache = store.cache, context = cat
        panel = nil
        progress = "准备补齐本地预览…"
        job = Task.detached(priority:.utility) { [weak self] in
            guard let model = self else { return }
            do {
                let n = try await summary.repair(from:source,catalog:context,cache:cache) { message in
                    Task { @MainActor in if model.busy { model.progress = message } }
                }
                await MainActor.run {
                    model.progress = ""; model.job = nil
                    model.previewRevision += 1
                    model.note(n == count ? "已补齐 \(n) 份离线预览" : "已补齐 \(n) 份，另有 \(count-n) 份未找到、已变化或无法解码")
                }
            } catch {
                await MainActor.run {
                    model.previewRevision += 1
                    model.progress = ""; model.job = nil
                    model.note(error is CancellationError ? "已取消，保留已生成的预览" : error.localizedDescription)
                }
            }
        }
    }
}
