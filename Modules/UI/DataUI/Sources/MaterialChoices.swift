import Assets
import Formats
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import WorldModel

package struct MaterialChoices: View {
    package let title: String
    package let symbol: String
    @Binding package var expression: String
    package let materials: MaterialLibrary?
    private var selection: Binding<[String]>?
    @State private var choice = "minecraft:stone"
    @State private var problem: String?
    @State private var pageIndex = 0

    private var selected: [String] {
        if let selection { return selection.wrappedValue }
        return expression.split(separator: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    package var body: some View {
        let values = selected
        let page = ListPage(index: pageIndex, total: values.count, size: 8)
        VStack(alignment: .leading, spacing: 4) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                ForEach(values[page.rows], id: \.self) { identifier in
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
            ListPageControls(page, subject: "materials") { pageIndex = $0 }
            HStack(spacing: 4) {
                ActionIcon(symbol).font(.system(size: 16, weight: .medium)).frame(width: 28, height: 28)
                    .accessibilityLabel(title).hoverHint(title + "\nMaterials included in this condition.")
                ResourcePicker(identifier: $choice, materials: materials, kind: "block")
                IconActionButton(
                    "plus", title: "Add to " + title.lowercased(),
                    detail: "Add the chosen material to this condition. Existing blocks stay unchanged until an edit is accepted."
                ) {
                    do {
                        let state = try BlockState(identifier: choice)
                        guard !selected.contains(state.name) else { return }
                        update(selected + [state.name])
                        pageIndex = values.count / page.size
                        problem = nil
                    } catch { problem = error.localizedDescription }
                }
            }
            if let problem { PanelNote(problem).foregroundStyle(.red) }
        }
        .onChange(of: page.index) { _, value in pageIndex = value }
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
