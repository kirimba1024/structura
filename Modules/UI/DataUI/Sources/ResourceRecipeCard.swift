import Assets
import PixelUI
import WorldModel
import SwiftUI

struct ResourceRecipeCard: View {
    let recipe: ResourceRecipes.Recipe
    let materials: MaterialLibrary?

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            Text(recipe.method+" recipe").font(Appearance.note).hoverHint("Recipe from installed Minecraft resources")
            HStack(spacing: 10) {
                VStack(spacing: 3) {
                    ForEach(0..<3) { row in HStack(spacing: 3) {
                        ForEach(0..<3) { column in
                            if let ingredient = recipe.grid[row*3+column] {
                                ResourceRecipeIngredient(identifier: ingredient.identifier,materials: materials)
                                    .hoverHint(ingredient.alternatives.joined(separator: " or "))
                            } else { Rectangle().fill(Appearance.highlight).frame(width: 32,height: 32) }
                        }
                    } }
                }
                Image(systemName: "arrow.right")
                VStack(spacing: 3) {
                    ResourceRecipeIngredient(identifier: recipe.result,materials: materials)
                    Text("×\(recipe.count)").font(Appearance.note)
                }
            }
            if let ticks = recipe.ticks { Text("Cooking time: \(ticks) game ticks").font(Appearance.note).foregroundStyle(Appearance.secondaryInk) }
        }.padding(8).frame(maxWidth: .infinity,alignment: .leading).background(Appearance.highlight.opacity(0.35))
    }
}

struct ResourceDropsCard: View {
    let identifiers: [String]
    let materials: MaterialLibrary?
    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            Text("Possible drops").font(Appearance.note).hoverHint("Tools, enchantments and conditions affect drops. Loaded world data packs may change them.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))],alignment: .leading,spacing: 6) {
                ForEach(identifiers.prefix(24),id: \.self) { id in
                    ResourceRecipeIngredient(identifier: id,materials: materials)
                        .hoverHint(materials?.guide?.entry(id)?.name ?? id)
                }
            }
        }.padding(8).background(Appearance.highlight.opacity(0.35))
    }
}

private struct ResourceRecipeIngredient: View {
    let identifier: String
    let materials: MaterialLibrary?

    var body: some View {
        Group {
            if identifier.hasPrefix("#") { Image(systemName: "square.stack.3d.up").foregroundStyle(Appearance.ink) }
            else { ResourceIcon(identifier,kind: materials?.guide?.entry(identifier)?.kinds.contains("block") == true ? "block" : "item",materials: materials) }
        }.frame(width: 32,height: 32).background(Appearance.paper)
            .accessibilityLabel(identifier)
    }
}

struct ResourceEntityFacts: View {
    let entity: WorldEntity

    var body: some View {
        let information = ResourceKnowledge.entity(entity)
        VStack(alignment: .leading,spacing: 6) {
            if let health = information.health {
                let hearts = String(format: "%g",health/2)
                let points = String(format: "%g",health)+(information.maximumHealth.map { String(format: " / %g",$0) } ?? "")+" HP"
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill").foregroundStyle(.red)
                    Text(hearts)
                    Spacer(minLength: 8)
                    Text(points).foregroundStyle(Appearance.secondaryInk)
                }.font(Appearance.note).monospacedDigit()
                    .accessibilityElement(children: .ignore).accessibilityLabel("Health").accessibilityValue(hearts+" hearts · "+points)
                    .hoverHint("Health\n"+hearts+" hearts · "+points+". One heart equals 2 health points. Values come from this entity's saved data.")
            }
            ForEach(Array(information.facts.filter { $0.title != "Health" }.enumerated()),id: \.offset) { _,fact in
                HStack(alignment: .top,spacing: 6) {
                    Text(fact.title).foregroundStyle(Appearance.secondaryInk)
                    Spacer(minLength: 0)
                    Text(fact.text).multilineTextAlignment(.trailing)
                }.font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            }
        }
    }
}
