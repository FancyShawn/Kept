import Foundation

enum UsageFeature:String,Codable,CaseIterable {
    case backup = "原件备份", scheduled = "自动备份", reference = "原地建库", gallery = "查看图库", preview = "浏览大图", filter = "筛选类型", search = "搜索", picture = "以图搜图"
    case favorite = "修改收藏", project = "查看项目", assign = "设置项目", edit = "管理项目"
    case dates = "校时", versions = "关联版本", trash = "移入回收站", restore = "恢复素材"
    case discover = "发现", cleanup = "智能清理", storage = "存储管理", settings = "设置"
    case transfer = "执行导入", export = "导出原片", scan = "扫描目录", audit = "自动抽查"
}
enum UsageOrigin:String,Codable {
    case sidebar = "侧栏", gallery = "图库", imports = "导入", export = "导出", storage = "存储", automatic = "自动任务"
}
enum UsageResult:String,Codable {
    case done = "完成", cancelled = "取消", failed = "未完成"
}
struct UsageLog:Codable {
    struct Entry:Codable {
        let day:Date
        let feature:UsageFeature
        let origin:UsageOrigin
        let result:UsageResult
        var count = 0
        var items = 0
    }
    var enabled = true
    var rows = [Entry]()
    mutating func add(_ feature:UsageFeature,_ origin:UsageOrigin,_ result:UsageResult,items:Int,now:Date = Date()) {
        guard enabled else { return }
        let day = Calendar.current.startOfDay(for:now)
        let index = rows.lastIndex { $0.day == day && $0.feature == feature && $0.origin == origin && $0.result == result }
        if index == nil { rows.append(Entry(day:day,feature:feature,origin:origin,result:result)) }
        let i = index ?? (rows.count - 1)
        rows[i].count += 1
        rows[i].items += items
    }
    func period(_ days:Int,offset:Int = 0,now:Date = Date()) -> [Entry] {
        guard days > 0 else { return rows }
        let calendar = Calendar.current
        let end = calendar.date(byAdding:.day,value:1-offset,to:calendar.startOfDay(for:now))!
        let start = calendar.date(byAdding:.day,value: -days,to:end)!
        return rows.filter { $0.day >= start && $0.day < end }
    }
    static func csv(_ rows:[Entry]) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier:"en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return (["日期,功能,入口,结果,次数,处理数量"] + rows.map {
            [format.string(from:$0.day),$0.feature.rawValue,$0.origin.rawValue,$0.result.rawValue,String($0.count),String($0.items)].joined(separator:",")
        }).joined(separator:"\r\n")
    }
}

extension Model {
    private var usageURL:URL {
        store.root.appendingPathComponent("usage-\(demo ? "demo" : "personal")-\(cat.current.id).json")
    }
    func loadUsage() {
        usageError = ""
        do { usage = try JSONDecoder().decode(UsageLog.self,from:Data(contentsOf:usageURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { usage = UsageLog() }
        catch { usage = UsageLog(enabled:false); usageError = "无法读取统计，记录已暂停。" }
    }
    private func saveUsage(_ next:UsageLog) {
        do {
            try JSONEncoder().encode(next).write(to:usageURL,options:.atomic)
            usage = next
            usageError = ""
        } catch { usageError = "无法保存使用统计，请检查本机可用空间。" }
    }
    func setUsage(_ enabled:Bool) {
        var next = usage
        next.enabled = enabled
        saveUsage(next)
    }
    func clearUsage() { saveUsage(UsageLog(enabled:usage.enabled)) }
    func track(_ feature:UsageFeature,_ origin:UsageOrigin,_ result:UsageResult = .done,items:Int = 0) {
        guard usage.enabled else { return }
        var next = usage
        next.add(feature,origin,result,items:items)
        saveUsage(next)
    }
}
