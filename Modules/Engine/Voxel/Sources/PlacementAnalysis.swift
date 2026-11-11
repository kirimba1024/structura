import Foundation
import WorldModel

package struct PlacementReport: Codable, Sendable {
    package let doors: Int
    package let omittedDoorApproaches: [[Int]]
    package let blockedDoorApproaches: [[Int]]
    package let enclosedOmittedVolumes: [Int]
    package init(doors: Int, omittedDoorApproaches: [[Int]], blockedDoorApproaches: [[Int]], enclosedOmittedVolumes: [Int]) {
        self.doors = doors
        self.omittedDoorApproaches = omittedDoorApproaches
        self.blockedDoorApproaches = blockedDoorApproaches
        self.enclosedOmittedVolumes = enclosedOmittedVolumes
    }
}

package enum PlacementAnalysis {
    package static func report(_ value: BlockClipboard, check: @Sendable () throws -> Void = {}) throws -> PlacementReport {
        try check()
        try value.validate()
        return try report(value, grid: VoxelGrid(value, check: check), check: check)
    }

    package static func report(_ value: BlockClipboard, grid: VoxelGrid, check: @Sendable () throws -> Void) throws -> PlacementReport {
        let pockets = try enclosedOmitted(grid, check: check)
        let doors = try doorApproaches(value, grid: grid, check: check)
        func points(_ values: Set<BlockPosition>) -> [[Int]] { values.map { [$0.x, $0.y, $0.z] }.sorted { $0.lexicographicallyPrecedes($1) } }
        return PlacementReport(
            doors: doors.count, omittedDoorApproaches: points(doors.missing), blockedDoorApproaches: points(doors.blocked),
            enclosedOmittedVolumes: pockets.map(\.count).sorted(by: >))
    }

    private static func doorApproaches(_ value: BlockClipboard, grid: VoxelGrid, check: @Sendable () throws -> Void) throws -> (
        count: Int, missing: Set<BlockPosition>, blocked: Set<BlockPosition>
    ) {
        var doors = 0
        var missing: Set<BlockPosition> = []
        var blocked: Set<BlockPosition> = []
        var scan = DoorwayScan(value, occupied: grid.known)
        while let door = try scan.next(check: check) {
            doors += 1
            for target in door.approaches {
                guard let index = BlockVolumeIndex.index(target, size: value.size), grid.known[index] else {
                    missing.insert(target)
                    continue
                }
                if grid.solid[index] { blocked.insert(target) }
            }
        }
        return (doors, missing, blocked)
    }

    private static func enclosedOmitted(_ grid: VoxelGrid, check: @Sendable () throws -> Void) rethrows -> [[Int]] {
        var seen = [Bool](repeating: false, count: grid.known.count)
        var result: [[Int]] = []
        for start in seen.indices {
            if start & 4095 == 0 { try check() }
            guard !seen[start] && !grid.known[start] else { continue }
            var queue = [start]
            var cursor = 0
            var open = false
            seen[start] = true
            while cursor < queue.count {
                if cursor & 4095 == 0 { try check() }
                let current = queue[cursor]
                cursor += 1
                for candidate in grid.neighbors(current) {
                    guard let n = candidate else {
                        open = true
                        continue
                    }
                    if !seen[n] && !grid.known[n] {
                        seen[n] = true
                        queue.append(n)
                    }
                }
            }
            if !open { result.append(queue) }
        }
        return result
    }

    package static func largestComponent(_ value: BlockClipboard, connectivity: Int = 26, check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        try ComponentFilter.keeping(value, maximumParts: 1, connectivity: connectivity, check: check)
    }

    static func airReplacements(_ value: BlockClipboard, grid: VoxelGrid, check: @Sendable () throws -> Void = {}) throws -> [BlockState?] {
        var replacement = [BlockState?](repeating: nil, count: value.indices.count)
        for pocket in try enclosedOmitted(grid, check: check) { for index in pocket { replacement[index] = BlockState.air } }
        for point in try doorApproaches(value, grid: grid, check: check).missing {
            if let index = BlockVolumeIndex.index(point, size: value.size) { replacement[index] = BlockState.air }
        }
        return replacement
    }

    package static func replacing(_ value: BlockClipboard, states: [BlockState?], check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        try check()
        try value.validate()
        guard states.count == value.indices.count else { throw WorldError.invalid("Replacement states do not match the structure dimensions") }
        var palette = value.palette
        var indices = value.indices
        var lookup = Dictionary(uniqueKeysWithValues: value.palette.enumerated().map { ($0.element, UInt32($0.offset)) })
        for (i, state) in states.enumerated() {
            if i & 4095 == 0 { try check() }
            guard let state else { continue }
            if lookup[state] == nil {
                lookup[state] = UInt32(palette.count)
                palette.append(state)
            }
            indices[i] = lookup[state]!
        }
        let result = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: palette, indices: indices,
            objects: value.objects.filter { object in
                guard let index = BlockVolumeIndex.index(object.position, size: value.size) else { return false }
                let before = value.indices[index]
                let after = indices[index]
                if before == after { return true }
                guard before != BlockClipboard.omitted, after != BlockClipboard.omitted else { return false }
                return value.palette[Int(before)].name == palette[Int(after)].name
            }, entities: value.entities, entityScope: value.anchorScope)
        try result.validate()
        return result
    }
    package static func position(_ i: Int, size: SIMD3<Int>) -> BlockPosition { BlockPosition(x: i % size.x, y: i / (size.x * size.z), z: i / size.x % size.z) }

}
