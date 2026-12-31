import AppKit
import NetFS
import Security
import LocalAuthentication
import CryptoKit

// Local opt-in only. Never store a password or a server supplied by a catalog.
struct NASLogin: Codable, Equatable {
    let origin:String
    let key:UUID?

    static func url(_ origin:String,volume:String) -> URL? {
        guard origin.hasPrefix("//"), !origin.contains("\\"),
              SHA256.hash(data:Data(origin.utf8)).map({String(format:"%02x",$0)}).joined() == volume,
              let parts = URLComponents(string:"smb:"+origin),
              parts.host?.isEmpty == false, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !parts.path.contains("\0"), parts.path.split(separator:"/").count == 1,
              !["/.","/.."].contains(parts.path) else { return nil }
        return parts.url
    }

    static func capture(_ grant:BackupGrant) throws -> String {
        let failure = CatalogError("请先在访达挂载原 SMB 共享，再开启自动重连。")
        var buffer:UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&buffer,MNT_NOWAIT)
        guard count > 0, let buffer else { throw failure }
        defer { free(buffer) }
        func text<T>(_ value:T) -> String {
            withUnsafeBytes(of:value) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
        }
        for i in 0..<Int(count) {
            let fs = buffer[i]
            guard text(fs.f_mntonname) == MountedDisk.root(of:grant.path),
                  text(fs.f_fstypename) == "smbfs" else { continue }
            let origin = text(fs.f_mntfromname)
            guard url(origin,volume:grant.volume) != nil else { throw failure }
            return origin
        }
        throw failure
    }

    private var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.shawn.kept.smb",
         kSecAttrAccount as String:key?.uuidString ?? ""]
    }
    func store(_ password:String) throws {
        guard key != nil else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(password.utf8)
        attributes[kSecAttrLabel as String] = "在册 · NAS 自动重连"
        guard SecItemAdd(attributes as CFDictionary,nil) == errSecSuccess else {
            throw CatalogError("无法保存到本机钥匙串，未开启自动重连。")
        }
    }
    func forget() throws {
        guard key != nil else { return }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CatalogError("未能移除钥匙串中的「在册 · NAS 自动重连」密码。")
        }
    }
    func password() -> String? {
        guard key != nil else { return nil }
        var attributes = query
        attributes[kSecReturnData as String] = true
        let context = LAContext()
        context.interactionNotAllowed = true
        attributes[kSecUseAuthenticationContext as String] = context
        var item:CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary,&item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
}

@MainActor final class NASMount {
    private var request:UnsafeMutableRawPointer?
    private var attempts = 0
    private var next = ContinuousClock.now
    private(set) var stopped = false

    func cancel() {
        stopped = true
        if let request { NetFSMountURLCancel(request) }
        request = nil
    }

    func attempt(_ login:NASLogin,volume:String,report:@escaping (String)->Void) {
        guard !stopped, ContinuousClock.now >= next else { return }
        if let request { NetFSMountURLCancel(request); self.request = nil }
        guard let url = NASLogin.url(login.origin,volume:volume) else {
            stopped = true; report("共享身份不匹配，请重新开启自动重连。"); return
        }
        let password = login.password()
        guard login.key == nil || password != nil else {
            stopped = true; report("无法读取钥匙串，请重新开启自动重连。"); return
        }
        attempts += 1
        let generation = attempts
        next = .now + .seconds(45)
        report("正在重新连接 NAS…")
        let options = NSMutableDictionary(dictionary:["UIOption":"NoUI"])
        let status = NetFSMountURLAsync(url as CFURL,nil,nil,password as CFString?,options,nil,&request,.main) {
            [weak self] code,_,_ in
            guard let self, !self.stopped, self.attempts == generation else { return }
            self.result(code,report:report)
        }
        if status != 0 { result(status,report:report) }
    }

    private func result(_ status:Int32,report:(String)->Void) {
        request = nil
        if status == EAUTH || status == EACCES || status == EPERM {
            stopped = true
            report("NAS 登录失败，已暂停重试。请在访达连接后重新开启自动重连。")
        } else if status == 0 || status == EEXIST {
            next = .now + .seconds(60)
            report("正在核对原挂载位置…")
        } else {
            next = .now + .seconds(min(60,5 << min(4,attempts-1)))
            report("NAS 暂不可用，将自动重试。")
        }
    }
}

extension Model {
    func setNASReconnect(_ source:Source,enabled:Bool,password:String = "") throws {
        guard source.medium == .network, var binding = grant(source),
              cat.sources.contains(where:{ $0.id == source.id && $0.path == source.path }),
              enabled != (binding.nas != nil) else { return }
        if enabled {
            guard binding.automatic else { return }
            let login = try NASLogin(origin:demo ? "" : NASLogin.capture(binding),
                                     key:demo || password.isEmpty ? nil : UUID())
            if !demo { try login.store(password) }
            binding.nas = login
            saveGrant(binding,for:source)
        } else {
            let old = binding.nas
            binding.nas = nil
            saveGrant(binding,for:source)
            if !demo { try old?.forget() }
        }
    }

    func stopNASWatch() {
        nasWatch?.cancel()
        nasWatch = nil
        for mount in nasMounts.values { mount.cancel() }
        nasMounts.removeAll()
        nasStatus.removeAll()
    }

    func watchNAS() {
        guard nasWatch == nil else { return }
        nasWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.checkNAS() == true else { self?.nasWatch = nil; return }
                do { try await Task.sleep(for:.seconds(5)) } catch { return }
            }
        }
    }

    // The mount table is cached. Never touch paths on an unresponsive server here.
    func checkNAS() -> Bool {
        let sources = cat.sources.filter { source in
            guard source.medium == .network, source.inventory == nil,
                  let binding = grant(source), binding.automatic, binding.nas != nil else { return false }
            return cat.visibleBackups.contains { $0.id == source.groupID && $0.scope != .phone }
                && cat.sources.filter { $0.groupID == source.groupID }.count == 1
        }
        for id in Array(nasMounts.keys) where !sources.contains(where:{ $0.id == id }) {
            nasMounts.removeValue(forKey:id)?.cancel()
            nasStatus[id] = nil
        }
        guard !sources.isEmpty else { return false }
        let mounts = demo ? nil : PreviewMounts()
        var requested = Set<String>()
        for source in sources {
            guard let binding = grant(source), let login = binding.nas else { continue }
            let id = source.id
            let state = BackupConnection(source,demo:demo,mounts:mounts)
            if state == .mounted || state == .simulatedOnline {
                if let pending = nasMounts.removeValue(forKey:id) {
                    pending.cancel()
                    nasStatus[id] = nil
                    backupMounts = mounts
                    if activeBackup != id { enqueueRecoveredBackup(id) }
                }
                continue
            }
            guard state == .offline else { continue }
            if demo {
                toggleSampleConnection(source)
                if cat.sources.first(where:{ $0.id == id })?.connected == true {
                    enqueueRecoveredBackup(id)
                }
                continue
            }
            if nasMounts[id] == nil { nasMounts[id] = NASMount() }
            // Multiple authorized directories can share one SMB mount.
            guard requested.insert(binding.volume).inserted else { continue }
            nasMounts[id]?.attempt(login,volume:binding.volume) { [weak self] message in
                self?.nasStatus[id] = message
            }
        }
        return true
    }
}
