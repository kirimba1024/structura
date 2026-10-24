import PixelUI
import Meshing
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
                HStack(spacing: 4) {
                    ResourceIcon(identifier,kind: "block",materials: materials)
                    Text(ResourceIdentifier(identifier).path.replacingOccurrences(of: "_",with: " ").capitalized)
                    Spacer()
                    IconActionButton("minus",title:"Remove material from condition",detail:"Remove this material from the condition. Existing blocks stay unchanged until an edit is accepted.") { expression = selected.filter { $0 != identifier }.joined(separator: " | ") }
                }
            }
            HStack {
                ResourcePicker(identifier: $choice,materials: materials,kind: "block")
                IconActionButton("plus",title:"Add material to condition",detail:"Add the chosen material to this condition. Existing blocks stay unchanged until an edit is accepted.") {
                    guard let state = try? BlockCatalog.resolve(choice),!selected.contains(state.name) else { return }
                    expression = (selected+[state.name]).joined(separator: " | ")
                }
            }
        }
    }
    package init(title: String, expression: Binding<String>, materials: MaterialLibrary?) {
        self.title = title
        self._expression = expression
        self.materials = materials
    }
}
