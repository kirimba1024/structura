import Foundation
import WorldModel

package enum MeshColumnsFixture {
    package static func columns(
        _ states: [BlockPosition: BlockState], around point: BlockPosition,
        sample: ((BlockPosition) -> UInt8)? = nil
    ) -> [ColumnAddress: ChunkColumn] {
        let addresses = Set([point.column] + point.column.neighbors).union(states.keys.map(\.column))
        let low = min(point.section, states.keys.map(\.section).min() ?? point.section) - 1
        let high = max(point.section, states.keys.map(\.section).max() ?? point.section) + 1
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in addresses {
            var light: [Int: SavedLightSection]?
            if let sample {
                var pages: [Int: SavedLightSection] = [:]
                for y in low...high {
                    var sky = Data(repeating: 0, count: 2048)
                    var block = sky
                    for index in 0..<4096 {
                        let point = BlockPosition(x: address.x * 16 + (index & 15), y: y * 16 + (index >> 8), z: address.z * 16 + ((index >> 4) & 15))
                        let value = sample(point)
                        let shift = (index & 1) * 4
                        sky[index >> 1] |= (value >> 4) << shift
                        block[index >> 1] |= (value & 15) << shift
                    }
                    pages[y] = SavedLightSection(sky: sky, block: block)
                }
                light = pages
            }
            columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, light: light)
        }
        return replacingBlocks(states, in: columns)
    }

    package static func replacingBlocks(_ states: [BlockPosition: BlockState], in columns: [ColumnAddress: ChunkColumn]) -> [ColumnAddress: ChunkColumn] {
        columns.mapValues { source in
            let entries = states.filter { $0.key.column == source.address && !$0.value.isAir }
            var sections: [Int: SectionPage] = [:]
            for (y, cells) in Dictionary(grouping: entries, by: { $0.key.section }) {
                var palette = [BlockState.air]
                var ids: [BlockState: UInt16] = [.air: 0]
                var indices = [UInt16](repeating: 0, count: 4096)
                for (point, state) in cells.sorted(by: { ($0.key.x, $0.key.y, $0.key.z) < ($1.key.x, $1.key.y, $1.key.z) }) {
                    let id: UInt16
                    if let ready = ids[state] {
                        id = ready
                    } else {
                        id = UInt16(palette.count)
                        ids[state] = id
                        palette.append(state)
                    }
                    indices[point.index] = id
                }
                sections[y] = SectionPage(y: y, palette: palette, indices: indices)
            }
            return ChunkColumn(
                address: source.address, dataVersion: source.dataVersion, sections: sections, sourceBytes: source.sourceBytes, fingerprint: source.fingerprint,
                entities: source.entities, blockEntities: source.blockEntities, biomes: source.biomes, generationStatus: source.generationStatus,
                quarantined: source.quarantined, light: source.light, lightIssues: source.lightIssues, motionBlocking: source.motionBlocking)
        }
    }
}
