import PixelUI
import Voxel
import Meshing
import MapsCore
import Minecraft
import Formats
import Assets
import SwiftUI

package struct MaterialChoices: View {
    package let title: String
    @Binding  package var expression: String
    package let materials: MaterialLibrary?
    @State private var choice = "minecraft:stone"

    private var selected: [String] {
        expression.split(separator: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    package var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(title)
            ForEach(selected,id: \.self) { identifier in
                HStack {
                    Text(ResourceIdentifier(identifier).path.replacingOccurrences(of: "_",with: " ").capitalized)
                    Spacer()
                    Button("Remove") { expression = selected.filter { $0 != identifier }.joined(separator: " | ") }
                        .buttonStyle(PixelButtonStyle())
                }
            }
            HStack {
                ResourcePicker(identifier: $choice,materials: materials,kind: "block")
                Button("Add") {
                    guard let state = try? BlockCatalog.resolve(choice),!selected.contains(state.name) else { return }
                    expression = (selected+[state.name]).joined(separator: " | ")
                }.buttonStyle(PixelButtonStyle())
            }
        }
    }
    package init(title: String, expression: Binding<String>, materials: MaterialLibrary?) {
        self.title = title
        self._expression = expression
        self.materials = materials
    }
}
