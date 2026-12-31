import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SectionID: String, CaseIterable {
    case smart = "智能整理"
    case screenshots = "截图", stickers = "表情包"
    var isImageReview:Bool { self == .screenshots || self == .stickers }
    var showWholeImage:Bool { isImageReview || self == .trash }
    case all = "全部素材", favorites = "我的收藏", needs = "待备份", issues = "待核对", trash = "回收站"
    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .smart: return "sparkles"
        case .screenshots: return "rectangle.dashed.badge.record"
        case .stickers: return "face.smiling"
        case .favorites: return "heart"
        case .needs: return "icloud.and.arrow.up"
        case .issues: return "exclamationmark.circle"
        case .trash: return "trash"
        }
    }
}
struct AppleTrashRow:Identifiable {
    let sourceID:String
    let library:String
    let item:AppleTrashItem
    var id:String { sourceID + ":" + item.uuid }
}

enum Panel:Equatable {
    case folder
    case preview([String]?)
}
enum SettingsPage:String,CaseIterable {
    case storage = "日常存储", previews = "离线预览", automation = "备份与自动化", usage = "使用分析", maintenance = "图库维护与恢复"
    case updates = "软件更新", help = "帮助中心", changes = "更新日志"
}
@MainActor
final class Model: ObservableObject {
    let store: Storage
    var guidanceEnabled = false
    @Published var guide:GuideStep?
    @Published var origins = Set<PhotoOrigin>()
    @Published var startingBackup = false
    var current:Int { Calendar(identifier:.gregorian).component(.year,from:Date()) }
    @Published var cat = Catalog(demo:true)
    @Published var all = [Asset]() { didSet { cachedSafety = nil; cachedRelations = nil } }
    var cachedRelations:PhotoRelations?
    private var cachedSafety:StorageSafety?
    var storageSafety:StorageSafety {
        if let cachedSafety { return cachedSafety }
        let result = StorageSafety(items:all,audit:auditReport)
        cachedSafety = result
        return result
    }
    @Published var section = SectionID.all
    private(set) var appleTrash = [AppleTrashRow]()
    var trashCount:Int { all.filter { $0.deleted != nil }.count + appleTrash.count }
    @Published var sourceID: String? {
        didSet { if oldValue != sourceID { sourceFolder = "" } }
    }
    @Published var sourceFolder = ""
    @Published var selected: String?
    @Published var kind = Kind.all
    @Published var year = 0
    @Published var projectID:UUID?
    @Published var search = "" {
        didSet { if oldValue.isEmpty && !search.isEmpty { track(.search,.gallery) } }
    }
    @Published var foldSimilar = true
    @Published var expandedStacks = Set<String>()
    @Published var pictureQuery:PictureQuery?
    @Published var pictureRequest:UUID?
    @Published var hideFavorites = false
    @Published var photoIndex = PhotoIndex() { didSet { cachedRelations = nil } }
    @Published var insights = InsightIndex() { didSet { cachedRelations = nil } }
    let insightProgress = AnalysisProgress()
    @Published var smartScope:SmartScope?
    @Published var smartPage = SmartPage.discover
    var insightJob:Task<Void,Never>?
    var insightToken = UUID()
    @Published var analysisPaused = false
    @Published var analysisRetry = 0
    let analysisProgress = AnalysisProgress()
    private(set) var photoIDs = [String]()
    private(set) var analysisRevision = 0
    @Published var grid = true
    @Published var previewRevision = 0
    var appleMigrationID:String?
    @Published var importing = false {
        didSet { if !importing { appleMigrationID = nil } }
    }

