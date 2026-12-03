import Foundation
import Minecraft

package struct SavedLightSection: Equatable, Codable, Sendable {
    package let sky: Data?
    package let block: Data?

    package init(sky: Data?, block: Data?) {
        self.sky = sky
        self.block = block
    }

    package var byteCount: Int { (sky?.count ?? 0) + (block?.count ?? 0) + 64 }

    package func sample(_ index: Int) -> UInt8 {
        let nibbleShift = (index & 1) * 4
        let skyLevel = self.sky.map { ($0[index >> 1] >> nibbleShift) & 15 } ?? 0
        let blockLevel = self.block.map { ($0[index >> 1] >> nibbleShift) & 15 } ?? 0
        return skyLevel << 4 | blockLevel
    }
}

package enum SavedLightSampler: Equatable, Sendable {
    case section(SavedLightSection)
    case inherited(SavedLightSection)
    case sky

    package func sample(_ index: Int) -> UInt8 {
        switch self {
        case .section(let section): section.sample(index)
        case .inherited(let section): section.sample(index & (ChunkLayout.layer - 1)) & 0xf0
        case .sky: 0xf0
        }
    }
}

extension ChunkColumn {
    package func savedLight(x: Int, y: Int, z: Int) -> UInt8? {
        guard let light else { return nil }
        let sectionY = floorDiv(y, ChunkLayout.side)
        let columnIndex = (x & ChunkLayout.localMask) + (z & ChunkLayout.localMask) * ChunkLayout.side
        if let section = light[sectionY] { return section.sample(columnIndex + (y & ChunkLayout.localMask) * ChunkLayout.layer) }
        guard lightIssues?.isEmpty != false else { return nil }
        return inheritedLight(light, in: sectionY)?.sample(columnIndex)
    }

    package func savedLight(in sectionY: Int) -> SavedLightSampler? {
        guard let light else { return nil }
        if let section = light[sectionY] { return .section(section) }
        guard lightIssues?.isEmpty != false else { return nil }
        return inheritedLight(light, in: sectionY)
    }

    private func inheritedLight(_ lightSections: [Int: SavedLightSection], in sectionY: Int) -> SavedLightSampler? {
        var nearestAboveY: Int?
        for candidateY in lightSections.keys where candidateY > sectionY {
            if let closestY = nearestAboveY, closestY <= candidateY { continue }
            nearestAboveY = candidateY
        }
        if let nearestAboveY, let section = lightSections[nearestAboveY] { return .inherited(section) }
        return lightSections.values.contains(where: { $0.sky != nil }) ? .sky : .section(SavedLightSection(sky: nil, block: nil))
    }
}
