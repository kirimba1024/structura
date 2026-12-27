import Analysis
import Concurrency
import DataEditing
import Document
import Foundation
import Meshing
import Voxel
import WorldModel

extension EditingSession {
    struct EntityMotion {
        let base: WorldEntity
        let plan: EntityTransformPlan
        let shape: EntityShape?
        var following = true
        var offset: SIMD3<Double> { plan.after.position - base.position }
    }

    package var entityMotionOffset: SIMD3<Double> { entityMotion?.offset ?? .zero }

    @discardableResult package func showEntityMotion(_ plan: EntityTransformPlan) -> Bool {
        guard let ready = presentedPreview, ready.generation == previewGeneration, ready.render != nil,
            case .entity(let base) = ready.proposal, base.before == plan.before,
            case .compound(var fields) = base.after.data, case .compound(var next) = plan.after.data
        else { return false }
        fields["Pos"] = nil
        next["Pos"] = nil
        guard fields == next else { return false }
        entityMotion = EntityMotion(base: base.after, plan: plan, shape: ready.shape?.translated(by: plan.after.position - base.after.position))
        return true
    }

    package func finishEntityMotion() {
        guard let motion = entityMotion, motion.following else { return }
        if motion.plan.after == motion.base {
            entityMotion = nil
        } else {
            entityMotion?.following = false
            replacePreview(.entity(motion.plan), accepting: previewDataInput, keepingEntityMotion: true)
        }
    }

    var previewNeedsPreparation: Bool {
        _ = previewDetail
        return (preview != nil || placement.hint != nil) && presentedPreview?.generation != previewGeneration
    }

    package var replacingPresentedPreview: Bool {
        preview != nil && presentedPreview?.generation != nil && previewNeedsPreparation
    }

    package func resumePreviewPreparation() {
        guard !retired, !previewWork.running, previewFailure == nil, previewNeedsPreparation else { return }
        updatePreviewGeometry()
    }

