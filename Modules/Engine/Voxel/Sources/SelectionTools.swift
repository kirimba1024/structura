import Formats
import Foundation
import WorldModel

extension BlockClipboard {
    package func positions(at origin: BlockPosition) -> Set<BlockPosition> {
        Set(
            indices.enumerated().compactMap { i, index in
                index == Self.omitted ? nil : BlockPosition(x: origin.x + i % size.x, y: origin.y + i / (size.x * size.z), z: origin.z + i / size.x % size.z)
            })
    }

    package func sparsePositions(at origin: BlockPosition) -> Set<BlockPosition>? {
        indices.contains(Self.omitted) ? positions(at: origin) : nil
    }

    package func filtered(
        in selection: BlockSelection, shape: SelectionShape, cells: Set<BlockPosition>?, thickness: Int = 1, check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        var output = indices
        if shape != .box || cells != nil {
            for i in output.indices {
                if i & 4095 == 0 { try check() }
                let p = BlockPosition(
                    x: selection.lower.x + i % size.x, y: selection.lower.y + i / (size.x * size.z), z: selection.lower.z + i / size.x % size.z)
                if !shape.contains(p, in: selection, thickness: thickness) || cells?.contains(p) == false { output[i] = Self.omitted }
            }
        }
        let retained = objects.filter { output[$0.position.x + $0.position.z * size.x + $0.position.y * size.x * size.z] != Self.omitted }
        let entities = try (entities ?? []).filter { node in
            let local = try EntityTree.block(node)
            let p = BlockPosition(x: local.x + selection.lower.x, y: local.y + selection.lower.y, z: local.z + selection.lower.z)
            return shape.contains(p, in: selection, thickness: thickness) && cells?.contains(p) != false
        }
        return Self(
            dataVersion: dataVersion, size: size, palette: palette, indices: output, objects: retained, entities: entities.isEmpty ? nil : entities,
            entityScope: anchorScope)
    }

    package func connected(from start: BlockPosition, in selection: BlockSelection, plane: BlockAxis?, check: @Sendable () throws -> Void = {}) throws -> Set<
        BlockPosition
    > {
        try check()
        let local = BlockPosition(x: start.x - selection.lower.x, y: start.y - selection.lower.y, z: start.z - selection.lower.z)
        guard selection.contains(start), let target = state(local) else { throw WorldError.invalid("Choose a known starting block") }
        var seen = [Bool](repeating: false, count: indices.count)
        var queue = [local.x + local.z * size.x + local.y * size.x * size.z]
        seen[queue[0]] = true
        let steps: [SIMD3<Int>] = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)]
        var cursor = 0
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let index = queue[cursor]
            cursor += 1
            let p = SIMD3(index % size.x, index / (size.x * size.z), index / size.x % size.z)
            for step in steps where plane == nil || step[plane!.index] == 0 {
                let next = p &+ step
                guard next.x >= 0, next.y >= 0, next.z >= 0, next.x < size.x, next.y < size.y, next.z < size.z else { continue }
                let i = next.x + next.z * size.x + next.y * size.x * size.z
                guard !seen[i] else { continue }
                seen[i] = true
                if state(BlockPosition(x: next.x, y: next.y, z: next.z)) == target { queue.append(i) }
            }
        }
        return Set(
            queue.map { i in
                BlockPosition(x: selection.lower.x + i % size.x, y: selection.lower.y + i / (size.x * size.z), z: selection.lower.z + i / size.x % size.z)
            })
    }
}
