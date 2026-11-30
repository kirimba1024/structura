import AppKit
import SwiftUI

package enum Appearance {
    package static let grid: CGFloat = 4
    package static let panelWidth: CGFloat = 320
    package static let panelPadding = grid * 2
    package static let panelContentWidth = panelWidth - panelPadding * 2
    package static let minimumWorkspaceWidth: CGFloat = panelWidth * 2 + 400
    package static let controlHeight: CGFloat = 28
    package static let iconSize: CGFloat = 24
    package static let commandSymbolSize: CGFloat = 20
    package static let inlineIconSize: CGFloat = 16
    package static let cornerRadius: CGFloat = 6
    package static let bodySize: CGFloat = 13
    package static let mapWidth = panelWidth
    package static let statusHeight: CGFloat = 32
    package static let paper = Color(nsColor: .windowBackgroundColor)
    package static let ink = Color(nsColor: .labelColor)
    package static let secondaryInk = Color(nsColor: .secondaryLabelColor)
    package static let muted = Color(nsColor: .separatorColor)
    package static let accent = Color.accentColor
    package static let highlight = Color.accentColor.opacity(0.14)
    package static let input = Color(nsColor: .textBackgroundColor)
    package static let pressed = Color(nsColor: .quaternaryLabelColor)
    package static let hover = Color(nsColor: .tertiaryLabelColor).opacity(0.2)
    package static let axes = [Color(red: 0.75, green: 0.22, blue: 0.17), Color(red: 0.16, green: 0.48, blue: 0.25), Color(red: 0.15, green: 0.38, blue: 0.7)]
    package static let sceneAxes = [Color(red: 1, green: 0.3, blue: 0.25), Color(red: 0.35, green: 0.95, blue: 0.4), Color(red: 0.3, green: 0.65, blue: 1)]
    package static let body = Font.system(size: bodySize)
    package static let title = Font.system(size: 18, weight: .semibold)
    package static let note = Font.system(size: 12)

    package static func font(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }
}

package struct PanelNote: View {
    package let text: String
    package init(_ text: String) { self.text = text }
    package var body: some View { Text(text).font(Appearance.note).fixedSize(horizontal: false, vertical: true) }
}

package struct PanelHelp: View {
    package let text: String
    @State private var shown = false
    package init(_ text: String) { self.text = text }
    package var body: some View {
        IconActionButton(CommandIcon.help.symbol, title: "Help", detail: text, selected: shown) {
            shown.toggle()
        }
        .hintPopover(isPresented: $shown) {
            Text(text).font(Appearance.note).foregroundStyle(Appearance.ink)
                .fixedSize(horizontal: false, vertical: true).padding(12).frame(width: 280).background(Appearance.paper)
        }
    }
}

package struct PixelButtonStyle: ButtonStyle {
    package var expands = false
    package var selected = false
    private let prominent: Bool
    private let horizontalPadding: CGFloat
    private let borderColor: Color?
    private let bordered: Bool
    private let height: CGFloat?

    package func makeBody(configuration: Configuration) -> some View {
        Control(style: self, configuration: configuration)
    }

    package init(
        expands: Bool = false, selected: Bool = false, horizontalPadding: CGFloat = 8, borderColor: Color? = nil,
        prominent: Bool = false, bordered: Bool = true, height: CGFloat? = Appearance.controlHeight
    ) {
        self.expands = expands
        self.selected = selected
        self.horizontalPadding = horizontalPadding
        self.borderColor = borderColor
        self.bordered = bordered
        self.prominent = prominent
        self.height = height
    }

    private struct Control: View {
        let style: PixelButtonStyle
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.displayScale) private var displayScale
        @Environment(\.pixelOverlayControls) private var overlayControls
        @State private var hovered = false

        var body: some View {
            let bordered = style.bordered
            let color = enabled && style.prominent ? Color.white : enabled ? Appearance.ink : Appearance.secondaryInk
            let shape = RoundedRectangle(cornerRadius: bordered ? 1 : Appearance.cornerRadius, style: .continuous)
            let line = 1 / max(1, displayScale)
            let background = bordered || overlayControls ? Appearance.paper : .clear
            let fill = enabled && style.prominent ? Appearance.accent : bordered ? Color(nsColor: .controlColor) : .clear
            let selection = style.selected ? (bordered ? Appearance.highlight : Appearance.accent.opacity(0.22)) : .clear
            let stateOutline = focused || (bordered && style.selected) ? Appearance.accent : nil
            let indication = bordered ? style.borderColor ?? stateOutline : stateOutline ?? style.borderColor
            let indicationWidth: CGFloat = bordered ? line : (focused ? 2 : 1)
            configuration.label.foregroundStyle(color).font(Appearance.body).padding(.horizontal, style.horizontalPadding)
                .frame(maxWidth: style.expands ? .infinity : nil).frame(height: style.height)
                .background {
                    shape.fill(background)
                        .overlay(shape.fill(fill))
                        .overlay(shape.fill(selection))
                        .overlay(shape.fill(feedback))
                }
                .overlay {
                    ZStack {
                        if bordered {
                            shape.strokeBorder(Color(white: 0.12).opacity(enabled ? 0.9 : 0.65), lineWidth: line)
                        }
                        if let indication {
                            shape.inset(by: bordered ? line : 0).strokeBorder(indication, lineWidth: indicationWidth)
                        }
                    }.allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .modifier(WorkspaceToolControlFrame())
                .onHover { hovered = $0 }
        }

        private var feedback: Color {
            guard enabled else { return .clear }
            if configuration.isPressed { return style.bordered ? Appearance.pressed : Appearance.ink.opacity(0.34) }
            if hovered { return style.bordered ? Appearance.hover : Appearance.ink.opacity(0.24) }
            return .clear
        }
    }
}

