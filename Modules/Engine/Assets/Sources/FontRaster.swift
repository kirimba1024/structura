import CoreGraphics
import CoreText
import Formats
import Foundation
import Minecraft
import WorldModel

package struct RasterGlyph {
    package let code: UInt32
    package let width: Int
    package let height: Int
    package let alpha: [UInt8]
    package let ascent: Float
    package let advance: Float
    package let scale: Float
    package var offset: Float = 0
    package init(code: UInt32, width: Int, height: Int, alpha: [UInt8], ascent: Float, advance: Float, scale: Float, offset: Float = 0) {
        self.code = code
        self.width = width
        self.height = height
        self.alpha = alpha
        self.ascent = ascent
        self.advance = advance
        self.scale = scale
        self.offset = offset
    }
}

package enum FontRaster {
    package static func resource(_ id: String, directory: String) -> String {
        let resource = ResourceIdentifier(id)
        return "assets/\(resource.namespace)/\(directory.isEmpty ? "" : directory+"/")\(resource.path)"
    }

    package static func unihex(_ data: Data, overrides: [[String: Any]]) throws -> [RasterGlyph] {
        let archive = try ZipArchive(data: data)
        var result: [RasterGlyph] = []
        for name in archive.entries.keys.sorted() where name.hasSuffix(".hex") {
            guard let bytes = try archive.read(name), let text = String(data: bytes, encoding: .utf8) else { throw WorldError.invalid("Invalid Unihex font") }
            for line in text.split(whereSeparator: \.isNewline) {
                let fields = line.split(separator: ":")
                guard fields.count == 2, let code = UInt32(fields[0], radix: 16), Unicode.Scalar(code) != nil else {
                    throw WorldError.invalid("Invalid Unihex glyph")
                }
                let hex = Array(fields[1].utf8)
                let width = hex.count / 4
                guard [8, 16, 24, 32].contains(width), hex.count == width * 4 else { throw WorldError.invalid("Invalid Unihex bitmap") }
                var pixels = [UInt8](repeating: 0, count: width * 16)
                var left = width
                var right = -1
                for (i, byte) in hex.enumerated() {
                    let digit: UInt8
                    switch byte {
                    case 48...57: digit = byte - 48
                    case 65...70: digit = byte - 55
                    case 97...102: digit = byte - 87
                    default: throw WorldError.invalid("Invalid Unihex digit")
                    }
                    for bit in 0..<4 where digit & (8 >> bit) != 0 {
                        let p = i * 4 + bit
                        pixels[p] = 255
                        left = min(left, p % width)
                        right = max(right, p % width)
                    }
                }
                for override in overrides {
                    let start = (override["from"] as? String)?.unicodeScalars.first?.value
                    let end = (override["to"] as? String)?.unicodeScalars.first?.value
                    if let start, let end, start <= end, (start...end).contains(code), let l = override["left"] as? Int, let r = override["right"] as? Int {
                        left = l
                        right = r
                        break
                    }
                }
                if right < left {
                    left = 0
                    right = width - 1
                }
                guard left >= 0, right < width else { throw WorldError.invalid("Invalid Unihex bounds") }
                let cropped = (0..<16).flatMap { row in Array(pixels[(row * width + left)...(row * width + right)]) }
                result.append(
                    RasterGlyph(
                        code: code, width: right - left + 1, height: 16, alpha: cropped, ascent: 7, advance: Float(right - left + 1) / 2 + 1, scale: 0.5))
                guard result.count <= 131072 else { throw WorldError.invalid("Font exceeds its glyph budget") }
            }
        }
        return result
    }

    package static func trueType(_ data: Data, provider: [String: Any]) throws -> [RasterGlyph] {
        guard let source = CGDataProvider(data: data as CFData), let graphics = CGFont(source) else { throw WorldError.invalid("Invalid TrueType font") }
        let size = (provider["size"] as? NSNumber)?.doubleValue ?? 11
        let oversample = (provider["oversample"] as? NSNumber)?.doubleValue ?? 1
        guard size > 0, size <= 64, oversample >= 1, oversample <= 4 else { throw WorldError.invalid("Invalid TrueType font size") }
        let font = CTFontCreateWithGraphicsFont(graphics, size * oversample, nil, nil)
        let skipped = Set((provider["skip"] as? String ?? "").unicodeScalars.map(\.value))
        let shift = (provider["shift"] as? [NSNumber])?.map(\.floatValue) ?? [0, 0]
        guard shift.allSatisfy(\.isFinite) else { throw WorldError.invalid("Invalid TrueType font shift") }
        var result: [RasterGlyph] = []
        for code in UInt32(0)...0xffff where !(0xd800...0xdfff).contains(code) && !skipped.contains(code) {
            var character = UniChar(code)
            var glyph = CGGlyph()
            guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1), glyph != 0 else { continue }
            var advance = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
            let rect = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, nil, 1).integral
            guard [rect.minX, rect.minY, rect.maxX, rect.maxY, advance.width].allSatisfy(\.isFinite),
                rect.width >= 0, rect.width <= 256, rect.height >= 0, rect.height <= 256
            else {
                throw WorldError.invalid("TrueType glyph exceeds its raster budget")
            }
            let width = max(1, Int(rect.width))
            let height = max(1, Int(rect.height))
            var alpha = [UInt8](repeating: 0, count: width * height)
            let valid = alpha.withUnsafeMutableBytes { buffer in
                guard
                    let context = CGContext(
                        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)
                else { return false }
                context.setFillColor(gray: 1, alpha: 1)
                var position = CGPoint(x: -rect.minX, y: -rect.minY)
                CTFontDrawGlyphs(font, &glyph, &position, 1, context)
                return true
            }
            guard valid else { throw WorldError.invalid("Unable to rasterize font") }
            result.append(
                RasterGlyph(
                    code: code, width: width, height: height, alpha: alpha, ascent: Float(rect.maxY / oversample) - (shift.count > 1 ? shift[1] : 0),
                    advance: Float(advance.width / oversample), scale: Float(1 / oversample), offset: Float(rect.minX / oversample) + (shift.first ?? 0)))
        }
        return result
    }

    package static func append(_ glyphs: [RasterGlyph], to atlas: inout ObjectAtlas) throws -> [UInt32: BitmapGlyph] {
        guard !glyphs.isEmpty else { return [:] }
        try atlas.validate()
        guard atlas.width >= 3, glyphs.count <= 131072 else {
            throw WorldError.invalid("Invalid font atlas dimensions")
        }
        var tiles = atlas.tiles
        var result: [UInt32: BitmapGlyph] = [:]
        var placements: [(RasterGlyph, Int, Int)] = []
        var x = 1
        var y = Int(atlas.tiles.values.map { $0.origin.y + $0.size.y }.max() ?? 0) + 2
        var row = 0
        for glyph in glyphs {
            guard (1...min(256, atlas.width - 2)).contains(glyph.width), (1...256).contains(glyph.height),
                glyph.alpha.count == glyph.width * glyph.height,
                [
                    glyph.ascent, glyph.advance, glyph.scale, glyph.offset, Float(glyph.width) * glyph.scale,
                    Float(glyph.height) * glyph.scale,
                ].allSatisfy(\.isFinite), glyph.scale > 0
            else {
                throw WorldError.invalid("Invalid raster glyph")
            }
            if x + glyph.width + 1 > atlas.width {
                x = 1
                y += row + 2
                row = 0
            }
            placements.append((glyph, x, y))
            x += glyph.width + 2
            row = max(row, glyph.height)
        }
        var height = atlas.height
        while height < y + row + 1 { height *= 2 }
        guard height <= 16384, atlas.width * height * 4 <= 128 << 20 else { throw WorldError.invalid("Fonts exceed the 128 MiB object atlas budget") }
        var pixels = atlas.pixels
        pixels += [UInt8](repeating: 0, count: (height - atlas.height) * atlas.width * 4)
        for (glyph, x, y) in placements {
            let key = "font/generated/\(glyph.code)"
            tiles[key] = AtlasTile(origin: SIMD2(Float(x), Float(y)), size: SIMD2(Float(glyph.width), Float(glyph.height)))
            for dy in 0..<glyph.height {
                for dx in 0..<glyph.width {
                    let p = (x + dx + (y + dy) * atlas.width) * 4
                    pixels[p] = 255
                    pixels[p + 1] = 255
                    pixels[p + 2] = 255
                    pixels[p + 3] = glyph.alpha[dx + dy * glyph.width]
                }
            }
            result[glyph.code] = BitmapGlyph(
                texture: key, origin: .zero, pixels: SIMD2(Float(glyph.width), Float(glyph.height)), width: Float(glyph.width) * glyph.scale,
                height: Float(glyph.height) * glyph.scale, ascent: glyph.ascent, advance: glyph.advance, offset: glyph.offset)
        }
        atlas = ObjectAtlas(width: atlas.width, height: height, pixels: pixels, tiles: tiles)
        return result
    }
}
