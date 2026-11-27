import Foundation
import Minecraft

package struct ColumnAddress: Hashable, Codable, Sendable, Comparable {
    package let x: Int
    package let z: Int

    package static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.x == rhs.x ? lhs.z < rhs.z : lhs.x < rhs.x
    }

    package func offset(_ x: Int, _ z: Int) -> Self { Self(x: self.x + x, z: self.z + z) }
    package var neighbors: [Self] { [offset(-1, 0), offset(1, 0), offset(0, -1), offset(0, 1), offset(-1, -1), offset(-1, 1), offset(1, -1), offset(1, 1)] }
    package init(x: Int, z: Int) {
        self.x = x
        self.z = z
    }
}

package func floorDiv(_ value: Int, _ divisor: Int) -> Int {
    let quotient = value / divisor
    return value % divisor < 0 ? quotient - 1 : quotient
}

package struct BlockState: Hashable, Codable, Sendable {
    package let name: String
    package let properties: [String: String]
    package static let air = BlockState(name: "minecraft:air", properties: [:])
    package static let omitted = BlockState(name: "structura:omitted", properties: [:])
    package var isOmitted: Bool { self == Self.omitted }
    package var isAir: Bool { ["minecraft:air", "minecraft:cave_air", "minecraft:void_air"].contains(name) }
    package init(name: String, properties: [String: String]) {
        self.name = name
        self.properties = properties
    }
}

package struct SectionPage: Equatable, Codable, Sendable {
    package let y: Int
    package let palette: [BlockState]
    package let indices: SectionIndices

    package init(y: Int, palette: [BlockState], indices: [UInt16]) {
        self.init(y: y, palette: palette, indices: SectionIndices(indices))
    }

    package init(y: Int, palette: [BlockState], indices: SectionIndices) {
        self.y = y
        self.palette = palette
        self.indices = indices
    }

    package var byteCount: Int { indices.byteCount + palette.count * 128 + 64 }

    package func state(_ x: Int, _ y: Int, _ z: Int) -> BlockState {
        palette[Int(indices[x + z * ChunkLayout.side + y * ChunkLayout.layer])]
    }
}

extension ChunkColumn {
    package func surface(x: Int, z: Int) -> Int? {
        for sy in sections.keys.sorted(by: >) {
            let page = sections[sy]!
            for y in stride(from: ChunkLayout.localMask, through: 0, by: -1) {
                let state = page.state(x & ChunkLayout.localMask, y, z & ChunkLayout.localMask)
                if !state.isAir && !state.isOmitted { return sy * ChunkLayout.side + y }
            }
        }
        return nil
    }
}

package struct ChunkColumn: Codable, Equatable, Sendable {
    package let address: ColumnAddress
    package let dataVersion: Int
    package let sections: [Int: SectionPage]
    package let sourceBytes: Int
    package let fingerprint: UInt32
    package var entities: [WorldEntity] = []
    package var entityVersion: EntityVersion? = nil
    package var entityDataVersion: Int? {
        if let entityVersion { return entityVersion.value }
        return dataVersion
    }
    package var blockEntities: [BlockEntity] = []
    package var biomes: [Int: BiomePage]? = nil
    package var generationStatus: String? = nil
    package var quarantined: [QuarantinedRecord]? = nil
    package var light: [Int: SavedLightSection]? = nil
    package var lightIssues: [String]? = nil
    package var localLightIssues: [String]? = nil
    package var motionBlocking: [Int]? = nil
    package var motionBlockingIssue: String? = nil
    package var minimumY: Int? = nil
    package var isFullyGenerated: Bool { JavaChunkStatus.isComplete(generationStatus, dataVersion: dataVersion) }
    package var byteCount: Int {
        let terrain = sections.values.reduce(sourceBytes) { $0 + $1.byteCount }
        let records = entities.reduce(0) { $0 + $1.data.byteCount } + blockEntities.reduce(0) { $0 + $1.data.byteCount }
        let savedLight = (light?.values.reduce(0) { $0 + $1.byteCount } ?? 0) + (lightIssues?.reduce(0) { $0 + $1.utf8.count + 32 } ?? 0)
        return terrain + records + savedLight + (localLightIssues?.reduce(0) { $0 + $1.utf8.count + 32 } ?? 0) + (biomes?.count ?? 0) * 256
            + (motionBlocking?.count ?? 0) * 8
            + (motionBlockingIssue.map { $0.utf8.count + 32 } ?? 0)
            + (quarantined?.reduce(0) { $0 + $1.byteCount } ?? 0)
    }
    package init(
        address: ColumnAddress, dataVersion: Int, sections: [Int: SectionPage], sourceBytes: Int, fingerprint: UInt32, entities: [WorldEntity] = [],
        blockEntities: [BlockEntity] = [], biomes: [Int: BiomePage]? = nil, generationStatus: String? = nil, quarantined: [QuarantinedRecord]? = nil,
        light: [Int: SavedLightSection]? = nil, lightIssues: [String]? = nil, motionBlocking: [Int]? = nil, localLightIssues: [String]? = nil,
        motionBlockingIssue: String? = nil, entityVersion: EntityVersion? = nil, minimumY: Int? = nil
    ) {
        self.address = address
        self.dataVersion = dataVersion
        self.sections = sections
        self.sourceBytes = sourceBytes
        self.fingerprint = fingerprint
        self.entities = entities
        self.entityVersion = entityVersion
        self.blockEntities = blockEntities
        self.biomes = biomes
        self.generationStatus = generationStatus
        self.quarantined = quarantined
        self.light = light
        self.lightIssues = lightIssues
        self.localLightIssues = localLightIssues
        self.motionBlocking = motionBlocking
        self.motionBlockingIssue = motionBlockingIssue
        self.minimumY = minimumY
    }
}

package struct WorldLocation: Sendable {
    package let position: SIMD3<Double>
    package let yaw: Double
    package let pitch: Double
    package let name: String
    package init(position: SIMD3<Double>, yaw: Double, pitch: Double, name: String) {
        self.position = position
        self.yaw = yaw
        self.pitch = pitch
        self.name = name
    }
}

package enum WorldError: Error, LocalizedError, Sendable {
    case invalid(String)
    case invalidNBTRoot
    case unsupportedStructureFormat
    case truncatedBinaryData(offset: Int)
    case trailingNBTBytes
    case notGenerated
    package var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        case .invalidNBTRoot: "NBT root must be a compound"
        case .unsupportedStructureFormat: "Unsupported structure format"
        case .truncatedBinaryData(let offset): "Truncated binary data at byte \(offset)"
        case .trailingNBTBytes: "Trailing NBT bytes"
        case .notGenerated: "Chunk is not fully generated"
        }
    }
}
