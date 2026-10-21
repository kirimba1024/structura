import Assets
import Formats
import TestSupport
import XCTest
import CoreGraphics
import ImageIO

final class ResourceTextureTests: XCTestCase {
    func testOriginalImagePreservesAnimationStripSizeAndPackPrecedence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "assets/minecraft/textures/block/water_still.png"
        let client = root.appendingPathComponent("client.jar"),pack = root.appendingPathComponent("pack.zip")
        try TestResources.archive([(path,png(width: 16,height: 64))]).data.write(to: client)
        try TestResources.archive([(path,png(width: 32,height: 96))]).data.write(to: pack)
        let before = try Data(contentsOf: pack)
        let original = try XCTUnwrap(ResourceTexture.load(["block/water_still"],archives: [client]).first)
        XCTAssertEqual(original.image.width,16); XCTAssertEqual(original.image.height,64)
        let overridden = try XCTUnwrap(ResourceTexture.load(["minecraft:block/water_still"],archives: [client,pack]).first)
        XCTAssertEqual(overridden.id,path)
        XCTAssertEqual(overridden.image.width,32); XCTAssertEqual(overridden.image.height,96)
        XCTAssertEqual(try Data(contentsOf: pack),before)
        XCTAssertThrowsError(try ResourceTexture.load(["foreign:block/water_still"],archives: [client]))
        XCTAssertThrowsError(try ResourceTexture.load(["minecraft:../water_still"],archives: [client]))
        XCTAssertThrowsError(try ResourceTexture.load(["block/water_still"],archives: [client],check: { throw CancellationError() }))
    }

    private func png(width: Int,height: Int) throws -> Data {
        let rgba = Data(repeating: 255,count: width*height*4)
        let image = try XCTUnwrap(PixelImage.rgba(rgba,width: width,height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data,"public.png" as CFString,1,nil))
        CGImageDestinationAddImage(destination,image,nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
