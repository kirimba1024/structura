import Foundation

package struct SavedLightSection: Equatable, Codable, Sendable {
    package let sky: Data?
    package let block: Data?

    package init(sky: Data?, block: Data?) {
        self.sky = sky
        self.block = block
    }

    package var byteCount: Int { (sky?.count ?? 0) + (block?.count ?? 0) + 64 }

    package func sample(_ index: Int) -> UInt8 {
        let shift = (index & 1) * 4
        let sky = self.sky.map { ($0[index >> 1] >> shift) & 15 } ?? 0
        let block = self.block.map { ($0[index >> 1] >> shift) & 15 } ?? 0
        return sky << 4 | block
    }
}

extension ChunkColumn {
    package func savedLight(x: Int, y: Int, z: Int) -> UInt8? {
        guard let section = light?[floorDiv(y, 16)] else { return nil }
        return section.sample((x & 15) + (z & 15) * 16 + (y & 15) * 256)
    }
}
