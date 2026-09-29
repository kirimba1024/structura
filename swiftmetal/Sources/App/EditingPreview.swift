import Foundation

extension EditingSession {
    func updatePreviewGeometry() {
        previewTask?.cancel(); previewTicket += 1
        let ticket = previewTicket,proposal = preview,document = document,materials = exportMaterials,show = showPreview
        previewDetail = proposal == nil ? "" : "Preparing exact preview…"
        previewTask = Task {
            await show(nil,ticket)
            guard let proposal,let materials else { return }
            do {
                try await Task.sleep(for: .milliseconds(120))
                let edits = proposal.edits,bounds = try PreviewGeometry.bounds(edits)
                let revision = await document.status().revision
                var columns: [ColumnAddress: ChunkColumn] = [:]
                for address in bounds.columns {
                    try Task.checkCancellation()
                    guard let column = try await document.column(address) else { throw WorldError.invalid("Detailed preview needs all source columns") }
                    columns[address] = column
                }
                let captured = columns
                let geometry = try await previewPool.run { try PreviewGeometry.build(edits,columns: captured,materials: materials) }
                guard ticket == previewTicket,!Task.isCancelled,await document.status().revision == revision else { return }
                await show(geometry,ticket)
                previewDetail = "\(geometry.changedCells.formatted()) changed cells · red marks removal"
            } catch is CancellationError {
            } catch { if ticket == previewTicket { previewDetail = error.localizedDescription } }
        }
    }
}
