import Assets
import Foundation
import MapsCore
import Meshing
import WorldModel
import XCTest

final class MapHistoryRasterTests: XCTestCase {
    func testBlockAndBiomeNamesCannotCollideInTheTextureCache() throws {
        let first = BlockState(name: "example:ab", properties: [:])
        let second = BlockState(name: "example:abc", properties: [:])
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: first.name, rgba: Array(repeating: [UInt8(255), 0, 0, 255], count: 256).flatMap { $0 }),
                TexturePixels(name: second.name, rgba: Array(repeating: [UInt8(0), 255, 0, 255], count: 256).flatMap { $0 }),
            ], layers: [first.name: 0, second.name: 1])
        var samples = Array(repeating: MapSurfaceSample(states: [first], biome: "cde:plains"), count: 256)
        samples[1] = MapSurfaceSample(states: [second], biome: "de:plains")
        let tile = MapOverviewColumn(
            address: .init(x: 0, z: 0), sections: [:], surface: Array(repeating: 0xffff_ffff, count: 256),
            heights: Array(repeating: 0, count: 256), samples: samples)
        let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 1, y: 0, z: 0)), projection: .top, mode: .surface, plane: 0)

        let frame = try MapHistoryRaster.build([tile], geometry: geometry, materials: materials, check: {})
        XCTAssertGreaterThan(frame.pixelScale, 1)
        let firstPixel = Array(frame.pixels.prefix(4))
        let secondOffset = frame.pixelScale * 4
        let secondPixel = Array(frame.pixels[secondOffset..<secondOffset + 4])
        XCTAssertGreaterThan(firstPixel[3], 0)
        XCTAssertGreaterThan(secondPixel[3], 0)
        XCTAssertNotEqual(firstPixel, secondPixel)
    }
}
