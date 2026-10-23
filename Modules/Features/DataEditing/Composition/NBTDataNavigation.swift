import PixelUI
import Document
import SwiftUI

struct NBTDataNavigation: View {
    @Binding var tab: DataEditorTab
    @Binding var section: String
    let sections: [NBTSection]
    var details = ""

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    ForEach(DataEditorTab.allCases,id: \.self) { value in button(value) }
                    help
                }.fixedSize()
                HStack(alignment: .top,spacing: 4) {
                    VStack(spacing: 4) {
                        HStack(spacing: 4) { button(.properties); button(.inventory) }
                        HStack(spacing: 4) { button(.fields); button(.nbt) }
                    }
                    help
                }
            }.font(Appearance.note)
            if tab == .fields {
                HStack(spacing: 8) {
                    Picker("Section",selection: $section) {
                        Text("All").tag("")
                        ForEach(sections) { section in Text(section.title).tag(section.id) }
                    }.labelsHidden().frame(maxWidth: 280).hoverHint("Field section\nChoose which stored fields to show. All includes unknown and mod data in this same object.")
                    Spacer(minLength: 0)
                }.frame(height: 28)
            }
        }.padding(8).fixedSize(horizontal: false,vertical: true)
    }

    private var help: some View { PanelHelp([guidance,details].filter { !$0.isEmpty }.joined(separator: "\n\n")) }

    private func button(_ value: DataEditorTab) -> some View {
        Button { tab = value } label: { Text(value == .nbt ? "Raw NBT" : value.rawValue).fixedSize() }
            .buttonStyle(PixelButtonStyle(expands: true,selected: tab == value))
            .hoverHint(hint(value)).accessibilityAddTraits(tab == value ? .isSelected : [])
    }

    private func hint(_ value: DataEditorTab) -> String {
        switch value {
        case .properties: "Properties\nEdit common settings with named fields. The complete saved data remains available in Fields and Raw NBT."
        case .inventory: "Inventory\nChoose a slot, item and quantity. The actions below accept the current input together with the other properties."
        case .fields: "All fields\nInspect and edit every stored field, including unknown and mod data. Section choices focus this same data."
        case .nbt: "Raw NBT\nEdit the original typed representation. This changes the same object as Properties, Inventory and Fields."
        }
    }

    private var guidance: String {
        switch tab {
        case .properties: "Common settings. Fields and Raw NBT keep every stored field."
        case .inventory: "Choose a slot, then an item and quantity. The actions below accept the current input."
        case .fields: "Choose a section to edit stored fields. All fields includes unknown and mod data."
        case .nbt: "Raw NBT edits the same object. Original types and unknown fields are preserved."
        }
    }
}
