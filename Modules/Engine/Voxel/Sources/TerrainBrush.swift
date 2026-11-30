import Assets
import Formats
import Foundation
import WorldModel

package enum TerrainOperation: String, CaseIterable, Sendable {
    case raise = "Raise"
    case lower = "Lower"
    case level = "Level"
    case smooth = "Smooth"

    package func usesSubsoil(levelMode: TerrainLevelMode) -> Bool {
        self != .lower && (self != .level || levelMode != .cut)
    }
}
package enum TerrainLevelMode: String, CaseIterable, Sendable {
    case both = "Cut and fill"
    case cut = "Cut only"
    case fill = "Fill only"
}

package struct TerrainBrushSettings: Sendable {
    package let operation: TerrainOperation
    package let amount: Int
    package let targetY: Int
    package let levelMode: TerrainLevelMode
    package let fill: BlockState?
    package static let defaultMoveWithTerrain = true
    package var moveWithTerrain: Bool = defaultMoveWithTerrain
    package init(
        operation: TerrainOperation, amount: Int, targetY: Int, levelMode: TerrainLevelMode, fill: BlockState?, moveWithTerrain: Bool = defaultMoveWithTerrain
    ) {
        self.operation = operation
        self.amount = amount
        self.targetY = targetY
        self.levelMode = levelMode
        self.fill = fill
        self.moveWithTerrain = moveWithTerrain
    }
}

package struct TerrainBrushResult: Sendable {
    package let value: BlockClipboard?
    package let origin: BlockPosition?
    package let columns: Int
    package let skipped: Int
    package let added: Int
    package let removed: Int
    package let changed: Int
    package let minimumDelta: Int
    package let maximumDelta: Int
    package let entityPatches: [ColumnAddress: EntityPatch]
    private let writeColumns: Set<ColumnAddress>?

    package var edit: RegionEdit? {
        guard let value, let origin else { return nil }
        var edit = RegionEdit(selection: value.selection(at: origin), pasting: value, patchingEntities: entityPatches)
        edit.clipboardWriteColumns = writeColumns
        return edit
    }

    package var summary: String {
        "\(columns) columns · ΔY \(minimumDelta)…\(maximumDelta) · \(added) added · \(removed) removed · \(changed) changed · \(skipped) skipped"
    }
    package init(
        value: BlockClipboard?, origin: BlockPosition?, columns: Int, skipped: Int, added: Int, removed: Int, changed: Int, minimumDelta: Int,
        maximumDelta: Int, entityPatches: [ColumnAddress: EntityPatch] = [:], writeColumns: Set<ColumnAddress>? = nil
    ) {
        self.value = value
        self.origin = origin
        self.columns = columns
        self.skipped = skipped
        self.added = added
        self.removed = removed
        self.changed = changed
        self.minimumDelta = minimumDelta
        self.maximumDelta = maximumDelta
        self.entityPatches = entityPatches
        self.writeColumns = writeColumns
    }
}

package struct TerrainHeightTarget: Equatable, Sendable {
    package let column: SIMD2<Int>
    package let before: Int
    package let target: Int
}

