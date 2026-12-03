import Document
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

package struct StampPlacement: Sendable {
    package var content: PlacementContent
    package var clipboard: BlockClipboard {
        get { content.clipboard }
        set { content = PlacementContent(newValue) }
    }
    package var isEntityOnly: Bool { content.isEntityOnly }
    package var anchor: BlockPosition
    package let predicate: BlockPredicate
    package let includeAir: Bool
    package let label: String

    var isSingleDroppedItem: Bool {
        isEntityOnly && clipboard.entities?.count == 1 && clipboard.entities?.first?["id"]?.text == "minecraft:item"
    }

    package func target(on ray: BlockRay, hit: BlockRay.Hit) throws -> SIMD3<Double> {
        if isEntityOnly, let first = clipboard.entities?.first {
            return try ray.surfacePoint(hit) - EntityTree.position(first)
        }
        return (hit.position + hit.normal - anchor).vector
    }

    package func edit(at point: SIMD3<Double>, blocks: Bool, creatures: Bool, preserveEntityIDs: Bool = false) throws -> RegionEdit {
        var position = point
        if isEntityOnly, let first = clipboard.entities?.first { position += try EntityTree.position(first) }
        let origin = try BlockPosition.containing(position)
        var placed = clipboard
        if isEntityOnly {
            placed.entities = try EntityTree.translated(clipboard.entities ?? [], by: point - origin.vector, dataVersion: clipboard.dataVersion, scope: .entity)
        }
        return try edit(placed, at: origin, blocks: blocks, creatures: creatures, preserveEntityIDs: preserveEntityIDs)
    }

    package func edit(at origin: BlockPosition, blocks: Bool, creatures: Bool) throws -> RegionEdit {
        try edit(clipboard, at: origin, blocks: blocks, creatures: creatures)
    }

    func validateFootprint(blocks: Bool, creatures: Bool, copies: Int = 1) throws {
        if copies > 1, blocks, !isEntityOnly, clipboard.indices.count > EditLimits.cells / copies {
            throw WorldError.invalid("One action supports up to \(EditLimits.cells.formatted()) blocks")
        }
        let aligned = BlockPosition(x: 0, y: CoordinateLimits.height.lowerBound, z: 0)
        _ = try edit(at: aligned, blocks: blocks, creatures: creatures)
    }

    package static func prepareCopy(_ value: BlockClipboard, blocks: Bool, creatures: Bool, anchor: BlockPosition) throws -> Self {
        let stamp = Self(clipboard: value, anchor: anchor, predicate: .any, includeAir: true, label: "Place")
        try stamp.validateFootprint(blocks: blocks, creatures: creatures)
        return stamp
    }

    private func edit(
        _ clipboard: BlockClipboard, at origin: BlockPosition, blocks: Bool, creatures: Bool, preserveEntityIDs: Bool = false
    ) throws -> RegionEdit {
        guard !content.needsContents(blocks: blocks, creatures: creatures) else { throw WorldError.invalid("Prepare the enabled placement contents first") }
        let edit = RegionEdit(
            selection: clipboard.selection(at: origin), pasting: creatures ? clipboard : clipboard.withoutEntities, predicate: predicate,
            includeAir: includeAir, preserveEntityIDs: preserveEntityIDs, blocks: blocks, expandsStructure: true)
        _ = try EditLimits.validate([edit])
        return edit
    }
    package init(clipboard: BlockClipboard, anchor: BlockPosition, predicate: BlockPredicate, includeAir: Bool, label: String = "Paste") {
        self.init(content: PlacementContent(clipboard), anchor: anchor, predicate: predicate, includeAir: includeAir, label: label)
    }
    package init(content: PlacementContent, anchor: BlockPosition, predicate: BlockPredicate, includeAir: Bool, label: String = "Paste") {
        self.content = content
        self.anchor = anchor
        self.predicate = predicate
        self.includeAir = includeAir
        self.label = label
    }
}
