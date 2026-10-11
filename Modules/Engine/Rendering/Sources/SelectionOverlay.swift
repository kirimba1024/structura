import Voxel
import Meshing
import WorldModel
import simd

package struct SelectionOverlay: Sendable {
    package let selection: BlockSelection
    package let preview: Bool
    package let erase: Bool
    package var brush = false
    package var showsBounds = true
    package var box: OutlineBox? = nil
    package var outline: OutlineBox { box ?? OutlineBox(selection) }
    package init(selection: BlockSelection, preview: Bool, erase: Bool, brush: Bool = false, showsBounds: Bool = true, box: OutlineBox? = nil) {
        self.selection = selection
        self.preview = preview
        self.erase = erase
        self.brush = brush
        self.showsBounds = showsBounds
        self.box = box
    }
}

package struct OutlineBox: Equatable, Sendable {
    package let lower: SIMD3<Double>
    package let upper: SIMD3<Double>

    package init(lower: SIMD3<Double>,upper: SIMD3<Double>) { self.lower = lower; self.upper = upper }
    package init(_ selection: BlockSelection) { lower = selection.lower.vector; upper = selection.upper.vector+SIMD3(repeating: 1) }
}

package struct SelectionUniforms {
    package var lower: SIMD4<Float>
    package var upper: SIMD4<Float>
    package var color: SIMD4<Float>

    package init(_ overlay: SelectionOverlay,camera: SIMD3<Double>) {
        let color: SIMD4<Float> = overlay.erase ? SIMD4(1,0.25,0.18,0.2) : overlay.brush ? SIMD4(0.1,0.8,1,0.18) : SIMD4(1,0.85,0.12,overlay.preview ? 0.18 : 1)
        self.init(box: overlay.outline,camera: camera,color: color)
        upper.w = overlay.brush ? 1 : 0
    }

    package init(box: OutlineBox,camera: SIMD3<Double>,color: SIMD4<Float>) {
        lower = SIMD4(SIMD3<Float>(box.lower-camera),0)
        upper = SIMD4(SIMD3<Float>(box.upper-camera),0)
        self.color = color
    }
}

package struct EntityAura: Sendable {
    package let shape: EntityShape
    package let selected: Bool
    package init(shape: EntityShape, selected: Bool) {
        self.shape = shape
        self.selected = selected
    }
}
