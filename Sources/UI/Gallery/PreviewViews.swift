import SwiftUI
import AVKit

// Use AVKit directly so command-line builds link the macOS player framework.
private struct PreviewPlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

struct OfflineViewer<Header:View>:View {
    @ObservedObject var m:Model
    let a:Asset
    let header:(PreviewZoom?)->Header
    @State private var original = LocalOriginal()
    @State private var cover:NSImage?
    @StateObject private var zoom = PreviewZoom()
    @State private var player:AVPlayer?
    @State private var playing = false
    @State private var loading = true

    private var caption:String {
        if a.sample { return playing ? "演示库 · 静音示例短片" : "演示库 · 示例图片" }
        if playing {
            if let label = original.videoLabel { return label+" · 完整视频" }
            return "离线预览 · 静音抽帧，最长 5 秒"
        }
        if let label = original.stillLabel { return label }
        if loading { return "正在查找本地原片…" }
        return cover != nil ? "离线预览 · 缩略图" : "缺少离线预览"
    }

    var body:some View {
        VStack(spacing:0) {
            header(!playing && cover != nil ? zoom : nil)
            Divider()
            ZStack {
                Color.photoMat
                if playing, let player, let item = player.currentItem {
                    PreviewPlayer(player:player)
                        .onAppear { player.play() }
                        .onDisappear { player.pause() }
                        .onReceive(item.publisher(for:\.status)) { status in
                            if status == .failed { fallback(failed:player) }
                        }
                        .onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemFailedToPlayToEndTime,object:item)) { _ in
                            fallback(failed:player)
                        }
                } else if let cover {
                    PreviewPhoto(image:cover,zoom:zoom)
                        .accessibilityLabel(a.name)
                        .help("滚轮或双指缩放，放大后拖动查看，双击切换两倍和适应窗口")
                } else if loading {
                    ProgressView()
                } else {
                    ContentUnavailableView("没有可用的本地预览",systemImage:"photo.badge.exclamationmark",
                        description:Text("可在「离线预览」中选择一个存有原件的位置补齐。"))
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
            HStack(spacing:14) {
                Text("\(a.name) · \(sizeText(a.bytes)) · \(caption)")
                    .font(KeptUI.caption).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle).help(a.name+" · "+caption)
                Spacer()
                if player != nil && cover != nil {
                    Button(playing ? "查看封面" : (original.videoLabel != nil ? "播放原片" : "播放预览")) {
                        zoom.set(1)
                        playing.toggle()
                    }.buttonStyle(ActionStyle()).fixedSize()
                }
                if a.locations.isEmpty {
                    Text("历史记录 · 原件位置待核对").foregroundStyle(Color.warn)
                } else if a.locations.allSatisfy({ $0.source.isApplePhotos }) {
                    Text("原件由 Apple 照片管理").foregroundStyle(Color.muted)
                } else {
                    ChoiceMenu(label:"取原片位置",value:"定位原片",icon:"folder",tint:.muted) {
                        ForEach(a.locations.filter { !$0.source.isApplePhotos }) { loc in
                            Button(loc.source.displayName+"  ·  "+loc.copy.primary) { m.revealOriginal(loc) }
                        }
                    }
                        .fixedSize().help("选择后将访问原片和附件，可能唤醒硬盘或下载文件")
                }
            }.padding(.horizontal,20).frame(height:player == nil ? 34 : 48)
        }
        .task {
            cover = MediaFrame.poster(a,store:m.store)
            let resolved = await LocalOriginal.resolve(a,in:m.cat,expanded:true)
            guard !Task.isCancelled else { return }
            original = resolved
            if let still = resolved.still { cover = NSImage(cgImage:still,size:.zero) }
            loading = false
            if let asset = resolved.video {
                player = AVPlayer(playerItem:AVPlayerItem(asset:asset))
            } else {
                player = cachedPlayer()
            }
            player?.isMuted = true
            playing = player != nil && (a.kind == .video || cover == nil)
        }
        .onDisappear { player?.pause(); player = nil }
    }

    private func cachedPlayer() -> AVPlayer? {
        guard let url = LocalPreview.clipURL(a,in:m.store.cache) else { return nil }
        return LocalPreview.present(url) ? AVPlayer(url:url) : nil
    }
    private func fallback(failed:AVPlayer) {
        guard player === failed else { return }
        failed.pause()
        let backup = original.video == nil ? nil : cachedPlayer()
        original.video = nil
        original.videoLabel = nil
        player = backup
        backup?.isMuted = true
        playing = backup != nil
        backup?.play()
    }
}

