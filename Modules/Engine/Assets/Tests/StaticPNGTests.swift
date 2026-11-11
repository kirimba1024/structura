import Assets
import CoreGraphics
import Foundation
import ImageIO
import TestSupport
import XCTest

final class StaticPNGTests: XCTestCase {
    func testEntityIconsAndArtworkKeepTheirDifferentAlphaRounding() throws {
        var pixels: [UInt8] = []
        for index in 0..<128 {
            let pixel: [UInt8] = [UInt8(index), UInt8(255 - index), UInt8(index * 7 % 256), 128]
            pixels.append(contentsOf: pixel)
        }
        let data = try encoded(pixels, width: 128, height: 1)
        let archive = try TestResources.archive([("assets/journeymap/icon/entity/example/test.png", data)])
        let loaded = try ObjectIcons.load(archive)
        XCTAssertTrue(loaded.issues.isEmpty)
        let icon = try XCTUnwrap(loaded.icons["example:test"])
        let artwork = try ClientArtwork.png(data)
        XCTAssertNotEqual(icon.pixels, artwork.pixels)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            XCTAssertEqual(icon.pixels[offset + 3], 128)
            XCTAssertEqual(artwork.pixels[offset + 3], 128)
            for channel in 0..<3 {
                let down = Int(icon.pixels[offset + channel])
                XCTAssertTrue((down...(down + 1)).contains(Int(artwork.pixels[offset + channel])))
            }
        }
    }

    func testEachCallerKeepsItsDimensionsByteLimitsAndVisibleErrors() throws {
        let small = try encoded([200, 60, 20, 255], width: 1, height: 1)
        let large = try encoded([UInt8](repeating: 255, count: 129 * 4), width: 129, height: 1)
        let path = "assets/journeymap/icon/entity/example/large.png"
        let loaded = try ObjectIcons.load(
            TestResources.archive([(path, large), ("assets/journeymap/icon/entity/example/small.png", small)]))
        XCTAssertNil(loaded.icons["example:large"])
        XCTAssertEqual(loaded.icons["example:small"]?.pixels, [200, 60, 20, 255])
        XCTAssertEqual(loaded.issues.count, 1)
        XCTAssertTrue(loaded.issues[0].contains(path))
        XCTAssertTrue(loaded.issues[0].contains("128 by 128"))
        XCTAssertEqual(try ClientArtwork.png(large, byteBudget: 129 * 4).width, 129)
        XCTAssertThrowsError(try ClientArtwork.png(large, byteBudget: 129 * 4 - 1))
        XCTAssertThrowsError(try ClientArtwork.png(large, maximumWidth: 128))
        XCTAssertThrowsError(try ClientArtwork.png(small + Data(count: (256 << 10) + 1 - small.count)))
        XCTAssertNil(PixelImage.png(small, maximumWidth: 0, maximumHeight: 1, byteBudget: 4))
        XCTAssertNil(PixelImage.png(small, maximumWidth: 1, maximumHeight: 0, byteBudget: 4))
        XCTAssertNil(PixelImage.png(small, maximumWidth: 1, maximumHeight: 1, byteBudget: -1))
    }

    func testStaticPNGRejectsOtherFormatsAndIncompleteData() throws {
        let gif = try encoded([255, 0, 0, 255], width: 1, height: 1, type: "com.compuserve.gif")
        let png = try encoded([255, 0, 0, 255], width: 1, height: 1)
        for data in [gif, Data(png.prefix(24)), Data()] {
            XCTAssertNil(PixelImage.png(data, maximumWidth: 128, maximumHeight: 128, byteBudget: 128 * 128 * 4))
            XCTAssertThrowsError(try ClientArtwork.png(data))
            let result = try ObjectIcons.load(TestResources.archive([("assets/journeymap/icon/entity/example/invalid.png", data)]))
            XCTAssertTrue(result.icons.isEmpty)
            XCTAssertEqual(result.issues.count, 1)
        }
    }

    private func encoded(_ pixels: [UInt8], width: Int, height: Int, type: String = "public.png") throws -> Data {
        let image = try XCTUnwrap(PixelImage.rgba(Data(pixels), width: width, height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
