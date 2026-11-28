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
    private var selection: Binding<[String]>?
    @State private var choice = "minecraft:stone"

    private var selected: [String] {
        if let selection { return selection.wrappedValue }
        return expression.split(separator: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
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
                            CommandIcon.remove.symbol, title: "Remove from " + title.lowercased(),
                            detail: identifier + " leaves this condition. Existing blocks stay unchanged until an edit is accepted."
                        ) { update(selected.filter { $0 != identifier }) }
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
                    update(selected + [state.name])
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

    package init(title: String, symbol: String = "line.3.horizontal.decrease", selection: Binding<[String]>, materials: MaterialLibrary?) {
        self.title = title
        self.symbol = symbol
        self._expression = .constant("")
        self.selection = selection
        self.materials = materials
    }

    private func update(_ values: [String]) {
        if let selection { selection.wrappedValue = values } else { expression = values.joined(separator: " | ") }
    }
}
