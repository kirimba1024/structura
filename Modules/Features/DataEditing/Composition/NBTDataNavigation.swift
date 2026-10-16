import PixelUI
import Document
import SwiftUI

struct NBTDataNavigation: View {
    @Binding var tab: DataEditorTab
    @Binding var section: String
    let sections: [NBTSection]

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 8) {
                Button("Properties") { tab = .properties }.buttonStyle(PixelButtonStyle(selected: tab == .properties))
                Button("Inventory") { tab = .inventory }.buttonStyle(PixelButtonStyle(selected: tab == .inventory))
                Menu("Advanced") {
                    Button("All fields") { tab = .fields }
                    Button("Raw NBT") { tab = .nbt }
                }.frame(width: 112).help("All stored fields and their original NBT representation")
                Spacer(minLength: 0)
            }.frame(height: 28)
            if tab == .fields {
                HStack(spacing: 8) {
                    Text("Fields").font(Appearance.note)
                    Picker("Section",selection: $section) {
                        Text("All fields").tag("")
                        ForEach(sections) { section in Text(section.title).tag(section.id) }
                    }.labelsHidden().frame(maxWidth: 280)
                    Spacer(minLength: 0)
                }.frame(height: 28)
            } else {
                Text(tab == .properties ? "Common settings · Advanced keeps every stored field" : tab == .inventory ? "Choose a slot, then choose an item and quantity" : "Raw NBT · Advanced editing of the same object")
                    .font(Appearance.note).lineLimit(2).frame(height: 28,alignment: .leading)
            }
        }.padding(8).frame(height: 76)
    }
}
