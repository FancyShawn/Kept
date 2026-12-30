import Foundation

struct UploadLayout:Codable,Equatable {
    enum Kind:String,Codable,CaseIterable {
        case folders = "保留来源子目录", flat = "直接放入目标目录", month = "按拍摄月份"
    }
    var folder = "{年份}"
    var kind = Kind.folders
    var projectFolder:String?

    func validate() throws {
        guard folder.isEmpty || (folder.rangeOfCharacter(from:.controlCharacters) == nil &&
            folder.split(separator:"/",omittingEmptySubsequences:false).allSatisfy({
                !$0.isEmpty && !$0.hasPrefix(".") && !ScannerEngine.forbidden.contains(($0.description as NSString).pathExtension.lowercased())
            })) else { throw CatalogError("请输入位置内的相对目录，避开隐藏目录、空路径段和图库包。") }
    }
    static func join(_ base:String,_ path:String) -> String {
        if path.isEmpty { return base }
        if base.isEmpty || base.hasSuffix("/") { return base+path }
        return base+"/"+path
    }
    func proposal(_ part:Component,asset:Asset) -> String {
        switch kind {
        case .folders: return ManualPlan.relative(part.file,year:asset.year)
        case .flat: return part.name
        case .month:
            let month = asset.day.split(separator:"-").dropFirst().first.flatMap { Int($0) }
            guard let month, (1...12).contains(month) else { return "月份待确认/"+part.name }
            return String(format:"%02d/",month)+part.name
        }
    }
}

extension ManualPlan {
    static func compare(_ expected:[File],rule:ArchiveRule,year:Int,index:AnnualIndex?,review:[String],
                        removed:Set<String>,optional:Set<String>,all:[Asset],
                        ambiguousKeys:Set<InventoryIndex.Key>?) -> (rows:[Row],hits:[String:String]) {
        let root = rule.root
        var results = [Row]()
        func add(_ path:String,_ detail:String,_ state:State,_ file:File? = nil,_ destination:String? = nil) {
            results.append(Row(id:results.count,path:path,detail:detail,state:state,file:file,destination:destination))
        }
        for name in review { add(name,"先核对来源及组件，暂不传输",.review) }
        var keys = [InventoryIndex.Key:String](), ambiguous = ambiguousKeys ?? []
        if index != nil && ambiguousKeys == nil {
            for asset in all {
                for location in asset.locations {
                    for part in location.copy.files {
                        let key = InventoryIndex.Key(name:part.name.lowercased(),size:part.size)
                        if let prior = keys[key], prior != part.hash { ambiguous.insert(key) }
                        keys[key] = part.hash
                    }
                }
            }
        }
        let matches = expected.map { index?.lookup($0,ambiguous:ambiguous) ?? .absent }
        var seen = Set<String>(), owners = [String:Int]()
        var parents = [String:Set<String>](), uncertain = Set<String>()
        for (part,match) in zip(expected,matches) {
            switch match {
            case .found(let entry):
                seen.insert(entry.path)
                owners[entry.path,default:0] += 1
                parents[part.asset,default:[]].insert((entry.path as NSString).deletingLastPathComponent)
            case .uncertain(_,let entries):
                uncertain.insert(part.asset)
                seen.formUnion(entries.map(\.path))
            case .absent: break
            }
        }
        // Never split a Live Photo across the old and standard locations.
        // Resolve the misplaced components first, then re-inventory.
        var misplacedAssets = Set<String>()
        for (part,match) in zip(expected,matches) {
            if case .found(let entry) = match, rule.issue(at:UploadLayout.join(root,entry.path),year:year,project:part.project) != nil {
                misplacedAssets.insert(part.asset)
            }
        }
        let paths = expected.map { part -> String in
            if !misplacedAssets.contains(part.asset), let dirs = parents[part.asset], dirs.count == 1, let dir = dirs.first {
                return UploadLayout.join(dir,(part.path as NSString).lastPathComponent)
            }
            return UploadLayout.join(rule.relativeDirectory(year,project:part.project) ?? "",part.path)
        }
        let deleted = Set(removed.map { $0.lowercased() })
        var counts = [String:Int]()
        var unsafeMatches = Set<Int>()
        for i in paths.indices {
            if case .absent = matches[i] { counts[paths[i].lowercased(),default:0] += 1 }
        }
        // Project folders span years. Two independently exported annual plans
        // must not direct different originals to the same path.
        let plannedProjects = Set(expected.compactMap { $0.project })
        if !plannedProjects.isEmpty && !counts.isEmpty {
            for other in all where other.year != year && other.deleted == nil {
                guard let project = other.project?.name, plannedProjects.contains(project),
                      let folder = rule.relativeDirectory(other.year,project:project) else { continue }
                for file in other.files {
                    let path = UploadLayout.join(folder,rule.proposal(file,asset:other)).lowercased()
                    if counts[path] != nil { counts[path] = 2 }
                }
            }
        }
        for i in paths.indices {
            let part = expected[i]
            switch matches[i] {
            case .found(let entry):
                if owners[entry.path] != 1 || (parents[part.asset]?.count ?? 0) > 1 || deleted.contains(entry.path.lowercased()) {
                    unsafeMatches.insert(i)
                    uncertain.insert(part.asset)
                }
            case .absent:
                if counts[paths[i].lowercased()] != 1 || deleted.contains(paths[i].lowercased()) || index?.contains(paths[i]) == true {
                    uncertain.insert(part.asset)
                }
            case .uncertain: break
            }
        }
        var hits = [String:String](), failed = Set<String>()
        for i in expected.indices {
            let part = expected[i]
            let folder = rule.relativeDirectory(year,project:part.project)
            let standard = rule.directory(year,project:part.project)
            let proposed = folder == nil ? UploadLayout.join(standard,part.path) : UploadLayout.join(root,paths[i])
            switch matches[i] {
            case .found(let entry):
                let actual = UploadLayout.join(root,entry.path)
                if unsafeMatches.contains(i) {
                    add(actual,"组件分散、重复占用或涉及删除标记",.conflict,part)
                } else {
                    add(actual,entry.sha256 == nil ? "文件名和大小匹配" : "SHA-256 相符",entry.sha256 == nil ? .match : .digest,part)
                    results[results.count-1].placement = rule.issue(at:actual,year:year,project:part.project)
                    results[results.count-1].suggestedDirectory = standard
                    if part.hash == part.asset || hits[part.asset] == nil { hits[part.asset] = entry.path }
                }
            case .uncertain(let reason,let candidates):
                let samples = candidates.prefix(2).map { UploadLayout.join(root,$0.path) }.joined(separator:"、")
                add(samples,reason,.conflict,part)
            case .absent:
                if folder == nil {
                    add(proposed,"盘点范围未包含标准目录，请先核对位置",.review,part)
                } else if uncertain.contains(part.asset) {
                    add(proposed,"路径重名、删除标记或组件冲突，勿覆盖",.conflict,part)
                } else if misplacedAssets.contains(part.asset) {
                    add(proposed,"缺少组件，先核对并整理已有文件，再盘点补齐",.review,part)
                } else if index == nil {
                    add(proposed,"缺少本轮目标记录，先盘点或导入清单",.pending,part,proposed)
                } else {
                    add(proposed,"目标未匹配，传前检查是否改名",.missing,part,proposed)
                }
            }
            if results.last?.state.ok != true { failed.insert(part.asset) }
        }
        // An entire position can include many other years. Only an annual
        // receipt has a scope narrow enough for reporting unrelated extras.
        if let index, index.annual {
            for entry in index.files where !seen.contains(entry.path) {
                let marked = deleted.contains(entry.path.lowercased())
                if !marked && optional.contains(entry.path) { continue }
                add(UploadLayout.join(root,entry.path),marked ? "涉及删除标记，先核实内容" : "可能改名或尚未入库，请保留并核对",marked ? .deleted : .extra)
            }
        }
        return (results,hits.filter { !failed.contains($0.key) })
    }
}

