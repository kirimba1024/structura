import Document
import Foundation
import Meshing
import Voxel
import WorldModel

package struct PreviewPresentation {
    package enum Source {
        case edit
        case brushHover(BrushHoverKey)
        case stampHover
    }

    package let proposal: EditProposal
    package let shape: EntityShape?
    package let render: PreparedPreview?
    package let edit: PreparedDocumentEdit?
    package internal(set) var acceptedRevision: UInt64? = nil
    package let generation: UInt64?
    package var pivot: SIMD3<Double>? = nil
    package let inspection: BlockClipboard?
    package let isPlacementBody: Bool
    package let awaitingSurface: Bool
    package let source: Source
    package var brushHover: BrushHoverKey? {
        if case .brushHover(let key) = source { return key }
        return nil
    }
    package var isHover: Bool {
        if case .edit = source { return false }
        return true
    }
    package init(
        proposal: EditProposal, shape: EntityShape?, render: PreparedPreview?, pivot: SIMD3<Double>? = nil, edit: PreparedDocumentEdit? = nil,
        generation: UInt64? = nil, inspection: BlockClipboard? = nil, isPlacementBody: Bool = false, awaitingSurface: Bool = false,
        source: Source = .edit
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
        self.source = source
    }
}
