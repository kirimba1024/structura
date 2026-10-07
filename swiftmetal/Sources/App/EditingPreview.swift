import Foundation

extension EditingSession {
    func updatePreviewGeometry() {
        let proposal = preview,document = document,materials = exportMaterials,show = showPreview
        previewDetail = proposal == nil ? "" : "Preparing exact preview…"
        previewWork.start { [self] request in
            let ticket = request.generation
            guard let proposal,let materials else { await show(nil,ticket); return }
            do {
                try Task.checkCancellation()
                let edits = try proposal.validatedEdits()
                if let growth = proposal.recoveryGrowth,edits.isEmpty {
                    previewDetail = "\(growth.created.count) new chunks\(growth.extent == nil ? "" : " · expanded structure bounds") · bounds preview"
                    return
                }
                let groups = try await previewPool.runCancellable { check in try EditPreview.groups(edits,check: check) }
                let revision = await document.status().revision
                var columns: [ColumnAddress: ChunkColumn] = [:]
                for address in Set(groups.flatMap { $0.bounds.columns }) {
                    try Task.checkCancellation()
                    let current = try await document.column(address)
                    let vacant = proposal.recoveryGrowth?.created[address].map { DocumentSource.vacant(address,version: $0).column }
                    guard let column = current ?? vacant else { throw WorldError.invalid("Detailed preview needs all source columns") }
                    columns[address] = column
                }
                let captured = columns
                let geometry = try await previewPool.runCancellable { check in try EditPreview.combined(groups,columns: captured,materials: materials,check: check) }
                let currentRevision = await document.status().revision
                guard previewWork.accepts(request),currentRevision == revision else { return }
                await show(geometry,ticket)
                guard previewWork.accepts(request) else { return }
                previewDetail = "\(geometry.changedCells.formatted()) changed cells · red marks removal"
            } catch is CancellationError {
            } catch { if previewWork.accepts(request) { await show(nil,ticket); previewDetail = error.localizedDescription } }
        }
    }
}
