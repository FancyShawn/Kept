import Foundation

struct AppVersion:Equatable {
    let name:String
    let build:Int
    var label:String { "\(name) (\(build))" }
    static let current = AppVersion(info:Bundle.main.infoDictionary ?? [:])
    init(info:[String:Any]) {
        name = info["CFBundleShortVersionString"] as? String ?? "开发版"
        build = Int(info["CFBundleVersion"] as? String ?? "") ?? 0
    }
}

enum GuideStep { case welcome, sources, storage, ready }
enum PhotoOrigin:String,CaseIterable {
    case apple = "Apple 照片", mac = "Mac 本地文件夹", disk = "移动硬盘", card = "相机或存储卡", backup = "NAS 或网盘中的已有备份"
    var action:StartAction {
        switch self {
        case .apple: return .photos
        case .backup: return .backup
        default: return .files
        }
    }
    var detail:String {
        switch self {
        case .mac: return "选择照片文件夹，检查重复项后再复制。"
        case .disk: return "从硬盘导入照片，已有目录和原片保留在盘上。"
        case .card: return "从相机卡复制所选照片和视频，不清空存储卡。"
        default: return action.detail
        }
    }
}
enum StartAction:String,CaseIterable {
    case files = "导入照片和视频", photos = "接入 Apple 照片", backup = "接入已有备份"
    var detail:String {
        switch self {
        case .files: return "先检查重复项，确认后复制所选文件，保留来源。"
        case .photos: return "只读接入，原件仍由「照片」管理。"
        case .backup: return "核对已有副本，不自动上传。目录清单只核对文件信息。"
        }
    }
}

extension Model {
    var needsWelcome:Bool { hotSetupRequired && !usesPreviousMacLocation && cat.sources.isEmpty && cat.devices.isEmpty && cat.projects.isEmpty }
    var updateBlocked:Bool { busy || backingUp || activeBackup != nil || importWorking || importing || auditRunning || trashPlan != nil }

    func startExperience(version:AppVersion = .current) {
        guidanceEnabled = true
        if needsWelcome { guide = .welcome }
        let previous = defaults.integer(forKey:"lastPresentedBuild")
        if !hotSetupRequired && version.build > previous { settingsPage = .changes }
        if version.build > previous { defaults.set(version.build,forKey:"lastPresentedBuild") }
    }
    func replayGuide() {
        guard cat.isMainLibrary, !updateBlocked else { return }
        settingsPage = nil
        origins.removeAll()
        guide = .welcome
    }
    var startActions:[StartAction] {
        let chosen = Set(origins.map(\.action))
        let actions = StartAction.allCases.filter { chosen.contains($0) }
        return actions.isEmpty ? StartAction.allCases : actions
    }
    func continueGuide(skip:Bool = false) {
        if skip { origins.removeAll() }
        guide = hotSetupRequired ? .storage : .ready
    }
    func closeGuide() {
        guide = nil
        origins.removeAll()
    }
    func tipKey(_ name:String) -> String { "guide.\(cat.workspaceID).\(name)" }
    func showFirstTip(_ name:String,_ message:String) {
        guard guidanceEnabled, !defaults.bool(forKey:tipKey(name)) else { return }
        defaults.set(true,forKey:tipKey(name))
        note(message)
    }
}
