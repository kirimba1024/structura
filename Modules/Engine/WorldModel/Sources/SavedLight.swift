import Minecraft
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

package enum SavedLightSampler: Sendable {
    case section(SavedLightSection)
    case inherited(SavedLightSection)
    case sky

    package func sample(_ index: Int) -> UInt8 {
        switch self {
        case .section(let section): section.sample(index)
        case .inherited(let section): section.sample(index & (ChunkLayout.layer-1)) & 0xf0
        case .sky: 0xf0
        }
    }
}

extension ChunkColumn {
    package func savedLight(x: Int, y: Int, z: Int) -> UInt8? {
        guard let light else { return nil }
        let sy = floorDiv(y,ChunkLayout.side),index = (x & ChunkLayout.localMask)+(z & ChunkLayout.localMask)*ChunkLayout.side
        if let section = light[sy] { return section.sample(index+(y & ChunkLayout.localMask)*ChunkLayout.layer) }
        guard lightIssues?.isEmpty != false else { return nil }
        return inheritedLight(light,in: sy)?.sample(index)
    }

    package func savedLight(in sy: Int) -> SavedLightSampler? {
        guard let light else { return nil }
        if let section = light[sy] { return .section(section) }
        guard lightIssues?.isEmpty != false else { return nil }
        return inheritedLight(light,in: sy)
    }

    private func inheritedLight(_ light: [Int:SavedLightSection],in sy: Int) -> SavedLightSampler? {
        var above: Int?
        for key in light.keys where key > sy {
            if let closest = above,closest <= key { continue }
            above = key
        }
        if let above,let section = light[above] { return .inherited(section) }
        return light.values.contains(where: { $0.sky != nil }) ? .sky : .section(SavedLightSection(sky: nil,block: nil))
    }
}
