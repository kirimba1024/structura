import Foundation
import MapsCore
import WorldFiles
import WorldModel

package struct WorldStoreEntry: Sendable {
    package let source: ChunkSource?
    package let entities: ChunkSource?
    package let entitiesLoaded: Bool
    package var terrain: ChunkColumn?
    package var entityValues: [WorldEntity]?
    package var entityQuarantined: [QuarantinedRecord]?
    package var entityVersion: EntityVersion?
    package var touched: UInt64

    package init(source: ChunkSource?, entities: ChunkSource?, entitiesLoaded: Bool, touched: UInt64, reusing previous: Self? = nil) {
        self.source = source
        self.entities = entities
        self.entitiesLoaded = entitiesLoaded
        self.touched = touched
        if let source, previous?.source?.digest == source.digest {
            terrain = previous?.terrain
        }
        if let entities, previous?.entities?.digest == entities.digest {
            entityValues = previous?.entityValues
            entityQuarantined = previous?.entityQuarantined
            entityVersion = previous?.entityVersion
        }
    }

    package var bytes: Int {
        RecencyOrder<ColumnAddress>.entryBytes + 128 + (source?.payload.count ?? 0) + (entities?.payload.count ?? 0)
            + (terrain.map { $0.byteCount - $0.sourceBytes } ?? 0) + (entityValues?.reduce(0) { $0 + $1.data.byteCount } ?? 0)
            + (entityQuarantined?.reduce(0) { $0 + $1.byteCount } ?? 0)
    }

    package var column: ChunkColumn? { column(using: entities) }

    package func column(using entities: ChunkSource?) -> ChunkColumn? {
        guard var column = terrain else { return nil }
        if let entities {
            guard self.entities?.digest == entities.digest, let entityValues else { return nil }
            column = EntityChunkRecords(values: entityValues, quarantined: entityQuarantined, version: entityVersion ?? .unknown).applying(to: column)
        }
        return column
    }
}
