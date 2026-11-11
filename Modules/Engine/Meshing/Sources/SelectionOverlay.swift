import WorldModel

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

    package init(lower: SIMD3<Double>, upper: SIMD3<Double>) {
        self.lower = lower
        self.upper = upper
    }
    package init(_ selection: BlockSelection) {
        lower = selection.lower.vector
        upper = selection.upper.vector + SIMD3(repeating: 1)
    }
}
