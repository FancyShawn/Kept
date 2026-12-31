import AppKit

extension Model {
    private func grantKey(_ source:Source) -> String {
        diskPreference+".backup."+cat.workspaceID.uuidString+"."+source.id
    }
    func grant(_ source:Source) -> BackupGrant? {
        guard let data = defaults.data(forKey:grantKey(source)),
              let grant = try? JSONDecoder().decode(BackupGrant.self,from:data),
              grant.path == source.path else { return nil }
        return grant
    }
    func saveGrant(_ grant:BackupGrant,for source:Source) {
        guard let data = try? JSONEncoder().encode(grant) else { return }
        defaults.set(data,forKey:grantKey(source))
        if !grant.automatic || grant.nas == nil {
            nasMounts.removeValue(forKey:source.id)?.cancel()
            if nasStatus[source.id] != nil { nasStatus[source.id] = nil }
        } else { watchNAS() }
        objectWillChange.send()
    }
    func chooseBackupFolder(at directory:URL? = nil) {
        guard !busy, !importWorking, cat.isMainLibrary else { return }
        var path = ""
        if !demo {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.directoryURL = directory
            panel.message = "选择已挂载的移动硬盘或 SMB 共享中的专用子目录。"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            path = url.resolvingSymlinksInPath().path
        }
        perform {
            let medium:Medium = demo || PreviewMounts().allows(path) ? .disk : .network
            var group = StorageGroup(name:"原件备份",tier:.disaster,scope:.all,requireXMP:true,medium:medium)
            var n = 1
            while cat.groups.contains(where:{ $0.name == group.name }) { n += 1; group.name = "原件备份 \(n)" }
            var source = Source(name:demo ? group.name : (path as NSString).lastPathComponent,groupID:group.id,path:path,medium:medium,backupFolder:true)
            if !demo {
                source.captureDisk()
                try validateDirectory(source)
                guard !ScannerEngine.inPackage(URL(fileURLWithPath:path)) else { throw CatalogError("请选择普通目录。") }
            }
            let binding = try BackupGrant.identify(source,demo:demo)
            guard confirm("添加备份位置？",(demo ? "模拟硬盘" : path)+"\n在备份设置中启动后才会写入。默认关闭自动备份。","添加") else { return }
            var value = cat
            value.groups.append(group)
            value.sources.append(source)
            try commit(value)
            saveGrant(binding,for:source)
            if settingsPage == nil { managing = true }
            refreshBackupMounts()
            note("已添加「"+source.name+"」，请打开备份设置")
        }
    }
    func pendingBackup(_ source:Source) -> [Asset] {
        guard let group = cat.group(source.groupID) else { return [] }
        let year = current
        return all.filter { $0.deleted == nil && group.applies($0,year) && $0.status(group.id) != .full }
    }
    func backupEstimate(_ source:Source) -> String {
        let items = pendingBackup(source)
        return "待补齐 \(items.count) 项 · 约 "+sizeText(items.reduce(0) { $0+$1.bytes })
    }
    func scheduleBackups(_ trigger:KeyPath<BackupGrant,Bool>) {
        for source in cat.sources {
            guard let binding = grant(source), binding.automatic, binding[keyPath:trigger] else { continue }
            backupQueue.insert(source.id)
        }
        runBackupQueue()
    }
    func enqueueRecoveredBackup(_ id:String) {
        backupQueue.insert(id)
        runBackupQueue()
    }
    private func runBackupQueue() {
        guard !backupQueue.isEmpty, backupTimer == nil else { return }
        backupTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for:.seconds(1))
                guard let self, !Task.isCancelled else { return }
                if busy || importWorking || importing || previewing || panel != nil || assistantDisk != nil || guide != nil { continue }
                guard let id = backupQueue.first(where:{ id in
                    guard let source = self.cat.sources.first(where:{ $0.id == id }) else { return true }
                    return !self.drainingBackupPaths.contains(source.path)
                }) else { backupTimer = nil; return }
                backupQueue.remove(id)
                guard let source = cat.sources.first(where:{ $0.id == id }), grant(source)?.automatic == true else { continue }
                if demo {
                    guard source.connected else { continue }
                } else {
                    guard BackupConnection(source,demo:false,mounts:PreviewMounts()) == .mounted else { continue }
                }
                startBackup(source,automatic:true)
            }
        }
    }
    func startBackup(_ source:Source,automatic:Bool) {
        guard !drainingBackupPaths.contains(source.path) else {
            note("正在等待上次 SMB 写入结束，请稍后重试。")
            return
        }
        guard !busy, !importWorking, let binding = grant(source), !automatic || binding.automatic,
              let target = cat.sources.first(where:{ $0.id == source.id && $0.path == source.path }),
              target.inventory == nil, target.medium == .network || target.backupFolder == true,
              cat.visibleBackups.contains(where:{ $0.id == target.groupID && $0.scope != .phone }),
              cat.sources.filter({ $0.groupID == target.groupID }).count == 1 else { return }
        if !demo {
            do { try validateDirectory(target) } catch { note(error.localizedDescription); return }
        }
        guard let group = cat.group(target.groupID) else { return }
        let year = current
        let items = all.filter { $0.deleted == nil && group.applies($0,year) }
        let activity = !demo && target.medium == .network ? BackupActivity() : nil
        let writer = BackupWriter(catalog:cat,target:target,grant:binding,items:items,cache:store.cache,activity:activity)
        let token = LibraryEditToken(cat)
        let operation = UUID()
        backupID = operation
        activeBackup = source.id
        progress = "正在核对备份位置…"
        job = Task { [weak self] in
            let worker = Task.detached(priority:.utility) { [weak self] in
                try writer.execute { [weak self] text in
                    Task { @MainActor in if self?.backupID == operation { self?.progress = text } }
                }
            }
            let monitor = Task { @MainActor [weak self] in
                guard let activity else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(1)) } catch { return }
                    guard let self, backupID == operation else { return }
                    let stopped = worker.isCancelled
                    guard stopped || activity.stalled() else { continue }
                    worker.cancel()
                    releaseNetworkBackup(target,automatic:automatic,stopped:stopped)
                    return
                }
            }
            let outcome = await withTaskCancellationHandler(operation:{ await worker.result },onCancel:{ worker.cancel() })
            monitor.cancel()
            if let self, activity != nil, drainingBackupPaths.remove(target.path) != nil {
                runBackupQueue()
                return
            }
            guard let self, backupID == operation else { return }
            defer { activeBackup = nil; backupID = nil; progress = ""; job = nil }
            guard LibraryEditToken(cat) == token else { note("图库已变化，重新备份时将核对已写文件"); return }
            var log = binding
            var count = 0
            var result = UsageResult.done
            var message:String
            do {
                let (updated,completed,issues,changed) = try outcome.get()
                try Task.checkCancellation()
                if changed {
                    var value = cat
                    value.updateSource(updated)
                    try commit(value)
                }
                count = completed
                message = "完成 \(completed) 项"
                if !issues.isEmpty {
                    result = .failed
                    message += " · 待处理 \(issues.count) 项 · "+issues.prefix(3).joined(separator:"，")
                } else { log.lastSuccess = Date() }
            } catch is CancellationError {
                result = .cancelled
                message = "已停止，重试会核对已写文件"
            } catch {
                result = .failed
                message = error.localizedDescription
            }
            log.history = Array(([Date().formatted(date:.numeric,time:.shortened)+" · "+message]+log.history).prefix(20))
            saveGrant(log,for:target)
            track(automatic ? .scheduled : .backup,automatic ? .automatic : .storage,result,items:count)
            note(message)
        }
    }

    // Swift cancellation cannot interrupt a blocked smbfs write. Release the
    // foreground operation now, but serialize retries behind its actual return.
    func releaseNetworkBackup(_ target:Source,automatic:Bool,stopped:Bool) {
        drainingBackupPaths.insert(target.path)
        activeBackup = nil
        backupID = nil
        progress = ""
        job = nil
        if stopped { backupQueue.remove(target.id) }
        else if automatic { backupQueue.insert(target.id) }
        let message = stopped ? "已停止备份，等待 SMB 结束当前读写。" :
            "SMB 读写 30 秒无进展。" + (automatic ? "连接恢复后将重试。" : "恢复连接后请重试。")
        if var log = grant(target) {
            log.history = Array(([Date().formatted(date:.numeric,time:.shortened)+" · "+message]+log.history).prefix(20))
            saveGrant(log,for:target)
        }
        track(automatic ? .scheduled : .backup,automatic ? .automatic : .storage,stopped ? .cancelled : .failed,items:0)
        note(message)
    }
}
