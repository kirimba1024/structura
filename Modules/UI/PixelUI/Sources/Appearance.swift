import SwiftUI

package enum Appearance {
    package static let grid: CGFloat = 4
    package static let panelWidth: CGFloat = 320
    package static let panelPadding = grid*2
    package static let panelContentWidth = panelWidth-panelPadding*2
    package static let minimumWorkspaceWidth: CGFloat = panelWidth*2+400
    package static let controlHeight: CGFloat = 28
    package static let mapWidth = panelWidth
    package static let dockHeight: CGFloat = 34
    package static let statusHeight: CGFloat = 32
    package static let paper = Color(red: 241/255,green: 238/255,blue: 220/255)
    package static let ink = Color(red: 38/255,green: 59/255,blue: 48/255)
    package static let secondaryInk = Color(red: 86/255,green: 102/255,blue: 78/255)
    package static let muted = Color(red: 125/255,green: 140/255,blue: 116/255)
    package static let accent = Color(red: 25/255,green: 126/255,blue: 102/255)
    package static let highlight = Color(red: 216/255,green: 230/255,blue: 204/255)
    package static let input = Color(red: 255/255,green: 253/255,blue: 240/255)
    package static let pressed = Color(red: 222/255,green: 223/255,blue: 197/255)
    package static let hover = Color(red: 255/255,green: 249/255,blue: 223/255)
    package static let axes = [Color(red: 0.75,green: 0.22,blue: 0.17),Color(red: 0.16,green: 0.48,blue: 0.25),Color(red: 0.15,green: 0.38,blue: 0.7)]
    package static let sceneAxes = [Color(red: 1,green: 0.3,blue: 0.25),Color(red: 0.35,green: 0.95,blue: 0.4),Color(red: 0.3,green: 0.65,blue: 1)]
    package static let body = Font.custom("Monocraft",size: 13.5)
    package static let title = Font.custom("Monocraft",size: 18)
    package static let note = Font.system(size: 12)

    package static func font(_ size: CGFloat) -> Font { .custom("Monocraft",size: (size/4.5).rounded()*4.5) }
}

package struct PanelNote: View {
    package let text: String
    package init(_ text: String) { self.text = text }
    package var body: some View { Text(text).font(Appearance.note).fixedSize(horizontal: false,vertical: true) }
}

package struct PanelHelp: View {
    package let text: String
    @State private var shown = false
    package init(_ text: String) { self.text = text }
    package var body: some View {
        Button { shown.toggle() } label: { ActionIcon("questionmark.circle").font(.system(size: 14)) }
            .buttonStyle(.plain).frame(width: 24,height: Appearance.controlHeight)
            .hoverHint("Help\n"+text).accessibilityLabel("Help").accessibilityHint(text)
            .hintPopover(isPresented: $shown) {
                Text(text).font(Appearance.note).foregroundStyle(Appearance.ink)
                    .fixedSize(horizontal: false,vertical: true).padding(12).frame(width: 280).background(Appearance.paper)
            }
    }
}

package struct PixelButtonStyle: ButtonStyle {
    package var expands = false
    package var selected = false
    private let horizontalPadding: CGFloat
    private let borderColor: Color?
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    package func makeBody(configuration: Configuration) -> some View {
        let color = enabled ? Appearance.ink : Appearance.secondaryInk
        configuration.label.foregroundStyle(color).textRenderer(PixelTextRenderer(color: color))
            .offset(y: enabled && configuration.isPressed ? 1 : 0).padding(.horizontal,horizontalPadding)
            .frame(maxWidth: expands ? .infinity : nil).frame(height: Appearance.controlHeight)
            .background(enabled && configuration.isPressed ? Appearance.pressed : selected ? Appearance.highlight : enabled && hovered ? Appearance.hover : Appearance.paper)
            .overlay(alignment: .top) { if borderColor == nil { Rectangle().fill(enabled ? Appearance.input : Appearance.paper).frame(height: 1).padding(.horizontal,1) } }
            .overlay(alignment: .bottom) { if borderColor == nil { Rectangle().fill(enabled ? Appearance.muted : Appearance.paper).frame(height: configuration.isPressed ? 1 : 2).padding(.horizontal,1) } }
            .border(borderColor.map { $0.opacity(enabled ? 1 : 0.45) } ?? (selected ? Appearance.accent : enabled ? Appearance.muted : Appearance.pressed),width: borderColor == nil ? 1 : 2)
            .modifier(WorkspaceToolControlFrame())
            .onHover { hovered = $0 }
    }
    package init(expands: Bool = false, selected: Bool = false,horizontalPadding: CGFloat = 8,borderColor: Color? = nil) {
        self.expands = expands
        self.selected = selected
        self.horizontalPadding = horizontalPadding; self.borderColor = borderColor
    }
}

package struct SceneReadoutAppearance: ViewModifier {
    package init() {}
    package func body(content: Content) -> some View {
        content.font(.system(size: 13,weight: .bold,design: .monospaced)).foregroundStyle(.white)
            .shadow(color: .black,radius: 1).shadow(color: .black,radius: 0,x: 1,y: 1)
    }
}

