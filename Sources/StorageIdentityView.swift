import SwiftUI

// A display identity only. It never determines how to connect or validate.
struct StorageIdentityIcon:View {
    private enum Kind {
        case nas, ali, baidu, listing, cloud, phone, local(String)

        init(source:Source) {
            if source.isApplePhotos { self = .local(source.symbol); return }
            if source.medium == .phone || source.groupID == .phone { self = .phone; return }
            if source.inventory?.aliScope != nil { self = .ali; return }
            // Imported lists do not persist a provider. Only use a branded
            // mark if the provider is identifiable from the saved record.
            if source.medium == .cloud || (source.medium == nil && source.groupID == .cloud)
                || (source.listingOnly == true && source.path.isEmpty) {
                let label = (source.name+" "+(source.inventory?.origin ?? "")).lowercased()
                let ali = [BackupSetup.Method.ali.rawValue,"aliyundrive","alipan"].contains { label.contains($0) }
                let baidu = [BackupSetup.Method.baidu.rawValue,"百度云盘","baidupan","baidu netdisk"].contains { label.contains($0) }
                if ali != baidu { self = ali ? .ali : .baidu }
                else { self = source.listingOnly == true ? .listing : .cloud }
                return
            }
            if source.name.contains(BackupSetup.Method.listing.rawValue) && source.path.isEmpty { self = .listing }
            else if source.medium == .network || source.groupID == .nas { self = .nas }
            else { self = .local(source.symbol) }
        }
    }
    private let kind:Kind

    init(source:Source) { kind = Kind(source:source) }
    init(method:BackupSetup.Method) {
        switch method {
        case .folder: kind = .nas
        case .ali: kind = .ali
        case .baidu: kind = .baidu
        case .listing: kind = .listing
        }
    }

    var body:some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width/42,proxy.size.height/38)
            artwork.frame(width:42,height:38)
                .shadow(color:.black.opacity(0.12),radius:2,y:2)
                .scaleEffect(scale)
                .frame(width:proxy.size.width,height:proxy.size.height)
        }.accessibilityHidden(true)
    }

    @ViewBuilder private var artwork:some View {
        switch kind {
        case .nas:
            HStack(spacing:2) {
                ForEach(0..<3,id:\.self) { _ in
                    RoundedRectangle(cornerRadius:1.8)
                        .fill(LinearGradient(colors:[.black.opacity(0.68),.black.opacity(0.86)],startPoint:.top,endPoint:.bottom))
                        .frame(width:7,height:21)
                        .overlay(alignment:.bottom) {
                            Capsule().fill(.white.opacity(0.52)).frame(width:3,height:1.5).padding(.bottom,3)
                        }
                }
            }.padding(4)
                .background(LinearGradient(colors:[.white,.gray],startPoint:.topLeading,endPoint:.bottomTrailing),
                            in:RoundedRectangle(cornerRadius:5))
                .overlay { RoundedRectangle(cornerRadius:5).strokeBorder(.white.opacity(0.38),lineWidth:0.8) }
        case .ali:
            cloud(colors:[.cyan,.blue,.purple],symbol:"bolt.fill")
        case .baidu:
            cloud(colors:[.cyan,.blue],symbol:"infinity")
        case .cloud:
            cloud(colors:[.diskBlue,.infoInk],symbol:nil)
        case .listing:
            Image(systemName:"doc.text.fill").font(.system(size:30))
                .foregroundStyle(LinearGradient(colors:[Color.diskGold,Color.orange],startPoint:.top,endPoint:.bottom))
        case .phone:
            RoundedRectangle(cornerRadius:5)
                .fill(LinearGradient(colors:[.cyan,.blue,.indigo],startPoint:.topLeading,endPoint:.bottomTrailing))
                .frame(width:19,height:33)
                .overlay { RoundedRectangle(cornerRadius:5).strokeBorder(Color.black.opacity(0.78),lineWidth:1.6) }
                .overlay(alignment:.top) { Capsule().fill(.black.opacity(0.8)).frame(width:7,height:2).padding(.top,3) }
                .overlay(alignment:.bottom) { Capsule().fill(.white).frame(width:8,height:1).padding(.bottom,3) }
        case .local(let symbol):
            Image(systemName:symbol).font(.system(size:26)).foregroundStyle(Color.muted)
        }
    }

    private func cloud(colors:[Color],symbol:String?) -> some View {
        Image(systemName:"cloud.fill").font(.system(size:30,weight:.medium))
            .foregroundStyle(LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing))
            .overlay {
                if let symbol {
                    Image(systemName:symbol).font(.system(size:13,weight:.bold)).foregroundStyle(.white).offset(y:2)
                }
            }
    }
}

struct BackupStatusLabel:View {
    let state:BackupConnection
    let demo:Bool

    var body:some View {
        switch state {
        case .offline:
            warning(demo ? "模拟离线" : "已离线","wifi.slash")
                .help(demo ? "在备份设置中模拟接入此位置。" : "原来的共享位置未挂载。请先在访达中连接，再重新校验。")
        case .partialOffline(let n,let total):
            warning("\(n)/\(total) 个位置离线","wifi.slash").help("在核对结果中查看各位置的连接状态。")
        case .unbound:
            warning("未连接 · 未绑定","exclamationmark.circle")
                .help("尚未绑定目录或账号。请在备份设置中编辑位置，或选择检查方式。")
        case .partialUnbound(let n,let total):
            warning("\(n)/\(total) 个位置未绑定","exclamationmark.circle")
        case .simulatedOnline:
            StorageStatusLabel(text:"模拟在线",online:true)
        case .mounted:
            Label("已挂载",systemImage:"externaldrive").help("系统已挂载该卷。目录能否读取，请重新校验。")
        case .unconfirmed:
            Label("连接未确认",systemImage:"questionmark.circle").help("打开此页不会连接备份位置。请手动检查。")
        case .listing:
            Label("仅清单",systemImage:"doc.text").help("仅有导入的清单，无法确认设备是否在线。")
        case .mixed:
            Label("按位置查看",systemImage:"list.bullet")
        }
    }

    private func warning(_ text:String,_ icon:String) -> some View {
        HStack(spacing:5) {
            Image(systemName:icon).accessibilityHidden(true)
            Text(text)
        }.font(KeptUI.caption.weight(.semibold)).foregroundStyle(Color.warn)
            .padding(.horizontal,7).padding(.vertical,2)
            .background(Color.warn.opacity(0.12),in:Capsule())
    }
}

struct StorageStatusLabel:View {
    let text:String
    let online:Bool?

    var body:some View {
        HStack(spacing:7) {
            Group {
                switch online {
                case true?:
                    Circle().fill(Color.accentInk).frame(width:8,height:8)
                        .background(Circle().fill(KeptUI.selection).padding(-2))
                case false?:
                    Circle().strokeBorder(Color.muted,lineWidth:1.5).frame(width:8,height:8)
                case nil:
                    Capsule().fill(Color.muted.opacity(0.75)).frame(width:8,height:2)
                }
            }.frame(width:10,height:12).accessibilityHidden(true)
            Text(text)
        }
    }
}
