import SwiftUI

struct Choice<Value:Hashable>:Identifiable {
    let id:Value
    let title:String
    let icon:String?
    let enabled:Bool

    init(_ id:Value,_ title:String,icon:String? = nil,enabled:Bool = true) {
        self.id = id
        self.title = title
        self.icon = icon
        self.enabled = enabled
    }
}

private enum ChoiceMetrics {
    static let height = KeptUI.controlHeight
    static let radius:CGFloat = 10
    static let inset:CGFloat = 3
}

// Keep native checkmarks, type-ahead and keyboard navigation inside menus.
struct MenuChoices<Value:Hashable,Content:View>:View {
    let label:String
    @Binding var selection:Value
    let nested:Bool
    @ViewBuilder let content:() -> Content

    init(_ label:String,selection:Binding<Value>,nested:Bool = false,@ViewBuilder content:@escaping () -> Content) {
        self.label = label
        _selection = selection
        self.nested = nested
        self.content = content
    }
    var body:some View {
        let picker = Picker(label,selection:$selection,content:content)
        if nested { picker.pickerStyle(.menu) }
        else { picker.pickerStyle(.inline).labelsHidden() }
    }
}

enum ChoicePresentation { case field, compact }

private struct ChoiceButtonStyle:ButtonStyle {
    let presentation:ChoicePresentation
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hover = false

    func makeBody(configuration:Configuration) -> some View {
        let field = presentation == .field
        let shape = RoundedRectangle(cornerRadius:field ? ChoiceMetrics.radius : 7,style:.continuous)
        let highlighted = enabled && (hover || configuration.isPressed)
        configuration.label
            .padding(.horizontal,field ? 11 : 6)
            .frame(height:field ? ChoiceMetrics.height : 26)
            .background(configuration.isPressed ? Color.track : highlighted ? Color.edge : field ? Color.surface : .clear,in:shape)
            .overlay {
                if field {
                    shape.strokeBorder(highlighted ? Color.accentInk.opacity(0.55) :
                                       contrast == .increased ? Color.muted : Color.edge)
                }
            }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.55)
            .onHover { hover = $0 }
    }
}

// Also used for menus which combine a selection with actions such as creating a project.
struct ChoiceMenu<Content:View>:View {
    let label:String
    let value:String
    var icon:String? = nil
    var tint:Color = .ink
    var presentation:ChoicePresentation = .compact
    @ViewBuilder var content:() -> Content

    var body:some View {
        Menu(content:content) {
            HStack(spacing:presentation == .field ? 8 : 5) {
                if let icon { Image(systemName:icon).accessibilityHidden(true) }
                Text(value).lineLimit(1).truncationMode(.middle)
                if presentation == .field { Spacer(minLength:0) }
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
                    .foregroundStyle(Color.muted).accessibilityHidden(true)
            }.font(.system(size:13,weight:.medium)).foregroundStyle(tint)
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .buttonStyle(ChoiceButtonStyle(presentation:presentation))
        .accessibilityLabel(label).accessibilityValue(label == value ? "" : value).help(value)
    }
}

struct ChoiceField<Value:Hashable>:View {
    let label:String
    @Binding var selection:Value
    let options:[Choice<Value>]
    let showLabel:Bool

    init(_ label:String,selection:Binding<Value>,showLabel:Bool = false,options:[Choice<Value>]) {
        self.showLabel = showLabel
        self.label = label
        _selection = selection
        self.options = options
    }
    var body:some View {
        let current = options.first { $0.id == selection }
        HStack(spacing:12) {
            if showLabel { Text(label).fixedSize().frame(minWidth:52,alignment:.leading) }
            ChoiceMenu(label:label,value:current?.title ?? "请选择",icon:current?.icon,presentation:.field) {
                MenuChoices(label,selection:$selection) {
                    ForEach(options) { option in
                        Group {
                            if let icon = option.icon { Label(option.title,systemImage:icon) }
                            else { Text(option.title) }
                        }.tag(option.id).disabled(!option.enabled)
                    }
                }
            }.disabled(!options.contains(where:\.enabled))
        }
    }
}

private struct SegmentStyle:ButtonStyle {
    let selected:Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hover = false

    func makeBody(configuration:Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius:ChoiceMetrics.radius-ChoiceMetrics.inset,style:.continuous)
        configuration.label
            .font(.system(size:13,weight:selected ? .semibold : .medium))
            .foregroundStyle(selected || (hover && enabled) ? Color.ink : Color.muted)
            .padding(.horizontal,6).frame(maxWidth:.infinity,minHeight:ChoiceMetrics.height-2*ChoiceMetrics.inset)
            .background {
                if selected {
                    shape.fill(Color.raisedSelection).shadow(color:.black.opacity(0.14),radius:1.5,y:1)
                } else if hover && enabled {
                    shape.fill(Color.surface)
                }
            }
            .overlay {
                if selected { shape.strokeBorder(contrast == .increased ? Color.accentInk : Color.edge) }
            }
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.55)
            .onHover { hover = $0 }
    }
}

struct ChoiceSegments<Value:Hashable>:View {
    let label:String
    @Binding var selection:Value
    let options:[Choice<Value>]
    let showLabel:Bool
    @Environment(\.layoutDirection) private var direction
    @FocusState private var focused:Int?

    init(_ label:String,selection:Binding<Value>,showLabel:Bool = false,options:[Choice<Value>]) {
        self.showLabel = showLabel
        self.label = label
        _selection = selection
        self.options = options
    }
    var body:some View {
        HStack(spacing:12) {
            if showLabel { Text(label).fixedSize().frame(minWidth:52,alignment:.leading) }
            HStack(spacing:2) {
                ForEach(Array(options.enumerated()),id:\.element.id) { index,option in
                    let selected = selection == option.id
                    Button { selection = option.id } label:{
                        if let icon = option.icon { Image(systemName:icon) }
                        else { Text(option.title).lineLimit(1).monospacedDigit() }
                    }
                    .buttonStyle(SegmentStyle(selected:selected))
                    .accessibilityLabel(option.title).accessibilityAddTraits(selected ? .isSelected : [])
                    .help(option.title)
                    .disabled(!option.enabled)
                    .focused($focused,equals:index)
                }
            }
            .padding(ChoiceMetrics.inset)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:ChoiceMetrics.radius,style:.continuous))
            .accessibilityElement(children:.contain).accessibilityLabel(label)
            .onKeyPress(keys:[.leftArrow,.rightArrow]) { event in
                guard let focused else { return .ignored }
                let step = (event.key == .rightArrow) == (direction == .leftToRight) ? 1 : -1
                var next = focused + step
                while options.indices.contains(next) {
                    if options[next].enabled {
                        selection = options[next].id
                        self.focused = next
                        break
                    }
                    next += step
                }
                return .handled
            }
        }
    }
}
