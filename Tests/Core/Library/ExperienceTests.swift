import Foundation

@MainActor func exerciseExperience(_ root:URL) throws {
    let store = try Storage(root:root.appendingPathComponent("experience"))
    let suite = "Kept-Experience-"+UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let info = try PropertyListSerialization.propertyList(from:Data(contentsOf:URL(fileURLWithPath:"Resources/Info.plist")),format:nil) as! [String:Any]
    let version = AppVersion(info:info)
    let log = try String(contentsOfFile:"CHANGELOG.md",encoding:.utf8)
    precondition(version.build > 39 && log.components(separatedBy:"\n").first { $0.hasPrefix("## ") } == "## "+version.label)
    let m = try Model(store,sample:false,defaults:prefs)
    m.startExperience(version:version)
    precondition(m.guide == .welcome && m.settingsPage == nil)
    m.origins = [.card,.disk,.apple,.backup]
    m.continueGuide()
    precondition(m.guide == .storage && m.startActions == [.files,.photos,.backup])
    m.continueGuide(skip:true)
    precondition(m.origins.isEmpty && m.cat.sources.isEmpty)
    try m.saveManagedStorage(keeping:[],adding:[],recentMonths:6,reserveBytes:0,years:3)
    m.closeGuide()
    let personal = m.cat
    try m.openLibrary(true)
    let sample = m.cat.workspaceID
    for demo in [true,false] {
        try m.openLibrary(demo)
        m.replayGuide()
        m.origins = [.backup]
        m.continueGuide()
        precondition(m.guide == .ready && m.startActions == [.backup])
        m.closeGuide()
        precondition(m.origins.isEmpty && !m.updateBlocked)
        m.importWorking = true
        precondition(m.updateBlocked)
        m.importWorking = false
        m.purging = true
        precondition(m.updateBlocked)
        m.purging = false
        precondition(m.cat.workspaceID == (demo ? sample : personal.workspaceID))
    }
    prefs.set(39,forKey:"lastPresentedBuild")
    m.startExperience(version:version)
    precondition(m.guide == nil && m.settingsPage == .changes)
    m.settingsPage = nil
    m.startExperience(version:version)
    precondition(m.guide == nil && m.settingsPage == nil)
    let snapshot = try store.snapshot(personal)
    var plist = try PropertyListSerialization.propertyList(from:snapshot,format:nil) as! [String:Any]
    plist["revision"] = 999
    let future = try PropertyListSerialization.data(fromPropertyList:plist,format:.binary,options:0)
    precondition((try? store.decode(future)) == nil)
    plist.removeValue(forKey:"revision")
    let legacy = try PropertyListSerialization.data(fromPropertyList:plist,format:.binary,options:0)
    try store.replaceTestSnapshot(legacy,demo:false)
    let previous = store.list(false)
    store.failUpgradeVerification = true
    for _ in 0..<2 {
        do { _ = try store.openCatalog(false,year:2026); preconditionFailure("expected rollback") }
        catch { precondition(error.localizedDescription == "模拟升级校验失败") }
    }
    store.failUpgradeVerification = false
    let reopened = try store.openCatalog(false,year:2026)
    let copies = try FileManager.default.contentsOfDirectory(at:store.upgrades,includingPropertiesForKeys:nil)
    let raw = try Data(contentsOf:copies[0])
    precondition(copies.count == 1 && raw == legacy && store.list(false) == previous)
    precondition(reopened.workspaceID == personal.workspaceID && reopened.storagePreferences != nil)
    store.failUpgradeVerification = true
    _ = try store.openCatalog(false,year:2026)
    let unchanged = try store.load(true)
    precondition(unchanged?.workspaceID == sample)
    print("PASS · welcome, source suggestions, replay, update locks, release notes, original snapshot, rollback and retry")
}
