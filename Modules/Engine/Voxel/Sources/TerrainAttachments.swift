import Formats
import Foundation
import Minecraft
import WorldModel

package struct TerrainAttachments {
    private struct Group {
        let cells: Set<BlockPosition>
        let supports: Set<SIMD2<Int>>
        let delta: Int
    }
    package var changes: [BlockPosition: UInt32] = [:]
    package var objects: [BlockEntity] = []
    package var entities: [ColumnAddress: EntityPatch] = [:]
    package var entityBounds: [BlockPosition] = []
    package var rejected = Set<SIMD2<Int>>()

    private static func restsOnTerrain(y: Int, top: Int) -> Bool { (1...2).contains(y - top) }

    static func unconfirmedSupports(
        _ source: BlockClipboard, profile: TerrainProfile, deltas: [SIMD2<Int>: Int], check: @Sendable () throws -> Void
    ) throws -> Set<SIMD2<Int>> {
        var supports = Set<SIMD2<Int>>()
        for root in source.entities ?? [] {
            try check()
            let point = try EntityTree.block(root)
            let column = SIMD2(point.x, point.z)
            if deltas[column] != nil, let top = profile.top(point.x, point.z), restsOnTerrain(y: point.y, top: top) {
                supports.insert(column)
            }
        }
        for (column, delta) in deltas where !supports.contains(column) {
            try check()
            guard let top = profile.top(column.x, column.y) else { continue }
            let end = min(source.size.y - 1, top + max(1, delta))
            guard end > top else { continue }
            for y in (top + 1)...end {
                guard let state = source.state(.init(x: column.x, y: y, z: column.y)), state.isAir || FluidKind.isPure(state) else {
                    supports.insert(column)
                    break
                }
            }
        }
        return supports
    }

    package static func prepare(
        _ source: BlockClipboard, region: BlockSelection, profile: TerrainProfile, deltas: [SIMD2<Int>: Int], ground: [Bool], plants: [Bool],
        canopy: TerrainCanopy,
        check: @Sendable () throws -> Void
    ) throws -> Self {
        var result = Self()
        var visited = Set<BlockPosition>()
        var groups: [Group] = []
        func contains(_ p: BlockPosition) -> Bool { p.x >= 0 && p.y >= 0 && p.z >= 0 && p.x < source.size.x && p.y < source.size.y && p.z < source.size.z }
        func id(_ p: BlockPosition) -> UInt32 { source.indices[p.x + p.z * source.size.x + p.y * source.size.x * source.size.z] }
        func occupied(_ p: BlockPosition) -> Bool {
            let value = id(p)
            return value == BlockClipboard.omitted || !source.palette[Int(value)].isAir && !FluidKind.isPure(source.palette[Int(value)])
        }
        func blocksEntity(_ p: BlockPosition) -> Bool {
            let value = id(p)
            guard value != BlockClipboard.omitted else { return true }
            let state = source.palette[Int(value)]
            return state.isOmitted || !state.isAir && !FluidKind.isPure(state) && !plants[Int(value)]
        }
        func terrain(_ p: BlockPosition) -> Bool {
            let value = id(p)
            return value != BlockClipboard.omitted && ground[Int(value)] && profile.top(p.x, p.z).map { p.y <= $0 } == true
        }
        let neighbors = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)]
        for point in deltas.keys.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
            guard let top = profile.top(point.x, point.y) else { continue }
            for y in (top + 1)..<source.size.y {
                let seed = BlockPosition(x: point.x, y: y, z: point.y)
                guard !visited.contains(seed), occupied(seed) else { continue }
                var cells = Set<BlockPosition>()
                var supports = Set<SIMD2<Int>>()
                var queue = [seed]
                var head = 0
                var complete = true
                visited.insert(seed)
                while head < queue.count {
                    if head & 255 == 0 { try check() }
                    let p = queue[head]
                    head += 1
                    let value = id(p)
                    if value == BlockClipboard.omitted || source.palette[Int(value)].isOmitted {
                        complete = false
                        continue
                    }
                    if terrain(p) { continue }
                    cells.insert(p)
                    if p.y > 0, profile.top(p.x, p.z) == p.y - 1 { supports.insert(SIMD2(p.x, p.z)) }
                    for offset in neighbors {
                        let next = p + offset
                        guard contains(next) else {
                            complete = false
                            continue
                        }
                        guard occupied(next) else { continue }
                        if terrain(next) { continue }
                        if let owner = canopy.owners[p], let other = canopy.owners[next], owner != other { continue }
                        if plants[Int(value)], offset.y == 0 { continue }
                        let nextID = id(next)
                        guard nextID != BlockClipboard.omitted else {
                            complete = false
                            continue
                        }
                        if plants[Int(value)] != plants[Int(nextID)] { continue }
                        if visited.insert(next).inserted { queue.append(next) }
                    }
                }
                let shifts = Set(supports.map { deltas[$0] ?? 0 })
                guard complete, !supports.isEmpty, shifts.count == 1, let delta = shifts.first, delta != 0 else {
                    result.rejected.formUnion(supports.filter { deltas[$0] != nil })
                    continue
                }
                var safe = true
                for p in cells {
                    let target = p + SIMD3(0, delta, 0)
                    guard contains(target) else {
                        safe = false
                        break
                    }
                    let key = SIMD2(target.x, target.z)
                    if let height = profile.top(target.x, target.z), let change = deltas[key], target.y <= height + change {
                        safe = false
                        break
                    }
                    let destination = id(target)
                    if destination != BlockClipboard.omitted {
                        let from = source.palette[Int(id(p))]
                        let to = source.palette[Int(destination)]
                        if FluidKind.isPure(to) && FluidKind.of(from) != FluidKind.of(to) || to.isAir && FluidKind.of(from) != 0 {
                            safe = false
                            break
                        }
                    }
                    if occupied(target), !cells.contains(target) {
                        let clearedGround = profile.top(target.x, target.z).map { target.y > $0 + (deltas[key] ?? 0) && target.y <= $0 } ?? false
                        if !clearedGround {
                            safe = false
                            break
                        }
                    }
                }
                if safe { groups.append(Group(cells: cells, supports: supports, delta: delta)) } else { result.rejected.formUnion(supports) }
            }
        }
        let attached = Dictionary(uniqueKeysWithValues: groups.flatMap { group in group.cells.map { ($0, group) } })
        var movedRoots: [(before: NBT, after: NBT, key: SIMD2<Int>, delta: Int, volumes: [BlockSelection])] = []
        for root in source.entities ?? [] {
            try check()
            let point = try EntityTree.block(root)
            let key = SIMD2(point.x, point.z)
            guard contains(point), let top = profile.top(point.x, point.z) else { continue }
            let support = (1...2).compactMap { distance -> Group? in
                let below = point + SIMD3(0, -distance, 0)
                return contains(below) ? attached[below] : nil
            }.first
            let delta = support?.delta ?? (restsOnTerrain(y: point.y, top: top) ? deltas[key] : nil)
            guard let delta else { continue }
            let supportKey = support?.supports.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }).first ?? key
            guard EntityIdentity.indexed([root]) != nil else {
                result.rejected.insert(supportKey)
                continue
            }
            let after = try EntityTree.translated([root], by: SIMD3(0, Double(delta), 0), dataVersion: source.dataVersion, scope: .entity)[0]
            let nodes = try WorldEntity.read(.list(type: 10, [after]))
            guard nodes.allSatisfy({ $0.position.y >= 0 && $0.position.y < Double(source.size.y) }) else {
                result.rejected.insert(supportKey)
                continue
            }
            let boxes = nodes.filter { !EntityCatalogGroup.isWorldEffect($0.id) }.compactMap { EntityBounds.box($0) }
            guard
                boxes.allSatisfy({
                    $0.lower.x >= 0 && $0.lower.y >= 0 && $0.lower.z >= 0
                        && $0.upper.x <= Double(source.size.x) && $0.upper.y <= Double(source.size.y) && $0.upper.z <= Double(source.size.z)
                })
            else {
                result.rejected.insert(supportKey)
                continue
            }
            let volumes = boxes.map { box in
                BlockSelection(
                    BlockPosition(x: Int(floor(box.lower.x)), y: Int(floor(box.lower.y)), z: Int(floor(box.lower.z))),
                    BlockPosition(x: Int(ceil(box.upper.x)) - 1, y: Int(ceil(box.upper.y)) - 1, z: Int(ceil(box.upper.z)) - 1))
            }
            movedRoots.append((root, after, supportKey, delta, volumes))
        }
        let occupants = Dictionary(uniqueKeysWithValues: groups.enumerated().flatMap { index, group in group.cells.map { ($0, index) } })
        var destinations: [BlockPosition: [Int]] = [:]
        if !movedRoots.isEmpty {
            for (index, group) in groups.enumerated() {
                for point in group.cells where blocksEntity(point) {
                    try check()
                    destinations[point + SIMD3(0, group.delta, 0), default: []].append(index)
                }
            }
        }
        var supportedGroups: [SIMD2<Int>: [Int]] = [:]
        var clearance: [Int: Set<SIMD2<Int>>] = [:]
        for (index, group) in groups.enumerated() {
            for support in group.supports { supportedGroups[support, default: []].append(index) }
        }
        for (point, delta) in deltas where delta > 0 {
            try check()
            guard let top = profile.top(point.x, point.y) else { continue }
            for y in (top + 1)...(top + delta) {
                let p = BlockPosition(x: point.x, y: y, z: point.y)
                guard occupied(p) else { continue }
                if let group = occupants[p] {
                    clearance[group, default: []].insert(point)
                } else {
                    result.rejected.insert(point)
                    break
                }
            }
        }
        var queue = Array(result.rejected)
        var head = 0
        var stopped = Set<Int>()
        while true {
            while head < queue.count {
                try check()
                let point = queue[head]
                head += 1
                for index in supportedGroups[point] ?? [] where stopped.insert(index).inserted {
                    for dependent in groups[index].supports.union(clearance[index] ?? []) where result.rejected.insert(dependent).inserted {
                        queue.append(dependent)
                    }
                }
            }
            let rejected = result.rejected
            func active(_ index: Int) -> Bool { groups[index].supports.isDisjoint(with: rejected) }
            func available(_ point: BlockPosition, delta: Int) -> Bool {
                let key = SIMD2(point.x, point.z)
                let change = rejected.contains(key) ? 0 : deltas[key] ?? 0
                let top = profile.top(point.x, point.z)
                if let top, point.y > top, point.y <= top + change { return false }
                if let top, point.y <= top + change, terrain(point) { return false }
                var moving = false
                for index in destinations[point] ?? [] where active(index) {
                    guard groups[index].delta == delta else { return false }
                    moving = true
                }
                if moving { return true }
                if let top, point.y > top + change, point.y <= top { return true }
                if let index = occupants[point], active(index) { return true }
                return !blocksEntity(point)
            }
            var blocked = Set<SIMD2<Int>>()
            for root in movedRoots where !rejected.contains(root.key) {
                try check()
                var safe = true
                volumeScan: for volume in root.volumes {
                    for y in volume.lower.y...volume.upper.y {
                        try check()
                        for z in volume.lower.z...volume.upper.z {
                            for x in volume.lower.x...volume.upper.x where !available(.init(x: x, y: y, z: z), delta: root.delta) {
                                safe = false
                                break volumeScan
                            }
                        }
                    }
                }
                if !safe { blocked.insert(root.key) }
            }
            let newlyRejected = blocked.subtracting(result.rejected)
            guard !newlyRejected.isEmpty else { break }
            result.rejected.formUnion(newlyRejected)
            queue += newlyRejected.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        }
        var movedObjects: [BlockPosition: Int] = [:]
        for group in groups where group.supports.isDisjoint(with: result.rejected) {
            for p in group.cells {
                result.changes[p] = BlockClipboard.omitted
                movedObjects[p] = group.delta
            }
        }
        for group in groups where group.supports.isDisjoint(with: result.rejected) {
            for p in group.cells { result.changes[p + SIMD3(0, group.delta, 0)] = id(p) }
        }
        result.objects = try source.objects.compactMap { object in
            try movedObjects[object.position].map { try object.translated(by: BlockPosition(x: 0, y: $0, z: 0), dataVersion: source.dataVersion) }
        }
        var before: [ColumnAddress: [NBT]] = [:]
        var after: [ColumnAddress: [NBT]] = [:]
        for root in movedRoots where !result.rejected.contains(root.key) {
            let original = try EntityTree.translated([root.before], by: region.lower.vector, dataVersion: source.dataVersion)[0]
            let replacement = try EntityTree.translated([root.after], by: region.lower.vector, dataVersion: source.dataVersion)[0]
            let address = try EntityTree.block(original).column
            before[address, default: []].append(original)
            after[address, default: []].append(replacement)
            for node in [root.before, root.after] {
                result.entityBounds += try WorldEntity.read(.list(type: 10, [node])).map { try EntityTree.block($0.data) }
            }
        }
        for (address, nodes) in before { result.entities[address] = EntityPatch(before: nodes, after: after[address]!, scoped: true) }
        return result
    }
    package init(
        changes: [BlockPosition: UInt32] = [:], objects: [BlockEntity] = [], entities: [ColumnAddress: EntityPatch] = [:], entityBounds: [BlockPosition] = [],
        rejected: Set<SIMD2<Int>> = Set<SIMD2<Int>>()
    ) {
        self.changes = changes
        self.objects = objects
        self.entities = entities
        self.entityBounds = entityBounds
        self.rejected = rejected
    }
}