struct PreviewStatus:View {
    @ObservedObject var m:Model
    @State private var summary:PreviewSummary?
    @State private var failed = false
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            if m.demo {
                Label("演示库使用随应用提供的图片和静音短片。",systemImage:"photo.on.rectangle")
            }
            if summary?.total == 0 {
                Label("还没有可预览的素材",systemImage:"photo.on.rectangle.angled").font(.headline)
                Text("导入照片或视频后，可在这里查看本机预览占用的空间，或补齐缺少的预览。")
                    .foregroundStyle(Color.muted)
            } else if let s = summary {
                HStack {
                    Label(MacModel.current.rawValue,systemImage:MacModel.current.symbol).font(.headline)
                    Spacer()
                    Text(sizeText(s.bytes)).font(.headline).monospacedDigit()
                }
                row("照片与视频封面",s.posters,s.total)
                if s.videos > 0 { row("视频与实况动态预览",s.clips,s.videos) }
                Text("仅统计当前库中未删除的素材，同一内容只算一次。仅有文件清单时无法生成预览。")
                    .font(.callout).foregroundStyle(Color.muted)
                if !s.missing.isEmpty {
                    Divider()
                    Text("缺少 \(s.missing.count) 份预览").font(.headline)
                    Text("选一个位置补齐，优先选择 Mac 或移动硬盘。多个位置可能存有同一原件。")
                        .font(.callout).foregroundStyle(Color.muted)
                    if s.candidates.isEmpty {
                        Text(m.demo ? "缺少随应用提供的示例图。" : "没有可读取的位置。请先接入归档目录并完整校验。").foregroundStyle(Color.warn)
                    }
                    KeptScrollView {
                        VStack(spacing:10) {
                            ForEach(m.cat.sources) { src in
                                if let count = s.candidates[src.id] {
                                    HStack {
                                        Label(src.displayName,systemImage:src.symbol).lineLimit(1)
                                        Spacer()
                                        Text("可尝试 \(count) 份").foregroundStyle(Color.muted)
                                        Button("补齐预览") { m.fillPreviews(s,from:src) }
                                            .buttonStyle(ActionStyle()).disabled(m.busy)
                                    }.help(src.path)
                                }
                            }
                        }
                    }.frame(height:min(176,CGFloat(s.candidates.count)*46))
                } else if s.total > 0 {
                    Label("当前库预览已齐全",systemImage:"checkmark.circle").foregroundStyle(Color.accentInk)
                }
            } else if failed {
                Text("无法读取 Mac 本机预览目录。").foregroundStyle(Color.warn)
            } else {
                ProgressView("正在统计本机预览…")
            }
            if let summary, summary.total > 0 {
                Divider()
                Text("本地原片可用时优先显示原片，否则使用离线预览。预览不计入备份覆盖率。")
                    .font(.callout).foregroundStyle(Color.muted)
            }
        }.fixedSize(horizontal:false,vertical:true)
        .task(id:"\(m.cat.current.id)-\(m.cat.current.revision)-\(m.previewRevision)") {
            failed = false
            summary = nil
            let items = m.all
            guard let cache = m.demo ? Bundle.main.resourceURL?.appendingPathComponent("Samples") : m.store.cache else {
                failed = true
                return
            }
            let work = Task.detached(priority:.utility) { try PreviewSummary.read(assets:items,cache:cache) }
            do {
                let result = try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                if !Task.isCancelled { summary = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
    func row(_ label:String,_ value:Int,_ total:Int) -> some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(label)
                Spacer()
                Text("\(value) / \(total)").monospacedDigit()
            }
            ProgressView(value:Double(value),total:Double(max(1,total))).tint(.accentInk)
        }
    }
}
