import Foundation

@MainActor
func exerciseFolders(_ temp:URL) async throws {
    let base = temp.appendingPathComponent("folder-tests")
    let store = try Storage(root:base.appendingPathComponent("db"))
    let media = base.appendingPathComponent("photos")
    let fm = FileManager.default
    try fm.createDirectory(at:media,withIntermediateDirectories:true)
    let file = media.appendingPathComponent("a.JPG")
    try fm.copyItem(at:URL(fileURLWithPath:"Resources/Samples/0.jpg"),to:file)
    let original = try Data(contentsOf:file)
    let source = try await ScannerEngine.scan(Source(name:"本地",groupID:.local,path:media.path,medium:.mac),cache:store.cache) { _ in }
    let disk = Source(name:"外接",groupID:.local,path:"/Volumes/Photo/2010",connected:false,medium:.disk,diskUUID:"id1")
    try store.save(Catalog(demo:false,sources:[source,disk]))
    let suite = "TestFolders-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let m = try Model(store,sample:false,defaults:defaults)
    precondition(m.cat.sources[1].diskUUID == "id1" && m.cat.sources[0].diskUUID == nil)
    let key = m.all.first!.id
    m.go(.all,source:source.id)
    try m.withdrawDirectory(source.id)
    precondition(m.sourceID == nil && m.all.isEmpty && m.cat.sources.map(\.id) == [disk.id])
    let reopened = try store.load(false)!
    let after = try Data(contentsOf:file)
    precondition(after == original && reopened.sources.count == 1)
    m.switchLibrary(m.cat.libraries[1].id)
    precondition(m.undoDirectory == nil)
    m.switchLibrary(m.cat.libraries[0].id)
    var edit = m.cat
    edit.favorites.insert(key)
    edit.sources[0].name = "新名字"
    try m.commit(edit)
    try m.restoreDirectory()
    precondition(m.all.first?.favorite == true && m.cat.sources[1].name == "新名字" && !m.cat.sources[0].connected)
    precondition(m.undoDirectory == nil && m.cat.sources[0].id == source.id)
    try m.withdrawDirectory(source.id)
    var changed = m.cat
    changed.sources.append(Source(name:"冲突",groupID:.local,path:media.path+"/sub",connected:false))
    try m.commit(changed)
    precondition((try? m.restoreDirectory()) == nil && m.undoDirectory != nil && m.cat.sources.count == 2)
    print("PASS · retract only the selected index, preserve originals and intervening edits, guard workspace/overlap on undo")

    let mounts = PreviewMounts(entries:[.init(root:"/",local:true),.init(root:"/Volumes/Photo",local:true),
                                        .init(root:"/Volumes/NAS",local:false),.init(root:"/Volumes/Photo/share",local:false)])
    var checked = [String]()
    let disks = MountedDisk.list(mounts) { path in checked.append(path); return "id1" }
    precondition(checked == ["/Volumes/Photo"])
    let renamed = MountedDisk(root:"/Volumes/Photo 1",uuid:"id1")
    let other = MountedDisk(root:"/Volumes/Photo",uuid:"id2")
    let cat = m.cat
    let duplicate = Source(name:"再次收录",groupID:.local,path:"/Volumes/Photo 1/2010/May",medium:.disk,diskUUID:"id1")
    precondition((try? m.validateDirectory(duplicate)) == nil)
    precondition(cat.diskMatch(disk,in:disks) == .matched)
    precondition(cat.diskMatch(disk,in:[]) == .offline)
    precondition(cat.diskMatch(disk,in:[other]) == .wrong)
    precondition(cat.diskMatch(disk,in:[other,renamed]) == .moved("/Volumes/Photo 1/2010"))
    precondition(cat.diskMatch(disk,in:disks+[renamed]) == .ambiguous)
    var old = disk
    old.diskUUID = nil
    precondition(cat.diskMatch(old,in:disks) == .unknown)
    old.medium = .network
    precondition(cat.diskMatch(old,in:disks) == nil)
    old.medium = .mac
    var known = cat
    known.devices = [StorageDevice(name:"盘",medium:.disk,root:"/Volumes/Photo",volumeID:"id1")]
    precondition(known.diskMatch(old,in:disks) == .matched)
    known.devices[0].volumeID = "id2"
    precondition(known.diskMatch(disk,in:disks) == .wrong)
    print("PASS · local-only UUID lookup, unplug, remount, same-name refusal, duplicate IDs and legacy device records")
}