extension Source {
    var uploadRoot:String {
        if let scope = inventory?.aliScope { return "/"+scope.folder }
        if path.isEmpty, let library = inventory?.listingLibrary { return "/"+library }
        return path.isEmpty ? "/" : path
    }
}

// Keep all evidence relative to the registered location. Annual receipts
// start inside that location, whereas a normal inventory covers its whole tree.
struct AnnualIndex {
    typealias Entry = Inventory.Entry
    private var hashes = [String:[Entry]]()
    private var names = [String:[Entry]]()
    private var occupied = Set<String>()
    let files:[Entry]
    let caption:String
    let annual:Bool
    init?(target:Source,receipt:Inventory?,directory:String,usePosition:Bool) {
        let date:Date
        let label:String
        annual = receipt != nil
        if let receipt {
            files = receipt.files.map { Entry(path:UploadLayout.join(directory,$0.path),size:$0.size,sha256:$0.sha256) }
            date = receipt.date
            label = receipt.origin
        } else if usePosition, let inventory = target.inventory {
            files = inventory.files
            date = inventory.date
            label = "整位置清单"
        } else if usePosition, target.verifiedIndex {
            files = target.catalogView.copies.flatMap { copy in
                copy.files.map { Entry(path:$0.file,size:$0.size,sha256:$0.hash) }
            }
            guard !files.isEmpty else { return nil }
            date = target.scanned
            label = "整位置完整校验"
        } else { return nil }
        caption = label+" · "+date.formatted(date:.numeric,time:.shortened)
        for entry in files {
            if let hash = entry.sha256 { hashes[hash,default:[]].append(entry) }
            names[(entry.path as NSString).lastPathComponent.lowercased(),default:[]].append(entry)
            occupied.insert(entry.path.lowercased())
        }
    }
    func contains(_ path:String) -> Bool { occupied.contains(path.lowercased()) }
    enum Match {
        case found(Entry)
        case uncertain(String,[Entry])
        case absent
    }
    func lookup(_ part:ManualPlan.File,ambiguous:Set<InventoryIndex.Key>) -> Match {
        let exact = (hashes[part.hash] ?? []).filter { $0.size == part.size }
        if exact.count == 1 { return .found(exact[0]) }
        if !exact.isEmpty { return .uncertain("目标有多份相同内容",exact) }
        let candidates = part.names.flatMap { names[$0] ?? [] }
        let possible = candidates.filter { $0.size == part.size && $0.sha256 == nil }
        if possible.count == 1, let entry = possible.first, part.size > 0 {
            let key = InventoryIndex.Key(name:(entry.path as NSString).lastPathComponent.lowercased(),size:entry.size)
            if !ambiguous.contains(key) { return .found(entry) }
        }
        if !possible.isEmpty { return .uncertain("同名同大小，无法唯一识别",possible) }
        if !candidates.isEmpty { return .uncertain("同名但大小或内容不同",candidates) }
        return .absent
    }
}
