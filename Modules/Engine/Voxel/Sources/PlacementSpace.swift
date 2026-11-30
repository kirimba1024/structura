import Formats
import Foundation
import WorldModel

package enum PlacementSpace: String, CaseIterable, Sendable {
    case envelope = "Envelope"
    case aura = "Aura"
    case cavern = "Cavern"

    package func prepare(_ source: BlockClipboard, using cached: StructureEnvelope? = nil, check: @Sendable () throws -> Void = {}) throws -> TrimmedClipboard {
        try check()
        try source.validate(check: check)
        guard let volumes = try cached ?? StructureEnvelope.compute(source, check: check) else {
            throw WorldError.invalid("Protected space needs a structure with occupied blocks")
        }
        var palette = source.palette
        let air: UInt32
        if let index = palette.firstIndex(of: .air) {
            air = UInt32(index)
        } else {
            air = UInt32(palette.count)
            palette.append(.air)
        }
        func state(at point: SIMD3<Int>) -> UInt32 {
            let index = point.x + point.z * volumes.size.x + point.y * volumes.size.x * volumes.size.z
            let local = point &- volumes.offset
            if let input = BlockVolumeIndex.index(BlockPosition(x: local.x, y: local.y, z: local.z), size: source.size) {
                let state = source.indices[input]
                if state == BlockClipboard.omitted { return state }
                if !source.palette[Int(state)].isAir { return state }
            }
            let protected =
                switch self {
                case .envelope: volumes.envelope[index]
                case .aura: volumes.envelope[index] || volumes.aura[index]
                case .cavern: volumes.envelope[index] || volumes.aura[index] || volumes.cavern[index]
                }
            return protected ? air : BlockClipboard.omitted
        }
        var lower = volumes.size
        var upper = SIMD3<Int>(repeating: -1)
        func include(_ point: SIMD3<Int>) throws {
            guard (0..<volumes.size.x).contains(point.x), (0..<volumes.size.y).contains(point.y), (0..<volumes.size.z).contains(point.z) else {
                throw WorldError.invalid("An object lies outside the protected structure bounds")
            }
            for axis in 0..<3 {
                lower[axis] = min(lower[axis], point[axis])
                upper[axis] = max(upper[axis], point[axis])
            }
        }
        for index in volumes.envelope.indices {
            if index & 4095 == 0 { try check() }
            let point = SIMD3(index % volumes.size.x, index / (volumes.size.x * volumes.size.z), index / volumes.size.x % volumes.size.z)
            if state(at: point) != BlockClipboard.omitted { try include(point) }
        }
        for point in source.objects.map(\.position) + (try (source.entities ?? []).map(EntityTree.block)) {
            try include(SIMD3(point.x, point.y, point.z) &+ volumes.offset)
        }
        let size = upper &- lower &+ SIMD3(repeating: 1)
        var indices: [UInt32] = []
        indices.reserveCapacity(size.x * size.y * size.z)
        for y in lower.y...upper.y {
            for z in lower.z...upper.z {
                try check()
                for x in lower.x...upper.x { indices.append(state(at: SIMD3(x, y, z))) }
            }
        }
        let offset = BlockPosition(x: volumes.offset.x - lower.x, y: volumes.offset.y - lower.y, z: volumes.offset.z - lower.z)
        let objects = try source.objects.map { try $0.translated(by: offset, dataVersion: source.dataVersion) }
        let entities = try EntityTree.translated(source.entities ?? [], by: offset.vector, dataVersion: source.dataVersion, scope: source.anchorScope)
        let result = BlockClipboard(
            dataVersion: source.dataVersion, size: size, palette: palette, indices: indices, objects: objects,
            entities: source.entities == nil ? nil : entities, entityScope: source.anchorScope)
        try result.validate()
        return TrimmedClipboard(value: try result.compactingPalette(), offset: .zero - offset)
    }
}
