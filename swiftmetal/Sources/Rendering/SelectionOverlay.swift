import simd

struct SelectionOverlay: Sendable {
    let selection: BlockSelection
    let preview: Bool
    let erase: Bool
}

struct SelectionUniforms {
    var lower: SIMD4<Float>
    var upper: SIMD4<Float>
    var color: SIMD4<Float>

    init(_ overlay: SelectionOverlay,camera: SIMD3<Double>) {
        lower = SIMD4(SIMD3<Float>(overlay.selection.lower.vector-camera),0)
        upper = SIMD4(SIMD3<Float>(overlay.selection.upper.vector+SIMD3(repeating: 1)-camera),0)
        color = overlay.erase ? SIMD4(1,0.15,0.1,0.2) : SIMD4(1,0.85,0.12,overlay.preview ? 0.18 : 1)
    }
}
