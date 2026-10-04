import Foundation

extension EditingSession {
    func updatePreviewGeometry() {
        previewTask?.cancel(); previewTicket += 1
        let ticket = previewTicket,proposal = preview,document = document,materials = exportMaterials,show = showPreview
        previewDetail = proposal == nil ? "" : "Preparing exact preview…"
        previewTask = Task {
            guard let proposal,let materials else { await show(nil,ticket); return }
            do {
                try Task.checkCancellation()
                if let growth = proposal.recovered?.growth,proposal.edits.isEmpty {
                    previewDetail = "\(growth.created.count) new chunks\(growth.extent == nil ? "" : " · expanded structure bounds") · bounds preview"
                    return
                }
                var edits = proposal.edits
                if proposal.placementOrigins != nil {
                    var ghost = proposal
                    ghost.placementOrigins = nil; ghost.moveSource = nil; ghost.repeatCount = 1
                    edits.append(contentsOf: ghost.edits)
                }
                let groups = try PreviewGeometry.groups(edits)
                let revision = await document.status().revision
                var columns: [ColumnAddress: ChunkColumn] = [:]
                for address in Set(groups.flatMap { $0.bounds.columns }) {
                    try Task.checkCancellation()
                    let current = try await document.column(address)
                    let vacant = proposal.recovered?.growth?.created[address].map { DocumentSource.vacant(address,version: $0).column }
                    guard let column = current ?? vacant else { throw WorldError.invalid("Detailed preview needs all source columns") }
                    columns[address] = column
                }
                let captured = columns
                let geometry = try await previewPool.run { try PreviewGeometry.combined(groups,columns: captured,materials: materials) }
                let currentRevision = await document.status().revision
                guard ticket == previewTicket,!Task.isCancelled,currentRevision == revision else { return }
                await show(geometry,ticket)
                guard ticket == previewTicket,!Task.isCancelled else { return }
                previewDetail = "\(geometry.changedCells.formatted()) changed cells · red marks removal"
            } catch is CancellationError {
            } catch { if ticket == previewTicket { await show(nil,ticket); previewDetail = error.localizedDescription } }
        }
    }
}
