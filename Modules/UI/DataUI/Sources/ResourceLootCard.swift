import Assets
import PixelUI
import SwiftUI

package struct ResourceLootCard: View {
    package enum State: Sendable {
        case loading
        case unavailable(String)
        case failed(String)
        case ready(ResourceRecipes.Loot)
    }
    let state: State
    let materials: MaterialLibrary?
    let itemName: (String) -> String?
    let open: ((String) -> Void)?

    package init(_ state: State, materials: MaterialLibrary? = nil, itemName: @escaping (String) -> String? = { _ in nil }, open: ((String) -> Void)? = nil) {
        self.state = state
        self.materials = materials
        self.itemName = itemName
        self.open = open
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Possible drops").font(Appearance.body.weight(.semibold))
            switch state {
            case .loading:
                Text("Reading local loot…").font(Appearance.note)
            case .unavailable(let reason), .failed(let reason):
                Text(reason).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
            case .ready(let loot):
                if !loot.found {
                    Text("No local loot table is available; drops are unknown.").font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(loot.drops.prefix(24).enumerated()), id: \.offset) { _, drop in
                        let name = itemName(drop.identifier)
                        let rules = drop.conditions.isEmpty ? "No additional loot condition" : drop.conditions.joined(separator: " · ")
                        HStack(alignment: .top, spacing: 8) {
                            if let open {
                                Button {
                                    open(drop.identifier)
                                } label: {
                                    label(drop.identifier, name: name)
                                }.buttonStyle(PixelButtonStyle()).disabled(reason: name == nil ? "No exact local item article is available" : nil)
                                    .hoverHint("Read " + (name ?? drop.identifier) + "\nOpen the exact local item article.")
                            } else {
                                label(drop.identifier, name: name).hoverHint(drop.identifier)
                            }
                            Text(rules).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                                .hoverHint("Loot conditions · " + drop.identifier + "\n" + rules)
                        }
                    }
                    if loot.drops.count > 24 { Text("\(loot.drops.count - 24) more outcomes in the local loot table.").font(Appearance.note) }
                    if !loot.unresolved.isEmpty {
                        Text("Some loot rules could not be resolved. This list is incomplete.")
                            .font(Appearance.note).fixedSize(horizontal: false, vertical: true).hoverHint(loot.unresolved.joined(separator: "\n"))
                    } else if loot.drops.isEmpty {
                        Text("The local loot table has no item entries.").font(Appearance.note)
                    }
                    Text("Local client loot; tools, enchantments and world data packs can change the outcome.")
                        .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func label(_ identifier: String, name: String?) -> some View {
        HStack(spacing: 4) {
            ResourceIcon(identifier, kind: "item", materials: materials, side: 24)
            Text(name ?? identifier).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
        }
    }
}
