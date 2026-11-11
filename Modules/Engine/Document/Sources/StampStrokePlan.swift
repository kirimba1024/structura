import Voxel
import WorldModel
import simd

package struct StampStrokePlan: Sendable {
    package let edits: [RegionEdit]
    package let selection: BlockSelection
    package let structureGrowth: BlockSelection?

    package init(_ edits: [RegionEdit]) throws {
        guard let first = edits.first else { throw WorldError.invalid("Point at a surface to paint structures") }
        _ = try EditLimits.validate(edits)
        self.edits = edits
        var lower = first.selection.lower.vector
        var upper = first.selection.upper.vector
        var growth = first.expandsStructure ? first.selection : nil
        for edit in edits.dropFirst() {
            lower = min(lower, edit.selection.lower.vector)
            upper = max(upper, edit.selection.upper.vector)
            if edit.expandsStructure { growth = growth?.union(edit.selection) ?? edit.selection }
        }
        selection = BlockSelection(try BlockPosition.containing(lower), try BlockPosition.containing(upper))
        structureGrowth = growth
    }
}
