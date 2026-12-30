import SwiftUI
import AppKit

@MainActor
final class ImportFlow: ObservableObject {
    @Published var from: Source?
    @Published var to: Source?
    @Published var plan: ImportPlan?
    @Published var selected = Set<UUID>()
    @Published var batchID:UUID?
    @Published var projectID:UUID?
    @Published var draftProject:MediaProject?
    func projects(_ m:Model) -> [MediaProject] { m.cat.projects + (draftProject.map { [$0] } ?? []) }
    @Published var report: ImportReport?
    @Published var progress = ""
    @Published var notice = ""
    private var session: HotSession?
    @Published var proposal:HotProposal?
    @Published private(set) var needsAccessConfirmation = false
    private var prepared:HotProposal?
    var allocation:HotProposal? {
        guard let prepared, prepared.ids == selected else { return nil }
        return prepared
    }
    var skipped:[String] { session?.skipped ?? [] }
    @Published var moved = 0
    @Published var demoBefore:Int?
    @Published var allocated = [UUID:String]()
    var previewFolder:URL? { session?.previews.root }
    private var work: Task<Void,Never>?
    @Published var canCancel = false

    var busy: Bool { !progress.isEmpty }
    var rows: [ImportRow] { plan?.rows ?? [] }
    func reset() {
        prepared = nil
        needsAccessConfirmation = false
        proposal = nil
        moved = 0
        demoBefore = nil
        allocated = [:]
        report = nil
        batchID = nil
        plan = nil
        session = nil
        selected = []
        notice = ""
    }
    func set(_ plan:ImportPlan) {
        self.plan = plan
        restoreSelection()
    }
    func restoreSelection() {
        selected = Set(rows.filter { $0.recommended && $0.allowed }.map(\.id))
    }
    func projectChanged(_ model:Model) {
        guard !busy, report == nil, let old = plan else { return }
        let project = projects(model).first { $0.id == projectID }
        // Reuse the same source scan and destination identity as the preview.
        // Changing a project must change both the displayed paths and the writer.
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
        guard let plan = ImportPlan.sample(model.cat,year:model.current,project:projects(model).first { $0.id == projectID }) else {
            notice = "请先在存储管理中模拟接入 Mac 或移动硬盘。"; return
        }
        from = plan.input
        to = plan.destination
        set(plan)
    }
    func pickSource(_ model:Model) {
        guard !busy, !model.demo else { return }
        let picker = NSOpenPanel()
        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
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
            notice = "请先在「热存储设置」中设置保存位置。"
            return
        }
        let only = to?.id
        let library = model.cat, cache = model.store.cache
        // Do not resolve links, look up the disk or open files on an unknown mount
        // until the user has explicitly agreed to read it.
        guard allowRemote || library.canAutoInspect(incoming) else {
            needsAccessConfirmation = true
            return
        }
        let url = URL(fileURLWithPath:incoming.path,isDirectory:true).resolvingSymlinksInPath().standardizedFileURL
        var resolved = incoming
        if url.path != incoming.path {
            guard let canonical = source(url,model:model) else { return }
            resolved = canonical
        }
        if resolved.diskUUID == nil { resolved.captureDisk() }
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
                let ids = Set(result.plan.rows.filter { $0.recommended && $0.allowed }.map(\.id))
                let initial = ids.isEmpty ? nil : HotProposal(session:result,ids:ids)
                await MainActor.run {
                    defer { finish(model) }
                    guard canCancel && !Task.isCancelled else { notice = "已取消检查，未导入素材。"; return }
                    session = result
                    prepared = initial
                    set(result.plan)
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

    func run(_ model:Model) {
        guard !busy, let plan, report == nil else { return }
        let summary = ImportSummary(rows:plan.rows,selected:selected)
        guard !summary.chosen.isEmpty else { return }
        guard plan.selectedProject?.id == projectID else { projectChanged(model); return }
        let ids = Set(summary.chosen.map(\.id))
        if !model.demo {
            guard let session else { return }
            if let allocation {
                reviewOrImport(allocation,model:model)
                return
            }
            start(model,"正在检查可用空间…")
            work = Task.detached(priority:.userInitiated) { [self] in
                let summary = HotProposal(session:session,ids:ids)
                await MainActor.run {
                    let stopped = Task.isCancelled || !canCancel
                    finish(model)
                    guard !stopped else { return }
                    prepared = summary
                    reviewOrImport(summary,model:model)
                }
            }
            return
        }
        if let project = plan.selectedProject {
            let text = summary.actions+"。这些素材在演示库中将改归「"+project.name+"」，替换原项目归属。"
            guard model.confirm("模拟导入到项目？",text,"模拟导入") else { return }
        }
        demoBefore = model.all.filter { $0.deleted == nil }.count
        let writes = summary.chosen.flatMap { $0.writes.map { ImportFile($0.output) } }
        let outcome = ImportReport(finished:ids,written:writes,files:writes.count,bytes:summary.bytes)
        complete(model,outcome,destination:plan.simulatedResult(ids),error:nil)
    }

    private func reviewOrImport(_ choice:HotProposal,model:Model) {
        guard !busy, report == nil, choice.ids == selected, let session,
              session.previews === choice.session.previews, session.plan.selectedProject?.id == projectID else { return }
        do { try model.checkHotContext(session.catalog) }
        catch { notice = error.localizedDescription; return }
        if choice.needsReview { proposal = choice }
        else { execute(choice,balance:true,model:model) }
    }

    func execute(_ choice:HotProposal,balance:Bool,model:Model) {
        guard !busy, report == nil, let session, choice.ids == selected,
              session.previews === choice.session.previews, session.plan.selectedProject?.id == projectID,
              !choice.needsReview || proposal?.id == choice.id else { return }
        let plan = choice.plan(balance)
        guard plan.unplaced.isEmpty else { return }
        proposal = nil
        let draft = draftProject
        var labels = [UUID:String]()
        for target in session.targets {
            for row in plan.incoming[target.id] ?? [] { labels[row.id] = target.source.name }
        }
        allocated = labels
        let writes = Dictionary(uniqueKeysWithValues:plan.incoming.values.flatMap { $0 }.map { ($0.id,$0) })
        self.plan = ImportPlan(input:session.plan.input,destination:session.plan.destination,
                               rows:session.plan.rows.map { writes[$0.id] ?? $0 },project:session.plan.selectedProject)
        start(model,plan.moveCount > 0 ? "正在检查迁移条件…" : "准备写入…")
        work = Task.detached(priority:.userInitiated) { [self] in
            let result = await HotExecution(session:session,distribution:plan).execute(model:model,draft:draft) { text in
                Task { @MainActor in if self.canCancel { self.progress = text } }
            }
            await MainActor.run {
                batchID = result.operationID
                if batchID != nil { draftProject = nil }
                moved = result.moved
                report = result.report
                finish(model)
            }
        }
    }
    func complete(_ model:Model,_ outcome:ImportReport,destination:Source?,error:Error?) {
        var summary = outcome
        do {
            if outcome.files > 0, let plan {
                var value = model.cat
                if let draftProject, projectID == draftProject.id { value.projects.append(draftProject) }
                let batch = try value.recordImport(plan:plan,report:outcome,destination:destination,projectID:projectID)
                try model.commit(value)
                batchID = batch.id
                draftProject = nil
                model.previewRevision += 1
                if let error { summary.warning = "已保存本批写入记录，索引未更新，请重扫目标。"+error.localizedDescription }
            }
        } catch {
            summary.warning = "导入记录保存失败，无法按批撤回，请先核对目标文件。"+error.localizedDescription
        }
        report = summary
        finish(model)
    }
}
