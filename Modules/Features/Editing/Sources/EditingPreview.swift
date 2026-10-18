import Analysis
import PixelUI
import DataEditing
import DataUI
import Document
import Voxel
import Meshing
import WorldModel
import Foundation

extension EditingSession {
    package func updatePreviewGeometry() {
        guard !retired else { previewWork.cancel(); return }
        previewGeneration &+= 1
        let generation = previewGeneration
        updateRotationAxes()
        let proposal = preview ?? placement.hint,document = document,materials = exportMaterials,show = showPreview
        let pivot = blockTransform.pivot
        if proposal == nil { previewDetail = "" }
        else if presentedPreview == nil { previewDetail = "Preparing exact preview…" }
        if proposal == nil { presentedPreview = nil }
        else if materials == nil,let proposal { presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,pivot: pivot) }
        previewWork.start(coalescing: proposal?.brush == true) { [self] request in
            let ticket = request.generation
            guard let proposal else { _ = try? await show(nil,ticket); return }
            do {
                try Task.checkCancellation()
                if case .quarantineRemoval(let entry) = proposal {
                    let edit = try await document.prepareQuarantineRemoval(entry.record,expectedSource: entry.sourceDigest)
                    guard previewWork.accepts(request),previewGeneration == generation,await document.matches(edit) else { return }
                    _ = try await show(nil,ticket)
                    guard previewWork.accepts(request),previewGeneration == generation,await document.matches(edit) else { return }
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,edit: edit,generation: generation)
                    previewDetail = entry.record.removalDescription+" Apply or Cancel; Save writes the change."
                    return
                }
                guard let materials else { _ = try? await show(nil,ticket); return }
                let edits = try proposal.validatedEdits()
                if case .entity(let plan) = proposal {
                    let prepared = try await previewPool.runCancellable { check in try EntityPreview.build(before: plan.before,after: plan.after,materials: materials,check: check) }
                    guard previewWork.accepts(request),previewGeneration == generation else { return }
                    let render = try await show(prepared.geometry,ticket)
                    guard previewWork.accepts(request),previewGeneration == generation else { return }
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: prepared.shape,render: render)
                    previewDetail = "Entity preview · destination only"
                    return
                }
                let groups = try await previewPool.runCancellable { check in try EditPreview.groups(edits,check: check) }
                let surroundings = Set(groups.flatMap { group in
                    BlockSelection(group.bounds.lower+SIMD3(repeating: -1),group.bounds.upper+SIMD3(repeating: 1)).columns
                })
                let prepared = try await document.prepareEdit(edits,label: proposal.label,context: surroundings)
                let geometry = try await previewPool.runCancellable { check in
                    let geometry = try EditPreview.geometry(groups,before: prepared.before,after: prepared.after,materials: materials,check: check)
                    return proposal.showsRemovals ? geometry : geometry.destinationOnly
                }
                guard previewWork.accepts(request),previewGeneration == generation,await document.matches(prepared.edit) else { return }
                let shape = if let entity = proposal.displayedEntity { try await entityShapes?.shape(entity) } else { nil as EntityShape? }
                guard previewWork.accepts(request),previewGeneration == generation else { return }
                let render = try await show(geometry,ticket)
                guard previewWork.accepts(request),previewGeneration == generation,await document.matches(prepared.edit) else { return }
                presentedPreview = PreviewPresentation(proposal: proposal,shape: shape,render: render,pivot: pivot,edit: prepared.edit,generation: generation)
                previewDetail = "\(geometry.changedCells.formatted()) changed cells"+(proposal.showsRemovals ? " · red marks removal" : " · destination preview")
            } catch is CancellationError {
            } catch {
                if previewWork.accepts(request),previewGeneration == generation {
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,pivot: pivot)
                    previewDetail = error.localizedDescription
                }
            }
        }
    }
}
