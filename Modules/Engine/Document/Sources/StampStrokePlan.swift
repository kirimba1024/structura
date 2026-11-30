import Voxel
import WorldModel

package struct StampStrokePlan: Sendable {
    package let edits: [RegionEdit]
    package let selection: BlockSelection
    package let structureGrowth: BlockSelection?

    package init(_ edits: [RegionEdit]) throws {
        guard let first = edits.first else { throw WorldError.invalid("Point at a surface to paint structures") }
        _ = try EditLimits.validate(edits)
        self.edits = edits
        var extent = first.affectedSelection ?? BlockSelection(first.selection.lower, first.selection.lower)
        var growth = first.expandsStructure ? first.affectedSelection : nil
        for edit in edits.dropFirst() {
            let affected = edit.affectedSelection
            extent = extent.union(affected ?? BlockSelection(edit.selection.lower, edit.selection.lower))
            if edit.expandsStructure, let affected { growth = growth?.union(affected) ?? affected }
        }
        selection = extent
        structureGrowth = growth
    }
}
