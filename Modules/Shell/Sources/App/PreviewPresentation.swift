import Document
import Voxel
import Meshing
import Rendering
import Foundation

struct PreviewPresentation {
    let proposal: EditProposal
    let shape: EntityShape?
    let render: RenderPreview?
    var pivot: SIMD3<Double>? = nil
}
