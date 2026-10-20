import Assets
import PixelUI
import WorldModel
import SwiftUI

struct ResourceRecipeCard: View {
    let recipe: ResourceRecipes.Recipe
    let materials: MaterialLibrary?

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            Text(recipe.method+" recipe").font(Appearance.note)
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
            Text("Recipe from installed Minecraft resources").font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk)
        }.padding(8).frame(maxWidth: .infinity,alignment: .leading).background(Appearance.highlight.opacity(0.35))
    }
}

struct ResourceDropsCard: View {
    let identifiers: [String]
    let materials: MaterialLibrary?
    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            Text("Possible drops").font(Appearance.note)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))],alignment: .leading,spacing: 6) {
                ForEach(identifiers.prefix(24),id: \.self) { id in
                    ResourceRecipeIngredient(identifier: id,materials: materials)
                        .hoverHint(materials?.guide?.entry(id)?.name ?? id)
                }
            }
            Text("From installed Minecraft loot tables. Tools, enchantments and conditions affect drops; world data packs may change them.").font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk)
        }.padding(8).background(Appearance.highlight.opacity(0.35))
    }
}

private struct ResourceRecipeIngredient: View {
    let identifier: String
    let materials: MaterialLibrary?
    @State private var preview = CatalogPreview()

    var body: some View {
        Group {
            if identifier.hasPrefix("#") { Image(systemName: "square.stack.3d.up").foregroundStyle(Appearance.ink) }
            else { CatalogThumbnail(image: preview.frames.first,name: identifier.minecraftPath.replacingOccurrences(of: "_",with: " ")) }
        }.frame(width: 32,height: 32).background(Appearance.paper)
            .accessibilityLabel(identifier).task(id: identifier) {
                guard !identifier.hasPrefix("#") else { return }
                let kind = materials?.guide?.entry(identifier)?.kinds.contains("block") == true ? "block" : "item"
                await preview.load(identifier,kind: kind,materials: materials,motion: false)
            }
    }
}

struct ResourceEntityFacts: View {
    let entity: WorldEntity

    var body: some View {
        let information = ResourceKnowledge.entity(entity)
        VStack(alignment: .leading,spacing: 6) {
            if let health = information.health,let maximum = information.maximumHealth {
                Gauge(value: min(health,maximum),in: 0...maximum) { Label("Health",systemImage: "heart.fill").font(Appearance.note) }
                    .gaugeStyle(.accessoryLinear).tint(Appearance.accent)
            }
            ForEach(Array(information.facts.enumerated()),id: \.offset) { _,fact in
                HStack(alignment: .top,spacing: 6) {
                    Text(fact.title).foregroundStyle(Appearance.secondaryInk)
                    Spacer(minLength: 0)
                    Text(fact.text).multilineTextAlignment(.trailing)
                }.font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            }
        }
    }
}
