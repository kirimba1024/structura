import Analysis
import Concurrency
import DataEditing
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

package struct TerrainBrushInput: Equatable, Sendable {
    let operation: TerrainOperation
    let amount: Int
    let targetY: Int
    let targetRange: ClosedRange<Int>
    let levelMode: TerrainLevelMode
    let fill: String?
    let moveWithTerrain: Bool

    var targetProblem: String? {
        guard operation == .level, !targetRange.contains(targetY) else { return nil }
        return "Target height must be within \(targetRange.lowerBound)…\(targetRange.upperBound) blocks."
    }

    func settings() throws -> TerrainBrushSettings {
        if let targetProblem { throw WorldError.invalid(targetProblem) }
        let material = try fill.map { text in
            let identifier = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !identifier.isEmpty else { throw WorldError.invalid("Enter a terrain material for the fill") }
            return try BlockCatalog.resolve(identifier)
        }
        return TerrainBrushSettings(
            operation: operation, amount: amount, targetY: targetY, levelMode: levelMode,
            fill: material, moveWithTerrain: moveWithTerrain)
    }
}

struct TerrainHover: Sendable {
    let key: BrushHoverKey
    let targets: [TerrainHeightTarget]
    let outline: TerrainHeightOutline
}

extension EditingSession {
    private var terrainBounds: BlockSelection? { documentBounds ?? structure?.bounds }

    package var terrainTargetRange: ClosedRange<Int> {
        let bounds = terrainBounds
        return (bounds?.lower.y ?? height.minimum)...(bounds?.upper.y ?? (height.maximum - 1))
    }

    package var terrainTargetY: Int {
        get {
            if let target = brushModel.terrainTargetY { return target }
            let range = terrainTargetRange
            return min(max(64, range.lowerBound), range.upperBound)
        }
        set { brushModel.terrainTargetY = newValue }
    }

    package var terrainTargetProblem: String? { terrainInput.targetProblem }

    private var terrainInput: TerrainBrushInput {
        TerrainBrushInput(
            operation: brushModel.terrainOperation, amount: brushModel.terrainAmount, targetY: terrainTargetY, targetRange: terrainTargetRange,
            levelMode: brushModel.terrainLevelMode, fill: brushModel.terrainUsesSubsoil && !brushModel.terrainAutomaticSubsoil ? brushModel.terrainFill : nil,
            moveWithTerrain: brushModel.moveWithTerrain)
    }

    package var terrainHoverInput: TerrainBrushInput? { usesTerrainBrush ? terrainInput : nil }

    package func terrainSettings() throws -> TerrainBrushSettings { try terrainInput.settings() }

    package var terrainHoverOutline: TerrainHeightOutline? {
        guard usesTerrainBrush, let hover = terrainHover, brushHoverKey == hover.key, brushCursorTarget != nil else { return nil }
        return hover.outline
    }

    func prepareTerrainHover(_ key: BrushHoverKey, input: TerrainBrushInput) {
        guard input.targetProblem == nil, terrainBounds?.contains(key.point) != false else { return }
        let before = key.settings.width / 2
        let after = key.settings.width - before - 1
        let footprintBounds = BlockSelection(
            key.point - .init(x: before, y: 0, z: before), key.point + .init(x: after, y: 0, z: after))
        let region = terrainRegion(around: footprintBounds, margin: input.operation == .smooth ? 1 : 0)
        let height = height
        let snapshot = currentView
        let guide = exportMaterials?.guide
        let catalog = exportMaterials?.blockCatalog
        let cache = terrainCachedColumns
        let scope = terrainScope
        let pool = previewPool
        let previous = terrainHover
        brushHoverWork.start(coalescing: true) { [weak self] ticket in
            guard let self, acceptsTerrainHover(key, ticket: ticket), terrainHover?.key != key else { return }
            let cached = await cache(region.columns)
            guard acceptsTerrainHover(key, ticket: ticket) else { return }
            do {
                let forecast = try await pool.runCancellable { check -> TerrainHover? in
                    try check()
                    var stroke = BrushStroke(settings: key.settings, height: height)
                    stroke.limit = key.bounds
                    try stroke.append(key.point, check: check)
                    let footprint = Set(stroke.cells.map { SIMD2($0.x, $0.z) })
                    var columns: [ColumnAddress: ChunkColumn] = [:]
                    for address in region.columns {
                        try check()
                        guard let column = snapshot.baselines[address] ?? cached[address] ?? snapshot.created[address] else { return nil }
                        columns[address] = snapshot.column(column)
                    }
                    let settings = try input.settings()
                    guard
                        let targets = try TerrainBrush.heightTargets(
                            in: columns, region: region, footprint: footprint, settings: settings, guide: guide, catalog: catalog?.get(),
                            anchor: key.point, scope: scope, check: check), !targets.isEmpty
                    else { return nil }
                    let outline = previous?.targets == targets ? previous?.outline : try TerrainHeightOutline.build(targets, check: check)
                    guard let outline else { return nil }
                    return TerrainHover(key: key, targets: targets, outline: outline)
                }
                guard acceptsTerrainHover(key, ticket: ticket), let forecast else { return }
                terrainHover = forecast
            } catch {}
        }
    }

