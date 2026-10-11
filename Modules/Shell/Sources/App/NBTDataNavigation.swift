import PixelUI
import Voxel
import Meshing
import Document
import SwiftUI

struct NBTDataNavigation: View {
    @Binding var tab: DataEditorTab
    @Binding var section: String
    let sections: [NBTSection]
    @State private var editorTab: DataEditorTab

    init(tab: Binding<DataEditorTab>,section: Binding<String>,sections: [NBTSection]) {
        _tab = tab
        _section = section
        self.sections = sections
        _editorTab = State(initialValue: tab.wrappedValue == .nbt ? .fields : tab.wrappedValue)
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 8) {
                Text("NBT data").font(Appearance.body)
                Spacer(minLength: 0)
                Button("Editor") { tab = editorTab }.buttonStyle(PixelButtonStyle(selected: tab != .nbt))
                Button("Raw NBT") { tab = .nbt }.buttonStyle(PixelButtonStyle(selected: tab == .nbt))
            }.frame(height: 28)
            HStack(spacing: 8) {
                if tab != .nbt {
                    Text("Section").font(Appearance.note).foregroundStyle(Appearance.muted)
                    Picker("Section",selection: Binding(get: { tab == .inventory ? "inventory" : sections.contains(where: { $0.id == section }) ? section : "" },set: { value in
                        section = value == "inventory" ? "" : value
                        editorTab = value == "inventory" ? .inventory : .fields
                        tab = editorTab
                    })) {
                        Text("All fields").tag("")
                        Text("Inventory").tag("inventory")
                        ForEach(sections) { section in Text(section.title).tag(section.id) }
                    }.labelsHidden().frame(maxWidth: 280)
                } else { Text("The same data as the editor, in SNBT.").font(Appearance.note).foregroundStyle(Appearance.muted) }
                Spacer(minLength: 0)
            }.padding(.leading,12).frame(height: 28)
        }.padding(8).frame(height: 76)
            .onChange(of: tab) { _,value in if value != .nbt { editorTab = value } }
    }
}