    package func updatePreviewGeometry() {
        guard !retired else {
            previewWork.cancel()
            clearPlacementBody()
            return
        }
        let generation = beginPreviewPreparation()
        let proposal = preview ?? placement.hint
        let source: PreviewPresentation.Source =
            if preview == nil, proposal?.brush == true, let brushHoverKey { .brushHover(brushHoverKey) } else if preview == nil, placement.isStamping {
                .stampHover
            } else { .edit }
        let document = document
        let materials = exportMaterials
        let show = showPreview
        let reviewsEdit = preview != nil && !brushModel.applyImmediately
        if case .stamps = proposal, placement.drawingStructureStroke {
            clearPlacementBody()
            previewWork.cancel()
            closeHistoryInspection()
            let detail =
                placement.strokePreview != nil
                ? "Object markers · Release to prepare exact preview" : "Structure stroke bounds · Release to prepare exact preview"
            presentPreview(proposal.map { PreviewPresentation(proposal: $0, shape: nil, render: nil, generation: generation) }, detail: detail)
            return
        }
        if placement.awaitingTarget, let proposal, proposal.isPlacement {
            clearPlacementBody()
            previewWork.cancel()
            presentPreview(
                PreviewPresentation(proposal: proposal, shape: nil, render: nil, generation: generation, awaitingSurface: true),
                detail: "Point at a block to place the copies")
            return
        }
        let reusedBody = updatePlacementBody(proposal, materials: materials, generation: generation)
        if placement.pendingCursor != nil, let proposal, proposal.isPlacement {
            previewWork.cancel()
            describePreview(placement.isProvisional ? "Approximate placement · Checking surface…" : "Checking placement surface…")
            if placementBody == nil {
                presentPreview(PreviewPresentation(proposal: proposal, shape: nil, render: nil, generation: generation, awaitingSurface: true))
            }
            return
        }
        if !reusedBody || rotationRevision != documentRevision { updateRotationAxes() }
        if proposal != nil { closeHistoryInspection() }
        let pivot = blockTransform.pivot
        if let proposal, proposal.displayedEntity == nil, !reusedBody { projections.preparePreview(matching: proposal.placement?.clipboard) }
        if proposal == nil {
            presentPreview(nil)
        } else if materials == nil, let proposal {
            presentPreview(PreviewPresentation(proposal: proposal, shape: nil, render: nil, pivot: pivot, source: source))
        }
        let coalescesEntities =
            switch proposal {
            case .entity, .entityGroup: true
            default: false
            }
        let replacesVisibleMove = waitsForMovedStructurePreview
        previewWork.start(coalescing: proposal?.brush == true || reusedBody && !replacesVisibleMove || coalescesEntities) { [self] request in
            guard let proposal else {
                _ = try? await show(nil)
                return
            }
            var preparedCommand: PreparedDocumentEdit?
            do {
                try Task.checkCancellation()
                if placementBody != nil {
                    try await placementBodyWork.waitCancellable()
                    guard previewWork.accepts(request), previewGeneration == generation else { return }
                }
                if case .quarantineRemoval(let entry) = proposal {
                    let edit = try await document.prepareQuarantineRemoval(entry.record, expectedSource: entry.sourceDigest)
                    guard await document.matches(edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                    preparedCommand = edit
                    _ = try await show(nil)
                    guard await document.matches(edit),
                        publishPreview(
                            PreviewPresentation(proposal: proposal, shape: nil, render: nil, edit: edit, generation: generation),
                            detail: entry.record.removalDescription + " Apply or Cancel; Save writes the change.", request: request)
                    else { return }
                    projections.preparePreview(entry.record.removalDescription)
                    return
                }
                let edits = try proposal.validatedEdits()
                guard !edits.isEmpty else {
                    _ = try await show(nil)
                    guard
                        publishPreview(
                            PreviewPresentation(proposal: proposal, shape: nil, render: nil, pivot: pivot, generation: generation),
                            detail: proposal.label + " · Apply or Cancel", request: request)
                    else { return }
                    projections.preparePreview(proposal.label + " · bounds preview")
                    return
                }
                if case .entityGroup(let plan) = proposal {
                    let context = try await previewPool.run { try EntityPreview.contextColumns(for: plan.before.entities + (plan.after?.entities ?? [])) }
                    let prepared = try await document.prepareEdit(edits, label: proposal.label, context: context)
                    let edit = prepared.edit
                    guard await document.matches(edit), previewWork.accepts(request), !retired else { return }
                    preparedCommand = edit
                    var geometry: PreviewGeometry?
                    if let materials {
                        let previous = entityPreviewReuse
                        let ready = try await previewPool.runCancellable { check in
                            var reuse = previous
                            let ready = try EntityPreview.prepared(
                                before: prepared.before, after: prepared.after, origin: plan.after?.bounds.lower ?? plan.before.bounds.lower,
                                materials: materials, showsRemovals: plan.after == nil, reuse: &reuse, check: check)
                            return (ready, reuse)
                        }
                        guard await document.matches(edit), previewWork.accepts(request), !retired else { return }
                        entityPreviewReuse = ready.1
                        geometry = ready.0.geometry
                    }
                    guard await document.matches(edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                    let render = try await show(geometry)
                    guard await document.matches(edit) else { return }
                    publishPreview(
                        PreviewPresentation(proposal: proposal, shape: nil, render: render, edit: edit, generation: generation),
                        detail: proposal.label + (plan.after == nil ? " · red marks removal" : " · destination preview"), request: request)
                    return
                }
                if case .entity(let plan) = proposal {
                    let context = try await previewPool.run { try EntityPreview.contextColumns(for: [plan.before, plan.after]) }
                    let preparation = try await document.prepareEdit(edits, label: proposal.label, context: context)
                    let edit = preparation.edit
                    guard await document.matches(edit), previewWork.accepts(request), !retired else { return }
                    preparedCommand = edit
                    guard let materials else {
                        guard
                            publishPreview(
                                PreviewPresentation(proposal: proposal, shape: nil, render: nil, edit: edit, generation: generation),
                                detail: edit.summary + " · destination preview", request: request)
                        else { return }
                        _ = try? await show(nil)
                        return
                    }
                    let previous = entityPreviewReuse
                    let ready = try await previewPool.runCancellable { check in
                        var reuse = previous
                        let ready = try EntityPreview.prepared(
                            before: preparation.before, after: preparation.after, origin: try BlockPosition.containing(plan.after.position),
                            materials: materials, inspected: plan.after, showsRemovals: false, reuse: &reuse, check: check)
                        return (ready, reuse)
                    }
                    guard await document.matches(edit), previewWork.accepts(request), !retired else { return }
                    entityPreviewReuse = ready.1
                    guard await document.matches(edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                    let render = try await show(ready.0.geometry)
                    guard await document.matches(edit) else { return }
                    publishPreview(
                        PreviewPresentation(proposal: proposal, shape: ready.0.shape, render: render, edit: edit, generation: generation),
                        detail: edit.summary + " · destination preview", request: request)
                    return
                }
                let grouped = try await previewPool.runCancellable { check -> ([EditPreview.Group], String?) in
                    guard materials != nil else { return ([], nil) }
                    do { return (try EditPreview.groups(edits, check: check), nil) } catch is CancellationError { throw CancellationError() } catch {
                        return ([], error.localizedDescription)
                    }
                }
                guard previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                let groups = grouped.0
                if hasGenerationPreview, let reason = grouped.1 { throw WorldError.invalid(reason) }
                let surroundings = Set(
                    groups.flatMap { group in
                        BlockSelection(group.bounds.lower + SIMD3(repeating: -1), group.bounds.upper + SIMD3(repeating: 1)).columns
                    })
                let countClearedBlocks = reviewsEdit && edits.allSatisfy { $0.clipboard != nil } && edits.contains { $0.changesBlocks && $0.includeAir }
                let prepared = try await document.prepareEdit(
                    edits, label: proposal.label, context: groups.isEmpty ? nil : surroundings, countClearedBlocks: countClearedBlocks)
                guard await document.matches(prepared.edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                preparedCommand = prepared.edit
                bindPlacementBody(prepared.edit, generation: generation)
                if preview != nil, !prepared.edit.hasChanges {
                    _ = try await show(nil)
                    let message =
                        isReplacementPreview
                        ? "No blocks would change. Adjust From, To, conditions or the selected area."
                        : "No blocks would change. Cancel this preview to adjust the operation."
                    guard await document.matches(prepared.edit),
                        publishPreview(
                            PreviewPresentation(proposal: proposal, shape: nil, render: nil, pivot: pivot, edit: prepared.edit, generation: generation),
                            detail: message, request: request)
                    else { return }
                    if previewWork.accepts(request) { projections.preparePreview(message) }
                    return
                }
                guard let materials, !groups.isEmpty else {
                    guard
                        publishPreview(
                            PreviewPresentation(
                                proposal: proposal, shape: nil, render: nil, pivot: pivot, edit: prepared.edit, generation: generation, source: source),
                            detail: [prepared.edit.summary, grouped.1].compactMap { $0 }.joined(separator: " · "), request: request)
                    else { return }
                    projections.preparePreview(grouped.1 ?? "Preview textures are unavailable")
                    _ = try? await show(nil)
                    return
                }
                let keepsBrushOutline = proposal.brush && strokeOutline != nil
                let surfacePreparation: DocumentEditPreparation
                let geometry: PreviewGeometry
                do {
                    if keepsBrushOutline, let changeCount = prepared.edit.blockChangeCount, changeCount > EditPreview.changedCellLimit {
                        throw PreviewGeometryLimit.changedCells
                    }
                    let additional = try await previewPool.runCancellable { check in
                        try EditPreview.additionalSurfaceColumns(
                            before: prepared.before, after: prepared.after, inspected: surroundings, blendsBiomes: materials.biomes != nil, check: check)
                    }
                    guard previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                    surfacePreparation = try await document.extendPreviewContext(
                        prepared, with: additional, fullyGeneratedOnly: edits.contains { $0.clipboardWriteColumns != nil })
                    guard previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                    geometry = try await previewPool.runCancellable { check in
                        let geometry = try EditPreview.geometry(
                            groups, before: surfacePreparation.before, after: surfacePreparation.after, materials: materials,
                            showsRemovals: proposal.showsRemovals, check: check)
                        if proposal.showsRemovals { return geometry }
                        return try geometry.destinationOnly(check: check)
                    }
                } catch let limit as PreviewGeometryLimit where keepsBrushOutline {
                    guard await document.matches(prepared.edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                    _ = try await show(nil)
                    guard await document.matches(prepared.edit),
                        publishPreview(
                            PreviewPresentation(proposal: proposal, shape: nil, render: nil, pivot: pivot, edit: prepared.edit, generation: generation),
                            detail: prepared.edit.summary + " · bounds outline", request: request)
                    else { return }
                    projections.preparePreview(limit.localizedDescription)
                    return
                }
                guard previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                let inspection = try await previewPool.runCancellable { check -> BlockClipboard? in
                    guard proposal.displayedEntity == nil, proposal.extent.volume <= SelectionModel.cellLimit,
                        proposal.extent.columns.allSatisfy({ surfacePreparation.after[$0] != nil })
                    else { return nil }
                    var value = try ClipboardCapture.read(proposal.extent, columns: surfacePreparation.after, check: check)
                    if case .edit(let edit, _, _) = proposal {
                        value = try value.filtered(in: edit.selection, shape: edit.shape, cells: edit.cells, thickness: edit.thickness, check: check)
                    }
                    return proposal.extent.volume == 1 ? value.withoutEntities : value
                }
                guard await document.matches(prepared.edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                let shape = if let entity = proposal.displayedEntity { try await entityShapes?.shape(entity) } else { nil as EntityShape? }
                guard previewWork.accepts(request), previewGeneration == generation else { return }
                do {
                    try await refreshPlacementBody(surfacePreparation, generation: generation)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    issues?.report("Placement context body: " + error.localizedDescription, code: "preview.placement-body", operation: operations.diagnosticID)
                }
                guard await document.matches(prepared.edit), previewWork.accepts(request), previewGeneration == generation else { return }
                let render = try await show(geometry)
                guard await document.matches(prepared.edit),
                    publishPreview(
                        PreviewPresentation(
                            proposal: proposal, shape: shape, render: render, pivot: pivot, edit: prepared.edit, generation: generation, inspection: inspection,
                            source: source),
                        detail: prepared.edit.summary + (proposal.showsRemovals ? " · red marks removal" : " · destination preview"), request: request)
                else { return }
                if inspection == nil, proposal.displayedEntity == nil { projections.preparePreview("Preview model is unavailable for this selection") }
            } catch is CancellationError {
            } catch {
                if waitsForMovedStructurePreview, previewWork.accepts(request), previewGeneration == generation, !retired {
                    presentPreview(presentedPreview, detail: error.localizedDescription, failure: error.localizedDescription)
                    issues?.report("Unable to prepare the preview: " + error.localizedDescription, code: "preview.prepare", operation: operations.diagnosticID)
                    return
                }
                var retainedCommand: PreparedDocumentEdit?
                if let preparedCommand, await document.matches(preparedCommand) { retainedCommand = preparedCommand }
                guard
                    publishPreview(
                        PreviewPresentation(
                            proposal: proposal, shape: nil, render: presentedPreview?.isPlacementBody == true ? presentedPreview?.render : nil, pivot: pivot,
                            edit: retainedCommand, generation: generation, isPlacementBody: presentedPreview?.isPlacementBody == true),
                        detail: error.localizedDescription, failure: error.localizedDescription, request: request)
                else { return }
                issues?.report("Unable to prepare the preview: " + error.localizedDescription, code: "preview.prepare", operation: operations.diagnosticID)
                projections.preparePreview(error.localizedDescription)
            }
        }
    }

    @discardableResult
    func publishPreview(_ presentation: PreviewPresentation, detail: String, failure: String? = nil, request: LatestTask.Ticket) -> Bool {
        guard !retired, previewWork.accepts(request), presentation.generation == previewGeneration else { return false }
        if let hover = presentation.brushHover {
            guard preview == nil, !brushModel.strokeActive, hover == brushHoverKey, hover == currentBrushHoverRequest else { return false }
        }
        presentPreview(presentation, detail: detail, failure: failure)
        if presentation.proposal.brush, brushModel.strokeActive, strokeState.released, strokeState.terrain == nil { finishPreparedStroke() }
        return true
    }
}
