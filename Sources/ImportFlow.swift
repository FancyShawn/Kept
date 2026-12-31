import SwiftUI
import AppKit

@MainActor
final class ImportFlow: ObservableObject {
    @Published var from: Source?
    @Published var to: Source?
    @Published var plan: ImportPlan? { didSet { updateSections() } }
    @Published var selected = Set<UUID>() { didSet { refreshAllocation() } }
    @Published var batchID:UUID?
    @Published var projectID:UUID?
    @Published var draftProject:MediaProject?
    func projects(_ m:Model) -> [MediaProject] { m.cat.projects + (draftProject.map { [$0] } ?? []) }
    @Published var report: ImportReport? { didSet { updateSections() } }
    private(set) var sections = [ImportSection]()

    private func updateSections() {
        sections = ImportSection.make(rows,selected:selected,report:report)
    }

    func toggle(_ row:ImportRow) {
        guard !busy, report == nil, row.allowed else { return }
        if selected.contains(row.id) { selected.remove(row.id) } else { selected.insert(row.id) }
    }

    func toggleSuggested() {
        guard !busy, report == nil, let group = sections.first(where:{ $0.id == .suggested }) else { return }
        let ids = group.rows.map(\.id)
        if selected.isSuperset(of:ids) { selected.subtract(ids) }
        else { selected.formUnion(ids) }
    }

    @Published var progress = ""
    @Published var notice = ""
    private var session: HotSession?
    @Published var balance = true
    @Published private(set) var pending:ImportResume?
    @Published private(set) var resuming = false
    private var estimate:Task<Void,Never>?
    @Published private(set) var needsAccessConfirmation = false
    @Published private var prepared:HotProposal?
    var allocation:HotProposal? {
        guard let prepared, prepared.ids == selected else { return nil }
        return prepared
    }
    var distribution:HotDistribution? { allocation?.plan(balance) }

