import WorldModel
import Foundation

package struct PreparedDocumentEdit: Sendable {
    let document: UUID
    let revision: UInt64
    let command: DocumentCommand
    let sources: [ColumnAddress: Data]
    let placedEntityID: EntityIdentity?
    package var identifier: UUID? { command.identifier }
    package var hasChanges: Bool { command.changedBlocks > 0 || command.quarantine != nil }
    package var summary: String { command.changedBlocks == 0 ? "No changes" : command.historyEntry(index: 0).summary }
}

package struct DocumentEditPreparation: Sendable {
    package let edit: PreparedDocumentEdit
    package let before: [ColumnAddress: ChunkColumn]
    package let after: [ColumnAddress: ChunkColumn]
}
