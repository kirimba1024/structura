import Assets
import Formats
import Meshing
import Minecraft
import PixelUI
import SwiftUI

package struct MaterialChoices: View {
    package let title: String
    package let symbol: String
    @Binding package var expression: String
    package let materials: MaterialLibrary?
    @State private var choice = "minecraft:stone"

    private var selected: [String] {
        expression.split(separator: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                ForEach(selected, id: \.self) { identifier in
                    HStack(spacing: 4) {
                        ResourceIcon(identifier, kind: "block", materials: materials)
                        Text(ResourceIdentifier(identifier).path.replacingOccurrences(of: "_", with: " ").capitalized).font(Appearance.note).lineLimit(1)
                            .hoverHint(title + " · " + identifier)
                        Spacer(minLength: 0)
                        IconActionButton(
                            "minus", title: "Remove from " + title.lowercased(),
                            detail: identifier + " leaves this condition. Existing blocks stay unchanged until an edit is accepted."
                        ) { expression = selected.filter { $0 != identifier }.joined(separator: " | ") }
                    }
                }
            }
            HStack(spacing: 4) {
                ActionIcon(symbol).font(.system(size: 16, weight: .medium)).frame(width: 28, height: 28)
                    .accessibilityLabel(title).hoverHint(title + "\nMaterials included in this condition.")
                ResourcePicker(identifier: $choice, materials: materials, kind: "block")
                IconActionButton(
                    "plus", title: "Add to " + title.lowercased(),
                    detail: "Add the chosen material to this condition. Existing blocks stay unchanged until an edit is accepted."
                ) {
                    guard let state = try? BlockCatalog.resolve(choice), !selected.contains(state.name) else { return }
                    expression = (selected + [state.name]).joined(separator: " | ")
                }
            }
        }
    }
    package init(title: String, symbol: String = "line.3.horizontal.decrease", expression: Binding<String>, materials: MaterialLibrary?) {
        self.title = title
        self.symbol = symbol
        self._expression = expression
        self.materials = materials
    }
}
