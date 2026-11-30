import Foundation
import WorldModel

package struct BlockTransform: Sendable {
    package let axis: BlockAxis
    package let mirror: Bool
    package let allowLoss: Bool
    package let orientation: GridOrientation
    package var keepsVertical: Bool { abs(vector(SIMD3<Int>(0, 1, 0)).y) == 1 }
    package var keepsUp: Bool { vector(SIMD3<Int>(0, 1, 0)).y == 1 }
    package var horizontalMirror: Bool {
        vector(SIMD3<Int>(1, 0, 0)).x * vector(SIMD3<Int>(0, 0, 1)).z - vector(SIMD3<Int>(1, 0, 0)).z * vector(SIMD3<Int>(0, 0, 1)).x < 0
    }

    package func vector(_ p: SIMD3<Int>) -> SIMD3<Int> {
        orientation.vector(p)
    }

    package func point(_ p: BlockPosition, size: SIMD3<Int>) -> BlockPosition {
        let end = vector(size &- SIMD3(repeating: 1))
        let v = vector(SIMD3(p.x, p.y, p.z)) &- SIMD3(min(0, end.x), min(0, end.y), min(0, end.z))
        return BlockPosition(x: v.x, y: v.y, z: v.z)
    }

    package func direction(_ name: String) -> String {
        BlockDirection(rawValue: name).map { direction($0).rawValue } ?? name
    }

    package func direction(_ value: BlockDirection) -> BlockDirection {
        return BlockDirection(vector: vector(value.vector))!
    }

    package init(axis: BlockAxis, mirror: Bool, allowLoss: Bool = false) {
        self.axis = axis
        self.mirror = mirror
        self.allowLoss = allowLoss && !mirror
        orientation = mirror ? .identity.mirrored(around: axis) : .identity.rotated(around: axis, quarters: 1)
    }

    package init(orientation: GridOrientation, allowLoss: Bool = false) {
        self.orientation = orientation
        axis = .y
        mirror = orientation.reflected
        self.allowLoss = allowLoss && !mirror
    }

}

extension BlockClipboard {
    package func supportedRotationAxes(
        allowed: [String: [String: Set<String>]], allowLoss: Bool = false, blocks: Bool = true, creatures: Bool = true,
        check: @Sendable () throws -> Void = {}
    ) throws
        -> Set<BlockAxis>
    {
        try check()
        try (creatures ? self : withoutEntities).validate(check: check)
        var supported: Set<BlockAxis> = []
        for axis in BlockAxis.allCases {
            let transform = BlockTransform(axis: axis, mirror: false, allowLoss: allowLoss)
            var states = blocks ? palette : []
            var objects = blocks ? objects : []
            var entities = creatures ? entities ?? [] : []
            var size = size
            do {
                for _ in 0..<4 {
                    states = try states.map { state in
                        try check()
                        return try transform.state(state, allowed: allowed[state.name] ?? [:])
                    }
                    objects = try objects.map { object in
                        try check()
                        return try transform.blockEntity(object, size: size, dataVersion: dataVersion, allowed: allowed)
                    }
                    entities = try entities.map { entity in
                        try check()
                        return try transform.entity(entity, size: size, dataVersion: dataVersion, scope: anchorScope)
                    }
                    let dimensions = transform.vector(size)
                    size = SIMD3(abs(dimensions.x), abs(dimensions.y), abs(dimensions.z))
                }
                supported.insert(axis)
            } catch is CancellationError { throw CancellationError() } catch {}
        }
        return supported
    }

    package func transformed(
        _ transform: BlockTransform, allowed: [String: [String: Set<String>]] = [:], blocks: Bool = true, creatures: Bool = true,
        check: @Sendable () throws -> Void = {}
    ) throws
        -> Self
    {
        try check()
        if transform.orientation == .identity { return self }
        try (creatures ? self : withoutEntities).validate(check: check)
        let v = transform.vector(size)
        let dimensions = SIMD3(abs(v.x), abs(v.y), abs(v.z))
        var mapped: [BlockState] = []
        var paletteMap: [UInt32] = []
        var lookup: [BlockState: UInt32] = [:]
        var output = [UInt32](repeating: Self.omitted, count: indices.count)
        if blocks {
            for state in palette {
                try check()
                let next = try transform.state(state, allowed: allowed[state.name] ?? [:])
                if lookup[next] == nil {
                    lookup[next] = UInt32(mapped.count)
                    mapped.append(next)
                }
                paletteMap.append(lookup[next]!)
            }
            for (i, index) in indices.enumerated() {
                if i % 4096 == 0 { try check() }
                guard index != Self.omitted else { continue }
                let p = BlockPosition(x: i % size.x, y: i / (size.x * size.z), z: i / size.x % size.z)
                let target = transform.point(p, size: size)
                output[target.x + target.z * dimensions.x + target.y * dimensions.x * dimensions.z] = paletteMap[Int(index)]
            }
        }
        let transformed = try (blocks ? objects : []).map {
            try check()
            return try transform.blockEntity($0, size: size, dataVersion: dataVersion, allowed: allowed)
        }
        let nodes = try (creatures ? entities : nil)?.map {
            try check()
            return try transform.entity($0, size: size, dataVersion: dataVersion, scope: anchorScope)
        }
        let result = Self(
            dataVersion: dataVersion, size: dimensions, palette: blocks ? mapped : [.air], indices: output, objects: transformed, entities: nodes,
            entityScope: anchorScope)
        try result.validate(check: check)
        return result
    }
}
