import Formats
import Foundation
import Minecraft
import WorldModel

package struct BitmapGlyph: Sendable {
    package let texture: String
    package let origin: SIMD2<Float>
    package let pixels: SIMD2<Float>
    package let width: Float
    package let height: Float
    package let ascent: Float
    package let advance: Float
    package var offset: Float = 0
    package init(texture: String, origin: SIMD2<Float>, pixels: SIMD2<Float>, width: Float, height: Float, ascent: Float, advance: Float, offset: Float = 0) {
        self.texture = texture
        self.origin = origin
        self.pixels = pixels
        self.width = width
        self.height = height
        self.ascent = ascent
        self.advance = advance
        self.offset = offset
    }
}

package enum BitmapFont {
    package static func load(_ archive: ZipArchive, atlas: inout ObjectAtlas) throws -> [UInt32: BitmapGlyph] {
        var prepared = atlas
        try prepared.validate()
        var glyphs: [UInt32: BitmapGlyph] = [:]
        var visited = Set<String>()
        func load(_ id: String) throws {
            let resource = ResourceIdentifier(id)
            guard !resource.namespace.isEmpty, !resource.path.isEmpty else { throw WorldError.invalid("Invalid font resource name") }
            guard visited.insert(id).inserted, visited.count <= 32 else { return }
            guard let bytes = try archive.read("assets/\(resource.namespace)/font/\(resource.path).json"),
                let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any], let providers = root["providers"] as? [[String: Any]]
            else { return }
            for provider in providers {
                if provider["type"] as? String == "reference", let child = provider["id"] as? String {
                    try load(child)
                    continue
                }
                if provider["type"] as? String == "space", let advances = provider["advances"] as? [String: NSNumber] {
                    for (text, advance) in advances {
                        guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1, glyphs[scalar.value] == nil, advance.floatValue.isFinite
                        else { continue }
                        glyphs[scalar.value] = BitmapGlyph(
                            texture: "", origin: .zero, pixels: .zero, width: 0, height: 8, ascent: 7, advance: advance.floatValue)
                    }
                    continue
                }
                if provider["type"] as? String == "legacy_unicode", let sizes = provider["sizes"] as? String, let template = provider["template"] as? String,
                    let widths = try archive.read(FontRaster.resource(sizes, directory: "")), widths.count == 65536
                {
                    for code in 0..<65536 where widths[code] != 0 && glyphs[UInt32(code)] == nil {
                        let file = template.replacingOccurrences(of: "%s", with: String(format: "%02x", code >> 8))
                        let key = String(file.split(separator: ":").last ?? "").replacingOccurrences(of: ".png", with: "")
                        let left = Int(widths[code] >> 4)
                        let right = Int(widths[code] & 15)
                        guard right >= left, let tile = prepared.tiles[key] else { continue }
                        guard tile.size == SIMD2(256, 256) else { throw WorldError.invalid("Legacy Unicode font pages must be 256 × 256 pixels") }
                        let width = Float(right - left + 1)
                        glyphs[UInt32(code)] = BitmapGlyph(
                            texture: key, origin: SIMD2(Float((code & 15) * 16 + left), Float((code >> 4 & 15) * 16)), pixels: SIMD2(width, 16),
                            width: width / 2, height: 8, ascent: 7, advance: width / 2 + 1)
                    }
                    continue
                }
                if provider["type"] as? String == "unihex", let file = provider["hex_file"] as? String,
                    let data = try archive.read(FontRaster.resource(file, directory: ""))
                {
                    let extra = try FontRaster.unihex(data, overrides: provider["size_overrides"] as? [[String: Any]] ?? []).filter { glyphs[$0.code] == nil }
                    glyphs.merge(try FontRaster.append(extra, to: &prepared)) { old, _ in old }
                    continue
                }
                if provider["type"] as? String == "ttf", let file = provider["file"] as? String,
                    let data = try archive.read(FontRaster.resource(file, directory: "font"))
                {
                    let extra = try FontRaster.trueType(data, provider: provider).filter { glyphs[$0.code] == nil }
                    glyphs.merge(try FontRaster.append(extra, to: &prepared)) { old, _ in old }
                    continue
                }
                guard provider["type"] as? String == "bitmap", let file = provider["file"] as? String, let rows = provider["chars"] as? [String], !rows.isEmpty
                else { continue }
                let key = String(file.split(separator: ":").last ?? "").replacingOccurrences(of: ".png", with: "")
                guard let tile = prepared.tiles[key], let columns = rows.first?.unicodeScalars.count, columns > 0,
                    rows.allSatisfy({ $0.unicodeScalars.count == columns })
                else { continue }
                let cell = SIMD2(tile.size.x / Float(columns), tile.size.y / Float(rows.count))
                let height = (provider["height"] as? NSNumber)?.floatValue ?? 8
                let ascent = (provider["ascent"] as? NSNumber)?.floatValue ?? 7
                guard cell.x >= 1, cell.y >= 1, height > 0, height.isFinite, ascent.isFinite, cell.x <= 128, cell.y <= 128 else {
                    throw WorldError.invalid("Invalid bitmap font metrics")
                }
                let scale = height / cell.y
                guard (cell.x * scale + 1).isFinite else { throw WorldError.invalid("Invalid bitmap font advance") }
                for (y, row) in rows.enumerated() {
                    for (x, scalar) in row.unicodeScalars.enumerated() where scalar.value != 0 && glyphs[scalar.value] == nil {
                        let origin = SIMD2(Float(x) * cell.x, Float(y) * cell.y)
                        var width = 0
                        for column in (0..<Int(cell.x)).reversed() {
                            if (0..<Int(cell.y)).contains(where: { row in
                                let x = Int(tile.origin.x + origin.x) + column
                                let y = Int(tile.origin.y + origin.y) + row
                                return prepared.pixels[(x + y * prepared.width) * 4 + 3] > 0
                            }) {
                                width = column + 1
                                break
                            }
                        }
                        glyphs[scalar.value] = BitmapGlyph(
                            texture: key, origin: origin, pixels: SIMD2(Float(width), cell.y), width: Float(width) * scale, height: height, ascent: ascent,
                            advance: floor(Float(width) * scale + 0.5) + 1)
                    }
                }
            }
        }
        try load("minecraft:default")
        if glyphs[32] == nil { glyphs[32] = BitmapGlyph(texture: "font/ascii", origin: .zero, pixels: .zero, width: 0, height: 8, ascent: 7, advance: 4) }
        atlas = prepared
        return glyphs
    }
}
