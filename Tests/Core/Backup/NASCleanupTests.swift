import Foundation

// Optionally exercise a real SMB mount. Only files created inside a new
// per-run fixture are ever indexed or removed by this test.
func exerciseNASCleanup(_ temp:URL) async throws {
    let fm = FileManager.default
    let smb = ProcessInfo.processInfo.environment["KEPT_TEST_SMB_ROOT"]
    let parent = smb.map { URL(fileURLWithPath:$0,isDirectory:true) } ?? temp
    let folder = parent.appendingPathComponent("KeptFixture-"+UUID().uuidString)
    try fm.createDirectory(at:folder,withIntermediateDirectories:false)
    defer { try? fm.removeItem(at:folder) }
    let photo = folder.appendingPathComponent("one.jpg")
    let other = folder.appendingPathComponent("keep.jpg")
    let bytes = try Data(contentsOf:URL(fileURLWithPath:"Resources/Samples/0.jpg"))
    try bytes.write(to:photo)
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/1.jpg"),to:other)
    let draft = Source(name:"SMB fixture",groupID:.nas,path:folder.path,medium:.network)
    let cache = temp.appendingPathComponent("nas-previews")
    try fm.createDirectory(at:cache,withIntermediateDirectories:true)
    let id = try ScannerEngine.digest(photo)
    let cloud = Source(name:"Cloud",groupID:.cloud,connected:false,
        inventory:Inventory(date:Date(),origin:"test",files:[.init(path:"one.jpg",size:Int64(bytes.count))]),medium:.cloud)
    func fixture() async throws -> Catalog {
        let nas = try await ScannerEngine.scan(draft,cache:cache) { _ in }
        var cat = Catalog(demo:false,sources:[nas,cloud])
        cat.deleted[id] = Date()
        let updated = try TrashPlan([id],in:cat).result()
        return updated
    }
    let cat = try await fixture()
    let plan = try NASCleanup(id,sourceID:draft.id,in:cat)
    precondition(plan.matches(cat) && plan.files.map(\.file) == ["one.jpg"])
    let result = try plan.result()
    precondition(result.sources[0].copies.map(\.primary) == ["keep.jpg"])
    precondition(result.current.pendingCleanup?[id]?.locations[draft.id] == nil)
    precondition(result.current.pendingCleanup?[id]?.locations[cloud.id] != nil)
    precondition(result.current.suppressedIDs.contains(id) && !plan.matches(result))
    precondition((try? NASCleanup(id,sourceID:cloud.id,in:cat)) == nil)
    func reject(_ change:(inout Catalog)->Void) {
        var bad = cat
        change(&bad)
        precondition((try? NASCleanup(id,sourceID:draft.id,in:bad)) == nil)
    }
    reject { $0.sources[0].medium = .mac }
    reject { $0.sources[0].inventory = cloud.inventory }
    reject { $0.libraries[0].pendingCleanup?[id]?.locations[draft.id]?.missing = true }
    reject { $0.libraries[0].pendingCleanup?[id]?.locations[draft.id]?.uncertain = true }
    reject { bad in
        let i = bad.sources[0].copies.firstIndex { $0.id == id }!
        bad.sources[0].copies[i].files[0].file = "../one.jpg"
        bad.libraries[0].pendingCleanup?[id]?.locations[draft.id]?.paths = ["../one.jpg"]
    }
    var stale = cat
    stale.libraries[0].revision += 1
    precondition(!plan.matches(stale))
    guard smb != nil else {
        precondition((try? plan.verify()) == nil && fm.fileExists(atPath:photo.path))
        print("PASS · NAS cleanup rejects local fallback, uncertain, missing, stale and unsafe records")
        return
    }
    let checked = try plan.verify()
    try Data("replacement".utf8).write(to:photo)
    precondition((try? plan.delete(checked)) == nil && (try? plan.verify()) == nil)
    precondition((try? Data(contentsOf:photo)) == Data("replacement".utf8))
    try bytes.write(to:photo)
    let ready = try NASCleanup(id,sourceID:draft.id,in:await fixture())
    let verified = try ready.verify()
    try ready.delete(verified)
    precondition(!fm.fileExists(atPath:photo.path) && fm.fileExists(atPath:other.path))
    print("PASS · real SMB rejects replacement, deletes only confirmed file and retains other locations")
}
