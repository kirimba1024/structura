import Analysis
import DataEditing
import Document
import Voxel
import Meshing
import WorldModel
import Foundation

extension EditingSession {
    package func updatePreviewGeometry() {
        guard !retired else { previewWork.cancel(); clearPlacementBody(); return }
        previewGeneration &+= 1
        let generation = previewGeneration
        let proposal = preview ?? placement.hint,document = document,materials = exportMaterials,show = showPreview
        if case .stamps = proposal,placement.drawingStructureStroke {
            clearPlacementBody(); previewWork.cancel()
            closeHistoryInspection()
            presentedPreview = proposal.map { PreviewPresentation(proposal: $0,shape: nil,render: nil,generation: generation) }
            previewFailure = nil; previewDetail = "Structure stroke bounds · Release to prepare exact preview"
            return
        }
        let reusedBody = updatePlacementBody(proposal,materials: materials,generation: generation)
        if placement.pendingCursor != nil,let proposal,proposal.isPlacement {
            previewWork.cancel(); previewFailure = nil
            previewDetail = placement.isProvisional ? "Approximate placement · Checking surface…" : "Checking placement surface…"
            if placementBody == nil { presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,generation: generation) }
            presentedPreview?.awaitingSurface = true
            return
        }
        if !reusedBody || rotationRevision != documentRevision { updateRotationAxes() }
        if proposal != nil { closeHistoryInspection() }
        let pivot = blockTransform.pivot
        previewFailure = nil
        previewDetail = proposal == nil ? "" : "Preparing exact preview…"
        if let proposal,proposal.displayedEntity == nil,!reusedBody { projections.preparePreview(matching: proposal.placement?.clipboard) }
        if proposal == nil { presentedPreview = nil }
        else if materials == nil,let proposal { presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,pivot: pivot) }
        previewWork.start(coalescing: proposal?.brush == true || reusedBody) { [self] request in
            guard let proposal else { _ = try? await show(nil); return }
            do {
                try Task.checkCancellation()
                if placementBody != nil {
                    try await placementBodyWork.waitCancellable()
                    guard previewWork.accepts(request),previewGeneration == generation else { return }
                }
                if case .quarantineRemoval(let entry) = proposal {
                    let edit = try await document.prepareQuarantineRemoval(entry.record,expectedSource: entry.sourceDigest)
                    guard previewWork.accepts(request),previewGeneration == generation,await document.matches(edit) else { return }
                    _ = try await show(nil)
                    guard previewWork.accepts(request),previewGeneration == generation,await document.matches(edit) else { return }
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,edit: edit,generation: generation)
                    previewDetail = entry.record.removalDescription+" Apply or Cancel; Save writes the change."
                    projections.preparePreview(entry.record.removalDescription)
                    return
                }
                let edits = try proposal.validatedEdits()
                guard !edits.isEmpty else {
                    previewDetail = proposal.label+" · Apply or Cancel"
                    projections.preparePreview(proposal.label+" · bounds preview")
                    return
                }
                if case .entity(let plan) = proposal {
                    let edit = try await document.prepareEdit(edits,label: proposal.label).edit
                    guard previewWork.accepts(request),previewGeneration == generation,await document.matches(edit) else { return }
                    guard let materials else {
                        presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,edit: edit,generation: generation)
                        previewDetail = edit.summary+" · destination preview"
                        _ = try? await show(nil)
                        return
                    }
                    var bed: BlockState?
                    if LivingRootPose.asleep(plan.after),let position = LivingRootPose.sleepingPosition(plan.after.data) { bed = try await document.column(position.column).flatMap { LivingRootPose.bed(at: position,in: $0) } }
                    let prepared = try await previewPool.runCancellable { [bed] check in try EntityPreview.build(before: plan.before,after: plan.after,materials: materials,bed: bed,check: check) }
                    guard previewWork.accepts(request),previewGeneration == generation,await document.matches(edit) else { return }
                    let render = try await show(prepared.geometry)
                    guard previewWork.accepts(request),previewGeneration == generation,await document.matches(edit) else { return }
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: prepared.shape,render: render,edit: edit,generation: generation)
                    previewDetail = edit.summary+" · destination preview"
                    return
                }
                let grouped = try await previewPool.runCancellable { check -> ([EditPreview.Group],String?) in
                    guard materials != nil else { return ([],nil) }
                    do { return (try EditPreview.groups(edits,check: check),nil) }
                    catch is CancellationError { throw CancellationError() }
                    catch { return ([],error.localizedDescription) }
                }
                let groups = grouped.0
                let surroundings = Set(groups.flatMap { group in
                    BlockSelection(group.bounds.lower+SIMD3(repeating: -1),group.bounds.upper+SIMD3(repeating: 1)).columns
                })
                let prepared = try await document.prepareEdit(edits,label: proposal.label,context: groups.isEmpty ? nil : surroundings)
                guard previewWork.accepts(request),previewGeneration == generation,await document.matches(prepared.edit) else { return }
                if preview != nil,!prepared.edit.hasChanges {
                    _ = try await show(nil)
                    guard previewWork.accepts(request),previewGeneration == generation,await document.matches(prepared.edit) else { return }
                    let message = "No blocks would change. Cancel this preview to adjust the operation."
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,pivot: pivot,edit: prepared.edit,generation: generation)
                    previewFailure = message;previewDetail = message
                    projections.preparePreview(message)
                    return
                }
                guard let materials,!groups.isEmpty else {
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,pivot: pivot,edit: prepared.edit,generation: generation)
                    previewDetail = [prepared.edit.summary,grouped.1].compactMap { $0 }.joined(separator: " · ")
                    projections.preparePreview(grouped.1 ?? "Preview textures are unavailable")
                    _ = try? await show(nil)
                    return
                }
                let geometry = try await previewPool.runCancellable { check in
                    var geometry = try EditPreview.geometry(groups,before: prepared.before,after: prepared.after,materials: materials,check: check)
                    geometry.invalidatedLight = prepared.edit.invalidatedLightColumns
                    return proposal.showsRemovals ? geometry : geometry.destinationOnly
                }
                let inspection = try await previewPool.runCancellable { check -> BlockClipboard? in
                    guard proposal.displayedEntity == nil,proposal.extent.volume <= SelectionModel.cellLimit,
                          proposal.extent.columns.allSatisfy({ prepared.after[$0] != nil }) else { return nil }
                    var value = try ClipboardCapture.read(proposal.extent,columns: prepared.after,check: check)
                    if case .edit(let edit,_,_) = proposal {
                        value = try value.filtered(in: edit.selection,shape: edit.shape,cells: edit.cells,thickness: edit.thickness,check: check)
                    }
                    return proposal.extent.volume == 1 ? value.withoutEntities : value
                }
                guard previewWork.accepts(request),previewGeneration == generation,await document.matches(prepared.edit) else { return }
                let shape = if let entity = proposal.displayedEntity { try await entityShapes?.shape(entity) } else { nil as EntityShape? }
                guard previewWork.accepts(request),previewGeneration == generation else { return }
                let render = try await show(geometry)
                guard previewWork.accepts(request),previewGeneration == generation,await document.matches(prepared.edit) else { return }
                presentedPreview = PreviewPresentation(proposal: proposal,shape: shape,render: render,pivot: pivot,edit: prepared.edit,generation: generation,inspection: inspection)
                if inspection == nil,proposal.displayedEntity == nil { projections.preparePreview("Preview model is unavailable for this selection") }
                previewDetail = prepared.edit.summary+(proposal.showsRemovals ? " · red marks removal" : " · destination preview")
            } catch is CancellationError {
            } catch {
                if previewWork.accepts(request),previewGeneration == generation {
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: presentedPreview?.isPlacementBody == true ? presentedPreview?.render : nil,pivot: pivot,
                        generation: generation,isPlacementBody: presentedPreview?.isPlacementBody == true)
                    previewFailure = error.localizedDescription
                    previewDetail = error.localizedDescription
                    projections.preparePreview(error.localizedDescription)
                }
            }
        }
    }
}
