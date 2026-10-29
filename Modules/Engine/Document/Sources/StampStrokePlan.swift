import Voxel
import WorldModel
import simd

package struct StampStrokePlan: Sendable {
    package let edits: [RegionEdit]
    package let selection: BlockSelection

    package init(_ edits: [RegionEdit]) throws {
        guard let first = edits.first else { throw WorldError.invalid("Point at a surface to paint structures") }
        _ = try EditLimits.validate(edits)
        self.edits = edits
        var lower = first.selection.lower.vector
        var upper = first.selection.upper.vector
        for edit in edits.dropFirst() {
            lower = min(lower, edit.selection.lower.vector)
            upper = max(upper, edit.selection.upper.vector)
        }
        selection = BlockSelection(try BlockPosition.containing(lower), try BlockPosition.containing(upper))
    }
}
