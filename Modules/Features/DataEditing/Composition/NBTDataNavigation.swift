import PixelUI
import SwiftUI

struct NBTDataNavigation: View {
    @Binding var tab: DataEditorTab
    var details = ""

    var body: some View {
        HStack(spacing: 4) {
            PixelSegmentedPicker(
                title: "Data view", selection: $tab, values: DataEditorTab.allCases,
                label: { $0 == .nbt ? "Raw NBT" : $0.rawValue })
            help
        }.padding(8).fixedSize(horizontal: false, vertical: true)
    }

    private var help: some View { PanelHelp([guidance, details].filter { !$0.isEmpty }.joined(separator: "\n\n")) }

    private var guidance: String {
        switch tab {
        case .properties: "Common settings. Fields and Raw NBT keep every stored field."
        case .inventory: "Choose a slot, then an item and quantity. The actions below accept the current input."
        case .fields: "Inspect all stored fields, including unknown and mod data."
        case .nbt: "Raw NBT edits the same object. Original types and unknown fields are preserved."
        }
    }
}
