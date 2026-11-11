import Concurrency
import Document
import Foundation
import WorldFiles
import WorldModel

package struct DocumentContent: Sendable {
    package let document: WorldDocument
    package let store: WorldStore

    package init(world: URL, structure: StructureSource? = nil, context: (any DocumentContext)? = nil, persistence: (any DocumentBacking)? = nil) {
        let store = WorldStore(world: world, structure: structure)
        self.store = store
        document = WorldDocument(
            world: world, bounds: structure?.bounds, context: context, persistence: persistence,
            sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
    }

    package static func open(
        _ input: URL, region: String? = nil, paletteIndex: Int = 0, structure: StructureSource? = nil,
        using pool: WorkPool
    ) async throws -> (source: DocumentOpening, content: DocumentContent) {
        let source = try await pool.runCancellable { check in
            try check()
            let source = try DocumentOpening(input, region: region, paletteIndex: paletteIndex, structure: structure)
            try check()
            return source
        }
        try Task.checkCancellation()
        let persistence = source.structure.map(DocumentPersistence.structure) ?? .world(source.world)
        return (source, DocumentContent(world: source.world, structure: source.structure, persistence: persistence))
    }
}