package struct SceneReadoutAppearance: ViewModifier {
    package init() {}
    package func body(content: Content) -> some View {
        content.font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(.white)
            .shadow(color: .black, radius: 1).shadow(color: .black, radius: 0, x: 1, y: 1)
    }
}

package struct PixelToggleStyle: ToggleStyle {
    package init() {}

    package func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.checkbox).controlSize(.regular).font(Appearance.body)
            .frame(height: Appearance.controlHeight)
            .modifier(WorkspaceToolControlFrame())
    }
}

package struct PixelTextFieldAppearance: ViewModifier {
    private let axis: Int?
    private let title: String
    private let detail: String
    private let color: Color?
    @Environment(\.isFocused) private var focused

    package init(axis: Int? = nil, title: String = "Coordinate", detail: String = "", color: Color? = nil) {
        self.axis = axis
        self.title = title
        self.detail = detail
        self.color = color
    }

    package func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Appearance.cornerRadius, style: .continuous)
        let field = HStack(spacing: Appearance.grid) {
            if let axis {
                Text(AxisPresentation.names[axis]).font(Appearance.note).foregroundStyle(Appearance.axes[axis]).accessibilityHidden(true)
            }
            content.textFieldStyle(.plain).font(Appearance.body.monospacedDigit()).lineLimit(1).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 6)
        .frame(height: Appearance.controlHeight)
        .background(shape.fill(Appearance.input))
        .overlay(
            shape.strokeBorder(
                color ?? axis.map { Appearance.axes[$0] } ?? (focused ? Appearance.accent : Appearance.muted),
                lineWidth: focused || color != nil || axis != nil ? 2 : 1)
        )
        .modifier(WorkspaceToolControlFrame())
        if let axis {
            field.accessibilityLabel(title + " " + AxisPresentation.names[axis])
                .hoverHint(title + " · " + AxisPresentation.names[axis] + "\n" + AxisPresentation.directions[axis] + (detail.isEmpty ? "" : "\n" + detail))
        } else if title != "Coordinate" || !detail.isEmpty {
            field.accessibilityLabel(title).hoverHint(title + (detail.isEmpty ? "" : "\n" + detail))
        } else {
            field
        }
    }
}

package enum AnglePresentation {
    package static let yaw = Color(red: 0.62, green: 0.38, blue: 0.82)
    package static let pitch = Color(red: 0.88, green: 0.54, blue: 0.14)
}

package struct PixelAngleFieldAppearance: ViewModifier {
    let pitch: Bool
    let title: String
    let detail: String
    package init(pitch: Bool = false, title: String, detail: String) {
        self.pitch = pitch
        self.title = title
        self.detail = detail
    }
    package func body(content: Content) -> some View {
        HStack(spacing: Appearance.grid / 2) {
            content.modifier(PixelTextFieldAppearance(color: pitch ? AnglePresentation.pitch : AnglePresentation.yaw))
                .accessibilityLabel(title).accessibilityHint("Degrees. " + detail)
            Text("°").font(Appearance.note).foregroundStyle(Appearance.secondaryInk).accessibilityHidden(true)
        }.hoverHint(title + " · degrees\n" + detail)
    }
}

package struct PixelTextEditorAppearance: ViewModifier {
    package init() {}

    package func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).foregroundStyle(Appearance.ink)
            .background(Appearance.input, in: RoundedRectangle(cornerRadius: Appearance.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: Appearance.cornerRadius).strokeBorder(Appearance.muted, lineWidth: 1))
    }
}

