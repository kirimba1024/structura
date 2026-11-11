import XCTest

@testable import MapsCore

final class IsometricImageLayoutTests: XCTestCase {
    func testImageCoordinatesPreservePanZoomAndHeightInEveryTurn() throws {
        for turn in 0..<4 {
            let original = IsometricMapRegion(center: SIMD3(-166, 80, 148), span: 400, turn: turn, aspect: 1.6)
            let image = try XCTUnwrap(IsometricImageLayout(region: original, viewport: SIMD2(960, 600)))
            XCTAssertEqual(image.size, SIMD2(1200, 750))
            XCTAssertTrue(image.covers(original))
            let shifted = IsometricMapRegion(center: original.panned(SIMD2(0.08, -0.07)), span: 360, turn: turn, aspect: 1.6)
            let rect = try XCTUnwrap(image.rect(in: shifted))
            for point in [original.center, SIMD3(-120, 130, 160), SIMD3(-200, -20, 100)] {
                let uv = image.region.coordinates(point)
                let expected = shifted.coordinates(point)
                XCTAssertEqual(Double(rect.x) + uv.x * Double(rect.z), expected.x, accuracy: 1e-6)
                XCTAssertEqual(Double(rect.y) + uv.y * Double(rect.w), expected.y, accuracy: 1e-6)
            }
            XCTAssertTrue(image.covers(shifted))
            XCTAssertFalse(image.covers(IsometricMapRegion(center: original.center, span: 400, turn: turn + 1, aspect: 1.6)))
            XCTAssertFalse(image.covers(IsometricMapRegion(center: original.panned(SIMD2(1, 0)), span: 400, turn: turn, aspect: 1.6)))
        }
    }

    func testImageMemoryAndDimensionsStayBoundedForLargeAndNarrowWindows() throws {
        let region = IsometricMapRegion(center: .zero, span: 1024)
        let limit = 16 * 1024 * 1024
        for size in [SIMD2(3840, 2160), SIMD2(8000, 1000), SIMD2(8192, 1)] {
            let image = try XCTUnwrap(IsometricImageLayout(region: region, viewport: size, pixelLimit: limit))
            XCTAssertLessThanOrEqual(image.byteCount, limit * MemoryLayout<SIMD4<UInt8>>.stride)
            XCTAssertLessThanOrEqual(max(image.size.x, image.size.y), 8192)
            XCTAssertGreaterThan(min(image.size.x, image.size.y), 0)
            XCTAssertTrue(image.covers(region))
        }
        XCTAssertNil(IsometricImageLayout(region: region, viewport: .zero))
        XCTAssertNil(IsometricImageLayout(region: region, viewport: SIMD2(64, 64), pixelLimit: 0))
        XCTAssertNil(IsometricImageLayout(region: region, viewport: SIMD2(30000, 10000)))
        XCTAssertNil(IsometricImageLayout(region: region, viewport: SIMD2(1, 24000)))
        XCTAssertNil(IsometricImageLayout(region: region, viewport: SIMD2(8192, 8192)))
    }
}
