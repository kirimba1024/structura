import Concurrency
import Formats
import Meshing
import Voxel
import WorldModel
import Foundation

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

    package func point(from target: BlockRay.Target?) throws -> BlockPosition? {
        switch target {
        case .block(let hit): return hit.position
        case .entity(let entity):
            guard targetsEntities,entity.id != "minecraft:player" else { return nil }
            return try EntityTree.block(entity.data)
        case nil: return nil
        }
    }

    func edit(in bounds: BlockSelection,cells: Set<BlockPosition>,overrides: [BlockPosition: BlockState] = [:],
              allowed: @Sendable (BlockPosition) -> Bool = { _ in true },check: @Sendable () throws -> Void = {}) throws -> RegionEdit {
        var edit = try material.edit(in: bounds,erase: erase,manual: true,surface: place && material.mixture.isEmpty ? surface : nil)
        if !overrides.isEmpty {
            var pattern = edit.pattern ?? BlockPattern(entries: [.init(state: edit.state,weight: 1)],seed: 0)
            let retainsWater = pattern.entries.first?.retainsWater ?? false
            pattern.overrides = overrides.mapValues { .init(state: $0,weight: 1,retainsWater: retainsWater) }; edit.pattern = pattern
        }
        edit.cells = cells
        edit.changesBlocks = !erase || eraseBlocks
        edit.removeCreatures = erase && eraseCreatures
        edit.removeItems = erase && eraseItems
        edit.expandsStructure = !erase && place
        return erase ? edit : try SurfacePlacement.addingPairs(to: edit,allowed: allowed,check: check)
    }
}

package struct BrushHoverKey: Equatable {
    let point: BlockPosition
    let settings: BrushSettings
    let bounds: BlockSelection?
    let input: BrushEditInput
    let revision: UInt64
}

extension EditingSession {
    package func brushEditInput(for tool: PointerTool) -> BrushEditInput {
        BrushEditInput(material: materialModel.editInput,erase: tool == .erase,place: brushModel.placeBlocks,
            eraseBlocks: brushModel.eraseBlocks,eraseCreatures: brushModel.eraseCreatures,eraseItems: brushModel.eraseItems)
    }

    package func hoverBrush(at point: BlockPosition?,surface: SurfacePlacement.Surface? = nil) {
        brushHoverPoint = point
        brushHoverSurface = surface
        guard !retired,!busy,preview == nil,!brushModel.strokeActive,!isStamping,!usesTerrainBrush,
              brushModel.pointerTool != .select,let point else {
            brushHoverWork.cancel()
            if brushHoverKey != nil { brushHoverKey = nil; if !isStamping { placement.hint = nil } }
            return
        }
        var input = brushEditInput(for: brushModel.pointerTool)
        input.surface = surface
        let key = BrushHoverKey(point: point,settings: brushSettings,bounds: brushBounds,input: input,revision: currentView.revision)
        guard key != brushHoverKey else { return }
        brushHoverKey = key
        let height = height,pool = previewPool,mask = isolationMask
        brushHoverWork.start(coalescing: true) { [self] ticket in
            do {
                let edit = try await pool.runCancellable { check in
                    var stroke = BrushStroke(settings: key.settings,height: height)
                    stroke.limit = key.bounds
                    try stroke.append(key.point,check: check)
                    guard let bounds = stroke.bounds else { return nil as RegionEdit? }
                    let cells = mask.map { key.input.clipsToIsolation ? stroke.cells.filter($0.contains) : stroke.cells } ?? stroke.cells
                    guard !cells.isEmpty else { return nil }
                    return try key.input.edit(in: bounds,cells: cells,allowed: {
                        key.bounds?.contains($0) != false && (!key.input.clipsToIsolation || mask?.contains($0) != false)
                    },check: check)
                }
                guard brushHoverWork.accepts(ticket),brushHoverKey == key,preview == nil,!brushModel.strokeActive,!isStamping else { return }
                placement.hint = edit.map { .edit($0,label: key.input.erase ? "Erase preview" : "Paint preview",brush: true) }
            } catch is CancellationError {}
            catch { if brushHoverWork.accepts(ticket),brushHoverKey == key { placement.hint = nil; previewDetail = error.localizedDescription } }
        }
    }
}
