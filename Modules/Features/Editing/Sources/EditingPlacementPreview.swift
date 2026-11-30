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
        guard plan.blocks, !plan.isEntityOnly, plan.repeatCount == 1, plan.tail == nil, plan.source?.isEntityTarget != true,
            case .any = plan.predicate
        else { return nil }
        content = plan.contentID
        includeAir = plan.includeAir
        creatures = plan.creatures
        self.materials = materials.fingerprint
    }
}

package struct PlacementBodyState {
    struct Context: Equatable {
        let origin: BlockPosition
        let revision: UInt64
    }
    let key: PlacementBodyKey
    var body: (render: PreparedPreview, size: SIMD3<Int>)?
    var prepared = false
    var context: Context?
    var pendingContext: Context?
    var contextFailure: (any Error)?
    var usesContext = false
}

extension EditingSession {
    func anchorsPlacementBody(_ plan: PlacementPlan) -> Bool {
        guard structure != nil, let source = plan.source, !source.isEntityTarget, plan.blocks, plan.repeatCount == 1, plan.tail == nil,
            !plan.isExpansion, case .any = plan.predicate, plan.clipboard.size == SIMD3(repeating: 1)
        else { return false }
        return plan.clipboard.objects.isEmpty && plan.clipboard.entities?.isEmpty != false
    }

    var waitsForMovedStructurePreview: Bool {
        guard let requested = preview?.placement, anchorsPlacementBody(requested),
            let shown = presentedPreview, shown.render != nil, shown.generation != previewGeneration,
            let displayed = shown.proposal.placement, displayed.contentID == requested.contentID, displayed.origin != requested.origin
        else { return false }
        return true
    }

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
        if reused, let pending = placementBody?.pendingContext, pending.origin != plan.origin {
            placementBodyWork.cancel()
            placementBody?.pendingContext = nil
            placementBody?.contextFailure = nil
        }
        if !reused {
            clearPlacementBody()
            placementBody = PlacementBodyState(key: key)
        }
        presentPlacementBody(plan, generation: generation)
        guard placementBody?.prepared != true, !placementBodyWork.running else { return reused }
        let anchoredOrigin = anchorsPlacementBody(plan) ? plan.origin : nil
        placementBodyWork.start { [self] ticket in
            do {
                let ready = try await previewPool.runCancellable { check in
                    try PlacementPreview.build(
                        plan.clipboard, includeAir: plan.includeAir, creatures: plan.creatures,
                        source: plan.source?.selection, sourceCells: plan.source?.cells,
                        sourceShape: plan.source?.shape ?? .box, sourceThickness: plan.source?.thickness ?? 1,
                        sourceEntities: plan.sourceEntities ?? [], materials: materials,
                        origin: anchoredOrigin ?? .zero, context: anchoredOrigin == nil ? nil : [:], check: check)
                }
                guard placementBodyWork.accepts(ticket), placementBody?.key == key, !retired else { return }
                let render = try await showPreview(ready.geometry)
                guard placementBodyWork.accepts(ticket), placementBody?.key == key, !retired else { return }
                placementBody?.body = render.map { ($0, ready.size) }
                placementBody?.prepared = true
                if let current = preview?.placement,
                    presentedPreview?.isPlacementBody == true || presentedPreview?.generation != previewGeneration
                {
                    let edit = presentedPreview?.generation == previewGeneration ? presentedPreview?.edit : nil
                    presentPlacementBody(current, generation: previewGeneration, edit: edit)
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
        let anchored = anchorsPlacementBody(plan)
        if anchored, let shown = presentedPreview, !shown.isPlacementBody, shown.render != nil,
            shown.proposal.placement?.contentID == plan.contentID
        {
            return
        }
        let render: PreparedPreview? = placementBody?.body.flatMap {
            guard !anchored || $0.render.origin == plan.origin else { return nil }
            return $0.render.placed(at: plan.origin, size: $0.size, remeshColumns: edit?.remeshColumns ?? [], masksTerrain: false)
        }
        if render == nil, presentedPreview?.render != nil { return }
        presentPreview(
            PreviewPresentation(
                proposal: .placement(plan), shape: nil, render: render,
                pivot: blockTransform.pivot, edit: edit, generation: generation, isPlacementBody: true, awaitingSurface: placement.pendingCursor != nil))
    }

    package func hasPlacementBody(generation: UInt64?) -> Bool {
        guard let generation, generation == previewGeneration else { return false }
        return presentedPreview?.isPlacementBody == true && presentedPreview?.generation == generation
    }

    package func refreshPlacementBody(_ preparation: DocumentEditPreparation, generation: UInt64?) async throws {
        guard hasPlacementBody(generation: generation), let plan = (preview ?? placement.hint)?.placement,
            let materials = exportMaterials, let key = PlacementBodyKey(plan, materials: materials), placementBody?.key == key
        else { return }
        let target = PlacementBodyState.Context(origin: plan.origin, revision: documentRevision)
        guard await document.matches(preparation.edit), hasPlacementBody(generation: generation), documentRevision == target.revision else {
            throw CancellationError()
        }
        if placementBody?.context == target { return }
        let usesContext = preparation.after.values.contains { $0.light != nil || $0.biomes?.isEmpty == false }
        if !usesContext, placementBody?.usesContext != true {
            placementBody?.context = target
            return
        }
        if placementBody?.pendingContext != target || !placementBodyWork.running {
            placementBody?.pendingContext = target
            placementBody?.contextFailure = nil
            placementBodyWork.start { [self] ticket in
                do {
                    let ready = try await previewPool.runCancellable { check in
                        try PlacementPreview.build(
                            plan.clipboard, includeAir: plan.includeAir, creatures: plan.creatures,
                            source: plan.source?.selection, sourceCells: plan.source?.cells,
                            sourceShape: plan.source?.shape ?? .box, sourceThickness: plan.source?.thickness ?? 1,
                            sourceEntities: plan.sourceEntities ?? [], materials: materials,
                            origin: plan.origin, context: preparation.after, check: check)
                    }
                    guard placementBodyWork.accepts(ticket), placementBody?.key == key, !retired else { return }
                    let render = try await showPreview(ready.geometry)
                    guard await document.matches(preparation.edit), placementBodyWork.accepts(ticket), placementBody?.key == key,
                        documentRevision == target.revision, !retired, let current = (preview ?? placement.hint)?.placement, current.origin == target.origin
                    else { return }
                    placementBody?.body = render.map { ($0, ready.size) }
                    placementBody?.prepared = true
                    placementBody?.context = target
                    placementBody?.pendingContext = nil
                    placementBody?.usesContext = usesContext
                    presentPlacementBody(current, generation: previewGeneration, edit: presentedPreview?.edit)
                } catch is CancellationError {
                } catch {
                    if placementBodyWork.accepts(ticket), placementBody?.pendingContext == target { placementBody?.contextFailure = error }
                }
            }
        }
        try await placementBodyWork.waitCancellable()
        if let error = placementBody?.contextFailure { throw error }
        guard placementBody?.context == target else { throw CancellationError() }
    }

    package func bindPlacementBody(_ edit: PreparedDocumentEdit, generation: UInt64?) {
        guard hasPlacementBody(generation: generation), let plan = preview?.placement else { return }
        presentPlacementBody(plan, generation: previewGeneration, edit: edit)
    }
}
