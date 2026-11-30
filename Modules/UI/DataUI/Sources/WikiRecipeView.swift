import Assets
import PixelUI
import SwiftUI

package struct WikiRecipeView: View {
    package let recipe: WikiSchema.Recipe
    package let library: WikiLibrary
    package let materials: MaterialLibrary?
    package let openResource: (WikiSchema.Resource) -> Void

    package init(recipe: WikiSchema.Recipe, library: WikiLibrary, materials: MaterialLibrary?, openResource: @escaping (WikiSchema.Resource) -> Void) {
        self.recipe = recipe
        self.library = library
        self.materials = materials
        self.openResource = openResource
    }

    package var body: some View {
        RecipeCard(title: title, hint: "Java " + library.index.clientVersion + " recipe\nInstalled-client reference. World data packs may change recipes.") {
            if recipe.state == .resolved, let result = recipe.result {
                HStack(spacing: 12) {
                    if recipe.layout == .grid || recipe.layout == .shapeless || recipe.layout == .special {
                        let columns = recipe.layout == .shapeless ? min(3, max(1, recipe.slots.count)) : recipe.width ?? 3
                        let rows = recipe.layout == .shapeless ? max(1, (recipe.slots.count + columns - 1) / columns) : recipe.height ?? 3
                        RecipeGrid(columns: 0..<columns, rows: 0..<rows) { row, column in cell(at: row * columns + column) }
                            .accessibilityLabel(recipe.layout == .shapeless ? "Shapeless ingredients" : "Crafting grid")
                    } else {
                        HStack(spacing: 4) {
                            ForEach(recipe.slots, id: \.index) { WikiIngredient(slot: $0, library: library, materials: materials, openResource: openResource) }
                        }
                    }
                    RecipeArrow(ticks: recipe.cookingTicks)
                    Button {
                        openResource(.init(resourceID: result.resourceID, kind: .item))
                    } label: {
                        RecipeItemIcon(
                            identifier: result.resourceID,
                            name: library.manifest.record(.init(resourceID: result.resourceID, kind: .item))?.name ?? result.resourceID,
                            count: result.count, materials: materials, showsCount: true)
                    }.buttonStyle(.plain).accessibilityIdentifier("wiki.recipe.result")
                        .hoverHint(
                            (library.manifest.record(.init(resourceID: result.resourceID, kind: .item))?.name ?? result.resourceID)
                                + " ×\(result.count)\nOpen local reference.")
                }.frame(maxWidth: .infinity, alignment: .center)
            } else {
                Text(recipe.blocker ?? "This recipe needs a Minecraft interaction.").font(Appearance.note).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var title: String {
        switch library.manifest.recipe(recipe.recipeRef)?.type {
        case "minecraft:smelting": return "Smelting"
        case "minecraft:blasting": return "Blasting"
        case "minecraft:smoking": return "Smoking"
        case "minecraft:campfire_cooking": return "Campfire cooking"
        case "minecraft:stonecutting": return "Stonecutting"
        case "minecraft:smithing_transform": return "Smithing upgrade"
        case "minecraft:smithing_trim": return "Armor trim"
        default: break
        }
        switch recipe.layout {
        case .grid: return "Crafting"
        case .shapeless: return "Crafting · Any arrangement"
        case .single: return "Processing"
        case .smithing: return "Smithing"
        case .special: return "Special recipe"
        }
    }

    @ViewBuilder private func cell(at index: Int) -> some View {
        let slot = recipe.layout == .shapeless ? recipe.slots.dropFirst(index).first : recipe.slots.first { $0.index == index }
        if let slot {
            WikiIngredient(slot: slot, library: library, materials: materials, openResource: openResource)
        } else {
            Rectangle().fill(Appearance.paper.opacity(0.5)).frame(width: 32, height: 32).accessibilityHidden(true)
        }
    }
}

package struct WikiIngredientChoice {
    package var showsAlternatives = false
    package private(set) var selected: String?

    package init() {}

    package mutating func activate(_ identifiers: [String]) -> WikiSchema.Resource? {
        guard let first = identifiers.first else { return nil }
        if identifiers.count == 1 { return .init(resourceID: first, kind: .item) }
        showsAlternatives.toggle()
        return nil
    }

    package mutating func choose(_ identifier: String) { selected = identifier }

    package mutating func read(fallback: String) -> WikiSchema.Resource {
        showsAlternatives = false
        return .init(resourceID: selected ?? fallback, kind: .item)
    }
}

private struct WikiIngredient: View {
    let slot: WikiSchema.Recipe.Slot
    let library: WikiLibrary
    let materials: MaterialLibrary?
    let openResource: (WikiSchema.Resource) -> Void
    @State private var choice = WikiIngredientChoice()

    var body: some View {
        let identifiers = library.ingredients(slot)
        if let identifier = choice.selected ?? identifiers.first {
            Button {
                if let resource = choice.activate(identifiers) { openResource(resource) }
            } label: {
                RecipeItemIcon(identifier: identifier, name: name(identifier), count: slot.alternatives.first?.count ?? 1, materials: materials)
                    .overlay(alignment: .topTrailing) {
                        if identifiers.count > 1 { Text("+").font(.system(size: 10, weight: .bold)).padding(.horizontal, 2).background(Appearance.input) }
                    }
            }.buttonStyle(.plain).accessibilityIdentifier("wiki.recipe.ingredient.\(slot.index)")
                .hoverHint(
                    name(identifier) + (identifiers.count > 1 ? "\nChoose from \(identifiers.count) interchangeable ingredients." : "\nOpen local reference.")
                )
                .hintPopover(isPresented: $choice.showsAlternatives) {
                    VStack(spacing: 8) {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 8) {
                                ForEach(identifiers, id: \.self) { id in
                                    Button {
                                        choice.choose(id)
                                    } label: {
                                        RecipeItemIcon(identifier: id, name: name(id), count: 1, materials: materials)
                                    }.buttonStyle(.plain).hoverHint(name(id))
                                }
                            }
                        }.frame(height: min(240, CGFloat((identifiers.count + 4) / 5) * 40))
                        IconActionButton(
                            "book", title: "Read selected ingredient",
                            detail: name(choice.selected ?? identifier) + "\nOpen local reference for this ingredient."
                        ) {
                            openResource(choice.read(fallback: identifier))
                        }
                    }.padding(8).frame(width: 248).background(Appearance.paper)
                }
        } else {
            Text("?").font(Appearance.note).frame(width: 32, height: 32).background(Appearance.input).hoverHint("Ingredient group unavailable")
        }
    }

    private func name(_ identifier: String) -> String {
        library.manifest.record(.init(resourceID: identifier, kind: .item))?.name ?? identifier
    }
}
