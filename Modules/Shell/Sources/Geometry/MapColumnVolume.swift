import WorldModel
import Foundation

struct MapColumnVolume: Sendable {
    let address: ColumnAddress
    let dataVersion: Int
    let fingerprint: UInt32
    let pages: [Int: SectionPage]
    let blockEntities: [BlockEntity]
    let entities: [WorldEntity]
    let biomes: [Int: BiomePage]?
    let generationStatus: String?

    init(_ column: ChunkColumn) {
        address = column.address
        dataVersion = column.dataVersion
        fingerprint = column.fingerprint
        pages = column.sections
        blockEntities = column.blockEntities
        entities = column.entities
        biomes = column.biomes
        generationStatus = column.generationStatus
    }

    var byteCount: Int {
        128+pages.values.reduce(0) { $0+$1.byteCount } +
        blockEntities.reduce(0) { $0+$1.data.byteCount }+entities.reduce(0) { $0+$1.data.byteCount } +
        (biomes?.count ?? 0)*256
    }

    func column() -> ChunkColumn {
        ChunkColumn(address: address,dataVersion: dataVersion,
            sections: pages,
            sourceBytes: 0,fingerprint: fingerprint,entities: entities,blockEntities: blockEntities,biomes: biomes,generationStatus: generationStatus)
    }
}
