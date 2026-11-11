import Analysis
import Assets
import Foundation
import WorldModel
import XCTest

final class IndexedColorPaletteTests: XCTestCase {
    func testUpTo255DistinctColorsRemainExactIncludingWhiteAndLowBitDifferences() {
        for count in [0, 1, 2, 255] {
            var colors = (0..<count).map { SIMD4<UInt8>(UInt8($0), UInt8(255 - $0), UInt8($0), 255) }
            if count > 0 { colors[0] = SIMD4(repeating: 255) }
            let histogram = Dictionary(uniqueKeysWithValues: colors.map { ($0, 1) })
            let palette = IndexedColorPalette(histogram: histogram)
            XCTAssertEqual(Set(palette.colors), Set(colors))
            XCTAssertEqual(palette.indices.count, count)
            for color in colors {
                let index = palette.indices[color]!
                XCTAssertGreaterThan(index, 0)
                XCTAssertEqual(palette.colors[Int(index) - 1], color)
            }
        }
    }

    func testOverflowUsesABoundedDeterministicPaletteAndTheNearestAvailableColor() {
        let colors: [SIMD4<UInt8>] = (0..<1024).map { i in
            let red = UInt8(i % 256)
            let green = UInt8(i / 256 * 64)
            let blue = UInt8((i * 37) % 256)
            return SIMD4(red, green, blue, 255)
        }
        let pairs = colors.enumerated().map { ($0.element, $0.offset % 7 + 1) }
        let palette = IndexedColorPalette(histogram: Dictionary(uniqueKeysWithValues: pairs))
        let reversed = IndexedColorPalette(histogram: Dictionary(uniqueKeysWithValues: pairs.reversed()))
        XCTAssertLessThanOrEqual(palette.colors.count, 255)
        XCTAssertEqual(palette.colors, reversed.colors)
        XCTAssertEqual(palette.indices, reversed.indices)
        XCTAssertEqual(palette.indices.count, colors.count)
        for color in colors {
            let index = Int(palette.indices[color]!) - 1
            XCTAssertTrue(palette.colors.indices.contains(index))
            let selected = error(color, palette.colors[index])
            XCTAssertTrue(palette.colors.allSatisfy { error(color, $0) >= selected })
        }
    }

    func testEncodedVOXKeepsExactColorsAtCapacityAndEveryVoxelAtOverflow() throws {
        for count in [1, 2, 255, 256, 257] {
            var colors: [SIMD4<UInt8>] = (0..<count).map { i in
                let red = UInt8(i % 256)
                let green = UInt8(i / 256 * 127)
                let blue = UInt8(255 - i % 256)
                return SIMD4(red, green, blue, 255)
            }
            if count == 1 { colors[0] = SIMD4(repeating: 255) }
            let names = (0..<count).map { "example:color_\($0)" }
            let materials = MaterialLibrary(
                textures: colors.enumerated().map { i, color in
                    TexturePixels(name: names[i], rgba: Array(repeating: [color.x, color.y, color.z, color.w], count: 256).flatMap { $0 })
                }, layers: Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, UInt16($0.offset)) }))
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(count, 1, 1), palette: names.map { .init(name: $0, properties: [:]) }, indices: (0..<count).map(UInt32.init),
                objects: [])
            let decoded = try read(VOXExport.encode(value, materials: materials))
            XCTAssertEqual(decoded.voxels.count, count)
            XCTAssertEqual(decoded.models, count <= 256 ? 1 : 2)
            XCTAssertTrue(decoded.voxels.allSatisfy { $0.color > 0 })
            for voxel in decoded.voxels {
                let source = colors[voxel.x]
                let exported = decoded.colors[Int(voxel.color) - 1]
                if count <= 255 { XCTAssertEqual(exported, source) } else { XCTAssertLessThanOrEqual(error(source, exported), 3) }
            }
        }
    }

    private func error(_ a: SIMD4<UInt8>, _ b: SIMD4<UInt8>) -> Int {
        (0..<4).reduce(0) { sum, c in
            let difference = Int(a[c]) - Int(b[c])
            return sum + difference * difference
        }
    }

    private func read(_ data: Data) throws -> (colors: [SIMD4<UInt8>], voxels: [(x: Int, color: UInt8)], models: Int) {
        func integer(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(data[at + $1]) << ($1 * 8) } }
        XCTAssertEqual(String(data: data[0..<4], encoding: .utf8), "VOX ")
        XCTAssertEqual(integer(4), 150)
        var cursor = 20
        var colors: [SIMD4<UInt8>] = []
        var voxels: [(x: Int, color: UInt8)] = []
        var model = 0
        while cursor < data.count {
            let name = String(data: data[cursor..<cursor + 4], encoding: .utf8)
            let length = integer(cursor + 4)
            let start = cursor + 12
            if name == "RGBA" {
                XCTAssertEqual(length, 1024)
                colors = (0..<256).map { i in
                    let p = start + i * 4
                    return SIMD4(data[p], data[p + 1], data[p + 2], data[p + 3])
                }
            } else if name == "XYZI" {
                let count = integer(start)
                XCTAssertEqual(length, 4 + count * 4)
                for i in 0..<count {
                    let at = start + 4 + i * 4
                    voxels.append((x: model * 256 + Int(data[at]), color: data[at + 3]))
                }
                model += 1
            }
            cursor += 12 + length + integer(cursor + 8)
        }
        XCTAssertEqual(cursor, data.count)
        return (colors, voxels, model)
    }
}
