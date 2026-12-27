import Assets
import Minecraft

package enum SectionHalo {
    package static let border = 1
    package static let side = ChunkLayout.side + border * 2
    package static let layer = side * side
    package static let cells = layer * side
    package static let strides = [1, layer, side]
    package static let neighbors = [-1, 1, -layer, layer, -side, side]

    static let cornerOffsets: [[SIMD3<Int>]] = (0..<6).map { face in
        let axis = face / 2
        let tangents = axis == 0 ? [1, 2] : axis == 1 ? [0, 2] : [0, 1]
        return ModelGeometry.points(face, lo: .zero, hi: SIMD3(repeating: 1)).map { point in
            let a = strides[tangents[0]] * (point[tangents[0]] == 0 ? -1 : 1)
            let b = strides[tangents[1]] * (point[tangents[1]] == 0 ? -1 : 1)
            return SIMD3(a, b, a + b)
        }
    }

    static func sourceRange(_ delta: Int) -> Range<Int> {
        let offset = delta * ChunkLayout.side
        return max(0, -border - offset)..<min(ChunkLayout.side, ChunkLayout.side + border - offset)
    }
}
