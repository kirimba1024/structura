import Analysis
import Concurrency
import DataEditing
import Document
import Foundation
import Meshing
import Voxel
import WorldModel

extension EditingSession {
    package var replacingPresentedPreview: Bool {
        _ = previewDetail
        guard preview != nil, previewWork.running, let generation = presentedPreview?.generation else { return false }
        return generation != previewGeneration
    }

    package func updatePreviewGeometry() {
        guard !retired else {
            previewWork.cancel()
            clearPlacementBody()
            return
        }
        let generation = beginPreviewPreparation()
        let proposal = preview ?? placement.hint
        let brushHover = preview == nil && proposal?.brush == true ? brushHoverKey : nil
        let document = document
        let materials = exportMaterials
        let show = showPreview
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
            presentPreview(PreviewPresentation(proposal: proposal, shape: nil, render: nil, pivot: pivot))
        }
        previewWork.start(coalescing: proposal?.brush == true || reusedBody) { [self] request in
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
                    describePreview(proposal.label + " · Apply or Cancel")
                    projections.preparePreview(proposal.label + " · bounds preview")
                    return
                }
                if case .entityGroup(let plan) = proposal {
                    let context = try await previewPool.run { try EntityPreview.lightColumns(for: plan.after?.entities ?? plan.before.entities) }
                    let prepared = try await document.prepareEdit(edits, label: proposal.label, context: context)
                    let edit = prepared.edit
                    guard await document.matches(edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                    preparedCommand = edit
                    var geometry: PreviewGeometry?
                    if let materials {
                        geometry = try await previewPool.runCancellable { check in
                            try EntityPreview.group(
                                before: plan.before.entities, after: plan.after?.entities ?? [], materials: materials, columns: prepared.after, check: check)
                        }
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
                    let context = try await previewPool.run { try EntityPreview.lightColumns(for: [plan.after]) }
                    let preparation = try await document.prepareEdit(edits, label: proposal.label, context: context)
                    let edit = preparation.edit
                    guard await document.matches(edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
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
                    var bed: BlockState?
                    if LivingRootPose.asleep(plan.after), let position = LivingRootPose.sleepingPosition(plan.after.data) {
                        bed = try await document.column(position.column).flatMap { LivingRootPose.bed(at: position, in: $0) }
                    }
                    let prepared = try await previewPool.runCancellable { [bed] check in
                        try EntityPreview.build(
                            before: plan.before, after: plan.after, materials: materials, bed: bed, columns: preparation.after, check: check)
                    }
                    guard await document.matches(edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                    let render = try await show(prepared.geometry)
                    guard await document.matches(edit) else { return }
                    publishPreview(
                        PreviewPresentation(proposal: proposal, shape: prepared.shape, render: render, edit: edit, generation: generation),
                        detail: edit.summary + " · destination preview", request: request)
                    return
                }
                let grouped = try await previewPool.runCancellable { check -> ([EditPreview.Group], String?) in
                    guard materials != nil else { return ([], nil) }
                    do { return (try EditPreview.groups(edits, check: check), nil) } catch is CancellationError { throw CancellationError() } catch {
                        return ([], error.localizedDescription)
                    }
                }
                let groups = grouped.0
                if hasGenerationPreview, let reason = grouped.1 { throw WorldError.invalid(reason) }
                let surroundings = Set(
                    groups.flatMap { group in
                        BlockSelection(group.bounds.lower + SIMD3(repeating: -1), group.bounds.upper + SIMD3(repeating: 1)).columns
                    })
                let prepared = try await document.prepareEdit(edits, label: proposal.label, context: groups.isEmpty ? nil : surroundings)
                guard await document.matches(prepared.edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                preparedCommand = prepared.edit
                bindPlacementBody(prepared.edit, generation: generation)
                if preview != nil, !prepared.edit.hasChanges {
                    _ = try await show(nil)
                    let message = "No blocks would change. Cancel this preview to adjust the operation."
                    guard await document.matches(prepared.edit),
                        publishPreview(
                            PreviewPresentation(proposal: proposal, shape: nil, render: nil, pivot: pivot, edit: prepared.edit, generation: generation),
                            detail: message, request: request)
                    else { return }
                    projections.preparePreview(message)
                    return
                }
                guard let materials, !groups.isEmpty else {
                    guard
                        publishPreview(
                            PreviewPresentation(
                                proposal: proposal, shape: nil, render: nil, pivot: pivot, edit: prepared.edit, generation: generation, brushHover: brushHover),
                            detail: [prepared.edit.summary, grouped.1].compactMap { $0 }.joined(separator: " · "), request: request)
                    else { return }
                    projections.preparePreview(grouped.1 ?? "Preview textures are unavailable")
                    _ = try? await show(nil)
                    return
                }
                let geometry = try await previewPool.runCancellable { check in
                    var geometry = try EditPreview.geometry(
                        groups, before: prepared.before, after: prepared.after, materials: materials, showsRemovals: proposal.showsRemovals, check: check)
                    geometry.remeshColumns = prepared.edit.remeshColumns
                    if proposal.showsRemovals { return geometry }
                    return try geometry.destinationOnly(check: check)
                }
                let inspection = try await previewPool.runCancellable { check -> BlockClipboard? in
                    guard proposal.displayedEntity == nil, proposal.extent.volume <= SelectionModel.cellLimit,
                        proposal.extent.columns.allSatisfy({ prepared.after[$0] != nil })
                    else { return nil }
                    var value = try ClipboardCapture.read(proposal.extent, columns: prepared.after, check: check)
                    if case .edit(let edit, _, _) = proposal {
                        value = try value.filtered(in: edit.selection, shape: edit.shape, cells: edit.cells, thickness: edit.thickness, check: check)
                    }
                    return proposal.extent.volume == 1 ? value.withoutEntities : value
                }
                guard await document.matches(prepared.edit), previewWork.accepts(request), previewGeneration == generation, !retired else { return }
                let shape = if let entity = proposal.displayedEntity { try await entityShapes?.shape(entity) } else { nil as EntityShape? }
                guard previewWork.accepts(request), previewGeneration == generation else { return }
                do {
                    try await refreshPlacementBody(prepared, generation: generation)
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
                            brushHover: brushHover),
                        detail: prepared.edit.summary + (proposal.showsRemovals ? " · red marks removal" : " · destination preview"), request: request)
                else { return }
                if inspection == nil, proposal.displayedEntity == nil { projections.preparePreview("Preview model is unavailable for this selection") }
            } catch is CancellationError {
            } catch {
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
