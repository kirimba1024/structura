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
            HStack(spacing: 4) {
                Button("Properties") { tab = .properties }.buttonStyle(PixelButtonStyle(selected: tab == .properties))
                Button("Inventory") { tab = .inventory }.buttonStyle(PixelButtonStyle(selected: tab == .inventory))
                Menu("Advanced") {
                    Button("All fields") { tab = .fields }
                    Button("Raw NBT") { tab = .nbt }
                }.frame(maxWidth: .infinity).help("All stored fields and their original NBT representation")
                PanelHelp([guidance, details].filter { !$0.isEmpty }.joined(separator: "\n\n"))
            }.font(Appearance.note).frame(height: 28)
            if tab == .fields {
                HStack(spacing: 8) {
                    Picker("Section",selection: $section) {
                        Text("All fields").tag("")
                        ForEach(sections) { section in Text(section.title).tag(section.id) }
                    }.labelsHidden().frame(maxWidth: 280)
                    Spacer(minLength: 0)
                }.frame(height: 28)
            }
        }.padding(8).frame(height: tab == .fields ? 76 : 44)
    }

    private var guidance: String {
        switch tab {
        case .properties: "Common settings. Advanced keeps every stored field."
        case .inventory: "Choose a slot, then an item and quantity. The actions below accept the current input."
        case .fields: "Choose a section to edit stored fields. All fields includes unknown and mod data."
        case .nbt: "Raw NBT edits the same object. Original types and unknown fields are preserved."
        }
    }
}
