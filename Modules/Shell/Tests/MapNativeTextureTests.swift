import Assets
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapNativeTextureTests: XCTestCase {
    func testNativeTextureKeepsAllSixteenRowsAndColumnsWithoutRasterGaps() throws {
        let materials = gradientMaterials()
        let state = BlockState(name: "minecraft:stone", properties: [:])
        let cache = MapTileCache()
        let tile = try cache.tile([MapTileKey(state: state, biome: "minecraft:plains")], projection: .north, materials: materials)
        XCTAssertEqual(tile.width, 16)
        XCTAssertTrue(stride(from: 3, to: 1024, by: 4).allSatisfy { tile.pixels[$0] == 255 })
        for y in 0..<16 { XCTAssertEqual(Set((0..<16).map { tile.pixels[($0 + y * 16) * 4] }).count, 16) }
        XCTAssertEqual(Set((0..<16).map { tile.pixels[$0 * 16 * 4 + 1] }).count, 16)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 0, y: 0, z: 0)), projection: .north, mode: .slice, plane: 0)
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: 1, pixels: Data([128, 128, 128, 255]), loaded: 1, total: 1,
            geometry: geometry, textures: MapTextureGrid(indices: [1], tiles: [tile]))
        let image = try renderer.snapshot(frame: frame, region: frame.region, width: 16, height: 16)
        for i in image.pixels.indices { XCTAssertEqual(Double(image.pixels[i]), Double(tile.pixels[i]), accuracy: 1) }
    }

    func testTerrainCoverageFollowsTheDisplayedTileAtNativeAndMinifiedScales() throws {
        let renderer = try MapMetalRenderer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
        let geometry = MapGeometry(bounds: .init(.zero, .zero), projection: .west, mode: .slice, plane: 0)
        let tile = RasterImage(
            width: 16, height: 16, pixels: (0..<256).flatMap { i in [UInt8(220), 20, 60, i % 16 < 8 ? 0 : 255] })
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: 1, pixels: Data([70, 100, 160, 255]), loaded: 1, total: 1,
            geometry: geometry, depths: [0], textures: MapTextureGrid(indices: [1], tiles: [tile]))
        for size in [2, 16] {
            let image = try renderer.snapshot(frame: frame, region: frame.region, width: size, height: size)
            XCTAssertNotEqual(image.pixels[0], image.pixels[(size - 1) * 4])
            XCTAssertFalse(frame.containsTerrain(x: 0.25, z: 0.5, texturePixelsPerCell: Double(size)))
            XCTAssertTrue(frame.containsTerrain(x: 0.75, z: 0.5, texturePixelsPerCell: Double(size)))
        }
        XCTAssertTrue(frame.containsTerrain(x: 0.25, z: 0.5))
        XCTAssertTrue(frame.containsTerrain(x: 0.25, z: 0.5, texturePixelsPerCell: 0.5))
    }

    func testStackedWaterFillsTheLowerBlockInsteadOfRepeatingItsSurfaceGap() throws {
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "water_still", rgba: Array(repeating: [UInt8(200), 220, 255, 255], count: 256).flatMap { $0 })],
            layers: ["water_still": 0])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 3, 1), palette: [water], indices: Array(repeating: 0, count: 6), objects: [])
        let columns = try ClipboardColumns.build(value, at: .init(x: 0, y: 0, z: 0))
        let geometry = MapGeometry(bounds: value.selection(at: .init(x: 0, y: 0, z: 0)), projection: .north, mode: .slice, plane: 0)
        let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        let grid = try XCTUnwrap(MapTextureGrid.build(map, geometry: geometry, columns: columns, materials: materials, cache: MapTileCache(), check: {}))
        for y in 1..<3 {
            for x in 0..<2 {
                let tile = grid.tiles[Int(grid.indices[x + y * 2]) - 1]
                XCTAssertTrue(stride(from: 3, to: 1024, by: 4).allSatisfy { tile.pixels[$0] > 0 }, "Submerged block at row \(y) has a gap")
            }
        }
    }

    func testZoomReusesGPUImagesAndMinificationAveragesTextureLines() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 3, y: 3, z: 0)), projection: .north, mode: .slice, plane: 0)
        let stripes = RasterImage(width: 16, height: 16, pixels: (0..<256).flatMap { i in [UInt8(i / 16 % 2 == 0 ? 200 : 40), 80, 120, 255] })
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: 4, pixels: Data(Array(repeating: [UInt8(130), 80, 120, 255], count: 16).flatMap { $0 }), loaded: 1, total: 1,
            geometry: geometry, textures: MapTextureGrid(indices: Array(repeating: 1, count: 16), tiles: [stripes]))
        let image = try renderer.snapshot(frame: frame, region: frame.region, width: 8, height: 8)
        let red = stride(from: 0, to: image.pixels.count, by: 4).map { image.pixels[$0] }
        XCTAssertLessThanOrEqual(Int(red.max()!) - Int(red.min()!), 1)
        XCTAssertGreaterThan(red[0], 80)
        XCTAssertLessThan(red[0], 180)
        for span in [2.0, 4, 8, 16, 64, 4] {
            _ = try renderer.snapshot(frame: frame, region: MapViewRegion(center: frame.region.center, span: span, projection: .north), width: 64, height: 64)
        }
        XCTAssertEqual(renderer.uploads, 1)
    }

    @MainActor func testSideViewUsesOneScaleForBothAxesAtEveryZoomAndAspectRatio() {
        for aspect in [0.25, 0.625, 1.0, 1.75] {
            for span in [16.0, 192, 384, 768, 1024] {
                let region = MapPlaneSession.region(at: SIMD3(0, 175, 0), height: .overworld, projection: .north, span: span, aspect: aspect)
                XCTAssertEqual(region.height / region.span, aspect, accuracy: 1e-12)
                let a = region.coordinates(.zero)
                let x = region.coordinates(SIMD3(1, 0, 0))
                let y = region.coordinates(SIMD3(0, 1, 0))
                XCTAssertEqual(abs(x.x - a.x) * 320, abs(y.y - a.y) * 320 * aspect, accuracy: 1e-10)
            }
        }
    }

    private func gradientMaterials() -> MaterialLibrary {
        let rgba: [UInt8] = (0..<256).flatMap { i -> [UInt8] in
            let x = UInt8((i % 16) * 16)
            let y = UInt8((i / 16) * 16)
            return [x, y, 190, 255]
        }
        return MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: rgba)], layers: ["stone": 0])
    }
}