    // Allocation depends on the selection, not on new I/O. Invalidate old
    // results immediately. A delayed estimate must never start an import.
    private func refreshAllocation() {
        estimate?.cancel()
        guard let session, report == nil, plan != nil, !selected.isEmpty, allocation == nil else { return }
        let ids = selected
        if session.plan.rows.count + session.candidates.count < 250 {
            prepared = HotProposal(session:session,ids:ids)
            return
        }
        estimate = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(75)) } catch { return }
            let choice = await Task.detached(priority:.userInitiated) { HotProposal(session:session,ids:ids) }.value
            guard !Task.isCancelled, let self, self.selected == ids,
                  self.session?.previews === session.previews, self.report == nil else { return }
            self.prepared = choice
        }
    }

    var skipped:[String] { session?.skipped ?? [] }
    @Published var moved = 0
    @Published var allocated = [UUID:String]()
    var previewFolder:URL? { session?.previews.root }
    private var work: Task<Void,Never>?
    @Published var canCancel = false

    var busy: Bool { !progress.isEmpty }
    var rows: [ImportRow] { plan?.rows ?? [] }
    func reset() {
        prepared = nil
        needsAccessConfirmation = false
        moved = 0
        allocated = [:]
        plan = nil
        report = nil
        batchID = nil
        session = nil
        selected = []
        notice = ""
    }
    func set(_ plan:ImportPlan) {
        self.plan = plan
        restoreSelection()
    }
    func usePreview(_ result:HotSession,initial:HotProposal? = nil) {
        session = result
        prepared = initial
        from = result.plan.input
        set(result.plan)
    }
    func restoreSelection() {
        selected = Set(rows.filter { $0.recommended && $0.allowed }.map(\.id))
    }
    func projectChanged(_ model:Model) {
        guard !busy, !resuming, report == nil, let old = plan else { return }
        let project = projects(model).first { $0.id == projectID }
        // Reuse the same source scan and destination identity as the preview.
        // Rebuild the destination paths and recheck exclusions.
        let next:ImportPlan
        if let session {
            let revised = session.selecting(project)
            prepared = nil
            self.session = revised
            next = revised.plan
        } else {
            next = ImportPlan(input:old.input,destination:old.destination,library:model.cat,project:project)
        }
        let chosen = Set(old.rows.indices.filter { selected.contains(old.rows[$0].id) })
        plan = next
        selected = Set(next.rows.indices.compactMap { i in
            guard chosen.contains(i), next.rows[i].allowed, old.rows[i].kind == next.rows[i].kind else { return nil }
            return next.rows[i].id
        })
    }
    func sample(_ model:Model) {
        reset()
        guard model.demo else { return }
        let input:Source
        if let id = model.appleMigrationID {
            guard let source = model.cat.appleSources.first(where:{ $0.id == id && $0.connected }) else {
                notice = "该图库已离线或解除关联。"; return
            }
            input = source
        } else if let source = from {
            input = source
        } else {
            input = ImportPlan.sampleSource(model.cat,year:model.current)
        }
        from = input
        do {
            let preview = try HotSession.sample(from:input,library:model.cat,cache:model.store.cache,
                                               project:projects(model).first { $0.id == projectID },only:to?.id)
            usePreview(preview)
        } catch { notice = error.localizedDescription }
    }
    func loadPending(_ model:Model) {
        guard !model.demo, !busy else { return }
        do { pending = try ImportResume.load(in:model.store.root,catalog:model.cat) }
        catch { notice = error.localizedDescription }
    }

    func resume(_ model:Model) {
        guard !busy, !model.demo, let saved = pending else { return }
        reset()
        let original = saved.source
        from = nil
        let current:Source
        if original.isApplePhotos { current = original }
        else {
            guard let picked = source(URL(fileURLWithPath:original.path,isDirectory:true),model:model) else { return }
            current = picked
        }
        let destination = model.cat.sources.first { $0.id == saved.targetID }
        if let id = saved.targetID, destination == nil || model.cat.hotSettings?.memberIDs.contains(id) != true {
            notice = "原来的存储位置已移除，请重新选择来源。"
            return
        }
        let existing = model.cat.projects.contains { $0.id == saved.projectID }
        guard saved.projectID == nil || existing || saved.draftProject != nil else {
            notice = "原相册已删除，请重新选择来源。"
            return
        }
        draftProject = existing ? nil : saved.draftProject
        projectID = saved.projectID
        to = destination
        balance = saved.balance
        resuming = true
        from = current.id == original.id ? current : original
        analyze(model)
    }

    func discardPending(_ model:Model) {
        guard !busy, !model.demo else { return }
        do {
            try ImportResume.clear(in:model.store.root,catalog:model.cat)
            pending = nil
            resuming = false
        } catch { notice = error.localizedDescription }
    }

    func pickSource(_ model:Model) {
        guard !busy else { return }
        if model.demo {
            let sheet = NSAlert()
            sheet.messageText = "选择示例来源"
            sheet.informativeText = "只使用演示素材，不读取本机目录。"
            sheet.addButton(withTitle:"Apple 照片导出")
            sheet.addButton(withTitle:"相机卡")
            sheet.addButton(withTitle:"取消")
            let choice = sheet.runModal()
            guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
            var source = ImportPlan.sampleSource(model.cat,year:model.current)
            if choice == .alertSecondButtonReturn {
                source.name = "相机卡"
                source.copies = Array(source.copies.prefix(2))
            }
            from = source
            sample(model)
            return
        }
        let picker = NSOpenPanel()
        picker.directoryURL = model.importDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        model.importDirectory = nil
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.prompt = "选择"
        picker.message = "选择照片和视频所在的文件夹。确认导入后才会复制。"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        useSource(url,model:model)
    }
    func useSource(_ url:URL,model:Model) {
        guard !busy, !model.demo else { return }
        guard let picked = source(url,model:model) else { return }
        if resuming {
            to = nil
            draftProject = nil
            projectID = nil
        }
        resuming = false
        balance = true
        from = picked
        analyze(model)
    }
    private func source(_ url:URL,model:Model) -> Source? {
        let path = url.path
        guard url.isFileURL, !DeviceMetadata.isReservedPath(path), !ManagedLocation.insidePackage(path),
              !ScannerEngine.inPackage(url), !DirectoryIdentity.overlaps(path,model.store.root.path),
              !(model.mirror.map { DirectoryIdentity.overlaps(path,$0) } ?? false) else {
            reset()
            from = nil
            notice = "请选择图库、管理数据和备份位置以外的普通文件夹。"
            return nil
        }
        return model.cat.sources.first(where:{$0.path == path}) ??
            Source(name:url.lastPathComponent,groupID:model.cat.firstGroup.id,path:path)
    }
    func chooseTarget(_ target:Source?,model:Model) {
        guard !busy else { return }
        to = target
        if from != nil { analyze(model) }
    }
    func start(_ model:Model, _ text:String) {
        model.importWorking = true
        canCancel = true
        progress = text
    }
    func finish(_ model:Model) {
        progress = ""
        work = nil
        canCancel = false
        model.importWorking = false
        if let report, !report.finished.isEmpty { model.scheduleBackups(\.onImport) }
        if let report { model.track(.transfer,.imports,report.cancelled ? .cancelled : (report.errors.isEmpty && report.finished == selected ? .done : .failed),items:report.finished.count) }
        if model.importing && report != nil { showSuccess(model) }
    }
    func cancel() {
        guard canCancel else { return }
        work?.cancel()
        canCancel = false
        progress = allocated.isEmpty ? "正在取消…" : "正在停止，保留已完成的文件…"
    }
    func analyze(_ model:Model,allowRemote:Bool = false) {
        guard !busy else { return }
        if model.demo { sample(model); return }
        guard let incoming = from else { return }
        reset()
        guard model.cat.hotSettings != nil else {
            notice = "请先在「存储设置」中设置保存位置。"
            return
        }
        let only = to?.id
        let saved = resuming ? pending : nil
        let library = model.cat, cache = model.store.cache
        var resolved = incoming
        if !incoming.isApplePhotos {
            // Do not resolve links, look up the disk or open files on an unknown mount
            // until the user has explicitly agreed to read it.
            guard allowRemote || library.canAutoInspect(incoming) else {
                needsAccessConfirmation = true
                return
            }
            let url = URL(fileURLWithPath:incoming.path,isDirectory:true).resolvingSymlinksInPath().standardizedFileURL
            if url.path != incoming.path {
                guard let canonical = source(url,model:model) else { return }
                resolved = canonical
            }
            if resolved.diskUUID == nil { resolved.captureDisk() }
        }
        from = resolved
        let input = resolved
        let project = projects(model).first { $0.id == projectID }
        start(model,"正在检查素材…")
        work = Task.detached(priority:.userInitiated) { [self] in
            do {
                try Task.checkCancellation()
                let result = try await HotSession.preview(from:input,library:library,cache:cache,project:project,only:only,
                                                          localInputOnly:!allowRemote) { text in
                    Task { @MainActor in if self.canCancel { self.progress = text } }
                }
                try Task.checkCancellation()
                let ids = saved?.selection(in:result.plan) ?? Set(result.plan.rows.filter { $0.recommended && $0.allowed }.map(\.id))
                let completed = saved?.completedCount(in:result.plan) ?? 0
                let initial = ids.isEmpty ? nil : HotProposal(session:result,ids:ids)
                await MainActor.run {
                    defer { finish(model) }
                    guard canCancel && !Task.isCancelled else { notice = "已取消检查，未导入素材。"; return }
                    if let saved, ids.count + completed != saved.count {
                        notice = "有 \(saved.count - completed - ids.count) 项已变更或找不到。请接回原硬盘重试，或重新选择来源。"
                        return
                    }
                    if let saved, completed == saved.count {
                        discardPending(model)
                        from = nil
                        if pending == nil { notice = "上次选择的素材已全部在库，无需再次导入。" }
                        return
                    }
                    if saved != nil {
                        session = result
                        prepared = initial
                        // Never reselect an omitted photo or a new arrival on resume.
                        let original = result.plan
                        plan = ImportPlan(input:original.input,destination:original.destination,
                                          rows:original.rows.filter { ids.contains($0.id) },project:original.selectedProject)
                        selected = ids
                    } else {
                        usePreview(result,initial:initial)
                        if pending != nil { notice = "开始新的导入将替换上次未完成的任务。已写入的文件会保留。" }
                    }
                }
            } catch {
                await MainActor.run {
                    if error is CancellationError || !canCancel {
                        notice = "已取消检查，未导入素材。"
                    } else if error is ImportAccessRequired {
                        needsAccessConfirmation = true
                    } else {
                        notice = error.localizedDescription
                    }
                    finish(model)
                }
            }
        }
    }

    func run(_ model:Model,confirmingMigration:UUID? = nil) {
        guard !busy, let plan, report == nil else { return }
        let summary = ImportSummary(rows:plan.rows,selected:selected)
        guard !summary.chosen.isEmpty else { return }
        guard plan.selectedProject?.id == projectID else { projectChanged(model); return }
        let ids = Set(summary.chosen.map(\.id))
        guard let choice = allocation, choice.ids == ids else { return }
        let distribution = choice.plan(balance)
        guard distribution.unplaced.isEmpty,
              distribution.moveCount == 0 || confirmingMigration == choice.id else { return }
        do { try model.checkHotContext(choice.session.catalog) }
        catch { notice = error.localizedDescription; return }
        execute(choice,distribution:distribution,model:model)
    }

    private func execute(_ choice:HotProposal,distribution plan:HotDistribution,model:Model) {
        guard let session, let preview = self.plan, session.previews === choice.session.previews else { return }
        let root = model.store.root, only = to?.id, strategy = balance
        let draft = draftProject
        var labels = [UUID:String]()
        for target in session.targets {
            for row in plan.incoming[target.id] ?? [] { labels[row.id] = target.source.displayName }
        }
        allocated = labels
        let writes = Dictionary(uniqueKeysWithValues:plan.incoming.values.flatMap { $0 }.map { ($0.id,$0) })
        self.plan = ImportPlan(input:session.plan.input,destination:session.plan.destination,
                               rows:preview.rows.map { writes[$0.id] ?? $0 },project:session.plan.selectedProject)
        if session.catalog.demo {
            do {
                let result = try HotExecution(session:session,distribution:plan).simulate(model:model,draft:draft)
                batchID = result.operationID
                if batchID != nil { draftProject = nil }
                moved = result.moved
                report = result.report
                finish(model)
            } catch { model.track(.transfer,.imports,.failed); notice = error.localizedDescription }
            return
        }
        start(model,plan.moveCount > 0 ? "正在检查迁移条件…" : "准备写入…")
        work = Task.detached(priority:.userInitiated) { [self] in
            let snapshot = ImportResume(plan:preview,selected:choice.ids,catalog:session.catalog,
                                        targetID:only,balance:strategy,draftProject:draft)
            do {
                try snapshot.save(in:root)
            } catch {
                await MainActor.run {
                    allocated = [:]
                    model.track(.transfer,.imports,.failed)
                    notice = "无法保存导入进度，尚未写入原件。"+error.localizedDescription
                    finish(model)
                }
                return
            }
            let result = await HotExecution(session:session,distribution:plan).execute(model:model,draft:draft) { text in
                Task { @MainActor in if self.canCancel { self.progress = text } }
            }
            let remaining = snapshot.removing(finished:result.report.finished,from:preview)
            let saved = (try? remaining.save(in:root)) != nil
            await MainActor.run {
                batchID = result.operationID
                if batchID != nil { draftProject = nil }
                moved = result.moved
                pending = remaining.count > 0 ? remaining : nil
                var outcome = result.report
                if !saved { outcome.warning += " 进度未能更新，下次继续时会重新检查已完成的文件。" }
                report = outcome
                finish(model)
            }
        }
    }

    private func showSuccess(_ model:Model) {
        guard !busy, let batchID, let report, !report.cancelled, report.warning.isEmpty,
              report.errors.isEmpty, !report.finished.isEmpty, report.finished == selected else { return }
        model.showImported(batchID:batchID,count:report.finished.count,restored:report.files == 0)
    }

}
