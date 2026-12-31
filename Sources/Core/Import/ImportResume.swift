import Foundation
import Darwin

// A checkpoint records the user's intent, never an executable write plan.
// Only a new preview can authorize destinations, paths or a migration.
struct ImportResume:Codable,Identifiable {
    private struct Origin:Codable {
        let id:String
        let name:String
        let path:String
        let groupID:GroupID
        let medium:Medium?
        let deviceID:UUID?
        let diskUUID:String?
        let appleLibraryID:String?
    }
    private struct Part:Hashable,Codable {
        let path:String
        let hash:String
        init(_ component:Component) { path = component.file; hash = component.hash }
    }
    private struct Item:Hashable,Codable {
        enum Intent:String,Codable { case fresh,fill,restore,replica,review }
        let parts:[Part]
        let intent:Intent
        let anchor:String?
        let previouslyDeleted:Bool?

        static func parts(_ row:ImportRow) -> [Part] {
            row.incoming.files.map(Part.init).sorted { $0.path < $1.path }
        }
        init?(_ row:ImportRow) {
            guard row.allowed, !row.incoming.files.isEmpty else { return nil }
            switch row.kind {
            case .fresh: intent = .fresh
            case .fill: intent = .fill
            case .restore: intent = .restore
            case .replica: intent = .replica
            case .review: intent = .review
            case .duplicate,.removed: return nil
            }
            parts = Self.parts(row)
            anchor = row.anchor?.files.first?.hash
            previouslyDeleted = row.previouslyDeleted ? true : nil
        }

        // A crash can leave just the still of a Live Photo published.
        // Complete it only if the planner found the same primary and every
        // component already there belongs to the original selected group.
        func accepts(_ row:ImportRow) -> Bool {
            guard let next = Item(row), previouslyDeleted == next.previouslyDeleted else { return false }
            if self == next { return true }
            guard intent == .fresh, next.intent == .fill, parts == next.parts,
                  let existing = row.anchor, let first = existing.files.first,
                  first.hash == row.incoming.files.first?.hash else { return false }
            return existing.files.allSatisfy { file in parts.contains { $0.hash == file.hash } }
        }
    }

    let id:UUID
    private let version:Int
    private let workspace:UUID
    private let library:UUID
    private let origin:Origin
    let projectID:UUID?
    let draftProject:MediaProject?
    let targetID:String?
    let balance:Bool
    private(set) var saved:Date
    private var items:Set<Item>
    var count:Int { items.count }
    var source:Source {
        Source(id:origin.id,name:origin.name,groupID:origin.groupID,path:origin.path,connected:false,
               medium:origin.medium,deviceID:origin.deviceID,diskUUID:origin.diskUUID,appleLibraryID:origin.appleLibraryID)
    }

    init(plan:ImportPlan,selected:Set<UUID>,catalog:Catalog,targetID:String? = nil,
         balance:Bool = true,draftProject:MediaProject? = nil) {
        version = 1
        id = UUID()
        workspace = catalog.workspaceID
        library = catalog.current.id
        let input = plan.input
        origin = Origin(id:input.id,name:input.name,path:input.path,groupID:input.groupID,
                        medium:input.medium,deviceID:input.deviceID,diskUUID:input.diskUUID,appleLibraryID:input.appleLibraryID)
        projectID = plan.selectedProject?.id
        if let draftProject, draftProject.id == plan.selectedProject?.id {
            self.draftProject = MediaProject(id:draftProject.id,name:draftProject.name,keepLocal:draftProject.keepLocal,separateFolder:draftProject.separateFolder)
        } else { self.draftProject = nil }
        self.targetID = targetID
        self.balance = balance
        saved = Date()
        items = Set(plan.rows.lazy.filter { selected.contains($0.id) }.compactMap(Item.init))
    }

    private func matches(_ plan:ImportPlan) -> Bool {
        let sameSource = origin.appleLibraryID == nil ? plan.input.path == origin.path :
            (plan.input.id == origin.id && plan.input.diskUUID == origin.diskUUID)
        return sameSource && plan.input.appleLibraryID == origin.appleLibraryID &&
        (origin.diskUUID == nil || plan.input.diskUUID == origin.diskUUID) &&
        (targetID == nil || plan.destination.id == targetID) && plan.selectedProject?.id == projectID
    }

