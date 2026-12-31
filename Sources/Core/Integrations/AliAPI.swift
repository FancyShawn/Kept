import Foundation
import CryptoKit
import Security

private final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

// No browser cookies, persisted responses, redirected requests or account credentials on disk.
// The only unauthenticated image request is for the official QR image, never user media.
struct AliAPI {
    typealias Transport = (URLRequest) async throws -> (Data,Int)
    let send:Transport
    let wait:(Duration) async throws -> Void

    init(send:Transport? = nil, wait:@escaping (Duration) async throws -> Void = { try await Task.sleep(for:$0) }) {
        self.wait = wait
        if let send { self.send = send; return }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration:config)
        let delegate = NoRedirect()
        self.send = { request in
            let (data,response) = try await session.data(for:request,delegate:delegate)
            return (data,(response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    enum Route {
        case create, image(URL), status(String), exchange, account, list
        func url() throws -> URL {
            let path:String
            switch self {
            case .create: path = "/oauth/authorize/qrcode"
            case .image(let url):
                guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
                      let host = url.host?.lowercased(),
                      ["openapi.alipan.com","openapi.aliyundrive.com","www.alipan.com","www.aliyundrive.com"].contains(host)
                else { throw CatalogError("二维码图片地址不受信任，已停止授权。") }
                return url
            case .status(let sid):
                guard sid.range(of:"^[A-Za-z0-9_-]{1,256}$",options:.regularExpression) != nil else {
                    throw CatalogError("无效的扫码会话，请重新生成二维码。")
                }
                path = "/oauth/qrcode/\(sid)/status"
            case .exchange: path = "/oauth/access_token"
            case .account: path = "/adrive/v1.0/user/getDriveInfo"
            case .list: path = "/adrive/v1.0/openFile/list"
            }
            return URL(string:"https://openapi.alipan.com"+path)!
        }
    }

    private func request(_ route:Route, body:[String:Any]? = nil, token:String? = nil, retries:Int = 0) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url:try route.url(),cachePolicy:.reloadIgnoringLocalCacheData)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject:body)
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        }
        if let token {
            switch route {
            case .account,.list: break
            default: throw CatalogError("该接口不接收访问令牌。")
            }
            guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw CatalogError("请填写有效的访问令牌。") }
            request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        }
        let data:Data, status:Int
        do { (data,status) = try await send(request) }
        catch {
            try Task.checkCancellation()
            throw CatalogError("无法连接阿里云盘，请检查网络后重试。上次清单已保留。")
        }
        try Task.checkCancellation()
        guard status == 200 else {
            // Never echo a response body, URL or transport error, even in diagnostics.
            switch status {
            case 429:
                if retries > 0 {
                    try await wait(.seconds(retries == 2 ? 3 : 8))
                    return try await self.request(route,body:body,token:token,retries:retries-1)
                }
                throw CatalogError("阿里云盘请求频繁，请稍后重试。上次清单已保留。")
            case 300...399: throw CatalogError("阿里云盘接口发生跳转，已停止访问。")
            case 400...499:
                switch route {
                case .create: throw CatalogError("无法申请二维码（\(status)）。请核对 App ID、应用审核状态、扫码及只读权限。")
                case .image,.status: throw CatalogError("二维码不可用，请重新生成。")
                case .exchange: throw CatalogError("未能换取访问令牌，请核对应用的 PKCE 授权配置并重新扫码。")
                default:
                    if status == 401 { throw CatalogError("授权已失效，请重新扫码。上次清单已保留。") }
                    throw CatalogError("读取失败（\(status)）。请核对应用的文件读取权限和账号可访问的目录。")
                }
            default: throw CatalogError("阿里云盘服务暂不可用（\(status)），请稍后重试。")
            }
        }
        return data
    }

    private func json<T:Decodable>(_ route:Route,_ body:[String:Any]? = nil, token:String? = nil) async throws -> T {
        let data = try await request(route,body:body,token:token,retries:token == nil ? 0 : 2)
        guard let value = try? JSONDecoder().decode(T.self,from:data) else {
            throw CatalogError("阿里云盘响应不完整，已停止操作。")
        }
        return value
    }

    static func appID(_ input:String) throws -> String {
        let id = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard id.range(of:"^[A-Za-z0-9_-]{1,128}$",options:.regularExpression) != nil else {
            throw CatalogError("请填写开放平台的 App ID，仅支持字母、数字、下划线与连字符。")
        }
        return id
    }

    enum QRUpdate { case image(Data), scanned, confirmed }
    func authorize(appID:String, update:(QRUpdate) async throws -> Void) async throws -> String {
        struct QR:Decodable { let qrCodeUrl:URL; let sid:String }
        struct Poll:Decodable { let status:String; let authCode:String? }
        struct Access:Decodable { let access_token:String }
        let id = try Self.appID(appID)
        var bytes = [UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes) == errSecSuccess else {
            throw CatalogError("无法安全启动授权，请重试。")
        }
        let verifier = bytes.map { String(format:"%02x",$0) }.joined()
        // The official Aliyunpan SDK retains the trailing '=' in its S256 challenge.
        let challenge = Data(SHA256.hash(data:Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_")
        let ticket:QR = try await json(.create,["client_id":id,"scopes":["user:base","file:all:read"],
                                                 "code_challenge_method":"S256","code_challenge":challenge])
        let deadline = ContinuousClock.now.advanced(by:.seconds(180))
        let route = Route.status(ticket.sid)
        _ = try route.url()
        let image = try await request(.image(ticket.qrCodeUrl))
        guard !image.isEmpty, image.count <= 2097152 else { throw CatalogError("二维码图片异常，请重试。") }
        try await update(.image(image))
        let expired = CatalogError("二维码已过期，请重新生成。")
        while ContinuousClock.now < deadline {
            try await wait(.seconds(2))
            guard ContinuousClock.now < deadline else { throw expired }
            let result:Poll = try await json(route)
            switch result.status {
            case "WaitLogin": continue
            case "ScanSuccess": try await update(.scanned)
            case "QRCodeExpired": throw expired
            case "LoginSuccess":
                guard let code = result.authCode, !code.isEmpty else { throw CatalogError("未收到授权码，请重新扫码。") }
                try await update(.confirmed)
                let access:Access = try await json(.exchange,["client_id":id,"grant_type":"authorization_code",
                                                              "code":code,"code_verifier":verifier])
                guard !access.access_token.isEmpty else { throw CatalogError("授权失败，请重新扫码。") }
                return access.access_token
            default: throw CatalogError("本次授权已取消或未获确认，请重新扫码。")
            }
        }
        throw expired
    }

    struct Account:Decodable {
        let name:String?
        let user_id:String
        let default_drive_id:String
        let backup_drive_id:String?
        let resource_drive_id:String?
        var fingerprint:String { Data(SHA256.hash(data:Data(user_id.utf8))).base64EncodedString() }
        func driveID(_ drive:AliInventory.Drive) -> String? {
            switch drive {
            case .standard: return default_drive_id
            case .backup: return backup_drive_id
            case .resource: return resource_drive_id
            }
        }
    }
    func connect(_ token:String,previous:AliInventory.Scope?) async throws -> AliInventory.Connection {
        let account:Account = try await json(.account,[:],token:token)
        guard !account.user_id.isEmpty, !account.default_drive_id.isEmpty else { throw CatalogError("未能获取账号空间。") }
        if let previous, previous.account != account.fingerprint {
            throw CatalogError("本次账号与上次盘点不同。请切换账号，或为此账号添加新位置。")
        }
        return .init(account:account,token:token,api:self)
    }
    func list(token:String,driveID:String,parent:String,marker:String,foldersOnly:Bool) async throws -> AliInventory.Page {
        var body:[String:Any] = ["drive_id":driveID,"parent_file_id":parent,"limit":100]
        if !marker.isEmpty { body["marker"] = marker }
        if foldersOnly { body["type"] = "folder" }
        try await wait(.milliseconds(300))
        return try await json(.list,body,token:token)
    }
}
