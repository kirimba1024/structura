import DataEditing
import Assets
import SwiftUI

package struct InventoryPanel: View {
    @Binding  package var text: String
    package let dataVersion: Int
    package var materials: MaterialLibrary?
    package var input: InventoryInputSession? = nil

    package var body: some View {
        DisclosureGroup("Inventory…") {
            InventoryGridPanel(text: $text,dataVersion: dataVersion,materials: materials,input: input)
        }
    }
    package init(text: Binding<String>, dataVersion: Int, materials: MaterialLibrary? = nil, input: InventoryInputSession? = nil) {
        self._text = text
        self.dataVersion = dataVersion
        self.materials = materials
        self.input = input
    }
}
