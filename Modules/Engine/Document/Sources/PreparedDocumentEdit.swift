import Foundation
import WorldModel

package struct PreparedDocumentEdit: Sendable {
    let document: UUID
    let revision: UInt64
    let command: DocumentCommand
    let sources: [ColumnAddress: Data]
    let capturedSources: [ColumnAddress: Data]
    let placedEntityID: EntityIdentity?
    package var identifier: UUID? { command.identifier }
    package var blockChangeCount: Int? { command.countsBlocks ? command.changedBlocks : nil }
    package var hasChanges: Bool { command.changedBlocks > 0 || command.quarantine != nil }
    package var summary: String { command.changedBlocks == 0 ? "No changes" : command.historyEntry(index: 0).summary }
    package var structureGrowth: BlockSelection? { command.extent?.after }
    package var remeshColumns: Set<ColumnAddress> {
        let columns = Set(command.pages.filter { $0.after.changedCells != nil }.map(\.address.column) + (command.lighting ?? []).map(\.column))
        return columns.union(columns.flatMap(\.neighbors))
    }
}

package struct DocumentEditPreparation: Sendable {
    package let edit: PreparedDocumentEdit
    package let before: [ColumnAddress: ChunkColumn]
    package let after: [ColumnAddress: ChunkColumn]
}
