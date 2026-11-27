import Assets
import XCTest

final class TextureMipmapsTests: XCTestCase {
    func testBlendPreservesMeanAlphaWhileCutoutKeepsCoverageForTheSamePixels() {
        let pixels = (0..<256).flatMap { i -> [UInt8] in [0, 255, 0, i % 16 % 2 == 0 && i / 16 % 2 == 0 ? 255 : 0] }
        XCTAssertTrue(TextureMipmaps.hasCutoutAlpha(pixels))
        let blend = TextureMipmaps.build(pixels, preserveCoverage: false)
        let cutout = TextureMipmaps.build(pixels, preserveCoverage: true)
        XCTAssertEqual(blend.first, pixels)
        XCTAssertEqual(cutout.first, pixels)
        XCTAssertEqual(blend.map(\.count), [1024, 256, 64, 16, 4])
        for level in blend.dropFirst() {
            XCTAssertTrue(stride(from: 3, to: level.count, by: 4).allSatisfy { level[$0] == 64 })
            XCTAssertTrue(stride(from: 0, to: level.count, by: 4).allSatisfy { Array(level[$0..<$0 + 3]) == [0, 255, 0] })
        }
        for level in cutout.dropFirst() {
            XCTAssertTrue(stride(from: 3, to: level.count, by: 4).allSatisfy { level[$0] >= 128 })
        }
    }

    func testTransparentColorsDoNotBleedAndNonBinaryAlphaDoesNotReceiveCoverageCorrection() {
        let pixels = (0..<256).flatMap { i -> [UInt8] in i % 4 == 0 ? [0, 255, 0, 128] : [255, 0, 255, 0] }
        XCTAssertFalse(TextureMipmaps.hasCutoutAlpha(pixels))
        let blend = TextureMipmaps.build(pixels, preserveCoverage: false)
        XCTAssertEqual(TextureMipmaps.build(pixels, preserveCoverage: true), blend)
        XCTAssertEqual(blend.last, [0, 255, 0, 32])
        for alpha: UInt8 in [0, 255] {
            let uniform = Array(repeating: [UInt8(0), UInt8(255), UInt8(0), alpha], count: 256).flatMap { $0 }
            XCTAssertFalse(TextureMipmaps.hasCutoutAlpha(uniform))
            XCTAssertEqual(TextureMipmaps.build(uniform, preserveCoverage: true), TextureMipmaps.build(uniform, preserveCoverage: false))
        }
    }
}
