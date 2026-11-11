import Assets
import Document
import PixelUI
import SwiftUI
import WorldModel

struct ResourceRecipeCard: View {
    let recipe: ResourceRecipes.Recipe
    let materials: MaterialLibrary?

    var body: some View {
        RecipeCard(title: recipe.method, hint: "Recipe from installed Minecraft resources\nWorld data packs may change recipes.") {
            HStack(spacing: 12) {
                let occupied = recipe.grid.indices.filter { recipe.grid[$0] != nil }
                let columns = (occupied.map { $0 % 3 }.min() ?? 0)..<((occupied.map { $0 % 3 }.max() ?? 0) + 1)
                let rows = (occupied.map { $0 / 3 }.min() ?? 0)..<((occupied.map { $0 / 3 }.max() ?? 0) + 1)
                RecipeGrid(columns: columns, rows: rows) { row, column in
                    if let ingredient = recipe.grid[row * 3 + column] {
                        RecipeItemIcon(identifier: ingredient.identifier, name: name(ingredient.identifier), count: 1, materials: materials)
                            .hoverHint("Ingredient · " + name(ingredient.identifier) + "\n" + ingredient.alternatives.joined(separator: " or "))
                    } else {
                        Rectangle().fill(Appearance.paper.opacity(0.5)).accessibilityHidden(true)
                    }
                }
                RecipeArrow(ticks: recipe.ticks)
                RecipeItemIcon(identifier: recipe.result, name: name(recipe.result), count: recipe.count, materials: materials, showsCount: true)
                    .hoverHint(name(recipe.result) + " ×\(recipe.count)\nRecipe result.")
            }.frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func name(_ identifier: String) -> String { materials?.guide?.entry(identifier)?.name(for: "item") ?? ObjectNames.display(identifier) }
}

struct ResourceDropsCard: View {
    let identifiers: [String]
    let materials: MaterialLibrary?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Possible drops").font(Appearance.note).hoverHint("Tools, enchantments and conditions affect drops. Loaded world data packs may change them.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], alignment: .leading, spacing: 6) {
                ForEach(identifiers.prefix(24), id: \.self) { id in
                    RecipeItemIcon(identifier: id, name: materials?.guide?.entry(id)?.name ?? id, count: 1, materials: materials)
                        .hoverHint(materials?.guide?.entry(id)?.name ?? id)
                }
            }
        }.padding(8).background(Appearance.highlight.opacity(0.35))
    }
}

struct ResourceEntityFacts: View {
    let entity: WorldEntity

    var body: some View {
        let information = ResourceKnowledge.entity(entity)
        VStack(alignment: .leading, spacing: 6) {
            if let health = information.health {
                EntityHealthRow(health: health, maximum: information.maximumHealth)
            }
            ForEach(Array(information.facts.filter { $0.title != "Health" }.enumerated()), id: \.offset) { _, fact in
                HStack(alignment: .top, spacing: 6) {
                    Text(fact.title).foregroundStyle(Appearance.secondaryInk)
                    Spacer(minLength: 0)
                    Text(fact.text).multilineTextAlignment(.trailing)
                }.font(Appearance.note).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
