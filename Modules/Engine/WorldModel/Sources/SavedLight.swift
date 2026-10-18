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
        guard let light else { return nil }
        let sy = floorDiv(y,16),index = (x & 15)+(z & 15)*16
        if let section = light[sy] { return section.sample(index+(y & 15)*256) }
        guard lightIssues?.isEmpty != false else { return nil }
        if let above = light.keys.filter({ $0 > sy }).min(),let section = light[above] { return section.sample(index) & 0xf0 }
        return light.values.contains(where: { $0.sky != nil }) ? 0xf0 : nil
    }
}
