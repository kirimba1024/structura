import Assets
import Concurrency
import DataUI
import PixelUI
import SwiftUI

struct WikiResourceFacts: View {
    let resource: WikiSchema.Resource
    let library: WikiLibrary
    let materials: MaterialLibrary?
    let open: (WikiSchema.Resource) -> Void
    let failed: (String) -> Void
    @State private var loot: ResourceRecipes.Loot?
    @State private var loading = true
    @State private var failure = ""
    @State private var request = UUID()
    private struct Request: Equatable {
        let resource: WikiSchema.Resource
        let materials: UUID?
    }

    var body: some View {
        if resource.kind == .block || resource.kind == .entity {
            VStack(alignment: .leading, spacing: 4) {
                Text("Possible drops").font(Appearance.body.weight(.semibold))
                if loading {
                    Text("Reading local loot…").font(Appearance.note)
                } else if !failure.isEmpty {
                    Text(failure).font(Appearance.note)
                } else if let loot, loot.found {
                    ForEach(Array(loot.drops.prefix(24).enumerated()), id: \.offset) { _, drop in
                        let item = WikiSchema.Resource(resourceID: drop.identifier, kind: .item)
                        let record = library.manifest.record(item)
                        HStack(alignment: .top, spacing: 8) {
                            Button {
                                open(item)
                            } label: {
                                HStack(spacing: 4) {
                                    ResourceIcon(drop.identifier, kind: "item", materials: materials, side: 32)
                                    Text(record?.name ?? drop.identifier).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                                }
                            }.buttonStyle(PixelButtonStyle()).disabled(record == nil)
                                .hoverHint("Read " + (record?.name ?? drop.identifier) + "\nOpen the exact local item article.")
                            Text(drop.conditions.isEmpty ? "No additional loot condition" : drop.conditions.joined(separator: " · "))
                                .font(Appearance.note).fixedSize(horizontal: false, vertical: true)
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
                } else {
                    Text(materials == nil ? "Choose a Minecraft client to read loot tables." : "No local loot table is available; drops are unknown.")
                        .font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                }
            }.task(id: Request(resource: resource, materials: materials?.identity)) {
                let ticket = UUID()
                request = ticket
                loot = nil
                failure = ""
                loading = true
                defer { if request == ticket { loading = false } }
                do {
                    let recipes = materials?.guide?.recipes
                    let value = try await WorkPool.inventory.runCancellable { check in
                        try recipes?.loot(for: resource.resourceID, entity: resource.kind == .entity, check: check)
                    }
                    guard !Task.isCancelled, request == ticket else { return }
                    loot = value
                } catch is CancellationError {} catch {
                    guard !Task.isCancelled, request == ticket else { return }
                    failure = "Unable to read local loot: " + error.localizedDescription
                    failed(failure)
                }
            }
        }
    }
}
