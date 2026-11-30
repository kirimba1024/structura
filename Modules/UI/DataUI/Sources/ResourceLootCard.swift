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
                    PagedRows(count: loot.drops.count, pageSize: 4, subject: "loot outcomes") { index in
                        let drop = loot.drops[index]
                        let name = itemName(drop.identifier)
                        let rules = drop.conditions.isEmpty ? "No additional loot condition" : drop.conditions.joined(separator: " · ")
                        let amount = "Base amount: " + drop.amount.text
                        let rolls = drop.rolls.isEmpty ? nil : "Rolls: " + drop.rolls.map(\.text).joined(separator: " × ")
                        let details = drop.amount.resultDetails + drop.rolls.flatMap(\.details)
                        let bonusRules = drop.amount.details.filter { !details.contains($0) }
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
                            VStack(alignment: .leading, spacing: 2) {
                                Text(amount).font(Appearance.note.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                                    .hoverHint(
                                        "Loot amount · " + drop.identifier + "\n"
                                            + ([amount] + (rolls.map { [$0] } ?? []) + details + bonusRules).joined(separator: "\n"))
                                if let rolls { Text(rolls).font(Appearance.note).fixedSize(horizontal: false, vertical: true) }
                                if let outcome = drop.outcome {
                                    if let total = outcome.repeatedBaseAmount {
                                        Text("Base total from these rolls: " + LootCount.text(total)).font(Appearance.note)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Text(outcome.chanceText).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                                        .hoverHint("Chance for this loot path · " + drop.identifier + "\n" + outcome.chanceText)
                                }
                                Text(rules).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                                    .hoverHint("Loot conditions · " + drop.identifier + "\n" + rules)
                                ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                                    Text(detail).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                                }
                                if !drop.itemDataRules.isEmpty {
                                    Text("Item data rules").font(Appearance.note.weight(.medium))
                                    Text(drop.itemDataRules.joined(separator: "\n")).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                                        .hoverHint("Loot item data · " + drop.identifier + "\n" + drop.itemDataRules.joined(separator: "\n"))
                                }
                            }
                        }
                    }
                    if !loot.unresolved.isEmpty {
                        Text("Some loot rules could not be resolved. This list is incomplete.")
                            .font(Appearance.note).fixedSize(horizontal: false, vertical: true).hoverHint(loot.unresolved.joined(separator: "\n"))
                    } else if loot.drops.isEmpty {
                        Text("The local loot table has no item outcomes.").font(Appearance.note)
                    }
                    Text(
                        "Amounts are per result, before explosion losses. Base excludes enchantment bonuses. With Looting or Fortune includes known rules at levels I–III. Condition chance refers to an individual condition."
                    )
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    if loot.drops.contains(where: { $0.outcome != nil }) {
                        Text("Each item chance covers one loot path at zero Luck, assuming its non-random conditions hold. Other paths can drop the same item.")
                            .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    }
                    if loot.drops.contains(where: { !$0.itemDataRules.isEmpty }) {
                        Text("Item data rules run in order. Copied values depend on the source; these are not the contents of a particular item.")
                            .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    }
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
