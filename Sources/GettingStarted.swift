import SwiftUI

enum GuideArtwork {
    static let mark = Bundle.main.url(forResource:"KeptMark",withExtension:"png").flatMap { NSImage(contentsOf:$0) }
    static let gallery = Bundle.main.url(forResource:"WelcomeGallery",withExtension:"jpg").flatMap { NSImage(contentsOf:$0) }
}

extension Model {
    func begin(_ action:StartAction) {
        guard !updateBlocked, !hotSetupRequired, cat.isMainLibrary else { return }
        closeGuide()
        go(.all)
        switch action {
        case .files: importing = true
        case .photos: chooseApplePhotos()
        case .backup: startingBackup = true
        }
    }
}

struct GettingStarted:View {
    @ObservedObject var m:Model
    let step:GuideStep
    var body:some View {
        Group {
            switch step {
            case .welcome: welcome
            case .sources: sources
            case .storage:
                HotSettingsView(m:m,onboarding:true,onSave:{ m.guide = .ready })
            case .ready: ready
            }
        }.padding(step == .storage ? 0 : 32)
            .background(Color.shelf,in:RoundedRectangle(cornerRadius:20))
            .frame(maxWidth:.infinity,maxHeight:.infinity).padding(.top,20)
    }

    private var welcome:some View {
        HStack(spacing:36) {
            VStack(alignment:.leading,spacing:16) {
                if let mark = GuideArtwork.mark {
                    Image(nsImage:mark).resizable().scaledToFit().frame(width:64,height:64).accessibilityHidden(true)
                }
                Text("欢迎使用在册").font(KeptUI.title)
                Text("把散落在 Mac 和硬盘上的照片放进同一个图库。即使硬盘不在身边，也能浏览已保存的预览。")
                    .foregroundStyle(Color.muted).lineSpacing(5).fixedSize(horizontal:false,vertical:true)
                Button("开始使用") { m.guide = .sources }
                    .buttonStyle(ActionStyle(primary:true)).keyboardShortcut(.defaultAction)
                HStack(spacing:16) {
                    Button("体验演示库") {
                        m.perform {
                            if !m.demo { try m.openLibrary(true) }
                            m.closeGuide()
                            m.go(.all)
                        }
                    }
                    Button("从备份恢复…") { m.restore() }
                }.foregroundStyle(Color.accentInk)
                if !m.hotSetupRequired {
                    Button("返回图库") { m.closeGuide() }.keyboardShortcut(.cancelAction)
                } else {
                    Button("跳过介绍，直接设置存储") { m.continueGuide(skip:true) }.foregroundStyle(Color.muted)
                }
            }.frame(width:252,alignment:.leading)
            if let gallery = GuideArtwork.gallery {
                Image(nsImage:gallery).resizable().interpolation(.high).scaledToFit().frame(width:520,height:330)
                    .clipShape(RoundedRectangle(cornerRadius:KeptUI.panelRadius))
                    .shadow(color:Color.ink.opacity(0.12),radius:12,y:5)
                    .accessibilityLabel("在册演示库中的照片、相册和存储详情")
            }
        }
    }
    private var sources:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("你的照片在哪里？").font(KeptUI.title)
            Text("可多选。这里只用来推荐下一步，不会读取文件。").foregroundStyle(Color.muted)
            VStack(spacing:0) {
                ForEach(PhotoOrigin.allCases,id:\.self) { item in
                    if item != .apple { Divider() }
                    Toggle(isOn:Binding(get:{ m.origins.contains(item) },set:{ selected in
                        if selected { m.origins.insert(item) } else { m.origins.remove(item) }
                    })) {
                        VStack(alignment:.leading,spacing:3) {
                            Text(item.rawValue).fontWeight(.medium)
                            Text(item.detail).font(KeptUI.caption).foregroundStyle(Color.muted)
                        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.toggleStyle(.checkbox).frame(height:58).accessibilityLabel(item.rawValue)
                }
            }.padding(.horizontal,16).background(Color.plane,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
            HStack(spacing:16) {
                Button("上一步") { m.guide = .welcome }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button("稍后再选") { m.continueGuide(skip:true) }
                Button("继续") { m.continueGuide() }.buttonStyle(ActionStyle(primary:true))
                    .keyboardShortcut(.defaultAction).disabled(m.origins.isEmpty)
            }
        }.frame(width:540)
    }
    private var ready:some View {
        VStack(alignment:.leading,spacing:18) {
            Label("图库已准备好",systemImage:"checkmark.circle").font(KeptUI.title)
            Text("选择一项开始。之后也能在「导入」或「存储管理」里继续。").foregroundStyle(Color.muted)
            ForEach(m.startActions,id:\.self) { action in
                HStack {
                    Text(action.detail).foregroundStyle(Color.muted)
                    Spacer()
                    Button(action.rawValue) { m.begin(action) }
                        .buttonStyle(ActionStyle(primary:action == m.startActions.first))
                        .disabled(m.updateBlocked)
                }
            }
            Divider()
            HStack {
                Button("重选来源") { m.guide = .sources }
                Spacer()
                Button("稍后再说") { m.closeGuide() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            }
        }.frame(width:560)
    }
}
