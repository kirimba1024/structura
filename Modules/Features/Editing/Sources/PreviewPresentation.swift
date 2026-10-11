import Document
import Voxel
import Meshing
import Rendering
import Foundation

package struct PreviewPresentation {
    package let proposal: EditProposal
    package let shape: EntityShape?
    package let render: RenderPreview?
    package var pivot: SIMD3<Double>? = nil
    package init(proposal: EditProposal, shape: EntityShape?, render: RenderPreview?, pivot: SIMD3<Double>? = nil) {
        self.proposal = proposal
        self.shape = shape
        self.render = render
        self.pivot = pivot
    }
}
