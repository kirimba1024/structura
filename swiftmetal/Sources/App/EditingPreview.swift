import Foundation

extension EditingSession {
    func updatePreviewGeometry() {
        guard !retired else { previewWork.cancel(); return }
        let proposal = preview ?? placement.hint,document = document,materials = exportMaterials,show = showPreview
        let pivot = blockTransform.pivot
        previewDetail = proposal == nil ? "" : "Preparing exact preview…"
        if proposal == nil { presentedPreview = nil }
        else if materials == nil,let proposal { presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,pivot: pivot) }
        previewWork.start { [self] request in
            let ticket = request.generation
            guard let proposal,let materials else { _ = try? await show(nil,ticket); return }
            do {
                try Task.checkCancellation()
                let edits = try proposal.validatedEdits()
                if case .entity(let plan) = proposal {
                    let prepared = try await previewPool.runCancellable { check in try EntityPreview.build(before: plan.before,after: plan.after,materials: materials,check: check) }
                    guard previewWork.accepts(request) else { return }
                    let render = try await show(prepared.geometry,ticket)
                    guard previewWork.accepts(request) else { return }
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: prepared.shape,render: render)
                    previewDetail = "Entity preview · destination only"
                    return
                }
                if let growth = proposal.recoveryGrowth,edits.isEmpty {
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,pivot: pivot)
                    previewDetail = "\(growth.created.count) new chunks\(growth.extent == nil ? "" : " · expanded structure bounds") · bounds preview"
                    return
                }
                let groups = try await previewPool.runCancellable { check in try EditPreview.groups(edits,check: check) }
                let revision = await document.status().revision
                var columns: [ColumnAddress: ChunkColumn] = [:]
                let required = Set(groups.flatMap { $0.bounds.columns })
                let surroundings = Set(groups.flatMap { group in
                    BlockSelection(group.bounds.lower+SIMD3(repeating: -1),group.bounds.upper+SIMD3(repeating: 1)).columns
                })
                for address in surroundings {
                    try Task.checkCancellation()
                    let current = try await document.column(address)
                    let vacant = proposal.recoveryGrowth?.created[address].map { DocumentSource.vacant(address,version: $0).column }
                    guard let column = current ?? vacant else {
                        if required.contains(address) { throw WorldError.invalid("Detailed preview needs all source columns") }
                        continue
                    }
                    columns[address] = column
                }
                let captured = columns
                let geometry = try await previewPool.runCancellable { check in
                    let geometry = try EditPreview.combined(groups,columns: captured,materials: materials,check: check)
                    return proposal.showsRemovals ? geometry : geometry.destinationOnly
                }
                let currentRevision = await document.status().revision
                guard previewWork.accepts(request),currentRevision == revision else { return }
                let shape = if let entity = proposal.displayedEntity { try await entityShapes?.shape(entity) } else { nil as EntityShape? }
                guard previewWork.accepts(request) else { return }
                let render = try await show(geometry,ticket)
                guard previewWork.accepts(request) else { return }
                presentedPreview = PreviewPresentation(proposal: proposal,shape: shape,render: render,pivot: pivot)
                previewDetail = "\(geometry.changedCells.formatted()) changed cells"+(proposal.showsRemovals ? " · red marks removal" : " · destination preview")
            } catch is CancellationError {
            } catch {
                if previewWork.accepts(request) {
                    presentedPreview = PreviewPresentation(proposal: proposal,shape: nil,render: nil,pivot: pivot)
                    previewDetail = error.localizedDescription
                }
            }
        }
    }
}