    private func matched(in plan:ImportPlan) -> [UUID:Item] {
        guard matches(plan) else { return [:] }
        var lookup = Dictionary(grouping:items,by:\.parts)
        var result = [UUID:Item]()
        for row in plan.rows where row.allowed {
            let parts = Item.parts(row)
            guard let candidates = lookup.removeValue(forKey:parts), candidates.count == 1,
                  let item = candidates.first, item.accepts(row) else { continue }
            result[row.id] = item
        }
        return result
    }
    func selection(in plan:ImportPlan) -> Set<UUID> { Set(matched(in:plan).keys) }

    func completedCount(in plan:ImportPlan) -> Int {
        guard matches(plan) else { return 0 }
        var pending = Set(items.map(\.parts))
        var completed = 0
        var known:Set<String>?
        for row in plan.rows where row.kind == .duplicate {
            let parts = Item.parts(row)
            guard pending.contains(parts) else { continue }
            // In-batch duplicates alone are not proof that anything was written.
            if row.anchor == nil {
                if known == nil { known = Set(plan.destination.copies.flatMap { $0.files.map(\.hash) }) }
                guard parts.allSatisfy({ known?.contains($0.hash) == true }) else { continue }
            }
            pending.remove(parts)
            completed += 1
        }
        return completed
    }

    func removing(finished:Set<UUID>,from plan:ImportPlan) -> Self {
        var updated = self
        if !finished.isEmpty {
            let matches = matched(in:plan)
            updated.items.subtract(finished.compactMap { matches[$0] })
            updated.saved = Date()
        }
        return updated
    }

    private static func filename(_ workspace:UUID,_ library:UUID) -> String {
        "import-\(workspace.uuidString)-\(library.uuidString).json"
    }
    private static func directory(_ root:URL) throws -> Int32 {
        let fd = open(root.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CatalogError("无法访问本地导入记录目录。") }
        return fd
    }
    private static func remove(_ dir:Int32,_ name:String) throws {
        guard unlinkat(dir,name,0) == 0 || errno == ENOENT else { throw CatalogError("无法清除导入进度。") }
        _ = fsync(dir)
    }
    func save(in root:URL) throws {
        let dir = try Self.directory(root)
        defer { close(dir) }
        let name = Self.filename(workspace,library)
        if items.isEmpty { try Self.remove(dir,name); return }
        guard origin.path.hasPrefix("/"), !origin.path.contains("\0") else { throw CatalogError("无效的导入来源。") }
        let data = try JSONEncoder().encode(self)
        let temp = ".import-\(UUID().uuidString).tmp"
        let fd = openat(dir,temp,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw CatalogError("无法创建本地导入进度。") }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? file.close(); unlinkat(dir,temp,0) }
        try file.write(contentsOf:data)
        try file.synchronize()
        guard renameat(dir,temp,dir,name) == 0 else { throw CatalogError("无法保存导入进度。") }
        _ = fsync(dir)
    }
    static func load(in root:URL,catalog:Catalog) throws -> Self? {
        let dir = try directory(root)
        defer { close(dir) }
        let name = filename(catalog.workspaceID,catalog.current.id)
        let fd = openat(dir,name,O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw CatalogError("无法读取导入进度。") }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              let data = try file.readToEnd(), let value = try? JSONDecoder().decode(Self.self,from:data),
              value.version == 1, value.workspace == catalog.workspaceID, value.library == catalog.current.id,
              value.origin.path.hasPrefix("/"), !value.origin.path.contains("\0"), value.count > 0,
              value.draftProject == nil || value.draftProject?.id == value.projectID else {
            throw CatalogError("导入进度不完整，请重新选择来源。")
        }
        return value
    }
    static func clear(in root:URL,catalog:Catalog) throws {
        let dir = try directory(root)
        defer { close(dir) }
        try remove(dir,filename(catalog.workspaceID,catalog.current.id))
    }
}
