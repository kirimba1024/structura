import DataUI
import Assets
import SwiftUI

struct InventoryPanel: View {
    @Binding var text: String
    let dataVersion: Int
    var materials: MaterialLibrary?
    var input: InventoryInputSession? = nil

    var body: some View {
        DisclosureGroup("Inventory…") {
            InventoryGridPanel(text: $text,dataVersion: dataVersion,materials: materials,input: input)
        }
    }
}
