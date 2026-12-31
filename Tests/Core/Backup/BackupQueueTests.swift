import Foundation
import CryptoKit

@MainActor func exerciseBackupQueue(_ temp:URL) async throws {
    let activity = BackupActivity(), start = ContinuousClock.now
    activity.touch(start)
    precondition(!activity.stalled(at:start + .seconds(29)))
    activity.touch(start + .seconds(28))
    precondition(!activity.stalled(at:start + .seconds(55)))
    precondition(activity.stalled(at:start + .seconds(58)))
    activity.pause()
    precondition(!activity.stalled(at:start + .seconds(180)))
    let key = "queue-tests-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:key)!
    defer { defaults.removePersistentDomain(forName:key) }
    let store = try Storage(root:temp.appendingPathComponent("queue"))
    let model = try Model(store,sample:true,defaults:defaults,rememberSelection:false)
    var cat = model.cat
    let group = StorageGroup(name:"备份盘",tier:.disaster,scope:.all,medium:.disk)
    let target = Source(name:"模拟硬盘",groupID:group.id,medium:.disk,backupFolder:true)
    cat.groups.append(group)
    cat.sources.append(target)
    try model.commit(cat)
    precondition(model.cat.visibleBackups.contains(group) && !model.cat.acceptsImport(target))
    var grant = try BackupGrant.identify(target,demo:true)
    model.saveGrant(grant,for:target)
    model.scheduleBackups(\.onImport)
    precondition(model.backupQueue.isEmpty)
    grant.automatic = true
    grant.onLaunch = false
    model.saveGrant(grant,for:target)
    model.scheduleBackups(\.onLaunch)
    precondition(model.backupQueue.isEmpty)
    model.scheduleBackups(\.onImport)
    model.scheduleBackups(\.onIndex)
    precondition(model.backupQueue == [target.id])
    await model.backupTimer?.value
    let copies = model.cat.sources.first { $0.id == target.id }!.copies
    precondition(!copies.isEmpty && model.grant(target)?.history.count == 1)
    precondition(model.usage.rows.contains { $0.feature == .scheduled && $0.items == copies.count })
    let lastSuccess = model.grant(target)?.lastSuccess
    model.activeBackup = target.id
    model.progress = "waiting"
    model.releaseNetworkBackup(target,automatic:true,stopped:false)
    precondition(!model.busy && model.activeBackup == nil && model.backupQueue == [target.id])
    precondition(model.grant(target)?.lastSuccess == lastSuccess)
    model.scheduleBackups(\.onMount)
    await model.backupTimer?.value
    precondition(model.backupQueue == [target.id] && model.grant(target)?.history.count == 2)
    model.drainingBackupPaths.remove(target.path)
    model.releaseNetworkBackup(target,automatic:true,stopped:true)
    precondition(model.backupQueue.isEmpty && model.grant(target)?.lastSuccess == lastSuccess)
    model.drainingBackupPaths.remove(target.path)
    print("PASS · SMB inactivity, deferred retry, cancellation and last success")
    func endpoint(_ origin:String) -> URL? {
        let digest = SHA256.hash(data:Data(origin.utf8)).map { String(format:"%02x",$0) }.joined()
        return NASLogin.url(origin,volume:digest)
    }
    precondition(endpoint("//photo@nas.local:1445/Family%20Photos")?.port == 1445)
    precondition(endpoint("//photo:secret@nas.local/Photos") == nil)
    precondition(endpoint("//photo@nas.local/Photos/subfolder") == nil)
    precondition(NASLogin.url("//photo@nas.local/Photos",volume:"changed") == nil)
    var next = model.cat
    let nas = StorageGroup(name:"NAS",tier:.disaster,scope:.all,medium:.network)
    let share = Source(name:"NAS 测试",groupID:nas.id,medium:.network,backupFolder:true)
    next.groups.append(nas)
    next.sources.append(share)
    try model.commit(next)
    var permission = try BackupGrant.identify(share,demo:true)
    permission.automatic = true
    permission.onMount = false
    model.saveGrant(permission,for:share)
    precondition(model.grant(share)?.nas == nil)
    try model.setNASReconnect(share,enabled:true)
    precondition(model.grant(share)?.nas?.key == nil)
    model.toggleSampleConnection(share)
    precondition(model.checkNAS())
    await model.backupTimer?.value
    precondition(model.cat.sources.first { $0.id == share.id }?.connected == true)
    let recovered = model.cat.sources.first { $0.id == share.id }!.copies
    precondition(Set(recovered.map(\.id)) == Set(copies.map(\.id)) && !recovered.isEmpty)
    precondition(model.grant(share)?.history.count == 1 && model.nasMounts.isEmpty)
    try model.setNASReconnect(share,enabled:false)
    model.toggleSampleConnection(share)
    precondition(!model.checkNAS() && model.cat.sources.first { $0.id == share.id }?.connected == false)
    try model.setNASReconnect(share,enabled:true)
    model.scheduleBackups(\.onMount)
    try model.openLibrary(false,rememberSelection:false)
    precondition(model.grant(share) == nil && model.nasMounts.isEmpty)
    print("PASS · NAS address validation, opt-in, simulated reconnect, opt-out and library isolation")
    precondition(model.backupQueue.isEmpty && model.grant(target) == nil && model.usage.rows.isEmpty)
    print("PASS · automatic backup opt-in, deduplication, verified demo copies and isolation")
}
