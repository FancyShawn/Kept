import Foundation

@MainActor func exerciseUsage(_ temp:URL) throws {
    let now = Date()
    var history = UsageLog()
    for offset in [0,0,6,7,30,90] {
        history.add(.transfer,.imports,.done,items:2,now:Calendar.current.date(byAdding:.day,value: -offset,to:now)!)
    }
    precondition(history.period(7,now:now).count == 2 && history.rows.first?.count == 2)
    precondition(history.period(7,offset:7,now:now).count == 1 && history.period(30,now:now).count == 3)
    precondition(history.period(90,now:now).count == 4 && history.period(0).count == 5)
    precondition(UsageLog.csv(history.rows).contains(",执行导入,导入,完成,2,4"))
    let store = try Storage(root:temp.appendingPathComponent("usage"))
    let m = try Model(store,sample:true,rememberSelection:false)
    m.track(.favorite,.gallery,items:8)
    precondition(m.usage.rows.count == 1 && m.usage.rows[0].items == 8)
    try m.openLibrary(false,rememberSelection:false)
    precondition(m.usage.rows.isEmpty)
    m.track(.transfer,.imports,.failed)
    m.setUsage(false)
    m.track(.transfer,.imports)
    try m.openLibrary(true,rememberSelection:false)
    precondition(m.usage.enabled && m.usage.rows.first?.feature == .favorite)
    m.clearUsage()
    try m.openLibrary(false,rememberSelection:false)
    precondition(!m.usage.enabled && m.usage.rows.count == 1 && m.usage.rows.first?.result == .failed)
    try m.openLibrary(true,rememberSelection:false)
    precondition(m.usage.rows.isEmpty)
}