    private func acceptsTerrainHover(_ key: BrushHoverKey, ticket: OperationTicket) -> Bool {
        brushHoverWork.accepts(ticket) && brushHoverKey == key && brushCursorTarget != nil && !isStamping && !retired
    }

    private func terrainRegion(around footprintBounds: BlockSelection, margin: Int) -> BlockSelection {
        let bounds = terrainBounds
        let range = terrainTargetRange
        return BlockSelection(
            BlockPosition(
                x: max(bounds?.lower.x ?? WorldLimits.horizontal.lowerBound, footprintBounds.lower.x - margin), y: range.lowerBound,
                z: max(bounds?.lower.z ?? WorldLimits.horizontal.lowerBound, footprintBounds.lower.z - margin)),
            BlockPosition(
                x: min(bounds?.upper.x ?? WorldLimits.horizontal.upperBound, footprintBounds.upper.x + margin), y: range.upperBound,
                z: min(bounds?.upper.z ?? WorldLimits.horizontal.upperBound, footprintBounds.upper.z + margin)))
    }

    package func prepareTerrainStroke(_ stroke: BrushStroke, settings: TerrainBrushSettings) {
        guard let footprintBounds = stroke.bounds else { return }
        let margin = settings.moveWithTerrain ? 16 : settings.operation == .smooth ? 1 : 0
        let region = terrainRegion(around: footprintBounds, margin: margin)
        let footprint = strokeOutline?.footprint
        let guide = exportMaterials?.guide
        let catalog = exportMaterials?.blockCatalog
        let immediate = brushModel.applyImmediately
        let anchor = stroke.first
        do { try region.validateEdit() } catch {
            strokeOutline = nil
            fail(error)
            return
        }
        guard !busy else {
            strokeOutline = nil
            return
        }
        let files = files
        let label = "\(settings.operation.rawValue) terrain"
        statusModel.message =
            "Preparing \(settings.operation.rawValue.lowercased()) stroke · \(strokeOutline?.simplified == true ? "bounds outline" : "footprint") shows the requested area"
        operations.start(
            kind: .preparation, command: label, screen: structure == nil ? "World" : "Structure", revision: documentRevision,
            work: { document, id in
                let value = try await document.copy(region, id: id, omittingUnavailableColumns: settings.moveWithTerrain)
                return try await files.runCancellable { check in
                    let footprint = footprint ?? Set(stroke.cells.map { SIMD2($0.x, $0.z) })
                    return try TerrainBrush.build(
                        value, region: region, footprint: footprint, settings: settings, guide: guide, catalog: catalog?.get(), anchor: anchor, check: check)
                }
            }
        ) { [self] result in
            do {
                let result = try result.get()
                guard let edit = result.edit else {
                    strokeOutline = nil
                    statusModel.message = "No terrain changed · \(result.summary)"
                    return
                }
                let proposal = EditProposal.edit(edit, label: label, brush: true)
                if !submit(proposal, immediately: immediate) || immediate { strokeOutline = nil }
                statusModel.message = "\(label) · \(result.summary)"
            } catch is CancellationError {
                gestureQueue.cancel()
                strokeOutline = nil
                statusModel.message = "Terrain stroke cancelled"
            } catch {
                gestureQueue.cancel()
                strokeOutline = nil
                fail(error, label, selection: region)
            }
        }
    }
}
