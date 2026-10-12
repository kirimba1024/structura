import WorldModel
import Foundation

package struct PreparedDocumentEdit: Sendable {
    let document: UUID
    let revision: UInt64
    let command: DocumentCommand
    let sources: [ColumnAddress: Data]
    let placedEntityID: EntityIdentity?
}

package struct DocumentEditPreparation: Sendable {
    package let edit: PreparedDocumentEdit
    package let before: [ColumnAddress: ChunkColumn]
    package let after: [ColumnAddress: ChunkColumn]
}
