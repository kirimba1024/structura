import Document
import Foundation
import Meshing
import Rendering
import Voxel
import WorldModel

package struct PreviewPresentation {
    package let proposal: EditProposal
    package let shape: EntityShape?
    package let render: RenderPreview?
    package let edit: PreparedDocumentEdit?
    package let generation: UInt64?
    package var pivot: SIMD3<Double>? = nil
    package let inspection: BlockClipboard?
    package let isPlacementBody: Bool
    package let awaitingSurface: Bool
    package init(
        proposal: EditProposal, shape: EntityShape?, render: RenderPreview?, pivot: SIMD3<Double>? = nil, edit: PreparedDocumentEdit? = nil,
        generation: UInt64? = nil, inspection: BlockClipboard? = nil, isPlacementBody: Bool = false, awaitingSurface: Bool = false
    ) {
        self.proposal = proposal
        self.shape = shape
        self.render = render
        self.pivot = pivot
        self.edit = edit
        self.generation = generation
        self.inspection = inspection
        self.isPlacementBody = isPlacementBody
        self.awaitingSurface = awaitingSurface
    }
}