package enum AxisPresentation {
    package static let names = ["X", "Y", "Z"]
    package static let directions = ["East / West", "Height · Up / Down", "South / North"]
}

package struct AxisValue: View {
    package let axis: Int
    package let value: String

    package init(axis: Int, value: String) {
        self.axis = axis
        self.value = value
    }

    package var body: some View {
        HStack(spacing: Appearance.grid) {
            Rectangle().fill(Appearance.axes[axis]).frame(width: 3, height: 12)
            Text(value).foregroundStyle(Appearance.ink)
        }.fixedSize().accessibilityElement(children: .ignore)
            .accessibilityLabel(AxisPresentation.names[axis] + " " + value)
            .hoverHint(AxisPresentation.names[axis] + " · " + AxisPresentation.directions[axis] + " · " + value)
    }
}

package struct PixelPicker<Value: Hashable>: View {
    package let title: String
    @Binding package var selection: Value
    package let values: [Value]
    package let label: (Value) -> String
    package let prominent: Bool
    package let expands: Bool
    private let icon: CommandIcon?

    package var body: some View {
        PixelChoiceMenu(
            selection: $selection, values: values, label: label, title: title.isEmpty ? nil : title,
            prominent: prominent, expands: expands, icon: icon
        )
        .frame(height: Appearance.controlHeight)
        .background(Appearance.paper, in: RoundedRectangle(cornerRadius: Appearance.cornerRadius))
        .modifier(WorkspaceToolControlFrame())
        .accessibilityLabel(title.isEmpty ? label(selection) : title)
        .accessibilityValue(label(selection))
        .hoverHint((title.isEmpty ? "" : title + " · ") + label(selection))
    }
    package init(
        title: String, selection: Binding<Value>, values: [Value], label: @escaping (Value) -> String,
        prominent: Bool = false, expands: Bool = false, icon: CommandIcon? = nil
    ) {
        self.title = title
        self._selection = selection
        self.values = values
        self.label = label
        self.prominent = prominent
        self.expands = expands
        self.icon = icon
    }
}

extension PixelPicker where Value: RawRepresentable, Value.RawValue == String {
    package init(title: String, selection: Binding<Value>, values: [Value]) {
        self.init(title: title, selection: selection, values: values, label: { $0.rawValue })
    }
}

package struct PixelSegmentedPicker<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let values: [Value]
    private let label: (Value) -> String

    package init(title: String, selection: Binding<Value>, values: [Value], label: @escaping (Value) -> String) {
        self.title = title
        self._selection = selection
        self.values = values
        self.label = label
    }

    package var body: some View {
        PixelSegmentedControl(selection: $selection, values: values, label: label, title: title)
            .frame(height: Appearance.controlHeight)
            .background(Appearance.paper, in: RoundedRectangle(cornerRadius: Appearance.cornerRadius))
            .modifier(WorkspaceToolControlFrame()).accessibilityLabel(title).accessibilityValue(label(selection))
            .hoverHint(title + "\n" + values.map(label).joined(separator: " · "))
    }
}

private struct PixelSegmentedControl<Value: Hashable>: NSViewRepresentable {
    @Binding var selection: Value
    let values: [Value]
    let label: (Value) -> String
    let title: String
    @Environment(\.isEnabled) private var enabled

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection, values: values) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.target = context.coordinator
        control.action = #selector(Coordinator.choose(_:))
        control.trackingMode = .selectOne
        control.segmentDistribution = .fillProportionally
        control.segmentStyle = .rounded
        control.font = .systemFont(ofSize: 12)
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        updateNSView(control, context: context)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        context.coordinator.values = values
        control.segmentCount = values.count
        for (index, value) in values.enumerated() {
            control.setLabel(label(value), forSegment: index)
            control.setToolTip(label(value), forSegment: index)
        }
        control.selectedSegment = values.firstIndex(of: selection) ?? -1
        control.isEnabled = enabled && !values.isEmpty
        control.setAccessibilityLabel(title)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? nsView.intrinsicContentSize.width, height: Appearance.controlHeight)
    }

    @MainActor final class Coordinator: NSObject {
        var selection: Binding<Value>
        var values: [Value]
        init(selection: Binding<Value>, values: [Value]) {
            self.selection = selection
            self.values = values
        }
        @objc func choose(_ control: NSSegmentedControl) {
            guard control.isEnabled, values.indices.contains(control.selectedSegment) else { return }
            selection.wrappedValue = values[control.selectedSegment]
        }
    }
}
