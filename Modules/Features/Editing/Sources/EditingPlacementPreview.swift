import Assets
import Diagnostics
import Document
import Foundation
import Meshing
import Voxel
import WorldModel

package struct PlacementBodyKey: Equatable {
    let content: UUID
    let includeAir: Bool
    let creatures: Bool
    let materials: Data

    init?(_ plan: PlacementPlan, materials: MaterialLibrary) {
        guard plan.blocks, !plan.clipboard.isEntityOnly, plan.repeatCount == 1, plan.tail == nil, plan.source == nil,
            case .any = plan.predicate
        else { return nil }
        content = plan.contentID
        includeAir = plan.includeAir
        creatures = plan.creatures
        self.materials = materials.fingerprint
    }
}

package struct PlacementBodyState {
    let key: PlacementBodyKey
    var body: (render: PreparedPreview, size: SIMD3<Int>)?
    var prepared = false
}

extension EditingSession {
    package func clearPlacementBody() {
        placementBodyWork.cancel()
        placementBody = nil
    }

    package func updatePlacementBody(_ proposal: EditProposal?, materials: MaterialLibrary?, generation: UInt64) -> Bool {
        guard let plan = proposal?.placement, let materials, let key = PlacementBodyKey(plan, materials: materials) else {
            if presentedPreview?.isPlacementBody == true {
                presentPreview(proposal.map { PreviewPresentation(proposal: $0, shape: nil, render: nil, generation: generation) })
            }
            clearPlacementBody()
            return false
        }
        let reused = placementBody?.key == key
        if !reused {
            clearPlacementBody()
            placementBody = PlacementBodyState(key: key)
        }
        presentPlacementBody(plan, generation: generation)
        guard placementBody?.prepared != true, !placementBodyWork.running else { return reused }
        placementBodyWork.start { [self] ticket in
            do {
                let ready = try await previewPool.runCancellable { check in
                    try PlacementPreview.build(
                        plan.clipboard, includeAir: plan.includeAir, creatures: plan.creatures,
                        source: plan.source?.selection, sourceCells: plan.source?.cells, sourceEntities: plan.sourceEntities ?? [], materials: materials,
                        check: check)
                }
                guard placementBodyWork.accepts(ticket), placementBody?.key == key, !retired else { return }
                let render = try await showPreview(ready.geometry)
                guard placementBodyWork.accepts(ticket), placementBody?.key == key, !retired else { return }
                placementBody?.body = render.map { ($0, ready.size) }
                placementBody?.prepared = true
                if let current = preview?.placement, presentedPreview?.isPlacementBody == true {
                    presentPlacementBody(current, generation: previewGeneration, edit: presentedPreview?.edit)
                }
            } catch is CancellationError {
            } catch {
                guard placementBodyWork.accepts(ticket), placementBody?.key == key, !retired else { return }
                placementBody?.prepared = true
                issues?.report("Placement bounds preview: " + error.localizedDescription, code: "preview.placement-body", operation: operations.diagnosticID)
            }
        }
        return reused
    }

    private func presentPlacementBody(_ plan: PlacementPlan, generation: UInt64, edit: PreparedDocumentEdit? = nil) {
        let render = placementBody?.body.map {
            $0.render.placed(at: plan.origin, size: $0.size, remeshColumns: edit?.remeshColumns ?? [])
        }
        presentPreview(
            PreviewPresentation(
                proposal: .placement(plan), shape: nil, render: render,
                pivot: blockTransform.pivot, edit: edit, generation: generation, isPlacementBody: true, awaitingSurface: placement.pendingCursor != nil))
    }

    package func hasPlacementBody(generation: UInt64?) -> Bool {
        guard let generation, generation == previewGeneration else { return false }
        return presentedPreview?.isPlacementBody == true && presentedPreview?.generation == generation
    }

    package func bindPlacementBody(_ edit: PreparedDocumentEdit, generation: UInt64?) {
        guard hasPlacementBody(generation: generation), let plan = preview?.placement else { return }
        presentPlacementBody(plan, generation: previewGeneration, edit: edit)
    }
}
