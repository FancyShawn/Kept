import Foundation

@MainActor
func exerciseCaptureRepair(_ temp:URL) throws {
    let suite = "capture-"+UUID().uuidString, root = temp.appendingPathComponent("repair")
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let store = try Storage(root:root), m = try Model(store,sample:false,defaults:prefs)
    let original = CaptureStamp(day:"2024-01-01",clock:"00:15:37")
    let shifted = CaptureStamp(day:"2023-12-31",clock:"16:15:37")
    precondition(original.shifted(minutes:-480) == shifted)
    precondition(CaptureStamp.readClock("2024:01:01 00:15:37",day:original.day) == original.clock)
    precondition(CaptureStamp.readClock("2024-01-01T00:15:37+08:00",day:original.day) == original.clock)
    precondition(CaptureStamp.readClock("2024-01-02T00:15:37",day:original.day) == nil)
    precondition(CaptureStamp(day:"2024-02-28").shifted(minutes:1440)?.day == "2024-02-29")
    precondition(CaptureStamp(day:"2024-01-01").shifted(minutes:1) == nil)
    precondition(!CaptureStamp(day:"2023-02-29").valid && !CaptureStamp(day:"2025-01-01",clock:"24:00:00").valid)
    var source = Source(name:"测试硬盘",groupID:.local,path:root.appendingPathComponent("offline").path,connected:false)
    let ids = (1...8).map { String(repeating:String($0),count:64) }
    for (n,id) in ids.enumerated() {
        let file = ["trip/IMG_0100.JPG","trip/IMG_0101.JPG","trip/IMG_0102.JPG","other/export.JPG",
                    "raw/IMG_2001.DNG","raw/IMG_2001.JPG","trip/IMG_0103.JPG","trip/unknown.JPG"][n]
        let component = Component(ext:n == 4 ? "DNG" : "JPG",size:n == 3 ? 10 : 900,hash:id,file:file)
        source.copies.append(CopyInfo(day:[1,3,7].contains(n) ? "未知时间" : original.day,files:[component],
                                     captureClock:n == 0 ? original.clock : nil))
    }
    var arranged = source
    for i in 0..<3 {
        let month = i == 1 ? "月份待确认" : "01"
        let name = arranged.copies[i].files[0].name
        arranged.copies[i].captureFolder = "camera/holiday"
        arranged.copies[i].files[0].file = "人生相册/年度/2024/"+month+"/"+name
    }
    try m.commit(Catalog(demo:false,sources:[arranged]))
    precondition(m.relations.suggestions[ids[1]]?.value.day == original.day)
    arranged.copies[1].captureFolder = "another camera"
    try m.commit(Catalog(demo:false,sources:[arranged]))
    precondition(m.relations.suggestions[ids[1]] == nil)
    let catalog = Catalog(demo:false,sources:[source])
    try m.commit(catalog)
    func token() -> LibraryEditToken { LibraryEditToken(m.cat) }
    let a = ids[0], b = ids[3]
    precondition(m.relations.suggestions[ids[1]]?.value.day == original.day)
    precondition(m.relations.suggestions[ids[7]]?.value.day == original.day)
    precondition(m.relations.suggestions[b] == nil && m.relations.pairs.first?.source == ids[4])
    let stale = token()
    try m.decideVersion(source:a,variant:b,linked:true,token:stale)
    precondition(m.relations.suggestions[b]?.value == original && m.relations.folded.isEmpty)
    precondition((try? m.editCaptures([b:original],token:stale)) == nil)
    precondition((try? m.editCaptures([a:shifted,b:CaptureStamp(day:"2025-02-30")],token:token())) == nil)
    precondition(m.relations.items[a]?.stamp == original)
    try m.editCaptures([b:original],token:token())
    precondition(m.relations.folded == [[a,b]] && m.relations.suggestions[b] == nil)
    try m.editCaptures([a:shifted,b:shifted],token:token())
    precondition(m.relations.items[b]?.stamp == shifted && m.cat.current.yearOverrides?[a] == 2023)
    precondition(m.cat.sources[0].copies[0].day == original.day)
    let reopened = try Model(store,sample:false,defaults:prefs)
    precondition(reopened.relations.confirmed == [a,b] && reopened.relations.items[a]?.stamp == shifted)
    try reopened.undoCaptureEdit(LibraryEditToken(reopened.cat))
    precondition(reopened.relations.items[a]?.stamp == original && reopened.relations.items[b]?.stamp == original)
    try reopened.editCaptures([:],reset:[b],token:LibraryEditToken(reopened.cat))
    precondition(reopened.relations.items[b]?.year == 0)
    var cleaned = m.cat.current
    cleaned.forgetMetadata([b])
    precondition(cleaned.captureEdits?[b] == nil && cleaned.lastCaptureEdit?[b] == nil && cleaned.versionDecisions?.isEmpty == true)
    try reopened.decideVersion(source:a,variant:b,linked:false,token:LibraryEditToken(reopened.cat))
    reopened.insights.versions = [[a,b]]
    precondition(reopened.relations.related[b] == nil && reopened.relations.suggestions[b] == nil)
    let old = LibraryEditToken(reopened.cat)
    try reopened.openLibrary(true)
    precondition(reopened.relations.suggestions["36"]?.value.day == reopened.relations.items["35"]?.day)
    precondition(reopened.relations.suggestions["36"]?.reason.contains("相邻编号") == true)
    precondition(reopened.relations.confirmed.isEmpty && (try? reopened.editCaptures(["0":shifted],token:old)) == nil)
    print("PASS · capture precision, sequence and event evidence, RAW pairs, cross-year shifts, rollback, suppression and isolation")
}
