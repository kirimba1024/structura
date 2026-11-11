import Analysis
import Assets
import CoreGraphics
import Foundation
import ImageIO
import WorldModel
import XCTest

final class USDZPixelTextureTests: XCTestCase {
    func testEnlargementKeepsExactPixelsAlphaAndOrientationAndSkipsUnusedTextures() throws {
        let pixels = pattern(width: 16, height: 16)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "used", rgba: pixels), TexturePixels(name: "unused", rgba: [])], layers: [:])
        let textures = try ExportImages.textures(materials, used: [0], pixelScale: 16)
        XCTAssertEqual(Set(textures.keys), [0])
        let expanded = try image(XCTUnwrap(textures[0]))
        XCTAssertEqual(expanded.width, 256)
        XCTAssertEqual(expanded.height, 256)
        try assertPixels(expanded, source: pixels, width: 16, height: 16, scale: 16)
    }

    func testSmallObjectAtlasScalesAsAWholeWithItsBorders() throws {
        let pixels = pattern(width: 5, height: 3)
        let textures = try ExportImages.textures(atlas(width: 5, height: 3, pixels: pixels), used: [-1], pixelScale: 16)
        let expanded = try image(XCTUnwrap(textures[-1]))
        XCTAssertEqual(expanded.width, 80)
        XCTAssertEqual(expanded.height, 48)
        try assertPixels(expanded, source: pixels, width: 5, height: 3, scale: 16)
    }

    func testEnlargementStopsAtTheSideLimitAndKeepsLargerOriginals() throws {
        for (width, height, scale) in [(128, 128, 16), (129, 128, 8), (1024, 1, 2), (1025, 1, 1), (1, 2049, 1)] {
            let pixels = pattern(width: width, height: height)
            let textures = try ExportImages.textures(atlas(width: width, height: height, pixels: pixels), used: [-1], pixelScale: 16)
            let expanded = try image(XCTUnwrap(textures[-1]))
            XCTAssertEqual(expanded.width, width * scale)
            XCTAssertEqual(expanded.height, height * scale)
            XCTAssertEqual(TexturePixel.rgba(expanded)?.prefix(4), Data(pixels.prefix(4)))
        }
    }

    func testManyUsedTexturesKeepTheDecodedEnlargementWithinBudget() throws {
        let pixels = pattern(width: 16, height: 16)
        let materials = MaterialLibrary(textures: (0..<512).map { TexturePixels(name: "texture-\($0)", rgba: pixels) }, layers: [:])
        let textures = try ExportImages.textures(materials, used: Set(0..<512), pixelScale: 16)
        XCTAssertEqual(textures.count, 512)
        var decodedBytes = 0
        for bytes in textures.values {
            let image = try image(bytes)
            XCTAssertEqual(image.width, 128)
            XCTAssertEqual(image.height, 128)
            decodedBytes += image.width * image.height * 4
        }
        XCTAssertLessThanOrEqual(decodedBytes, 64 << 20)
    }

    func testInvalidDimensionsRGBAAndScalesFailBeforeExpansion() throws {
        for (width, height, pixels) in [(0, 1, [UInt8]()), (-1, 1, []), (Int.max, 1, []), (1, Int.max, []), (2, 2, [0, 0, 0, 255])] {
            XCTAssertThrowsError(try ExportImages.textures(atlas(width: width, height: height, pixels: pixels), used: [-1], pixelScale: 16))
        }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "short", rgba: [UInt8](repeating: 0, count: 1020))], layers: [:])
        XCTAssertThrowsError(try ExportImages.textures(materials, used: [0], pixelScale: 16))
        for scale in [0, -1] { XCTAssertThrowsError(try ExportImages.textures(materials, used: [0], pixelScale: scale)) }
        let tiny = atlas(width: 1, height: 1, pixels: [255, 0, 0, 255])
        let textures = try ExportImages.textures(tiny, used: [-1], pixelScale: Int.max)
        let expanded = try image(XCTUnwrap(textures[-1]))
        XCTAssertLessThanOrEqual(expanded.width, 2048)
        XCTAssertEqual(expanded.height, expanded.width)
    }

    func testNativeTexturesAndOpacityKeepTheirOriginalDimensions() throws {
        let pixels = pattern(width: 16, height: 16)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "source", rgba: pixels)], layers: [:])
        let original = try image(XCTUnwrap(ExportImages.textures(materials, used: [0])[0]))
        try assertPixels(original, source: pixels, width: 16, height: 16, scale: 1)
        let opacity = try image(XCTUnwrap(ExportImages.textures(materials, used: [0], opacity: true)[0]))
        XCTAssertEqual(opacity.width, 16)
        XCTAssertEqual(opacity.height, 16)
        let alpha = stride(from: 3, to: pixels.count, by: 4).flatMap { [pixels[$0], pixels[$0], pixels[$0], UInt8(255)] }
        try assertPixels(opacity, source: alpha, width: 16, height: 16, scale: 1)
    }

    func testMeasureTextureEncodingCost() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE"] == "1", "Explicit export measurement")
        let pixels = pattern(width: 16, height: 16)
        for count in [1, 64, 512] {
            let materials = MaterialLibrary(textures: (0..<count).map { TexturePixels(name: "texture-\($0)", rgba: pixels) }, layers: [:])
            for scale in [1, 16] {
                let started = ProcessInfo.processInfo.systemUptime
                let textures = try ExportImages.textures(materials, used: Set(0..<count), pixelScale: scale)
                let milliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
                let first = try image(XCTUnwrap(textures[0]))
                let pngBytes = textures.values.reduce(0) { $0 + $1.count }
                let decodedBytes = first.width * first.height * 4 * count
                print(
                    "USDZ_TEXTURE_COST count=\(count) requestedScale=\(scale) side=\(first.width) ms=\(milliseconds) "
                        + "pngBytes=\(pngBytes) decodedBytes=\(decodedBytes)")
            }
        }
    }

    private func image(_ data: Data) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func assertPixels(_ image: CGImage, source: [UInt8], width: Int, height: Int, scale: Int, file: StaticString = #filePath, line: UInt = #line) throws
    {
        XCTAssertEqual(image.width, width * scale, file: file, line: line)
        XCTAssertEqual(image.height, height * scale, file: file, line: line)
        let actual = try XCTUnwrap(TexturePixel.rgba(image), file: file, line: line)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let target = (x + y * image.width) * 4
                let offset = (x / scale + y / scale * width) * 4
                guard actual[target..<target + 4].elementsEqual(source[offset..<offset + 4]) else {
                    return XCTFail("Different pixel at \(x), \(y)", file: file, line: line)
                }
            }
        }
    }

    private func pattern(width: Int, height: Int) -> [UInt8] {
        let colors: [[UInt8]] = [[255, 0, 0, 255], [0, 255, 0, 128], [0, 0, 255, 255], [0, 0, 0, 0]]
        return (0..<width * height).flatMap { colors[($0 % width + ($0 / width) * 3) % colors.count] }
    }

    private func atlas(width: Int, height: Int, pixels: [UInt8]) -> MaterialLibrary {
        let atlas = ObjectAtlas(width: width, height: height, pixels: pixels, tiles: [:])
        let objects = ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data(), version: "1.21.1",
            creatures: [:], models: [:], blocks: [:], bakedBlocks: [:], properties: [:])
        return MaterialLibrary(textures: [], layers: [:], objects: objects)
    }
}
