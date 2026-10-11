import Voxel
import Meshing
import MapsCore
import Formats
import WorldModel
import Foundation

struct StampPlacement: Sendable {
    var clipboard: BlockClipboard
    var anchor: BlockPosition
    let predicate: BlockPredicate
    let includeAir: Bool

    func target(on ray: BlockRay,hit: BlockRay.Hit) throws -> SIMD3<Double> {
        if clipboard.isEntityOnly,let first = clipboard.entities?.first {
            return try ray.surfacePoint(hit)-EntityTree.position(first)
        }
        return (hit.position+hit.normal-anchor).vector
    }

    func edit(at point: SIMD3<Double>,blocks: Bool,creatures: Bool) throws -> RegionEdit {
        let origin = try BlockPosition.containing(point)
        var placed = clipboard
        if clipboard.isEntityOnly { placed.entities = try EntityTree.translated(clipboard.entities ?? [],by: point-origin.vector) }
        return try edit(placed,at: origin,blocks: blocks,creatures: creatures)
    }

    func edit(at origin: BlockPosition,blocks: Bool,creatures: Bool) throws -> RegionEdit {
        try edit(clipboard,at: origin,blocks: blocks,creatures: creatures)
    }

    private func edit(_ clipboard: BlockClipboard,at origin: BlockPosition,blocks: Bool,creatures: Bool) throws -> RegionEdit {
        let edit = RegionEdit(selection: clipboard.selection(at: origin),state: BlockState.air,
            clipboard: creatures ? clipboard : clipboard.withoutEntities,predicate: predicate,includeAir: includeAir,changesBlocks: blocks)
        _ = try EditLimits.validate([edit])
        return edit
    }
}
