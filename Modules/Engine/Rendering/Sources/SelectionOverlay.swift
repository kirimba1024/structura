import Meshing
import RenderStyle
import Voxel
import WorldModel
import simd

package typealias SelectionUniforms = RenderSelectionUniforms

extension RenderSelectionUniforms {
    package init(_ overlay: SelectionOverlay, camera: SIMD3<Double>) {
        let color: SIMD4<Float> =
            overlay.erase ? SIMD4(1, 0.25, 0.18, 0.2) : overlay.brush ? SIMD4(0.1, 0.8, 1, 0.18) : SIMD4(1, 0.85, 0.12, overlay.preview ? 0.18 : 1)
        self.init(box: overlay.outline, camera: camera, color: color)
        dashed = overlay.brush ? 1 : 0
    }

    package init(box: OutlineBox, camera: SIMD3<Double>, color: SIMD4<Float>) {
        self.init()
        lower = SIMD4(SIMD3<Float>(box.lower - camera), 0)
        upper = SIMD4(SIMD3<Float>(box.upper - camera), 0)
        self.color = color
    }
}

package struct EntityAura: Sendable {
    package let shape: EntityShape
    package var outlineSource: EntityShape { shape.outlineSource }
    package let selected: Bool
    package let followsPreview: Bool
    package init(shape: EntityShape, selected: Bool, followsPreview: Bool = false) {
        self.shape = shape
        self.selected = selected
        self.followsPreview = followsPreview
    }
}
