import Foundation

package struct BlockClipboard: Codable, Sendable {
    package func compactingPalette() throws -> Self {
        guard palette.count <= 65536 else { throw WorldError.invalid("Structure palette is oversized") }
        var unique: [BlockState] = []
        var lookup: [BlockState: UInt32] = [:]
        var remap: [UInt32] = []
        for state in palette {
            if lookup[state] == nil {
                lookup[state] = UInt32(unique.count)
                unique.append(state)
            }
            remap.append(lookup[state]!)
        }
        let mapped = try indices.map { index -> UInt32 in
            if index == Self.omitted { return index }
            guard remap.indices.contains(Int(index)) else { throw WorldError.invalid("Invalid palette reference") }
            return remap[Int(index)]
        }
        let result = Self(
            dataVersion: dataVersion, size: size, palette: unique, indices: mapped, objects: objects, entities: entities, entityScope: anchorScope)
        try result.validate()
        return result
    }
    package func hasSameBlocks(as other: Self) -> Bool {
        guard size == other.size, indices.count == other.indices.count else { return false }
        if palette == other.palette { return indices == other.indices }
        let destination = Dictionary(other.palette.enumerated().map { ($0.element, UInt32($0.offset)) }, uniquingKeysWith: { first, _ in first })
        let remap = palette.map { destination[$0] }
        for index in indices.indices {
            let left = indices[index]
            let right = other.indices[index]
            if left == Self.omitted || right == Self.omitted {
                guard left == right else { return false }
                continue
            }
            guard Int(left) < remap.count, remap[Int(left)] == right else { return false }
        }
        return true
    }
    package static let omitted = UInt32.max
    package static let cellLimit = DocumentLimits.cells
    package static let objectLimit = 1 << 18
    package let dataVersion: Int
    package let size: SIMD3<Int>
    package let palette: [BlockState]
    package let indices: [UInt32]
    package let objects: [BlockEntity]
    package var entities: [NBT]? = nil
    private let entityScope: ObjectAnchors.Scope?

    package func selection(at p: BlockPosition) -> BlockSelection {
        BlockSelection(p, BlockPosition(x: p.x + size.x - 1, y: p.y + size.y - 1, z: p.z + size.z - 1))
    }
    package var isEntityOnly: Bool { !(entities ?? []).isEmpty && indices.allSatisfy { $0 == Self.omitted } }
    package var anchorScope: ObjectAnchors.Scope { entityScope ?? .structure }
    package func withEntityScope(_ scope: ObjectAnchors.Scope) -> Self {
        Self(dataVersion: dataVersion, size: size, palette: palette, indices: indices, objects: objects, entities: entities, entityScope: scope)
    }
    package var withoutEntities: Self {
        var copy = self
        copy.entities = nil
        return copy
    }
    package func state(_ p: BlockPosition) -> BlockState? {
        let index = indices[p.x + p.z * size.x + p.y * size.x * size.z]
        return index == Self.omitted ? nil : palette[Int(index)]
    }

    package func validate(check: @Sendable () throws -> Void = {}) throws {
        try check()
        try WorldEntity.validateRoots(entities ?? [], dataVersion: dataVersion)
        guard dataVersion > 0, dataVersion <= Int32.max, size.x > 0, size.y > 0, size.z > 0, size.x <= 4_194_304, size.y <= 4096, size.z <= 4_194_304,
            size.x <= Self.cellLimit / size.z / size.y, indices.count == size.x * size.y * size.z,
            !palette.isEmpty, palette.count <= 65536,
            try palette.allSatisfy({ state in
                try check()
                return state != .omitted
            }), Set(palette).count == palette.count,
            try indices.enumerated().allSatisfy({ i, index in
                if i % 4096 == 0 { try check() }
                return index == Self.omitted || Int(index) < palette.count
            }), objects.count <= Self.objectLimit,
            Set(
                try objects.map { object in
                    try check()
                    return object.position
                }
            ).count == objects.count,
            try objects.allSatisfy({ o in
                try check()
                let p = o.position
                guard case .compound = o.data, let id = o.data["id"]?.text, !id.isEmpty else { return false }
                return p.x >= 0 && p.x < size.x && p.y >= 0 && p.y < size.y && p.z >= 0 && p.z < size.z
            })
        else { throw WorldError.invalid("Invalid or oversized block clipboard") }
        try check()
    }
    package init(
        dataVersion: Int, size: SIMD3<Int>, palette: [BlockState], indices: [UInt32], objects: [BlockEntity], entities: [NBT]? = nil,
        entityScope: ObjectAnchors.Scope = .structure
    ) {
        self.dataVersion = dataVersion
        self.size = size
        self.palette = palette
        self.indices = indices
        self.objects = objects
        self.entities = entities
        self.entityScope = entityScope == .structure ? nil : entityScope
    }
}