package struct PixelToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    package init() {}

    package func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 4) {
                ActionIcon(configuration.isOn ? "checkmark" : "").font(.system(size: 12,weight: .semibold))
                    .foregroundStyle(enabled ? Appearance.ink : Appearance.secondaryInk)
                    .frame(width: 16,height: 16).background(configuration.isOn ? Appearance.highlight : Appearance.input)
                    .border(configuration.isOn ? Appearance.accent : Appearance.muted,width: 1)
                configuration.label.font(Appearance.body).foregroundStyle(enabled ? Appearance.ink : Appearance.secondaryInk)
            }.frame(height: Appearance.controlHeight).contentShape(Rectangle())
        }.buttonStyle(PixelToggleButtonStyle()).accessibilityAddTraits(.isToggle).accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

private struct PixelToggleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: enabled && configuration.isPressed ? 1 : 0)
            .background(enabled && configuration.isPressed ? Appearance.pressed : enabled && hovered ? Appearance.hover : .clear)
            .modifier(WorkspaceToolControlFrame())
            .onHover { hovered = $0 }
    }
}

package struct PixelTextFieldAppearance: ViewModifier {
    private let axis: Int?
    private let title: String
    private let detail: String
    private let color: Color?

    package init(axis: Int? = nil,title: String = "Coordinate",detail: String = "",color: Color? = nil) {
        self.axis = axis; self.title = title; self.detail = detail; self.color = color
    }

    package func body(content: Content) -> some View {
        let field = content.textFieldStyle(.plain).font(Appearance.body).lineLimit(1).fixedSize(horizontal: false,vertical: true)
            .offset(y: 2.5).padding(.horizontal,6)
            .frame(height: Appearance.controlHeight)
            .background(Appearance.input)
            .border(color ?? axis.map { Appearance.axes[$0] } ?? Appearance.muted,width: color != nil || axis != nil ? 2 : 1)
            .modifier(WorkspaceToolControlFrame())
        if let axis {
            field.accessibilityLabel(title+" "+AxisPresentation.names[axis])
                .hoverHint(title+" · "+AxisPresentation.names[axis]+"\n"+AxisPresentation.directions[axis]+(detail.isEmpty ? "" : "\n"+detail))
        } else { field }
    }
}

package enum AnglePresentation {
    package static let yaw = Color(red: 0.62,green: 0.38,blue: 0.82)
    package static let pitch = Color(red: 0.88,green: 0.54,blue: 0.14)
}

package struct PixelAngleFieldAppearance: ViewModifier {
    let pitch: Bool
    let title: String
    let detail: String
    package init(pitch: Bool = false,title: String,detail: String) { self.pitch = pitch; self.title = title; self.detail = detail }
    package func body(content: Content) -> some View {
        content.modifier(PixelTextFieldAppearance(color: pitch ? AnglePresentation.pitch : AnglePresentation.yaw))
            .accessibilityLabel(title).hoverHint(title+" · degrees\n"+detail)
    }
}

package struct PixelTextEditorAppearance: ViewModifier {
    package init() {}

    package func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).foregroundStyle(Appearance.ink)
            .background(Appearance.input).border(Appearance.muted,width: 1)
    }
}

package enum AxisPresentation {
    package static let names = ["X","Y","Z"]
    package static let directions = ["East / West", "Height · Up / Down", "South / North"]
}

package struct AxisValue: View {
    package let axis: Int
    package let value: String

    package init(axis: Int,value: String) { self.axis = axis; self.value = value }

    package var body: some View {
        HStack(spacing: Appearance.grid) {
            Rectangle().fill(Appearance.axes[axis]).frame(width: 3,height: 12)
            Text(value).foregroundStyle(Appearance.ink)
        }.fixedSize().accessibilityElement(children: .ignore)
            .accessibilityLabel(AxisPresentation.names[axis]+" "+value)
            .hoverHint(AxisPresentation.names[axis]+" · "+AxisPresentation.directions[axis]+" · "+value)
    }
}

package struct PixelPicker<Value: Hashable>: View {
    package let title: String
    @Binding  package var selection: Value
    package let values: [Value]
    package let label: (Value) -> String
    package let prominent: Bool

    package var body: some View {
        PixelChoiceMenu(selection: $selection,values: values,label: label,prominent: prominent).frame(height: Appearance.controlHeight)
            .modifier(WorkspaceToolControlFrame())
            .accessibilityLabel(title.isEmpty ? label(selection) : title)
            .hoverHint((title.isEmpty ? "" : title+" · ")+label(selection))
    }
    package init(title: String, selection: Binding<Value>, values: [Value], label: @escaping (Value) -> String,prominent: Bool = false) {
        self.title = title
        self._selection = selection
        self.values = values
        self.label = label
        self.prominent = prominent
    }
}

extension PixelPicker where Value: RawRepresentable,Value.RawValue == String {
    package init(title: String,selection: Binding<Value>,values: [Value]) {
        self.init(title: title,selection: selection,values: values,label: { $0.rawValue })
    }
}

package struct PixelDisclosureStyle: DisclosureGroupStyle {
    package init() {}
    package func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading,spacing: 4) {
            configuration.label.accessibilityAddTraits(.isHeader)
            configuration.content.disclosureGroupStyle(PixelDisclosureStyle())
        }
    }
}
