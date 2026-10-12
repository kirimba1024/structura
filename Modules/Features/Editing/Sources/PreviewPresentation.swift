import Document
import Voxel
import Meshing
import Rendering
import Foundation

package struct PreviewPresentation {
    package let proposal: EditProposal
    package let shape: EntityShape?
    package let render: RenderPreview?
    package let edit: PreparedDocumentEdit?
    package let generation: UInt64?
    package var pivot: SIMD3<Double>? = nil
    package init(proposal: EditProposal, shape: EntityShape?, render: RenderPreview?, pivot: SIMD3<Double>? = nil,edit: PreparedDocumentEdit? = nil,generation: UInt64? = nil) {
        self.proposal = proposal
        self.shape = shape
        self.render = render
        self.pivot = pivot
        self.edit = edit
        self.generation = generation
    }
}
