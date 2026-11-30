import Concurrency
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

package struct BrushEditInput: Equatable, Sendable {
    let material: MaterialEditInput
    let erase: Bool
    let place: Bool
    let eraseBlocks: Bool
    let eraseCreatures: Bool
    let eraseItems: Bool
    var surface: SurfacePlacement.Surface?

    var clipsToIsolation: Bool { erase || !place }
    package var targetsEntities: Bool { erase && (eraseCreatures || eraseItems) }
    var placementNames: Set<String> {
        return (try? BlockState(identifier: material.identifier)).map { Set([$0.name]) } ?? []
    }

    package func targetsEntity(_ entity: WorldEntity) -> Bool {
        erase && RegionEdit.matchesEraseCategory(entity.id, creatures: eraseCreatures, items: eraseItems)
    }

    package func point(from target: BlockRay.Target?) throws -> BlockPosition? {
        switch target {
        case .block(let hit): return hit.position
        case .entity(let entity):
            guard targetsEntity(entity) else { return nil }
            return try EntityTree.block(entity.data)
        case nil: return nil
        }
    }

    func edit(
        in bounds: BlockSelection, cells: Set<BlockPosition>, overrides: [BlockPosition: BlockState] = [:],
        allowed: @Sendable (BlockPosition) -> Bool = { _ in true }, check: @Sendable () throws -> Void = {}
    ) throws -> RegionEdit {
        if erase, !eraseBlocks {
            return RegionEdit(selection: bounds, removingEntities: false, cells: cells, removeCreatures: eraseCreatures, removeItems: eraseItems)
        }
        var edit = try material.edit(
            in: bounds, erase: erase, manual: true, surface: place ? surface : nil,
            removeCreatures: erase && eraseCreatures, removeItems: erase && eraseItems)
        if !overrides.isEmpty {
            var pattern = edit.pattern ?? BlockPattern(.init(state: edit.state))
            let retainsWater = pattern.base.retainsWater
            let fixedConnections = pattern.base.fixedConnections
            pattern.overrides = overrides.mapValues { .init(state: $0, retainsWater: retainsWater, fixedConnections: fixedConnections) }
            edit = try edit.settingPattern(pattern)
        }
        edit = try edit.selecting(bounds, shape: edit.shape, cells: cells, thickness: edit.thickness).expandingStructure(!erase && place)
        return erase ? edit : try SurfacePlacement.addingPairs(to: edit, allowed: allowed, check: check)
    }
}

package struct BrushHoverKey: Equatable, Sendable {
    let point: BlockPosition
    let settings: BrushSettings
    let bounds: BlockSelection?
    let input: BrushEditInput
    let revision: UInt64
    let materials: UUID?
    let mask: IsolationMask?
    let terrain: TerrainBrushInput?
    let plane: Int?
}

extension EditingSession {
    package func brushEditInput(for tool: PointerTool) -> BrushEditInput {
        BrushEditInput(
            material: materialModel.editInput, erase: tool == .erase, place: brushModel.placeBlocks,
            eraseBlocks: brushModel.eraseBlocks, eraseCreatures: brushModel.eraseCreatures, eraseItems: brushModel.eraseItems)
    }

    func brushHoverRequest(at point: BlockPosition, surface: SurfacePlacement.Surface?) -> BrushHoverKey {
        var input = brushEditInput(for: brushModel.pointerTool)
        input.surface = input.place && !input.erase && !usesTerrainBrush ? surface : nil
        return BrushHoverKey(
            point: point, settings: brushSettings, bounds: brushBounds, input: input, revision: currentView.revision,
            materials: exportMaterials?.identity, mask: usesTerrainBrush || input.clipsToIsolation ? isolationMask : nil, terrain: terrainHoverInput,
            plane: brushModel.pointerTool == .paint ? buildPlaneY : nil)
    }

    var currentBrushHoverRequest: BrushHoverKey? {
        brushHoverPoint.map { brushHoverRequest(at: $0, surface: brushHoverSurface) }
    }

    package var brushCursorTarget: BlockPosition? {
        guard !busy, !brushModel.strokeActive, preview == nil, let key = brushHoverKey, key == currentBrushHoverRequest else { return nil }
        if brushModel.pointerTool == .paint {
            guard previewFailure == nil, presentedPreview?.brushHover == key, presentedPreview?.generation == previewGeneration else { return nil }
        }
        return key.point
    }

    package func hoverBrush(at point: BlockPosition?, surface: SurfacePlacement.Surface? = nil) {
        let previous = brushHoverKey
        brushHoverPoint = point
        brushHoverSurface = surface
        guard !retired, !busy, preview == nil, !brushModel.strokeActive, !isStamping,
            brushModel.pointerTool != .select, let point
        else {
            brushHoverWork.cancel()
            if terrainHover != nil { terrainHover = nil }
            if brushHoverKey != nil {
                brushHoverKey = nil
                if !isStamping { placement.hint = nil }
            }
            return
        }
        let key = brushHoverRequest(at: point, surface: surface)
        if key != previous { brushHoverKey = key }
        if let terrain = key.terrain {
            if placement.hint?.brush == true { placement.hint = nil }
            if key != previous { prepareTerrainHover(key, input: terrain) }
            return
        }
        if terrainHover != nil { terrainHover = nil }
        guard key != previous else { return }
        let height = height
        let pool = previewPool
        let mask = isolationMask
        brushHoverWork.start(coalescing: true) { [self] ticket in
            do {
                let initial = try await pool.runCancellable { check in
                    var stroke = BrushStroke(settings: key.settings, height: height)
                    stroke.limit = key.bounds
                    try stroke.append(key.point, check: check)
                    guard let bounds = stroke.bounds else { return nil as RegionEdit? }
                    let cells = mask.map { key.input.clipsToIsolation ? stroke.cells.filter($0.contains) : stroke.cells } ?? stroke.cells
                    guard !cells.isEmpty else { return nil }
                    return try key.input.edit(
                        in: bounds, cells: cells,
                        allowed: {
                            key.bounds?.contains($0) != false && (!key.input.clipsToIsolation || mask?.contains($0) != false)
                        }, check: check)
                }
                let edit: RegionEdit?
                if let initial { edit = try await completePaint(initial, input: key.input, limit: key.bounds, mask: mask) } else { edit = nil }
                guard brushHoverWork.accepts(ticket), brushHoverKey == key, preview == nil, !brushModel.strokeActive, !isStamping else { return }
                placement.hint = edit.map { .edit($0, label: key.input.erase ? "Erase preview" : "Paint preview", brush: true) }
            } catch is CancellationError {} catch {
                if brushHoverWork.accepts(ticket), brushHoverKey == key {
                    placement.hint = nil
                    describePreview(error.localizedDescription)
                }
            }
        }
    }

    package var brushPlacementNames: Set<String> { brushEditInput(for: brushModel.pointerTool).placementNames }

    func completePaint(_ edit: RegionEdit, input: BrushEditInput, limit: BlockSelection?, mask: IsolationMask?) async throws -> RegionEdit {
        guard input.place, !input.erase else { return edit }
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in Set((edit.cells ?? []).map(\.column)) {
            try Task.checkCancellation()
            columns[address] = try await document.buildingColumn(address)
        }
        let captured = columns
        return try await previewPool.runCancellable { check in
            try SurfacePlacement.clearingReplacedPlants(
                edit, columns: captured,
                allowed: {
                    limit?.contains($0) != false && (!input.clipsToIsolation || mask?.contains($0) != false)
                }, check: check)
        }
    }
}
