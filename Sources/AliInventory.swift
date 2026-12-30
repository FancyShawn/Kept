import Foundation

enum AliInventory {
    enum Drive:String,CaseIterable,Codable {
        case standard = "默认空间", backup = "备份盘", resource = "资源库"
    }
    // Only these non-secret settings accompany the offline listing. Keep the
    // pseudonymous account binding so a different login cannot replace it.
    struct Scope:Codable {
        let account:String
        let drive:Drive
        let folder:String
    }
    struct Item:Decodable {
        let name:String
        let type:String
        let file_id:String
        let size:Int64?
    }
    struct Page:Decodable {
        let items:[Item]
        let next_marker:String?
    }
    struct Connection {
        let account:AliAPI.Account
        let token:String
        let api:AliAPI
        func read(_ drive:Drive,_ parent:String,_ marker:String,foldersOnly:Bool) async throws -> Page {
            guard let id = account.driveID(drive), !id.isEmpty else { throw CatalogError("账号没有该空间，请重新选择。") }
            return try await api.list(token:token,driveID:id,parent:parent,marker:marker,foldersOnly:foldersOnly)
        }
        func folders(_ drive:Drive,path:String) async throws -> [String] {
            let page:ReadPage = { parent,marker in try await read(drive,parent,marker,foldersOnly:true) }
            let parent = try await resolve(path,page:page)
            var names = Set<String>()
            try await walk(parent,page:page) { item in
                if item.type == "folder" {
                    guard names.insert(item.name).inserted else { throw CatalogError("云端存在同名目录。") }
                }
            }
            return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        func fetch(drive:Drive,folder:String,progress:@escaping (String)->Void) async throws -> Inventory {
            let path = try normalized(folder)
            var inventory = try await collect(root:path,origin:"阿里云盘 · "+drive.rawValue,progress:progress) { parent,marker in
                try await read(drive,parent,marker,foldersOnly:false)
            }
            inventory.aliScope = Scope(account:account.fingerprint,drive:drive,folder:path)
            return inventory
        }
    }
    typealias ReadPage = (String,String) async throws -> Page
    static func normalized(_ root:String) throws -> String {
        let parts = root.split(separator:"/")
        guard !DeviceMetadata.isReservedPath(root), !parts.contains(where:{ $0 == "." || $0 == ".." || $0.contains("\0") }) else {
            throw CatalogError("请输入云盘内的目录路径。")
        }
        return parts.joined(separator:"/")
    }
    private static func walk(_ parent:String,page:ReadPage,afterPage:()->Void = {},itemHandler:(Item)throws->Void) async throws {
        var marker = "", markers = Set<String>()
        repeat {
            try Task.checkCancellation()
            guard markers.insert(marker).inserted else { throw CatalogError("分页标记重复，未更新清单。") }
            let response = try await page(parent,marker)
            for item in response.items {
                guard !item.name.contains("/"), !item.name.isEmpty, !item.file_id.isEmpty,
                      item.name != ".", item.name != "..", !item.name.contains("\0"),
                      item.type == "folder" || item.type == "file" else { throw CatalogError("无效的云端目录项，保留旧清单。") }
                if item.type == "folder" && item.name.lowercased() == DeviceMetadata.directory { continue }
                try itemHandler(item)
            }
            marker = response.next_marker ?? ""
            afterPage()
        } while !marker.isEmpty
    }
    private static func resolve(_ root:String,page:ReadPage) async throws -> String {
        var parent = "root"
        var seen:Set<String> = [parent]
        for part in try normalized(root).split(separator:"/") {
            var selected:String?
            try await walk(parent,page:page) { item in
                if item.type == "folder" && item.name == part {
                    guard selected == nil else { throw CatalogError("云端存在同名目录。") }
                    selected = item.file_id
                }
            }
            guard let selected else { throw CatalogError("未找到指定云盘目录，请检查空间和路径。") }
            guard seen.insert(selected).inserted else { throw CatalogError("云盘目录重复，未更新清单。") }
            parent = selected
        }
        return parent
    }
    static func collect(root:String,origin:String,progress:(String)->Void,page:ReadPage) async throws -> Inventory {
        let path = try normalized(root)
        var pending = [(try await resolve(path,page:page),"")]
        var seen = Set<String>()
        var files = [Inventory.Entry]()
        while let (parent,prefix) = pending.popLast() {
            guard seen.insert(parent).inserted else { throw CatalogError("云盘目录重复，未更新清单。") }
            try await walk(parent,page:page,afterPage:{
                progress("正在盘点阿里云盘 · \(seen.count) 个目录 · \(files.count) 个文件")
            }) { item in
                if item.type == "folder" {
                    pending.append((item.file_id,prefix+item.name+"/"))
                } else if Inventory.supported(item.name) {
                    guard let size = item.size, size >= 0 else { throw CatalogError("云端缺少文件大小，保留旧清单。") }
                    files.append(.init(path:prefix+item.name,size:size))
                }
            }
        }
        return Inventory(date:Date(),origin:origin+" /"+path,files:files)
    }
}
