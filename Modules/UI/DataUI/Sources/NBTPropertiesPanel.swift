import DataEditing
import Document
import PixelUI
import SwiftUI
import WorldModel

package struct NBTPropertiesPanel: View {
    @Binding package var text: String
    @Bindable package var input: NBTPropertiesInputSession
    package var entities = false
    package var player = false
    package var dataVersion: Int
    package var focusPath: [NBTPath.Component]?
    package var scrolls = true
    package var sharedEntities = false
    private struct Request: Equatable {
        let text: NBTString
        let entities: Bool
        let player: Bool
        let version: Int
        let path: [NBTPath.Component]?
        let sharedEntities: Bool
    }
    private var groups: [String] { input.fields.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }

    package var body: some View {
        Group {
            if scrolls { ScrollView { content } } else { content }
        }.disabled(input.busy)
            .task(id: Request(text: NBTString(text), entities: entities, player: player, version: dataVersion, path: focusPath, sharedEntities: sharedEntities))
        {
            await input.refresh(text, entities: entities, player: player, dataVersion: dataVersion, focusPath: focusPath, sharedEntities: sharedEntities)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            if input.fields.isEmpty {
                PanelNote(emptyMessage)
            }
            ForEach(groups, id: \.self) { group in
                let all = input.fields.filter { $0.group == group }
                let positions = positionFields(all)
                let positionIDs = Set(positions.map(\.id))
                let fields = all.filter { !positionIDs.contains($0.id) }
                let firstToggle = fields.firstIndex { $0.control == .toggle } ?? fields.count
                VStack(alignment: .leading, spacing: 8) {
                    if groups.count > 1, !["Properties", "Player", "Item"].contains(group) { Text(group).font(Appearance.body) }
                    if firstToggle > 0 {
                        PropertyColumns {
                            ForEach(fields.prefix(firstToggle)) { property in row(property) }
                        }
                    }
                    if firstToggle < fields.count {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], alignment: .leading, spacing: 8) {
                            ForEach(fields.filter { $0.control == .toggle }) { property in row(property) }
                        }
                        let remaining = fields.dropFirst(firstToggle).filter { $0.control != .toggle }
                        if !remaining.isEmpty { PropertyColumns { ForEach(remaining) { property in row(property) } } }
                    }
                    if !positions.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            PositionTextFields(title: "Position", values: { binding(positions[$0]) }) { axis in
                                let property = positions[axis]
                                return property.numericHint + "\n" + property.id + "\nChanges remain in this object's fields until accepted."
                            }
                        }
                    }
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Appearance.input).border(Appearance.muted, width: 1)
            }
            if input.hasChanges(in: focusPath) {
                PixelActionGroup {
                    IconActionButton(
                        "arrow.counterclockwise", title: "Reset fields",
                        detail: "Discard the unaccepted properties shown here. Other fields and accepted document edits stay unchanged."
                    ) { input.discard(in: focusPath) }
                }
            }
            if !input.message.isEmpty, !input.fields.isEmpty { PanelNote(input.message) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyMessage: String {
        if !input.message.isEmpty { return input.message }
        if sharedEntities { return "No shared property action is supported by every selected entity. Fields and Raw NBT keep this exact set available." }
        return "No common properties are stored for this object. Inventory and Fields / Raw NBT keep the rest of its data available."
    }

    private func positionFields(_ fields: [NBTProperty]) -> [NBTProperty] {
        let positions = fields.filter { property in
            guard property.control == .number, case .index(let axis)? = property.path.last else { return false }
            return (0...2).contains(axis) && property.path.dropLast().last == .key("Pos")
        }
        guard positions.count == 3, let first = positions.first, positions.allSatisfy({ $0.path.dropLast() == first.path.dropLast() }) else { return [] }
        return positions.sorted { $0.id < $1.id }
    }

    private func binding(_ property: NBTProperty) -> Binding<String> {
        Binding(get: { input.text(for: property) }, set: { input.edit($0, property: property) })
    }

    private func row(_ property: NBTProperty) -> some View {
        HStack(spacing: 8) {
            if property.control == .toggle {
                Toggle(
                    property.title,
                    isOn: Binding(
                        get: { ["1", "true"].contains(input.text(for: property)) }, set: { input.edit($0 ? "1" : "0", property: property) })
                ).toggleStyle(PixelToggleStyle())
            } else {
                Text(title(property)).font(Appearance.note).frame(width: 104, alignment: .leading)
                if case .choice(let choices) = property.control {
                    PixelPicker(
                        title: property.title, selection: binding(property), values: choices.map(\.value),
                        label: { value in choices.first { $0.value == value }?.title ?? value }
                    ).frame(maxWidth: .infinity)
                } else {
                    TextField("", text: binding(property)).modifier(PixelTextFieldAppearance()).accessibilityLabel(title(property))
                        .accessibilityHint(property.numericHint)
                    if let unit = property.unit { Text(unit).font(Appearance.note) }
                }
            }
            if property.control == .toggle { Spacer(minLength: 0) }
        }.frame(minHeight: Appearance.controlHeight)
            .hoverHint(
                title(property) + "\n" + property.id + (property.numericHint.isEmpty ? "" : "\n" + property.numericHint)
                    + "\nEdit this property in the current form. Changes remain pending until the form is accepted.")
    }

    private func title(_ property: NBTProperty) -> String {
        guard property.group == "Item", property.title == "Custom name" || property.title == "Name",
            input.fields.contains(where: { $0.group != "Item" && $0.title == property.title })
        else { return property.title }
        return property.title == "Name" ? "Item name" : "Item custom name"
    }

    package init(
        text: Binding<String>, input: NBTPropertiesInputSession, entities: Bool = false, player: Bool = false, dataVersion: Int,
        focusPath: [NBTPath.Component]? = nil, scrolls: Bool = true, sharedEntities: Bool = false
    ) {
        _text = text
        self.input = input
        self.entities = entities
        self.player = player
        self.dataVersion = dataVersion
        self.focusPath = focusPath
        self.scrolls = scrolls
        self.sharedEntities = sharedEntities
    }
}

private struct PropertyColumns: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Appearance.panelWidth - 16
        return CGSize(width: width, height: frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        guard !subviews.isEmpty else { return [] }
        let columns = max(1, min(subviews.count, Int((width + 12) / 228)))
        let cellWidth = max(0, (width - CGFloat(columns - 1) * 12) / CGFloat(columns))
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for row in stride(from: 0, to: subviews.count, by: columns) {
            let end = min(row + columns, subviews.count)
            let height = (row..<end).map { subviews[$0].sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height }.max() ?? 0
            for index in row..<end {
                frames.append(CGRect(x: CGFloat(index - row) * (cellWidth + 12), y: y, width: cellWidth, height: height))
            }
            y += height + 8
        }
        return frames
    }
}
