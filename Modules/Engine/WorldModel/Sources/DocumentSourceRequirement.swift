import Foundation

package struct DocumentSourceRequirement: Sendable {
    package let document: UUID
    package let selection: BlockSelection
    package let dependencies: DocumentDependencies
    package let sources: [ColumnAddress: Data]

    package init(document: UUID, selection: BlockSelection, dependencies: DocumentDependencies, sources: [ColumnAddress: Data]) {
        self.document = document
        self.selection = selection
        self.dependencies = dependencies
        self.sources = sources
    }
}
