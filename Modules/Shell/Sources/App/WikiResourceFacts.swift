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
    var worker: WorkPool = .inventory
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
            ResourceLootCard(
                state, materials: materials, itemName: { library.manifest.record(.init(resourceID: $0, kind: .item))?.name },
                open: { open(.init(resourceID: $0, kind: .item)) }
            )
            .preference(key: WikiReaderLayout.self, value: .init(lootPending: loading))
            .task(id: Request(resource: resource, materials: materials?.identity)) {
                let ticket = UUID()
                request = ticket
                loot = nil
                failure = ""
                loading = true
                defer { if request == ticket { loading = false } }
                do {
                    let recipes = materials?.guide?.recipes
                    let value = try await worker.runCancellable { check in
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

    private var state: ResourceLootCard.State {
        if loading { return .loading }
        if !failure.isEmpty { return .failed(failure) }
        if let loot { return .ready(loot) }
        return .unavailable(materials == nil ? "Choose a Minecraft client to read loot tables." : "No local loot table is available; drops are unknown.")
    }
}
