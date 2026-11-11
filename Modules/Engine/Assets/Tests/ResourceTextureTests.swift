import Assets
import CoreGraphics
import Formats
import ImageIO
import TestSupport
import XCTest

final class ResourceTextureTests: XCTestCase {
    func testOriginalImagePreservesAnimationStripSizeAndPackPrecedence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "assets/minecraft/textures/block/water_still.png"
        let client = root.appendingPathComponent("client.jar")
        let pack = root.appendingPathComponent("pack.zip")
        try TestResources.archive([(path, png(width: 16, height: 64))]).data.write(to: client)
        let packedPNG = try png(width: 32, height: 96)
        try TestResources.archive([(path, packedPNG)]).data.write(to: pack)
        let before = try Data(contentsOf: pack)
        let original = try XCTUnwrap(ResourceTexture.load(["block/water_still"], archives: [client]).first)
        XCTAssertEqual(original.image.width, 16)
        XCTAssertEqual(original.image.height, 64)
        let overridden = try XCTUnwrap(ResourceTexture.load(["minecraft:block/water_still"], archives: [client, pack]).first)
        XCTAssertEqual(overridden.id, path)
        XCTAssertEqual(overridden.png, packedPNG)
        XCTAssertEqual(overridden.image.width, 32)
        XCTAssertEqual(overridden.image.height, 96)
        XCTAssertEqual(try Data(contentsOf: pack), before)
        XCTAssertThrowsError(try ResourceTexture.load(["foreign:block/water_still"], archives: [client]))
        XCTAssertThrowsError(try ResourceTexture.load(["minecraft:../water_still"], archives: [client]))
        XCTAssertThrowsError(try ResourceTexture.load(["block/water_still"], archives: [client], check: { throw CancellationError() }))
    }

    func testPixelSamplingUsesTopLeftCoordinatesAndPreservesTransparency() throws {
        let rgba: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 128, 64, 32, 128]
        let image = try XCTUnwrap(PixelImage.rgba(Data(rgba), width: 2, height: 2))
        XCTAssertEqual(TexturePixel.read(image, x: 0, y: 0)?.hex, "#FF0000FF")
        XCTAssertEqual(TexturePixel.read(image, x: 1, y: 0)?.hex, "#00FF00FF")
        XCTAssertEqual(TexturePixel.read(image, x: 0, y: 1)?.hex, "#0000FFFF")
        let transparent = try XCTUnwrap(TexturePixel.read(image, x: 1, y: 1))
        XCTAssertEqual(transparent.rgba.w, 128)
        XCTAssertLessThanOrEqual(abs(Int(transparent.rgba.x) - 128), 1)
        XCTAssertNil(TexturePixel.read(image, x: -1, y: 0))
        XCTAssertNil(TexturePixel.read(image, at: CGPoint(x: 5, y: 50), in: CGSize(width: 200, height: 100)))
        XCTAssertEqual(TexturePixel.read(image, at: CGPoint(x: 130, y: 80), in: CGSize(width: 200, height: 100))?.hex, "#80402080")
    }

    private func png(width: Int, height: Int) throws -> Data {
        let rgba = Data(repeating: 255, count: width * height * 4)
        let image = try XCTUnwrap(PixelImage.rgba(rgba, width: width, height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
