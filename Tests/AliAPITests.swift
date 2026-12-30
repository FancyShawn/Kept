import Foundation
import CryptoKit

@MainActor
func exerciseAliAPI(_ root:URL) async throws {
    let suite = "AliTest-"+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let store = try Storage(root:root.appendingPathComponent("ali-tests"))
    let source = Source(name:"Ali",groupID:.cloud,connected:false,medium:.cloud)
    try store.save(Catalog(demo:false,sources:[source]))
    let model = try Model(store,sample:false,defaults:defaults)
    precondition(model.aliAppID.isEmpty)
    try model.saveAliAppID("  public-app-id  ")
    let restarted = try Model(store,sample:false,defaults:defaults)
    precondition(restarted.aliAppID == "public-app-id")
    precondition((try? AliAPI.appID("https://example.com")) == nil)
    try model.saveAliAppID("")
    precondition(model.aliAppID.isEmpty)
    print("PASS · public App ID local configuration, validation, restart and removal")

    let ticket = #"{"qrCodeUrl":"https://openapi.alipan.com/oauth/qrcode/session/image","sid":"session"}"#
    var polls = 0, lists = 0
    var challenge = ""
    var changes = [String]()
    let api = AliAPI(send:{ request in
        let url = request.url!
        precondition(url.scheme == "https" && url.host == "openapi.alipan.com" && url.query == nil)
        let auth = request.value(forHTTPHeaderField:"Authorization")
        let body = try JSONSerialization.jsonObject(with:request.httpBody ?? Data("{}".utf8)) as! [String:Any]
        if url.path.hasPrefix("/oauth") { precondition(auth == nil) }
        else { precondition(auth == "Bearer temporary-access") }
        let json:String
        switch url.path {
        case "/oauth/authorize/qrcode":
            precondition(body["scopes"] as? [String] == ["user:base","file:all:read"])
            precondition(body["client_id"] as? String == "public-app-id" && body["client_secret"] == nil)
            precondition(body["code_challenge_method"] as? String == "S256")
            challenge = body["code_challenge"] as! String
            json = ticket
        case "/oauth/qrcode/session/image":
            precondition(request.httpMethod == "GET")
            return (Data([1,2,3]),200)
        case "/oauth/qrcode/session/status":
            precondition(request.httpMethod == "GET")
            json = [#"{"status":"WaitLogin"}"#,#"{"status":"ScanSuccess"}"#,#"{"status":"LoginSuccess","authCode":"one-time"}"#][polls]
            polls += 1
        case "/oauth/access_token":
            let verifier = body["code_verifier"] as! String
            let digest = Data(SHA256.hash(data:Data(verifier.utf8))).base64EncodedString()
                .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_")
            precondition(verifier.count == 64 && challenge == digest && body["code"] as? String == "one-time")
            precondition(body["grant_type"] as? String == "authorization_code" && body["client_secret"] == nil)
            json = #"{"access_token":"temporary-access","refresh_token":"never-persist"}"#
        case "/adrive/v1.0/user/getDriveInfo":
            json = #"{"name":"test-name","user_id":"account-123","default_drive_id":"default","backup_drive_id":"backup"}"#
        case "/adrive/v1.0/openFile/list":
            precondition(body["drive_id"] as? String == "backup")
            lists += 1
            if lists == 1 { return (Data(),429) }
            switch body["parent_file_id"] as! String {
            case "root":
                if lists == 2 { precondition(body["type"] as? String == "folder") }
                json = #"{"items":[{"name":"照片","type":"folder","file_id":"folder"}]}"#
            case "folder":
                if body["marker"] == nil {
                    json = #"{"items":[{"name":"a.heic","type":"file","file_id":"pic","size":5}],"next_marker":"next"}"#
                } else {
                    precondition(body["marker"] as? String == "next")
                    json = #"{"items":[{"name":"a.mov","type":"file","file_id":"mov","size":4},{"name":"a.xmp","type":"file","file_id":"xmp","size":3}]}"#
                }
            default: preconditionFailure("Unexpected folder")
            }
        default: preconditionFailure("Unexpected request")
        }
        return (Data(json.utf8),200)
    },wait:{ _ in })
    let token = try await api.authorize(appID:"public-app-id") { event in
        switch event {
        case .image(let data): precondition(data.count == 3); changes.append("image")
        case .scanned: changes.append("scanned")
        case .confirmed: changes.append("confirmed")
        }
    }
    precondition(changes == ["image","scanned","confirmed"] && polls == 3)
    let session = try await api.connect(token,previous:nil)
    let folders = try await session.folders(.backup,path:"")
    precondition(folders == ["照片"] && lists == 2)
    print("PASS · QR lifecycle, S256 exchange, least privilege, authenticated space selection and folder browsing")

    model.inventory(source,request:.ali(session,.backup,"/照片/"))
    await model.job?.value
    let current = try store.load(false)!.sources[0]
    let listing = current.inventory!
    precondition(lists == 5 && listing.files.count == 3 && listing.aliScope?.folder == "照片" && listing.aliScope?.drive == .backup)
    let backup = try store.snapshot(model.cat)
    for privateValue in ["temporary-access","never-persist","one-time","test-name","account-123","public-app-id"] {
        precondition(backup.range(of:Data(privateValue.utf8)) == nil)
    }
    do {
        _ = try await api.connect(token,previous:.init(account:"other",drive:.standard,folder:""))
        preconditionFailure("Account swap")
    } catch is CatalogError {}
    model.inventory(current,request:.ali(session,.backup,"照片"))
    model.job?.cancel()
    await model.job?.value
    precondition(model.cat.sources[0].inventory?.date == listing.date)
    print("PASS · paged inventory, rate limit retry, Live Photo components, offline persistence, cancellation and account isolation")

    let responses = [ticket.replacingOccurrences(of:"openapi.alipan.com",with:"untrusted.example"),
                     ticket.replacingOccurrences(of:"session",with:"../other"),ticket,ticket,ticket]
    for (i,first) in responses.enumerated() {
        var calls = 0
        let failing = AliAPI(send:{ request in
            calls += 1
            precondition(request.url?.host == "openapi.alipan.com")
            if calls == 1 { return (Data(first.utf8),200) }
            if calls == 2 { return (Data("sensitive".utf8),i == 2 ? 302 : 200) }
            return (Data((i == 3 ? #"{"status":"QRCodeExpired"}"# : #"{"status":"LoginSuccess"}"#).utf8),200)
        },wait:{ _ in })
        do {
            _ = try await failing.authorize(appID:"app") { _ in }
            preconditionFailure("Accepted invalid QR")
        } catch let error as CatalogError {
            precondition(!error.message.contains("sensitive"))
            precondition(calls == [1,1,2,3,3][i])
        }
    }
    print("PASS · untrusted QR image, invalid SID, redirect, expired QR and absent code rejected")
}
