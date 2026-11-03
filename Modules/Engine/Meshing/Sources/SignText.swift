import Assets
import Formats
import Foundation
import Voxel
import WorldModel

package struct SignText {
    package let library: ObjectModels

    package func quads(state: BlockState, data: NBT, approximate: inout Set<String>) -> [ObjectQuad] {
        let name = state.name
        let hanging = name.contains("hanging_sign")
        let wall = name.contains("_wall_")
        let scale: Float = hanging ? 0.9 / 64 : 1 / 96
        let lineHeight: Float = hanging ? 9 : 10
        let maximumWidth: Float = hanging ? 60 : 90
        let centerY: Float = hanging ? 5 / 16 : 0.5 + 8 * (2 / 3) / 16 - (wall ? 5 / 16 : 0)
        let near: Float = hanging ? 7 / 16 : 0.5 - (2 / 3) / 16 + (wall ? 7 / 16 : 0)
        let far: Float = hanging ? 9 / 16 : 0.5 + (2 / 3) / 16
        guard !library.glyphs.isEmpty else { return [] }
        var result: [ObjectQuad] = []
        for (side, front) in [("front_text", true), ("back_text", false)] {
            var lines = data[side]?["messages"]?.items.compactMap(\.text) ?? []
            if front && lines.isEmpty { lines = (1...4).map { data["Text\($0)"]?.text ?? "" } }
            let color = data[side]?["color"]?.text ?? "black"
            let tint = BlockObjectDetails.dyes[BlockObjectDetails.colorNames.firstIndex(of: color) ?? 15]
            let direction: Float = front && !wall ? 1 : -1
            let z = (direction > 0 ? far : near) + direction * 0.08 / 16
            for (row, raw) in lines.prefix(4).enumerated() {
                let text = TextComponent.plainText(raw)
                let glyphs = text.unicodeScalars.prefix(128).compactMap { scalar -> BitmapGlyph? in
                    if let glyph = library.glyphs[scalar.value] { return glyph }
                    approximate.insert("Sign glyph: \(scalar)")
                    return library.glyphs[63]
                }
                let width = max(0, glyphs.reduce(Float(0)) { $0 + $1.advance } - 1)
                let step = scale * min(1, maximumWidth / max(1, width))
                var cursor = 0.5 - direction * width * step / 2
                let baseline = centerY + (2 - Float(row)) * lineHeight * scale
                for glyph in glyphs {
                    let top = baseline + (glyph.ascent - 7) * step
                    let left = cursor + direction * glyph.offset * step
                    let edge = left + direction * glyph.width * step
                    if glyph.width > 0 {
                        let points: [SIMD3<Float>] = [
                            SIMD3(left, top, z), SIMD3(edge, top, z), SIMD3(edge, top - glyph.height * step, z), SIMD3(left, top - glyph.height * step, z),
                        ]
                        let origin = glyph.origin
                        let extent = glyph.pixels
                        let uv = [origin, origin + SIMD2(extent.x, 0), origin + extent, origin + SIMD2(0, extent.y)]
                        result.append(ObjectQuad(points: points, uv: uv.map { library.atlas.uv($0, texture: glyph.texture) }, tint: tint))
                    }
                    cursor += direction * glyph.advance * step
                }
            }
        }
        return result
    }

    package init(library: ObjectModels) {
        self.library = library
    }
}
