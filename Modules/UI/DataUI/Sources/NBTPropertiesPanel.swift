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
    private struct Request: Equatable {
        let text: String
        let entities: Bool
        let player: Bool
        let version: Int
        let path: [NBTPath.Component]?
    }
    private var groups: [String] { input.fields.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }

    package var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if input.fields.isEmpty {
                    PanelNote(
                        input.message.isEmpty
                            ? "No common properties are stored for this object. Inventory and Advanced keep the rest of its data available." : input.message)
                }
                ForEach(groups, id: \.self) { group in
                    let fields = input.fields.filter { $0.group == group }
                    let firstToggle = fields.firstIndex { $0.control == .toggle } ?? fields.count
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group).font(Appearance.body)
                        ForEach(fields.prefix(firstToggle)) { property in row(property) }
                        if firstToggle < fields.count {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], alignment: .leading, spacing: 8) {
                                ForEach(fields.filter { $0.control == .toggle }) { property in row(property) }
                            }
                            ForEach(fields.dropFirst(firstToggle).filter { $0.control != .toggle }) { property in row(property) }
                        }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Appearance.input).border(Appearance.muted, width: 1)
                }
                if input.hasChanges {
                    HStack {
                        PanelNote("Unaccepted field changes")
                        Spacer()
                        Button("Reset fields") { input.discard() }.help("Discard unaccepted property input")
                    }
                }
                if !input.message.isEmpty, !input.fields.isEmpty { PanelNote(input.message) }
            }.frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }.disabled(input.busy)
            .task(id: Request(text: text, entities: entities, player: player, version: dataVersion, path: focusPath)) {
                await input.refresh(text, entities: entities, player: player, dataVersion: dataVersion, focusPath: focusPath)
            }
    }

    private func binding(_ property: NBTProperty) -> Binding<String> {
        Binding(get: { input.text(for: property) }, set: { input.edit($0, property: property) })
    }

    private func row(_ property: NBTProperty) -> some View {
        HStack(spacing: 12) {
            if property.control == .toggle {
                Toggle(
                    property.title,
                    isOn: Binding(
                        get: { ["1", "true"].contains(input.text(for: property)) }, set: { input.edit($0 ? "1" : "0", property: property) })
                ).toggleStyle(.checkbox)
            } else {
                Text(property.title).font(Appearance.note).frame(width: 168, alignment: .leading)
                if case .choice(let choices) = property.control {
                    Picker(property.title, selection: binding(property)) {
                        ForEach(choices, id: \.value) { choice in Text(choice.title).tag(choice.value) }
                    }.labelsHidden().frame(maxWidth: 280)
                } else {
                    TextField(property.title, text: binding(property)).modifier(PixelTextFieldAppearance()).frame(maxWidth: 320)
                }
            }
            Spacer(minLength: 0)
        }.frame(minHeight: Appearance.controlHeight).help(property.id)
    }

    package init(
        text: Binding<String>, input: NBTPropertiesInputSession, entities: Bool = false, player: Bool = false, dataVersion: Int,
        focusPath: [NBTPath.Component]? = nil
    ) {
        _text = text
        self.input = input
        self.entities = entities
        self.player = player
        self.dataVersion = dataVersion
        self.focusPath = focusPath
    }
}
