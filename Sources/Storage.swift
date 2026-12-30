import Foundation
import SQLite3
import CryptoKit

struct Snapshot: Codable {
    static let fileExtension = "kept"
    private static let currentFormat = "kept-snapshot-1"
    let format: String
    let saved: Date
    let catalog: Data
    let checksum: Data
    init(_ value: Catalog) throws {
        format = Self.currentFormat
        saved = Date()
        catalog = try JSONEncoder().encode(value)
        checksum = Data(SHA256.hash(data: catalog))
    }
    static func decode(_ data:Data) throws -> Catalog {
        guard let snapshot = try? PropertyListDecoder().decode(Self.self,from:data),
              snapshot.format == currentFormat else { throw CatalogError("无法识别快照，请使用 Kept 导出的 .kept 文件。") }
        return try snapshot.read()
    }
    private func read() throws -> Catalog {
        guard checksum == Data(SHA256.hash(data: catalog)) else { throw CatalogError("快照内容校验失败") }
        let value = try JSONDecoder().decode(Catalog.self, from:catalog)
        try value.validate()
        return value
    }
}
final class Storage {
    static func applicationRoot(in support:URL) -> URL {
        support.appendingPathComponent("Kept",isDirectory:true)
    }
    let root: URL
    var originals: URL { root.appendingPathComponent("Originals",isDirectory:true) }
    var cache: URL { root.appendingPathComponent("Previews") }
    var backups: URL { root.appendingPathComponent("Backups") }
    private var db: OpaquePointer?
    init(root: URL) throws {
        self.root = root
        for path in [cache,backups] {
            try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        }
        let url = root.appendingPathComponent("catalog.sqlite")
        guard sqlite3_open_v2(url.path,&db,SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,nil) == SQLITE_OK else {
            throw CatalogError("无法打开管理数据库")
        }
        // Demo scale: an atomic, versioned catalog per library. Previews never enter the database.
        try query("""
            CREATE TABLE IF NOT EXISTS media_catalog (
                library_id INTEGER PRIMARY KEY, /* 1 = samples, 2 = user library */
                snapshot_data BLOB NOT NULL /* serialized snapshot with checksum */
            )
            """)
    }
    deinit { sqlite3_close(db) }
    @discardableResult
    private func query(_ sql: String, library: Bool? = nil, data: Data? = nil) throws -> Data? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK else { throw CatalogError("数据库请求准备失败") }
        defer { sqlite3_finalize(stmt) }
        if let library { sqlite3_bind_int(stmt,1,library ? 1 : 2) }
        if let data {
            let rc = data.withUnsafeBytes { bytes in
                sqlite3_bind_blob64(stmt,2,bytes.baseAddress,UInt64(bytes.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self))
            }
            if rc != SQLITE_OK { throw CatalogError("管理数据过大") }
        }
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW, let ptr = sqlite3_column_blob(stmt,0) {
            return Data(bytes:ptr,count:Int(sqlite3_column_bytes(stmt,0)))
        }
        if rc == SQLITE_DONE { return nil }
        throw CatalogError(String(cString:sqlite3_errmsg(db)))
    }
    func load(_ demo: Bool) throws -> Catalog? {
        guard let data = try query("SELECT snapshot_data FROM media_catalog WHERE library_id = ?",library:demo) else { return nil }
        let result = try decode(data)
        guard result.demo == demo else { throw CatalogError("图库不匹配") }
        return result
    }
    func decode(_ data: Data) throws -> Catalog {
        try Snapshot.decode(data)
    }
    func readBackup(at url:URL) throws -> Catalog {
        guard url.pathExtension == Snapshot.fileExtension else { throw CatalogError("请选择 .kept 管理快照。") }
        return try decode(Data(contentsOf:url))
    }
    func snapshot(_ cat: Catalog) throws -> Data {
        try cat.validate()
        return try PropertyListEncoder().encode(Snapshot(cat))
    }
    func writeBackup(_ data: Data, to url: URL) throws {
        guard url.pathExtension == Snapshot.fileExtension else { throw CatalogError("请使用 .kept 文件名。") }
        try data.write(to:url, options:[.atomic])
        _ = try readBackup(at:url)
    }
    static func copyVerified(_ local: URL, to folder: URL) throws {
        // Never create missing mount points. The UUID subdirectory must already exist.
        guard local.pathExtension == Snapshot.fileExtension else { throw CatalogError("请选择 .kept 管理快照。") }
        let values = try folder.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw CatalogError("外部快照目录不可用") }
        let data = try Data(contentsOf:local)
        _ = try Snapshot.decode(data)
        let output = folder.appendingPathComponent(local.lastPathComponent)
        if !FileManager.default.fileExists(atPath: output.path) {
            try data.write(to:output,options:.withoutOverwriting)
        }
        guard try Data(contentsOf:output) == data else { throw CatalogError("外部快照校验失败") }
    }
    func list(_ demo: Bool) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at:backups,includingPropertiesForKeys:nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(demo ? "sample-" : "personal-") && $0.pathExtension == Snapshot.fileExtension }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    func save(_ cat: Catalog) throws {
        let data = try snapshot(cat)
        let name = (cat.demo ? "sample-" : "personal-") + String(Int(Date().timeIntervalSince1970*1000000))
        try writeBackup(data,to:backups.appendingPathComponent(name).appendingPathExtension(Snapshot.fileExtension))
        try query("INSERT INTO media_catalog (library_id,snapshot_data) VALUES (?,?) ON CONFLICT(library_id) DO UPDATE SET snapshot_data=excluded.snapshot_data",
                  library:cat.demo,data:data)
        for old in list(cat.demo).dropFirst(12) { try? FileManager.default.removeItem(at:old) }
    }
}