package enum TerrainBrush {
    private static let heightTargetCellLimit: Int = {
        let width = BrushSettings.widthRange.upperBound + 2
        return (width * width + 1) * WorldHeight.overworld.height
    }()

    package static func heightTargets(
        in loaded: [ColumnAddress: ChunkColumn], region: BlockSelection, footprint: Set<SIMD2<Int>>, settings: TerrainBrushSettings,
        guide: ResourceGuide?, catalog: BlockCatalog? = nil, anchor: BlockPosition, scope: ObjectAnchors.Scope = .structure,
        check: @Sendable () throws -> Void = {}
    ) throws -> [TerrainHeightTarget]? {
        guard !footprint.isEmpty else { return [] }
        try region.validateEdit()
        let dimensions = region.dimensions
        let localAnchor = region.contains(anchor) ? anchor : nil
        let anchorCells = localAnchor == nil ? dimensions.y : 0
        let sideLimit = BrushSettings.widthRange.upperBound + (settings.operation == .smooth ? 2 : 0)
        guard dimensions.x <= sideLimit, dimensions.z <= sideLimit, region.volume <= heightTargetCellLimit - anchorCells else { return nil }
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in region.columns {
            try check()
            guard let column = loaded[address], column.address == address, column.isFullyGenerated else { return nil }
            columns[address] = column
        }
        try ClipboardCapture.validateQuarantine(in: region, columns: columns, check: check)
        let source = try ClipboardCapture.read(region, columns: columns, requireUniformEntityVersion: true, scope: scope, check: check)
        let layer: TerrainProfile.Layer?
        if localAnchor == nil {
            guard (region.lower.y...region.upper.y).contains(anchor.y), let column = loaded[anchor.column],
                column.address == anchor.column, column.isFullyGenerated, column.dataVersion == source.dataVersion
            else { return nil }
            let anchorRegion = BlockSelection(
                .init(x: anchor.x, y: region.lower.y, z: anchor.z), .init(x: anchor.x, y: region.upper.y, z: anchor.z))
            let anchorColumns = [column.address: column]
            try ClipboardCapture.validateQuarantine(in: anchorRegion, columns: anchorColumns, includingEntities: false, check: check)
            let sample = try ClipboardCapture.read(anchorRegion, columns: anchorColumns, includingEntities: false, check: check)
            let ground = sample.palette.map { BlockTraits.terrainMaterial($0, catalog: catalog, guide: guide) }
            guard
                let reference = try TerrainProfile.layer(
                    in: sample, ground: ground, moving: settings.moveWithTerrain, at: anchor - anchorRegion.lower, check: check)
            else { return [] }
            layer = reference
        } else {
            layer = nil
        }
        let planned = try plan(
            source, region: region, footprint: footprint, settings: settings, guide: guide, catalog: catalog, anchor: localAnchor, layer: layer, check: check)
        let unconfirmed =
            settings.moveWithTerrain && !planned.deltas.isEmpty
            ? try TerrainAttachments.unconfirmedSupports(source, profile: planned.profile, deltas: planned.deltas, check: check) : []
        let deltas = unconfirmed.isEmpty ? planned.deltas : planned.deltas.filter { !unconfirmed.contains($0.key) }
        if deltas.values.contains(where: { $0 > 0 }) {
            try validateFill(settings.fill, guide: guide, catalog: catalog)
        }
        return deltas.compactMap { column, delta in
            guard let before = planned.profile.top(column.x, column.y).map({ $0 + region.lower.y }) else { return nil }
            return TerrainHeightTarget(
                column: SIMD2(column.x + region.lower.x, column.y + region.lower.z), before: before, target: before + delta)
        }.sorted { ($0.column.y, $0.column.x) < ($1.column.y, $1.column.x) }
    }

    private struct ColumnPlan {
        let profile: TerrainProfile
        let traits: [BlockTraits]
        let ground: [Bool]
        let deltas: [SIMD2<Int>: Int]
        let skipped: Int
    }

    private static func plan(
        _ source: BlockClipboard, region: BlockSelection, footprint: Set<SIMD2<Int>>, settings: TerrainBrushSettings,
        guide: ResourceGuide?, catalog: BlockCatalog?, anchor: BlockPosition?, layer: TerrainProfile.Layer? = nil, check: @Sendable () throws -> Void
    ) throws -> ColumnPlan {
        guard (1...16).contains(settings.amount) else { throw WorldError.invalid("Terrain amount must be 1…16 blocks") }
        let traits = source.palette.map { BlockTraits($0, guide: guide) }
        let ground = source.palette.map { BlockTraits.terrainMaterial($0, catalog: catalog, guide: guide) }
        let foliage = traits.map(\.foliage)
        let profile = try TerrainProfile(
            source, ground: ground, foliage: foliage, moving: settings.moveWithTerrain, anchor: anchor.map { $0 - region.lower }, layer: layer, check: check)
        let protected = Set(
            source.objects.filter { !settings.moveWithTerrain || $0.position.y <= (profile.top($0.position.x, $0.position.z) ?? source.size.y) }.map {
                SIMD2($0.position.x, $0.position.z)
            })
        let entities = try WorldEntity.read(.list(type: 10, source.entities ?? [])).map {
            BlockPosition(x: Int(floor($0.position.x)), y: Int(floor($0.position.y)), z: Int(floor($0.position.z)))
        }
        let entityHeights = Dictionary(grouping: entities, by: { SIMD2($0.x, $0.z) }).mapValues { $0.map(\.y) }

        var skipped = 0
        var planned: [SIMD2<Int>: Int] = [:]
        func original(_ x: Int, _ y: Int, _ z: Int) -> UInt32 { source.indices[x + z * source.size.x + y * source.size.x * source.size.z] }
        for point in footprint.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
            try check()
            let x = point.x - region.lower.x
            let z = point.y - region.lower.z
            guard x >= 0, z >= 0, x < source.size.x, z < source.size.z else {
                skipped += 1
                continue
            }
            guard !protected.contains(SIMD2(x, z)) else {
                skipped += 1
                continue
            }
            guard let top = profile.top(x, z) else {
                skipped += 1
                continue
            }
            let oldY = top + region.lower.y
            let delta: Int
            switch settings.operation {
            case .raise: delta = settings.amount
            case .lower: delta = -settings.amount
            case .level:
                let desired = settings.targetY - oldY
                delta = settings.levelMode == .cut ? min(0, desired) : settings.levelMode == .fill ? max(0, desired) : desired
            case .smooth:
                guard let median = profile.median(x, z) else {
                    skipped += 1
                    continue
                }
                delta = min(settings.amount, max(-settings.amount, median - top))
            }
            if delta == 0 { continue }
            let target = top + delta
            guard target >= 0, target < source.size.y else {
                skipped += 1
                continue
            }
            guard settings.moveWithTerrain || !(entityHeights[SIMD2(x, z)] ?? []).contains(where: { $0 >= min(top, target) && $0 <= max(top, target) + 1 })
            else {
                skipped += 1
                continue
            }
            var safe = true
            if delta > 0 {
                for y in (top + 1)...target {
                    let id = original(x, y, z)
                    if id == BlockClipboard.omitted
                        || !source.palette[Int(id)].isAir && !FluidKind.isPure(source.palette[Int(id)]) && !settings.moveWithTerrain
                    {
                        safe = false
                        break
                    }
                }
            } else {
                for y in target...top {
                    let id = original(x, y, z)
                    if id == BlockClipboard.omitted || !ground[Int(id)] {
                        safe = false
                        break
                    }
                }
            }
            guard safe else {
                skipped += 1
                continue
            }
            planned[SIMD2(x, z)] = delta
        }

        return ColumnPlan(profile: profile, traits: traits, ground: ground, deltas: planned, skipped: skipped)
    }

    package static func build(
        _ source: BlockClipboard, region: BlockSelection, footprint: Set<SIMD2<Int>>,
        settings: TerrainBrushSettings, guide: ResourceGuide?, catalog: BlockCatalog? = nil, anchor: BlockPosition? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> TerrainBrushResult {
        try source.validate()
        let columns = try plan(
            source, region: region, footprint: footprint, settings: settings, guide: guide, catalog: catalog, anchor: anchor, check: check)
        let profile = columns.profile
        let traits = columns.traits
        let ground = columns.ground
        let planned = columns.deltas
        var palette = source.palette
        var lookup = Dictionary(uniqueKeysWithValues: palette.enumerated().map { ($0.element, UInt32($0.offset)) })
        var changes: [BlockPosition: UInt32] = [:]
        var count = 0
        var skipped = columns.skipped
        var added = 0
        var removed = 0
        var changed = 0
        var deltas: [Int] = []
        func original(_ x: Int, _ y: Int, _ z: Int) -> UInt32 { source.indices[x + z * source.size.x + y * source.size.x * source.size.z] }
        func index(_ state: BlockState) -> UInt32 {
            if let known = lookup[state] { return known }
            let id = UInt32(palette.count)
            palette.append(state)
            lookup[state] = id
            return id
        }
        let attachments =
            settings.moveWithTerrain
            ? try TerrainAttachments.prepare(
                source, region: region, profile: profile, deltas: planned, ground: ground, plants: traits.map(\.groundPlant),
                canopy: TerrainCanopy(source, logs: traits.map(\.log), leaves: traits.map(\.leaves), check: check), check: check) : TerrainAttachments()
        skipped += attachments.rejected.count
        if planned.contains(where: { $0.value > 0 && !attachments.rejected.contains($0.key) }) {
            try validateFill(settings.fill, guide: guide, catalog: catalog)
        }
        for (point, delta) in planned where !attachments.rejected.contains(point) {
            try check()
            let x = point.x
            let z = point.y
            let top = profile.top(x, z)!
            let target = top + delta
            let cap = original(x, top, z)
            var columnChanges: [BlockPosition: UInt32] = [:]
            if delta > 0 {
                let below = top > 0 ? original(x, top - 1, z) : cap
                let fillIndex = settings.fill.map(index) ?? (below != BlockClipboard.omitted && ground[Int(below)] ? below : cap)
                columnChanges[BlockPosition(x: x, y: top, z: z)] = fillIndex
                for y in (top + 1)...target { columnChanges[BlockPosition(x: x, y: y, z: z)] = y == target ? cap : fillIndex }
            } else {
                let above = top + 1 < source.size.y ? source.state(.init(x: x, y: top + 1, z: z)) : nil
                let remaining = index(TerrainProfile.fluidRemaining(after: above ?? .air))
                for y in (target + 1)...top { columnChanges[BlockPosition(x: x, y: y, z: z)] = remaining }
                columnChanges[BlockPosition(x: x, y: target, z: z)] = cap
            }
            for (p, id) in columnChanges where original(p.x, p.y, p.z) != id {
                let before = source.palette[Int(original(p.x, p.y, p.z))]
                if before.isAir { added += 1 } else if palette[Int(id)].isAir { removed += 1 } else { changed += 1 }
                changes[p] = id
            }
            count += 1
            deltas.append(delta)
        }
        for (p, id) in attachments.changes {
            if id == BlockClipboard.omitted, changes[p] != nil { continue }
            let before = original(p.x, p.y, p.z)
            let replacement = id == BlockClipboard.omitted ? index(TerrainProfile.fluidRemaining(after: source.palette[Int(before)])) : id
            changes[p] = replacement
            if before != replacement {
                if source.palette[Int(before)].isAir {
                    added += 1
                } else if palette[Int(replacement)].isAir {
                    removed += 1
                } else {
                    changed += 1
                }
            }
        }
        guard let first = changes.keys.first else {
            return TerrainBrushResult(
                value: nil, origin: nil, columns: count, skipped: skipped, added: 0, removed: 0, changed: 0, minimumDelta: 0, maximumDelta: 0)
        }
        var low = first
        var high = first
        for p in changes.keys {
            low = BlockPosition(x: min(low.x, p.x), y: min(low.y, p.y), z: min(low.z, p.z))
            high = BlockPosition(x: max(high.x, p.x), y: max(high.y, p.y), z: max(high.z, p.z))
        }
        for p in attachments.entityBounds {
            low = BlockPosition(x: min(low.x, p.x), y: min(low.y, p.y), z: min(low.z, p.z))
            high = BlockPosition(x: max(high.x, p.x), y: max(high.y, p.y), z: max(high.z, p.z))
        }
        let size = BlockSelection(low, high).dimensions
        var indices = [UInt32](repeating: BlockClipboard.omitted, count: size.x * size.y * size.z)
        var writeColumns = Set(attachments.entities.keys)
        for (p, id) in changes {
            indices[p.x - low.x + (p.z - low.z) * size.x + (p.y - low.y) * size.x * size.z] = id
            if settings.moveWithTerrain { writeColumns.insert((p + region.lower).column) }
        }
        let objects = try attachments.objects.map { try $0.translated(by: .zero - low, dataVersion: source.dataVersion) }
        let value = BlockClipboard(dataVersion: source.dataVersion, size: size, palette: palette, indices: indices, objects: objects)
        return TerrainBrushResult(
            value: value, origin: BlockPosition(x: low.x + region.lower.x, y: low.y + region.lower.y, z: low.z + region.lower.z),
            columns: count, skipped: skipped, added: added, removed: removed, changed: changed, minimumDelta: deltas.min() ?? 0,
            maximumDelta: deltas.max() ?? 0, entityPatches: attachments.entities, writeColumns: settings.moveWithTerrain ? writeColumns : nil)
    }

    private static func validateFill(_ fill: BlockState?, guide: ResourceGuide?, catalog: BlockCatalog?) throws {
        if let fill, !isGround(fill, guide: guide, catalog: catalog) {
            throw WorldError.invalid("Choose a terrain material for the fill")
        }
    }

    package static func isGround(_ state: BlockState, guide: ResourceGuide?, catalog: BlockCatalog? = nil) -> Bool {
        BlockTraits.terrainMaterial(state, catalog: catalog, guide: guide)
    }
}
