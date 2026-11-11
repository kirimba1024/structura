import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

package struct StampPlacement: Sendable {
    package var clipboard: BlockClipboard
    package var anchor: BlockPosition
    package let predicate: BlockPredicate
    package let includeAir: Bool
    package let label: String

    package func target(on ray: BlockRay, hit: BlockRay.Hit) throws -> SIMD3<Double> {
        if clipboard.isEntityOnly, let first = clipboard.entities?.first {
            return try ray.surfacePoint(hit) - EntityTree.position(first)
        }
        return (hit.position + hit.normal - anchor).vector
    }

    package func edit(at point: SIMD3<Double>, blocks: Bool, creatures: Bool) throws -> RegionEdit {
        var position = point
        if clipboard.isEntityOnly, let first = clipboard.entities?.first { position += try EntityTree.position(first) }
        let origin = try BlockPosition.containing(position)
        var placed = clipboard
        if clipboard.isEntityOnly {
            placed.entities = try EntityTree.translated(clipboard.entities ?? [], by: point - origin.vector, dataVersion: clipboard.dataVersion, scope: .entity)
        }
        return try edit(placed, at: origin, blocks: blocks, creatures: creatures)
    }

    package func edit(at origin: BlockPosition, blocks: Bool, creatures: Bool) throws -> RegionEdit {
        try edit(clipboard, at: origin, blocks: blocks, creatures: creatures)
    }

    private func edit(_ clipboard: BlockClipboard, at origin: BlockPosition, blocks: Bool, creatures: Bool) throws -> RegionEdit {
        let edit = RegionEdit(
            selection: clipboard.selection(at: origin), pasting: creatures ? clipboard : clipboard.withoutEntities, predicate: predicate,
            includeAir: includeAir, blocks: blocks, expandsStructure: true)
        _ = try EditLimits.validate([edit])
        return edit
    }
    package init(clipboard: BlockClipboard, anchor: BlockPosition, predicate: BlockPredicate, includeAir: Bool, label: String = "Duplicate") {
        self.clipboard = clipboard
        self.anchor = anchor
        self.predicate = predicate
        self.includeAir = includeAir
        self.label = label
    }
}
