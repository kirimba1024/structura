import simd

struct SelectionOverlay: Sendable {
    let selection: BlockSelection
    let preview: Bool
    let erase: Bool
}

struct OutlineBox: Equatable, Sendable {
    let lower: SIMD3<Double>
    let upper: SIMD3<Double>

    init(lower: SIMD3<Double>,upper: SIMD3<Double>) { self.lower = lower; self.upper = upper }
    init(_ selection: BlockSelection) { lower = selection.lower.vector; upper = selection.upper.vector+SIMD3(repeating: 1) }
}

struct SelectionUniforms {
    var lower: SIMD4<Float>
    var upper: SIMD4<Float>
    var color: SIMD4<Float>

    init(_ overlay: SelectionOverlay,camera: SIMD3<Double>) {
        self.init(box: OutlineBox(overlay.selection),camera: camera,color: overlay.erase ? SIMD4(1,0.15,0.1,0.2) : SIMD4(1,0.85,0.12,overlay.preview ? 0.18 : 1))
    }

    init(box: OutlineBox,camera: SIMD3<Double>,color: SIMD4<Float>) {
        lower = SIMD4(SIMD3<Float>(box.lower-camera),0)
        upper = SIMD4(SIMD3<Float>(box.upper-camera),0)
        self.color = color
    }
}
