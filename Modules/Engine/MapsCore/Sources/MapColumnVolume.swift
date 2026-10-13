import WorldModel
import Foundation

package struct MapColumnVolume: Sendable {
    package let address: ColumnAddress
    package let dataVersion: Int
    package let fingerprint: UInt32
    package let pages: [Int: SectionPage]
    package let blockEntities: [BlockEntity]
    package let entities: [WorldEntity]
    package let biomes: [Int: BiomePage]?
    package let generationStatus: String?
    package let quarantined: [QuarantinedRecord]?

    package init(_ column: ChunkColumn) {
        address = column.address
        dataVersion = column.dataVersion
        fingerprint = column.fingerprint
        pages = column.sections
        blockEntities = column.blockEntities
        entities = column.entities
        biomes = column.biomes
        generationStatus = column.generationStatus
        quarantined = column.quarantined
    }

    package var byteCount: Int {
        128+pages.values.reduce(0) { $0+$1.byteCount } +
        blockEntities.reduce(0) { $0+$1.data.byteCount }+entities.reduce(0) { $0+$1.data.byteCount } +
        (biomes?.count ?? 0)*256+(quarantined?.reduce(0) { $0+$1.byteCount } ?? 0)
    }

    package func column() -> ChunkColumn {
        ChunkColumn(address: address,dataVersion: dataVersion,
            sections: pages,
            sourceBytes: 0,fingerprint: fingerprint,entities: entities,blockEntities: blockEntities,biomes: biomes,generationStatus: generationStatus,quarantined: quarantined)
    }
}
