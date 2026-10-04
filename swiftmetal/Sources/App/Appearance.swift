import SwiftUI

enum Appearance {
    static let grid: CGFloat = 4
    static let panelWidth: CGFloat = 320
    static let minimumWorkspaceWidth: CGFloat = panelWidth*2+400
    static let controlHeight: CGFloat = 28
    static let mapWidth = panelWidth
    static let actionHeight: CGFloat = 56
    static let dockHeight: CGFloat = 64
    static let statusHeight: CGFloat = 32
    static let paper = Color(red: 241/255,green: 238/255,blue: 220/255)
    static let ink = Color(red: 38/255,green: 59/255,blue: 48/255)
    static let muted = Color(red: 125/255,green: 140/255,blue: 116/255)
    static let accent = Color(red: 25/255,green: 126/255,blue: 102/255)
    static let highlight = Color(red: 216/255,green: 230/255,blue: 204/255)
    static let input = Color(red: 255/255,green: 253/255,blue: 240/255)
    static let pressed = Color(red: 222/255,green: 223/255,blue: 197/255)
    static let hover = Color(red: 255/255,green: 249/255,blue: 223/255)
    static let axes = [Color(red: 0.75,green: 0.22,blue: 0.17),Color(red: 0.16,green: 0.48,blue: 0.25),Color(red: 0.15,green: 0.38,blue: 0.7)]
    static let sceneAxes = [Color(red: 1,green: 0.3,blue: 0.25),Color(red: 0.35,green: 0.95,blue: 0.4),Color(red: 0.3,green: 0.65,blue: 1)]
    static let body = Font.custom("Monocraft",size: 13.5)
    static let title = Font.custom("Monocraft",size: 18)
    static let note = Font.system(size: 12)

    static func font(_ size: CGFloat) -> Font { .custom("Monocraft",size: (size/4.5).rounded()*4.5) }
}

struct PanelNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Appearance.note).fixedSize(horizontal: false,vertical: true) }
}

struct PixelButtonStyle: ButtonStyle {
    var expands = false
    var selected = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(Appearance.ink).textRenderer(PixelTextRenderer())
            .opacity(enabled ? 1 : 0.45).padding(.horizontal,8)
            .frame(maxWidth: expands ? .infinity : nil).frame(height: Appearance.controlHeight)
            .background(selected ? Appearance.highlight : configuration.isPressed ? Appearance.pressed : Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(enabled ? 0.75 : 0.25)).frame(height: 1).padding(.horizontal,1) }
            .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted.opacity(enabled ? 0.55 : 0.2)).frame(height: configuration.isPressed ? 1 : 2).padding(.horizontal,1) }
            .border(selected ? Appearance.accent : Appearance.muted.opacity(enabled ? 1 : 0.4),width: 1)
    }
}

struct PixelTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).padding(.horizontal,4)
            .frame(height: Appearance.controlHeight)
            .background(Appearance.input).border(Appearance.muted,width: 1)
    }
}

struct PixelPicker<Value: Hashable & RawRepresentable>: View where Value.RawValue == String {
    let title: String
    @Binding var selection: Value
    let values: [Value]

    var body: some View {
        HStack(spacing: 4) {
            if !title.isEmpty { Text(title).fixedSize() }
            PixelChoiceMenu(selection: $selection,values: values).frame(height: Appearance.controlHeight)
        }.frame(height: Appearance.controlHeight)
    }
}

struct PixelDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading,spacing: 4) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right").font(.system(size: 10,weight: .bold)).frame(width: 12)
                    configuration.label
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity,minHeight: Appearance.controlHeight,alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded { configuration.content.frame(maxWidth: .infinity,alignment: .leading) }
        }
    }
}