    func migrateApplePhotos(_ source:Source) {
        guard !busy, !importWorking, !importing, source.isApplePhotos, cat.appleSources.contains(where:{ $0.id == source.id }),
              source.mountedPhotos(disks) != nil else { return }
        appleMigrationID = source.id
        importing = true
    }
    @Published var appleRequest:AppleRequest?
    struct ImportNotice:Identifiable {
        let id = UUID()
        let batchID:UUID
        let count:Int
        let withdrawn:Bool
        var restored = false
    }
    @Published private(set) var importNotice:ImportNotice?
    private var importNoticeTask:Task<Void,Never>?
    @Published var managing = false
    @Published var organizing = false
    @Published var writingMetadata = false
    var projectRefresh:Task<Void,Never>?
    var folderRefresh:Task<Void,Never>?
    @Published var trashPlan:TrashPlan?
    @Published var purging = false
    @Published var groupFilter: (id:GroupID, gap:BackupGap)?
    @Published var expandedGroups = Set<GroupID>()
    @Published var importWorking = false
    @Published var panel: Panel? {
        didSet { if case .preview = panel { if case .preview = oldValue { return }; track(.preview,.gallery) } }
    }
    @Published var photoReview:PhotoReviewRequest?
    @Published var exportRequest:ExportRequest?
    @Published var exporting = false
    var previewing:Bool {
        if case .preview = panel { return true }
        return false
    }
    @Published var usage = UsageLog()
    @Published var usageError = ""
    @Published var settingsPage:SettingsPage? {
        didSet { if oldValue == nil && settingsPage != nil { track(.settings,.sidebar) } }
    }
    var settingsPages:[SettingsPage] {
        SettingsPage.allCases.filter { page in
            switch page {
            case .storage: return cat.isMainLibrary && !hotSetupRequired && cat.storagePreferences != nil
            case .previews,.automation: return cat.isMainLibrary
            case .usage,.maintenance,.updates,.help,.changes: return true
            }
        }
    }
    @Published var status = ""
    @Published var progress = ""
    @Published var disks = [MountedDisk]()
    @Published var assistantDisk:MountedDisk?
    @Published var activeBackup:String?
    var backupID:UUID?
    var backupTimer:Task<Void,Never>?
    var backupQueue = Set<String>()
    var nasWatch:Task<Void,Never>?
    var nasMounts = [String:NASMount]()
    @Published var nasStatus = [String:String]()
    // A cancelled SMB syscall can still be blocked inside the kernel.
    var drainingBackupPaths = Set<String>()
    var importDirectory:URL?
    var diskPreference:String { "disk."+cat.current.id.uuidString+(demo ? ".demo" : ".personal") }
    func offerDisk(_ disk:MountedDisk) {
        guard !busy, !importWorking, !importing, panel == nil, settingsPage == nil, !hotSetupRequired,
              cat.isMainLibrary, let id = disk.uuid, assistantDisk == nil,
              defaults.object(forKey:diskPreference+".enabled") as? Bool != false,
              !(defaults.stringArray(forKey:diskPreference+".ignored") ?? []).contains(id) else { return }
        assistantDisk = disk
    }
    @Published var backupMounts:PreviewMounts?
    @Published var proposed: Source?
    let defaults:UserDefaults
    @Published var auditReport:OriginalAudit? { didSet { cachedSafety = nil } }
    @Published var auditRunning = false
    var auditToken = UUID()
    var auditJob:Task<Void,Never>?
    @Published private(set) var mirror:String?
    @Published private(set) var backingUp = false
    @Published private(set) var backupFailed = false
    @Published private(set) var lastBackup:Date?
    @Published private(set) var lastBackupFile:String?
    private var sampleBackupKey:String { "sampleBackup."+cat.workspaceID.uuidString }
    var backupDestination:String? {
        demo ? (defaults.string(forKey:sampleBackupKey) == nil ? nil : "演示库 · 模拟移动硬盘") : mirror
    }
    var backupSummary:String {
        if demo {
            return defaults.string(forKey:sampleBackupKey) == store.list(true).first?.lastPathComponent ?
                "已模拟备份 · 未写入外部设备" : "有新变更 · 等待模拟备份"
        }
        if backingUp { return "正在复制并校验…" }
        if backupFailed { return "备份失败，本机快照已保留" }
        guard let lastBackup, let lastBackupFile else { return "尚无手动备份记录" }
        let current = store.list(false).first?.lastPathComponent == lastBackupFile
        return (current ? "已校验 · " : "有新变更 · 上次 ")+lastBackup.formatted(date:.numeric,time:.shortened)
    }
    var job: Task<Void,Never>?
    var demo: Bool { cat.demo }
    var source: Source? { cat.sources.first { $0.id == sourceID } }
    var busy: Bool { exporting || !progress.isEmpty || writingMetadata || purging }
    var heading: String { smartScope?.title ?? activeProject?.name ?? groupFilter.flatMap { cat.group($0.id).map(cat.storageTitle) } ?? section.rawValue }
    var noticeTask: Task<Void,Never>?
    init(_ store:Storage, sample:Bool, defaults:UserDefaults = .standard, rememberSelection:Bool = true) throws {
        self.store = store
        self.defaults = defaults
        mirror = defaults.string(forKey:"externalSnapshots")
        lastBackup = defaults.object(forKey:"lastExternalBackupDate") as? Date
        lastBackupFile = defaults.string(forKey:"lastExternalBackupFile")
        try openLibrary(sample,rememberSelection:rememberSelection)
    }
    func openLibrary(_ demo: Bool,rememberSelection:Bool = true) throws {
        var value = try store.openCatalog(demo,year:current)
        if !demo {
            // A saved connection flag is not evidence that a volume is still available.
            // The index is valid offline. Do not stat a source when opening the library.
            value.resetConnections()
        }
        expandedGroups.removeAll()
        apply(value)
        if guidanceEnabled && needsWelcome { guide = .welcome }
        if value.photoLibrary {
            scheduleFolderRefresh()
            if !demo && value.devices.contains(where:{ $0.syncProjects == true }) { scheduleProjectRefresh() }
        }
        go(.all)
        if rememberSelection && !CommandLine.arguments.contains("--sample-preview") { defaults.set(!demo,forKey:"personal") }
    }
    func apply(_ value: Catalog,computed:[Asset]? = nil) {
        if importNotice != nil && (cat.demo != value.demo || cat.workspaceID != value.workspaceID || cat.current.id != value.current.id) {
            dismissImportNotice()
        }
        let switched = cat.workspaceID != value.workspaceID || cat.current.id != value.current.id || cat.demo != value.demo
        if switched {
            folderRefresh?.cancel()
            closeGuide()
            startingBackup = false
        }
        cat = value
        if switched {
            backupTimer?.cancel()
            backupTimer = nil
            backupQueue.removeAll()
            stopNASWatch()
            if activeBackup != nil { job?.cancel(); job = nil; activeBackup = nil; backupID = nil; progress = "" }
            assistantDisk = nil
            importDirectory = nil
            loadUsage()
            scheduleBackups(\.onLaunch)
            watchNAS()
        }
        if sourceID != nil && source == nil { sourceID = nil }
        if projectID != nil && activeProject == nil { projectID = nil }
        all = cat.isMainLibrary ? (computed ?? cat.assets()) : []
        if let ref = pictureQuery?.assetID, !all.contains(where:{ $0.id == ref && $0.deleted == nil }) {
            pictureQuery = nil
        }
        if switched {
            photoReview = nil
            exportRequest = nil
            appleRequest = nil
            appleMigrationID = nil
            trashPlan = nil
            proposed = nil
            disks = []
            backupMounts = nil
            expandedStacks.removeAll()
            pictureRequest = nil
            pictureQuery = nil
            foldSimilar = defaults.object(forKey:stackPreferenceKey) as? Bool ?? true
            clearInsights()
            auditToken = UUID()
            auditJob?.cancel()
            auditJob = nil
            auditRunning = false
            auditReport = nil
            smartScope = nil
            smartPage = .discover
        } else if insights.finished {
            insights.restrict(Set(all.filter { $0.deleted == nil }.map(\.id)))
        }
        appleTrash = []
        if cat.appleSources.contains(where:{ $0.appleTrash != nil }) {
            let present = Set(all.map(\.id)).union(cat.current.suppressedIDs)
            for source in cat.appleSources {
                for item in source.appleTrash ?? [] where !present.contains(item.hash) {
                    appleTrash.append(.init(sourceID:source.id,library:source.name,item:item))
                }
            }
        }
        // A search with no results must not finish the underlying review.
        if section == .issues, !managing, !organizing, !importing,
           !all.contains(where:{ matches($0,.issues) }) {
            go(.smart)
        }
        let ids = all.compactMap { $0.deleted == nil && $0.kind != .video ? $0.id : nil }
        if switched || photoIDs != ids {
            photoIDs = ids
            analysisRevision += 1
            if switched || ids.isEmpty { photoIndex = PhotoIndex() }
            else { photoIndex.restrict(to:Set(ids)) }
        }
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
            scheduleFolderRefresh()
        }
    }
    func commit(_ value: Catalog,bump:Bool = true) throws {
        try value.validateBackupChanges(from:cat)
        var value = value
        var stale = Set<String>()
        if value.workspaceID == cat.workspaceID && value.current.id == cat.current.id {
            if let pending = cat.current.pendingCleanup {
                stale.formUnion(pending.keys.filter { value.current.pendingCleanup?[$0] == nil })
            }
            if value.current.pendingCleanup != nil || !cat.appleSources.isEmpty {
                let previous = Dictionary(uniqueKeysWithValues:cat.sources.map { ($0.id,$0) })
                var changed = [Source]()
                for source in value.sources where !source.isManagedOriginals {
                    guard let old = previous[source.id] else { continue }
                    if source.isApplePhotos {
                        guard old.appleLibraryID == source.appleLibraryID, source.scanned != old.scanned else { continue }
                        let current = Set(source.copies.flatMap { $0.files.map(\.hash) })
                        for copy in old.copies {
                            for file in copy.files where !current.contains(file.hash) { stale.insert(file.hash) }
                        }
                    } else if source.scanned != old.scanned || source.inventory?.date != old.inventory?.date ||
                                source.annualChecks?.mapValues(\.observed) != old.annualChecks?.mapValues(\.observed) {
                        changed.append(source)
                    }
                }
                if !changed.isEmpty { value.libraries[value.activeIndex].refreshPurgeLocations(changed) }
            }
        }
        if bump { value.libraries[value.activeIndex].revision += 1 }
        if value.photoLibrary { value.rememberPhone() }
        let refresh = bump && value.photoLibrary && value.workspaceID == cat.workspaceID &&
            value.current.id == cat.current.id && value.devices.contains { $0.syncProjects == true } &&
            (value.projects != cat.projects || value.deleted != cat.deleted || value.current.suppressedIDs != cat.current.suppressedIDs || value.sources.contains { updated in
                guard updated.deviceID != nil else { return false }
                let prior = cat.sources.first { $0.id == updated.id }
                return prior?.scanned != updated.scanned || prior?.inventory?.date != updated.inventory?.date ||
                    prior?.folderRules != updated.folderRules || prior?.withdrawnFiles != updated.withdrawnFiles ||
                    prior?.backupHidden != updated.backupHidden || (updated.connected && prior?.connected != true)
            })
        let computed = value.isMainLibrary ? value.assets() : []
        if value.photoLibrary {
            let same = cat.workspaceID == value.workspaceID && cat.current.id == value.current.id
            value.queueFolders(from:same ? cat : nil,oldAssets:all,newAssets:computed)
        }
        try store.save(value)
        apply(value,computed:computed)
        scheduleFolderRefresh()
        if refresh { scheduleProjectRefresh() }
        if !demo && !stale.isEmpty {
            let removed = stale.subtracting(all.map(\.id))
            if !value.cleanUnusedPreviews(stale,in:store.cache) { note("部分本机预览未能清理") }
            if !removed.isEmpty {
                Task { _ = await PhotoAnalyzer.shared.remove(removed,from:value,root:store.root) }
            }
        }
    }
    // External destinations are only accessed on explicit request.
    func chooseBackupDestination() {
        guard !backingUp else { return }
        if demo { backupNow(); return }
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
        if demo { defaults.removeObject(forKey:sampleBackupKey); objectWillChange.send(); return }
        mirror = nil
        backupFailed = false
        lastBackup = nil
        lastBackupFile = nil
        for key in ["externalSnapshots","lastExternalBackupFile","lastExternalBackupDate"] {
            defaults.removeObject(forKey:key)
        }
    }
    func backupNow() {
        guard !backingUp else { return }
        if demo {
            perform {
                guard let snapshot = store.list(true).first, try store.readBackup(at:snapshot).demo else {
                    throw CatalogError("找不到演示库快照。")
                }
                defaults.set(snapshot.lastPathComponent,forKey:sampleBackupKey)
                note("已核对演示快照，未写入外部设备")
            }
            return
        }
        guard let mirror else { return }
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
        if demo {
            let message = source.connected ? "模拟定位 · "+source.name+" · "+paths.joined(separator:"、") : "模拟设备已离线"
            if let onFailure { onFailure(message) } else { note(message) }
            return
        }
        guard !source.isApplePhotos, !source.path.isEmpty else { return }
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
    func showImported(batchID:UUID,count:Int,restored:Bool = false) {
        guard count > 0, let batch = importHistory.first(where:{ $0.id == batchID }),
              !batch.withdrawn, !batch.incomplete, batch.indexed else { return }
        go(.all)
        presentImportNotice(.init(batchID:batchID,count:count,withdrawn:false,restored:restored))
    }
    private func presentImportNotice(_ notice:ImportNotice) {
        importNoticeTask?.cancel()
        importNotice = notice
        importNoticeTask = Task { [weak self] in
            try? await Task.sleep(for:.seconds(8))
            guard !Task.isCancelled else { return }
            self?.dismissImportNotice()
        }
    }
    func dismissImportNotice() {
        importNoticeTask?.cancel()
        importNoticeTask = nil
        importNotice = nil
    }
    func toggleImported(_ notice:ImportNotice) {
        guard importNotice?.id == notice.id else { return }
        do {
            try setBatch(notice.batchID,withdrawn:!notice.withdrawn)
            presentImportNotice(.init(batchID:notice.batchID,count:notice.count,withdrawn:!notice.withdrawn,restored:notice.withdrawn || notice.restored))
        } catch {
            note(error.localizedDescription)
        }
    }
    // Review includes videos and unanalysed originals, independently of photo tags.
    var reviewItems:[Asset] { all.filter { matches($0,.issues) } }
    func matches(_ asset:Asset,_ page:SectionID) -> Bool {
        if page == .trash { return asset.deleted != nil }
        if asset.deleted != nil { return false }
        switch page {
        case .all: return true
        case .smart: return smartPage == .cleanup || asset.kind != .video
        case .screenshots: return asset.kind == .photo && category(asset) == .screenshot
        case .stickers: return asset.kind == .photo && category(asset) == .sticker
        case .favorites: return asset.favorite
        case .needs: return asset.groups.contains { BackupGap(asset,in:$0,year:current) == .missing }
        case .issues: return asset.needsReview
        case .trash: return false
        }
    }
    var visible:[Asset] { galleryResults.items }
    var galleryResults:GalleryResults {
        let now = current
        let query = GalleryQuery(search,enabled:section != .trash,photos:photoIndex,items:all)
        let results = all.filter { item in
            if let scope = smartScope, !scope.ids.contains(item.id) { return false }
            if section.isImageReview && hideFavorites && item.favorite { return false }
            if let projectID, !item.belongs(to:projectID) { return false }
            if let filter = groupFilter {
                guard let group = cat.group(filter.id), BackupGap(item,in:group,year:now) == filter.gap else { return false }
            } else if !matches(item,section) { return false }
            return (sourceID == nil || item.locations.contains {
                $0.source.id == sourceID && !item.releasedIDs.contains($0.source.id) && (sourceFolder.isEmpty || $0.copy.primary.hasPrefix(sourceFolder+"/"))
            } || sourceID.map { item.listedSources.contains($0) } == true) && (kind == .all || item.kind == kind) && (year == 0 || item.year == (year == -1 ? 0 : year)) &&
            query.matches(item,photos:photoIndex,info:insights.entries[item.id],category:category)
        }
        // Preview navigation, range selection and actions share the rendered order.
        if section == .trash {
            return GalleryResults(results.sorted { ($0.deleted ?? .distantPast) > ($1.deleted ?? .distantPast) })
        }
        if let pictureQuery, timeline {
            let versions = insights.versions + relations.pairs.filter(\.confirmed).map(\.ids)
            return GalleryResults(pictureQuery.ranked(results,photos:photoIndex,versions:versions),summary:query.summary)
        }
        if smartScope?.bySize == true {
            return GalleryResults(results.sorted { $0.bytes > $1.bytes },summary:query.summary)
        }
        let stacks = cat.current.versionDecisions == nil ? photoIndex.groups : relations.folded
        return GalleryResults(results,groups:canStack && foldSimilar ? stacks : [],
                              expanded:expandedStacks,summary:query.summary)
    }
    var chosen: Asset? {
        let items = visible
        return items.first { $0.id == selected } ?? items.first
    }
    func go(_ page: SectionID, source:String? = nil) {
        pictureRequest = nil
        pictureQuery = nil
        expandedStacks.removeAll()
        smartScope = nil
        if previewing { panel = nil }
        importing = false
        managing = false
        organizing = false
        groupFilter = nil
        projectID = nil
        section = page; sourceID = source; sourceFolder = ""; selected = nil
        hideFavorites = false
        search = ""; year = 0; kind = .all
    }
    func toggleStar(_ item: Asset) {
        setFavorite(!item.favorite,for:[item.id])
    }
    func setFavorite(_ favorite:Bool,for ids:Set<String>) {
        guard !busy, !importWorking, !ids.isEmpty, ids.isSubset(of:visible.map(\.id)) else { return }
        var value = cat
        if favorite {
            value.favorites.formUnion(ids)
            value.libraries[value.activeIndex].unstarredApplePhotos?.subtract(ids)
        } else {
            value.favorites.subtract(ids)
            let inherited = Set(all.filter { ids.contains($0.id) && $0.locations.contains { $0.copy.applePhoto?.favorite == true } }.map(\.id))
            if !inherited.isEmpty {
                value.libraries[value.activeIndex].unstarredApplePhotos = (value.current.unstarredApplePhotos ?? []).union(inherited)
            }
        }
        perform {
            try commit(value)
            track(.favorite,.gallery,items:ids.count)
            if ids.count > 1 { note(favorite ? "已收藏 \(ids.count) 项素材" : "已取消收藏 \(ids.count) 项素材") }
        }
    }
    func mark(_ item:Asset) {
        mark([item.id],restoring:item.deleted != nil)
    }
    func mark(_ ids:Set<String>,restoring:Bool,cleanupDetail:String? = nil,keeping:String? = nil,stillValid:()->Bool = { true }) {
        guard !busy, !importWorking, !ids.isEmpty else { return }
        let targets = visible.filter { ids.contains($0.id) && ($0.deleted != nil) == restoring }
        guard targets.count == ids.count else { return }
        if !restoring && targets.contains(where:\.appleControlled) {
            note("所选素材包含外部图库原件，请在 Apple「照片」中删除")
            return
        }
        if !restoring {
            let library = cat.current.id
            let revision = cat.current.revision
            let subject = targets.count == 1 ? "「\(targets[0].stem)」" : "\(targets.count) 项素材"
            let risks = targets.filter { $0.favorite || !$0.projects.isEmpty || $0.onlyKnownCopy }.count
            let warning = risks == 0 ? "" : "其中 \(risks) 项已收藏、属于相册或没有第二份已核实的完整副本。\n\n"
            let question = keeping.map { "保留「\($0)」，将同组其余 \(targets.count) 项移入回收站？" }
                ?? "将\(subject)移入回收站？"
            guard confirm(question,
                (cleanupDetail ?? warning)+"将在整个图库中隐藏这些素材，重新扫描相同内容也会保留删除标记。所有位置的原件均保留，可在回收站恢复。",
                "移入回收站") else { return }
            // runModal processes events. Never apply a confirmation to a different catalog.
            guard cat.current.id == library, cat.current.revision == revision, stillValid() else {
                note("图库或建议已更新，请重新核对选择")
                return
            }
        }
        applyTrashChange(ids,restoring:restoring)
    }
    func confirmPreviewDeletion(_ id:String) {
        guard previewing, selected == id else { return }
        applyTrashChange([id],restoring:false)
    }
    private func applyTrashChange(_ ids:Set<String>,restoring:Bool) {
        guard !busy, !importWorking, !ids.isEmpty,
              ids.isSubset(of:visible.lazy.filter { ($0.deleted != nil) == restoring && (restoring || !$0.appleControlled) }.map(\.id)) else { return }
        var value = cat
        let date:Date? = restoring ? nil : Date()
        for id in ids { value.deleted[id] = date }
        perform {
            try commit(value)
            if let selected, ids.contains(selected) { self.selected = nil }
            track(restoring ? .restore : .trash,.gallery,items:ids.count)
            note(restoring ? "已恢复 \(ids.count) 项素材" : "已将 \(ids.count) 项素材移入回收站，原件已保留")
        }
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
            if demo {
                guard let source = cat.sources.first(where:{ $0.id == proposed.id }) else { return }
                if source.remote { checkSample(source,using:.contents) }
                else { note(source.connected ? "已核对演示记录 · "+source.name : "模拟设备已离线") }
                return
            }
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
                    let excluded = proposed.isManagedOriginals ? Set<String>() : context.current.suppressedPreviews
                    let new = try await ScannerEngine.scan(proposed,cache:cache,skipPreviews:excluded) { message in
                        Task { @MainActor in if model.busy { model.progress = message } }
                    }
                    try Task.checkCancellation()
                    let links = DeviceMetadata.projectsForImport(at:proposed.path,catalog:context,copies:new.copies)
                    await model.finish(new,projectBackup:links)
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
    func renameBackup(_ id:GroupID,to input:String,token:LibraryEditToken) throws {
        guard !busy, !importWorking, token == LibraryEditToken(cat), cat.photoLibrary,
              cat.visibleBackups.contains(where:{ $0.id == id }),
              let index = cat.groups.firstIndex(where:{ $0.id == id }) else {
            throw CatalogError("备份已变化或正在处理任务，请返回后重试。")
        }
        let name = input.trimmingCharacters(in:.whitespacesAndNewlines)
        let custom = name == cat.defaultBackupTitle(id) ? nil : name
        if let custom {
            guard Catalog.validateName(custom) else { throw CatalogError("请输入 1 到 80 个字，不能含斜线或换行。") }
            guard !cat.visibleBackups.contains(where:{
                $0.id != id && cat.backupTitle($0.id).localizedCaseInsensitiveCompare(custom) == .orderedSame
            }) else { throw CatalogError("已有同名备份，请换一个名称。") }
        }
        guard custom != cat.groups[index].customBackupName else { return }
        var next = cat
        next.groups[index].customBackupName = custom
        try commit(next)
    }

    // Reuse the last verification method, always within the active library.
    func recheck(_ target:Source, chooseEvidence:(Source)->Void) {
        guard !busy, !importWorking, cat.photoLibrary,
              let source = cat.sources.first(where:{ $0.id == target.id }),
              source.remote || source.backupFolder == true, !source.isManagedOriginals, let group = cat.group(source.groupID) else { return }
        switch source.recheckMode(in:cat) {
        case .example:
            guard source.connected else { note("演示位置离线，已保留上次结果"); return }
            checkSample(source,using:source.inventory.map { .listing(relative:$0.listingLibrary != nil) } ?? .contents)
            let counts = GroupCoverage(group,assets:cat.assets(),year:current)
            note("演示数据 · "+cat.storageTitle(group)+" · "+counts.recheckSummary)
        case .directory: inventory(source,request:.folder)
        case .contents: scan(source)
        case .chooseEvidence: chooseEvidence(source)
        }
    }

    func finish(_ new:Source,projectBackup:ProjectBackup? = nil) {
        defer { progress = ""; job = nil }
        if Task.isCancelled { note("已取消，保留上次记录"); return }
        var value = cat
        value.updateSource(new.applyingVisibility(projectBackup,prior:cat.sources.first { $0.id == new.id }))
        perform {
            if let projectBackup { try value.recoverProjects(projectBackup,matching:Set(new.catalogView.copies.map(\.id))) }
            try commit(value)
            track(.scan,.storage,items:new.catalogView.copies.count)
            if !managing { go(.all) }
            if new.inventory == nil { previewRevision += 1 }
            if managing, cat.photoLibrary, new.remote || new.backupFolder == true, let group = cat.group(new.groupID) {
                let counts = GroupCoverage(group,assets:all,year:current)
                let method = new.inventory == nil ? "已校验" : "已更新清单，未读取原件"
                let shared = cat.sources.contains { $0.groupID == group.id && $0.id != new.id }
                note(new.name+" · "+method+(shared ? " · 合计 " : " · ")+counts.recheckSummary)
            } else if let list = new.inventory { note("清单包含 \(list.files.count) 个文件，未读取原片内容") }
            else { note("已更新 \(new.catalogView.copies.count) 项") }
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
        guard !busy, !importWorking else { return }
        if demo && specified == nil && cat.devices.contains(where:{ $0.simulatedMetadata != nil }) {
            recoverProjectBackup(store.root)
            return
        }
        var target = specified
        if target == nil {
            let picker = NSOpenPanel()
            picker.canChooseDirectories = true
            picker.allowedContentTypes = [Self.snapshotType,.json,.folder] + [UTType(filenameExtension:ManagedLocation.packageExtension)].compactMap { $0 }
            picker.message = "选择管理快照、备份根目录或 storage.json。介质记录只补回相册关系，不移动原片。"
            guard picker.runModal() == .OK else { return }
            target = picker.url
        }
        guard let url = target else { return }
        if url.hasDirectoryPath || url.pathExtension.lowercased() != Snapshot.fileExtension {
            recoverProjectBackup(url)
            return
        }
        perform {
            var value = try store.readBackup(at:url)
            guard value.demo == demo else { throw CatalogError("请切换到快照对应的图库后再恢复。") }
            guard confirm("恢复全部资产库？","将一起恢复 \(value.libraries.count) 个资产库和 \(value.devices.count) 个介质的管理记录。不会改动原件或介质上的元数据，当前记录会先备份。","恢复快照") else { return }
            if !demo {
                value.resetConnections()
            }
            try store.save(cat)
            value.activeIndex = 0
            if demo { value.addDemoScenes(year:current) }
            try commit(value,bump:false)
            dismissImportNotice()
            closeGuide()
            expandedGroups.removeAll()
            settingsPage = nil
            panel = nil; go(.all); note("已恢复管理数据")
        }
    }
}

enum InventoryRequest {
    case folder
    case json(URL,relativeToLibrary:Bool = false)
    case ali(AliInventory.Connection,AliInventory.Drive,String)
    func read(_ source:Source,in context:Catalog,progress:@escaping @Sendable (String)->Void) async throws -> Source {
        try Task.checkCancellation()
        guard !context.demo else { throw CatalogError("演示库不能读取外部清单。") }
        let ordinary = !context.photoLibrary
        var result = source
        let snapshot:Inventory
        switch self {
        case .folder:
            try DeviceMetadata.requireIdentity(for:source.path,catalog:context)
            snapshot = try Inventory.folder(source,ordinary:ordinary,progress:progress)
            result.connected = true
        case .json(let url,let relativeToLibrary):
            var listing = try Inventory.json(url,ordinary:ordinary)
            if !ordinary && source.path.isEmpty && relativeToLibrary {
                listing.listingLibrary = context.current.name
            }
            snapshot = listing
        case .ali(let connection,let drive,let path):
            guard !ordinary else { throw CatalogError("文件库请使用目录或文件清单。") }
            snapshot = try await connection.fetch(drive:drive,folder:path,progress:progress)
        }
        try snapshot.validate()
        result.inventory = snapshot
        return result
    }

}

extension Model {
    // Ejection invalidates availability without probing the old path.
    func volumeRemoved(_ path:String) {
        guard !demo, !path.isEmpty else { return }
        if let mounts = backupMounts {
            backupMounts = PreviewMounts(entries:mounts.entries.filter { !DirectoryIdentity.contains(path,$0.root) })
        }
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

    // Keep new locations in memory until the first read succeeds. A cancelled
    // chooser, failed login or invalid inventory must leave no catalog entry.
    func addBackup(_ source:Source,group:StorageGroup,joining:Bool,library:UUID,
                   request:InventoryRequest?,sampleCheck:SampleCheck? = nil) async throws {
        guard !busy, !importWorking, cat.photoLibrary, cat.current.id == library,
              source.remote, !source.isApplePhotos, !source.isManagedOriginals,
              group.id == source.groupID, !cat.allSources.contains(where:{ $0.id == source.id }) else {
            throw CatalogError("图库已变化，请重新添加备份。")
        }
        guard source.medium != .phone, group.medium != .phone, group.scope != .phone else {
            throw CatalogError("请选择 NAS 或网盘，并按全部原件或最近几年核对。")
        }
        guard Catalog.validateName(source.name) else { throw CatalogError("请填写有效的位置名称，最多 80 个字。") }
        guard !cat.sources.contains(where:{
            $0.remote && $0.name.localizedCaseInsensitiveCompare(source.name) == .orderedSame
        }) else { throw CatalogError("已有同名位置，请修改名称。") }
        let original = cat
        var candidate = cat
        if joining {
            guard cat.shareableBackups.contains(group) else { throw CatalogError("原备份已变化，请重新选择。") }
        } else {
            guard cat.group(group.id) == nil, cat.backupLayer(group) != nil else { throw CatalogError("备份已变化，请重新选择。") }
            candidate.groups.append(group)
        }
        if demo {
            // Seed from the demo catalog only. Never execute a real request or
            // accept paths, credentials or previously indexed files in the demo.
            guard request == nil, source.path.isEmpty, source.inventory == nil, source.copies.isEmpty else {
                throw CatalogError("演示库只能添加模拟位置。")
            }
            try Task.checkCancellation()
            var mounted = Source(id:source.id,name:source.name,groupID:group.id,medium:source.medium,deviceID:source.deviceID)
            if let sampleCheck {
                mounted.copies = all.filter { $0.deleted == nil && !$0.conflict && group.applies($0,current) }
                    .prefix(3).map { CopyInfo(day:$0.day,place:$0.place,files:$0.files) }
                if !mounted.copies.isEmpty { mounted = try sampleCheck.read(mounted,in:candidate) }
            }
            candidate.sources.append(mounted)
            try commit(candidate)
            note("已添加模拟位置「"+source.name+"」")
            return
        }
        if !source.path.isEmpty {
            guard !PreviewMounts().allows(source.path) else { throw CatalogError("请选择访达中已连接的共享文件夹。") }
            try validateDirectory(source)
        } else if request == nil { throw CatalogError("请选择备份文件夹。") }
        if case .ali(let connection,_,_) = request,
           let old = cat.sources.first(where:{ $0.inventory?.aliScope?.account == connection.account.fingerprint }) {
            throw CatalogError("这个账号已关联「"+old.name+"」，请直接检查已有备份。")
        }
        candidate.sources.append(source)
        try candidate.validateBackupChanges(from:original)
        try Task.checkCancellation()
        progress = request == nil ? "正在校验文件内容" : "正在读取清单"
        defer { progress = "" }
        let update:@Sendable (String)->Void = { [weak self] text in
            Task { @MainActor in
                if let self, !self.progress.isEmpty && !self.cat.sources.contains(where:{ $0.id == source.id }) {
                    self.progress = text
                }
            }
        }
        let result:Source
        if let request {
            result = try await request.read(source,in:candidate,progress:update)
        } else {
            try DeviceMetadata.requireIdentity(for:source.path,catalog:candidate)
            result = try await ScannerEngine.scan(source,cache:store.cache,skipPreviews:candidate.current.suppressedPreviews,progress:update)
            guard result.path == source.path else { throw CatalogError("文件夹路径已变化，请重新选择。") }
        }
        try Task.checkCancellation()
        guard cat.workspaceID == original.workspaceID, cat.current.id == library,
              cat.current.revision == original.current.revision, !demo else {
            throw CatalogError("图库已变化，本次未添加，请重新选择。")
        }
        let links = request == nil ? await Task.detached {
            DeviceMetadata.projectsForImport(at:source.path,catalog:original,copies:result.copies)
        }.value : nil
        try Task.checkCancellation()
        try checkHotContext(original)
        // Use the live catalog so mount notifications received during the read survive.
        var next = cat
        if !joining { next.groups.append(group) }
        next.sources.append(result.applyingVisibility(links,prior:nil))
        if let links { try next.recoverProjects(links,matching:Set(result.catalogView.copies.map(\.id))) }
        try commit(next)
        if request == nil { previewRevision += 1 }
        note("已添加「"+source.name+"」")
    }

    func checkSample(_ source:Source,using check:SampleCheck) {
        guard demo, !busy, !importWorking, let current = cat.sources.first(where:{ $0.id == source.id }) else { return }
        perform {
            var next = cat
            next.updateSource(try check.read(current,in:cat))
            try commit(next)
            note("已核对演示数据 · "+current.name)
        }
    }

    func inventory(_ source:Source,request:InventoryRequest) {
        guard !demo, !busy, cat.sources.contains(where:{ $0.id == source.id }) else { return }
        let context = cat
        progress = "正在读取清单…"
        job = Task.detached(priority:.utility) { [weak self] in
            guard let model = self else { return }
            let update:@Sendable (String)->Void = { text in
                Task { @MainActor in if model.busy { model.progress = text } }
            }
            do {
                let result = try await request.read(source,in:context,progress:update)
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
