import SwiftUI
import AppKit

struct LibraryButtonBounds:PreferenceKey {
    static let defaultValue:Anchor<CGRect>? = nil
    static func reduce(value:inout Anchor<CGRect>?,nextValue:() -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct LibraryButtonStyle:ButtonStyle {
    @State private var hover = false
    func makeBody(configuration:Configuration) -> some View {
        configuration.label
            .background(hover || configuration.isPressed ? Color.surface : Color.clear,in:RoundedRectangle(cornerRadius:10))
            .onHover { hover = $0 }
    }
}

struct LibraryDropdown:View {
    @ObservedObject var m:Model
    @Binding var isPresented:Bool
    @State private var highlighted:Int?
    @FocusState private var focused:Bool
    private let rowHeight:CGFloat = 50
    private var environmentIndex:Int { m.cat.libraries.count + (m.cat.isMainLibrary ? 1 : 0) }

    private func heading(_ name:String) -> some View {
        Text(name).font(KeptUI.caption).foregroundStyle(Color.muted)
            .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,12).padding(.top,5)
    }

    private func choose(_ index:Int) {
        isPresented = false
        guard !m.busy, !m.importWorking else { return }
        if index == environmentIndex || index == environmentIndex+1 {
            let demo = index == environmentIndex
            if m.demo != demo {
                m.perform { try m.openLibrary(demo) }
            }
        } else if m.cat.isMainLibrary && index == m.cat.libraries.count {
            m.panel = nil
            m.organizing = true
        } else if m.cat.libraries.indices.contains(index) {
            m.switchLibrary(m.cat.libraries[index].id)
        }
    }

    private func item(_ index:Int, @ViewBuilder label:() -> some View) -> some View {
        Button { choose(index) } label:{
            label().padding(.horizontal,12).frame(maxWidth:.infinity,alignment:.leading)
                .background(highlighted == index ? Color.surface : Color.clear,in:RoundedRectangle(cornerRadius:10))
                .contentShape(Rectangle())
        }
        .onHover { inside in
            if inside { highlighted = index }
            else if highlighted == index { highlighted = nil }
        }
    }

    var body:some View {
        let libraries = m.cat.libraries
        ScrollViewReader { scroll in
            VStack(spacing:4) {
                heading("资产库")
                KeptScrollView(gutter:.panel) {
                    VStack(spacing:0) {
                        ForEach(libraries.indices,id:\.self) { index in
                            let library = libraries[index]
                            let selected = index == m.cat.activeIndex
                            item(index) {
                                HStack(spacing:12) {
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(library.name).font(.system(size:14,weight:.medium))
                                            .lineLimit(1).truncationMode(.middle)
                                        Text(library.id == m.cat.mainLibrary.id
                                             ? "\(library.kind.rawValue) · \(library.sources.count) 个位置"
                                             : "开发中")
                                            .font(.system(size:12)).foregroundStyle(Color.muted)
                                    }
                                    Spacer()
                                    if selected {
                                        Image(systemName:"checkmark").font(.system(size:14,weight:.medium))
                                            .foregroundStyle(Color.accentInk)
                                    }
                                }.frame(height:rowHeight)
                            }
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .help(library.name)
                        }
                    }
                }
                .frame(height:rowHeight*CGFloat(min(libraries.count,5)))
                .scrollBounceBehavior(.basedOnSize)
                if m.cat.isMainLibrary {
                    Divider().padding(.horizontal,8)
                    item(libraries.count) {
                        Text("管理资产库与介质…").font(.system(size:13)).frame(height:34)
                    }
                }
                Divider().padding(.horizontal,8)
                heading("切换环境")
                ForEach([true,false],id:\.self) { demo in
                    item(environmentIndex + (demo ? 0 : 1)) {
                        HStack(spacing:10) {
                            Image(systemName:demo ? "play.rectangle" : "person.crop.circle").frame(width:17)
                            Text(demo ? "演示库" : "个人库")
                            Spacer()
                            if demo == m.demo { Image(systemName:"checkmark").foregroundStyle(Color.accentInk) }
                        }.frame(height:34)
                    }.accessibilityAddTraits(demo == m.demo ? .isSelected : [])
                }
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onAppear {
                focused = true
                scroll.scrollTo(m.cat.activeIndex)
            }
            .onKeyPress(keys:[.upArrow,.downArrow]) { key in
                let next = (highlighted ?? m.cat.activeIndex) + (key.key == .upArrow ? -1 : 1)
                let index = min(max(next,0),environmentIndex+1)
                highlighted = index
                if libraries.indices.contains(index) { scroll.scrollTo(index) }
                return .handled
            }
        }
        .padding(6).frame(width:248)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:17))
        .overlay { RoundedRectangle(cornerRadius:17).strokeBorder(Color.edge) }
        .shadow(color:.black.opacity(0.35),radius:16,y:6)
        .onKeyPress(.escape) { isPresented = false; return .handled }
        .onKeyPress(.return) { choose(highlighted ?? m.cat.activeIndex); return .handled }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didResignKeyNotification)) { _ in
            isPresented = false
        }
    }
}
