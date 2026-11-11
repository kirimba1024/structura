import Assets
import Formats
import Foundation
import WorldModel

extension EntityDisplay {
    static func text(_ data: NBT, library: ObjectModels) throws -> [ObjectQuad] {
        let raw = data["text"]?.text ?? ""
        guard raw.utf8.count <= 256 << 10 else { throw WorldError.invalid("Display text exceeds 256 KiB") }
        struct Letter {
            let scalar: Unicode.Scalar
            let color: UInt32
            let bold: Bool
            let italic: Bool
        }
        var letters: [Letter] = []
        let colors: [String: UInt32] = [
            "black": 0x000000, "dark_blue": 0x0000aa, "dark_green": 0x00aa00, "dark_aqua": 0x00aaaa,
            "dark_red": 0xaa0000, "dark_purple": 0xaa00aa, "gold": 0xffaa00, "gray": 0xaaaaaa,
            "dark_gray": 0x555555, "blue": 0x5555ff, "green": 0x55ff55, "aqua": 0x55ffff,
            "red": 0xff5555, "light_purple": 0xff55ff, "yellow": 0xffff55, "white": 0xffffff,
        ]
        @discardableResult
        func append(_ value: Any, color: UInt32 = 0xffffff, bold: Bool = false, italic: Bool = false, depth: Int = 0) throws -> (
            color: UInt32, bold: Bool, italic: Bool
        ) {
            guard depth < NBTLimits.maximumDepth else { throw WorldError.invalid("Display text is too deeply nested") }
            if let text = value as? String {
                guard text.unicodeScalars.count <= 4096 - letters.count else { throw WorldError.invalid("Display text exceeds 4,096 characters") }
                letters += text.unicodeScalars.map { Letter(scalar: $0, color: color, bold: bold, italic: italic) }
            } else if let values = value as? [Any] {
                var inherited = (color: color, bold: bold, italic: italic)
                for (index, child) in values.enumerated() {
                    let style = try append(child, color: inherited.color, bold: inherited.bold, italic: inherited.italic, depth: depth + 1)
                    if index == 0 { inherited = style }
                }
                return inherited
            } else if let fields = value as? [String: Any] {
                guard fields["translate"] == nil, fields["selector"] == nil, fields["score"] == nil, fields["nbt"] == nil,
                    fields["obfuscated"] as? Bool != true, fields["underlined"] as? Bool != true, fields["strikethrough"] as? Bool != true,
                    fields["font"] == nil || fields["font"] as? String == "minecraft:default"
                else { throw WorldError.invalid("This display text uses a component or font effect that cannot be rendered exactly") }
                var tint = color
                if let name = fields["color"] as? String {
                    guard let value = colors[name] ?? (name.hasPrefix("#") && name.count == 7 ? UInt32(name.dropFirst(), radix: 16) : nil) else {
                        throw WorldError.invalid("Unknown display text color: " + name)
                    }
                    tint = value
                }
                let bold = fields["bold"] as? Bool ?? bold
                let italic = fields["italic"] as? Bool ?? italic
                if let text = fields["text"] as? String { try append(text, color: tint, bold: bold, italic: italic, depth: depth + 1) }
                if let extra = fields["extra"] as? [Any] {
                    for child in extra { try append(child, color: tint, bold: bold, italic: italic, depth: depth + 1) }
                }
                return (tint, bold, italic)
            }
            return (color, bold, italic)
        }
        if let component = try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed) {
            try append(component)
        } else {
            try append(raw)
        }
        guard !letters.isEmpty else { return [] }
        guard data["see_through"]?.integer != 1 else { throw WorldError.invalid("See-through display text is not supported by this renderer") }
        let lineWidth = max(1, min(32_768, data["line_width"]?.integer ?? 200))
        let alignment = data["alignment"]?.text ?? "center"
        guard ["left", "center", "right"].contains(alignment) else { throw WorldError.invalid("Unknown display text alignment: " + alignment) }
        func glyph(_ letter: Letter) -> BitmapGlyph? { library.glyphs[letter.scalar.value] ?? library.glyphs[63] }
        func advance(_ letter: Letter) -> Float { (glyph(letter)?.advance ?? 0) + (letter.bold ? 1 : 0) }
        var lines: [[Letter]] = [[]]
        var widths: [Float] = [0]
        for letter in letters {
            if letter.scalar == "\n" {
                lines.append([])
                widths.append(0)
                continue
            }
            let width = advance(letter)
            if widths[widths.count - 1] + width > Float(lineWidth), !lines[lines.count - 1].isEmpty {
                if let space = lines[lines.count - 1].lastIndex(where: { $0.scalar == " " }) {
                    let remainder = Array(lines[lines.count - 1].suffix(from: space + 1))
                    lines[lines.count - 1].removeSubrange(space...)
                    widths[widths.count - 1] = lines[lines.count - 1].reduce(0) { $0 + advance($1) }
                    lines.append(remainder)
                    widths.append(remainder.reduce(0) { $0 + advance($1) })
                } else {
                    lines.append([])
                    widths.append(0)
                }
            }
            lines[lines.count - 1].append(letter)
            widths[widths.count - 1] += width
        }
        let width = widths.max() ?? 0
        let height = Float(lines.count * 10)
        let scale: Float = 0.025
        let alpha = UInt32(truncatingIfNeeded: data["text_opacity"]?.integer ?? 255) & 255
        func rgba(_ argb: UInt32) -> UInt32 { argb & 0xff00_ff00 | (argb >> 16 & 255) | (argb & 255) << 16 }
        let surface = SurfaceMaterial(alpha: .blend, cutoff: 0.1, shaded: false, hurtOverlay: false)
        var result: [ObjectQuad] = []
        let background = data["default_background"]?.integer == 1 ? UInt32(0x4000_0000) : UInt32(truncatingIfNeeded: data["background"]?.integer ?? 0x4000_0000)
        if background >> 24 != 0 {
            let uv = library.atlas.uv(SIMD2(repeating: 0.5), texture: ObjectAtlas.placeholderTexture, normalized: true)
            result.append(
                ObjectQuad(
                    points: [
                        SIMD3(-width / 2 * scale, -scale, 0), SIMD3((width / 2 + 1) * scale, -scale, 0),
                        SIMD3((width / 2 + 1) * scale, (height + 1) * scale, 0), SIMD3(-width / 2 * scale, (height + 1) * scale, 0),
                    ], uv: Array(repeating: uv, count: 4), tint: rgba(background), surface: surface))
        }
        for (lineIndex, line) in lines.enumerated() {
            var x = 1 - width / 2 + (alignment == "left" ? 0 : alignment == "right" ? width - widths[lineIndex] : (width - widths[lineIndex]) / 2)
            for letter in line {
                defer { x += advance(letter) }
                guard let glyph = glyph(letter), glyph.width > 0, !glyph.texture.isEmpty else { continue }
                let uv = [glyph.origin, glyph.origin + SIMD2(glyph.pixels.x, 0), glyph.origin + glyph.pixels, glyph.origin + SIMD2(0, glyph.pixels.y)]
                    .map { library.atlas.uv($0, texture: glyph.texture) }
                let top = height - Float(lineIndex * 10) - 7 + glyph.ascent
                for shadow in data["shadow"]?.integer == 1 ? [true, false] : [false] {
                    let shift: Float = shadow ? 1 : 0
                    let tint = shadow ? (letter.color & 0xfcfcfc) >> 2 : letter.color
                    for bold in letter.bold ? [Float(0), 1] : [Float(0)] {
                        let left = x + glyph.offset + shift + bold
                        let y = top - shift
                        let skew: Float = letter.italic ? 1 : 0
                        result.append(
                            ObjectQuad(
                                points: [
                                    SIMD3((left + skew) * scale, y * scale, shadow ? 0.0005 : 0.001),
                                    SIMD3((left + glyph.width + skew) * scale, y * scale, shadow ? 0.0005 : 0.001),
                                    SIMD3((left + glyph.width - skew) * scale, (y - glyph.height) * scale, shadow ? 0.0005 : 0.001),
                                    SIMD3((left - skew) * scale, (y - glyph.height) * scale, shadow ? 0.0005 : 0.001),
                                ], uv: uv, tint: rgba(alpha << 24 | tint), surface: surface))
                    }
                }
            }
        }
        return result
    }
}
