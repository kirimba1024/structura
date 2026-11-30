import AppKit
import Assets
import Document
import Maps
import MapsCore
import Meshing
import Metal
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapCoverageTests: XCTestCase {
    func testGPUUsesTheProjectionBackgroundAndKeepsPartialKnownPixels() throws {
        let renderer = try MapMetalRenderer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
        let redPixel: [UInt8] = [220, 30, 20, 255]
        let red = Array(repeating: redPixel, count: 256).flatMap { $0 }
        for projection in OrthographicProjection.allCases {
            for mode in [MapMode.projection, .slice] {
                let geometry = MapGeometry(bounds: .init(.zero, .init(x: 3, y: 3, z: 3)), projection: projection, mode: mode, plane: 0)
                for textured in [false, true] {
                    var pixels = Data(count: 16 * 4)
                    pixels.replaceSubrange(0..<4, with: red.prefix(4))
                    pixels.replaceSubrange(8..<12, with: red.prefix(4))
                    let known = Data([0, 255, 127] + Array(repeating: 255, count: 13))
                    let grid = MapTextureGrid(indices: [1, 0, 1] + Array(repeating: 0, count: 13), tiles: [RasterImage(width: 16, height: 16, pixels: red)])
                    let frame = MapFrame(
                        origin: .init(x: 0, z: 0), width: 4, pixels: pixels, loaded: 1, total: 2, geometry: geometry,
                        depths: [0, -1, 0] + Array(repeating: -1, count: 13), textures: textured ? grid : nil, known: known)
                    let region = MapViewRegion(center: frame.region.center, span: 8, projection: projection, verticalSpan: 4)
                    let image = try renderer.snapshot(frame: frame, region: region, width: 64, height: 32)
                    func pixel(_ x: Int) -> [UInt8] {
                        let start = (x + 4 * image.width) * 4
                        return Array(image.pixels[start..<(start + 4)])
                    }
                    let unknown = pixel(20)
                    let empty = pixel(28)
                    let partial = pixel(36)
                    XCTAssertEqual(pixel(4), unknown)
                    XCTAssertEqual(unknown[0], unknown[1])
                    XCTAssertEqual(unknown[1], unknown[2])
                    let shade = projection.depthAxis == 1 ? 188.0 : 255.0
                    XCTAssertEqual(Double(unknown[0]), shade, accuracy: 1)
                    XCTAssertEqual(unknown[3], 255)
                    XCTAssertEqual(empty, [255, 255, 255, 255])
                    XCTAssertGreaterThan(partial[0], 200)
                    XCTAssertLessThan(partial[1], 40)
                    XCTAssertNil(frame.exactPosition(x: 0.125, z: 0.125))
                    XCTAssertNil(frame.exactPosition(x: 0.375, z: 0.125))
                    XCTAssertNotNil(frame.exactPosition(x: 0.625, z: 0.125))
                }
            }
        }
    }

    @MainActor func testCanvasUsesTheProjectionBackgroundAndKeepsItBehindMetal() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        session.maps.shown = true
        session.maps.radius = 0.5
        session.maps.pinnedCenter = SIMD3(repeating: 16)
        session.maps.creatures = .off
        session.maps.chunkGrid = false
        let known = Data((0..<1024).map { UInt8($0 % 32 < 16 ? 0 : 255) })
        let stale: [UInt8] = [220, 30, 20, 255]
        let transparent: [UInt8] = [0, 0, 0, 0]
        let pixels = Data((0..<1024).flatMap { $0 % 32 < 16 ? stale : transparent })
        let image = try XCTUnwrap(PixelImage.rgba(pixels, width: 32, height: 32))
        let presentations: [(OrthographicProjection, MapMode, CGFloat, Bool)] = [
            (.top, .surface, 188, false), (.east, .projection, 255, false), (.north, .slice, 255, true),
        ]
        for (projection, mode, shade, usesMetal) in presentations {
            session.maps.projection = projection
            session.maps.mode = mode
            let geometry = MapGeometry(
                bounds: .init(.zero, .init(x: 31, y: 31, z: 31)), projection: projection, mode: mode, plane: 0)
            let frame = MapFrame(origin: .init(x: 0, z: 0), width: 32, pixels: pixels, loaded: 1, total: 2, geometry: geometry, known: known)
            let host = NSHostingView(
                rootView: MapCanvas(session: session, frame: frame, image: image, projection: projection, usesMetal: usesMetal).frame(width: 128, height: 128))
            host.frame = CGRect(x: 0, y: 0, width: 128, height: 128)
            await waitForLayout(host)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let unknown = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            let empty = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * 3 / 4, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            XCTAssertEqual(unknown.redComponent, unknown.greenComponent, accuracy: 0.01)
            XCTAssertEqual(unknown.greenComponent, unknown.blueComponent, accuracy: 0.01)
            XCTAssertEqual(unknown.redComponent * 255, shade, accuracy: 2)
            XCTAssertGreaterThan(empty.redComponent, 0.98)
            XCTAssertGreaterThan(empty.greenComponent, 0.98)
            XCTAssertGreaterThan(empty.blueComponent, 0.98)
        }
        await session.shutdown()
    }

    func testLocalSurfaceKeepsUnknownUpdatesAndOnlyClearsKnownEmptyColumns() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let map = MapOverview(store: WorldStore(world: world), materials: MaterialLibrary(textures: [], layers: [:]))
        let a = ColumnAddress(x: 0, z: 0)
        let b = ColumnAddress(x: 1, z: 0)
        let occupied = MapOverviewColumn(
            address: a, sections: [:], surface: Array(repeating: 0xff55_aa55, count: 256), heights: Array(repeating: 15, count: 256))
        let neighbor = MapOverviewColumn(
            address: b, sections: [:], surface: Array(repeating: 0xffaa_5555, count: 256), heights: Array(repeating: 7, count: 256))
        await map.record(occupied)
        await map.record(neighbor)
        let geometry = MapGeometry(bounds: BlockSelection(BlockPosition.zero, BlockPosition(x: 47, y: 15, z: 15)), projection: .top, mode: .surface, plane: 0)
        let initialValue = await map.project(geometry, view: DocumentView(), revision: 1)
        let initial = try XCTUnwrap(initialValue)
        await map.record(MapOverviewColumn(address: a, sections: [:]))
        let unresolvedValue = await map.project(geometry, view: DocumentView(), revision: 2)
        let unresolved = try XCTUnwrap(unresolvedValue)
        XCTAssertEqual(unresolved.pixels, initial.pixels)
        XCTAssertEqual(unresolved.depths, initial.depths)
        await map.record(
            MapOverviewColumn(address: a, sections: [:], surface: Array(repeating: 0, count: 256), heights: Array(repeating: Int32.min, count: 256)))
        let clearedValue = await map.project(geometry, view: DocumentView(), revision: 3)
        let cleared = try XCTUnwrap(clearedValue)
        for y in 0..<16 {
            for x in 0..<48 {
                let index = x + y * 48
                if x < 16 {
                    XCTAssertEqual(cleared.pixels[index * 4 + 3], 0)
                    XCTAssertEqual(cleared.known?[index], 255)
                    XCTAssertEqual(cleared.depths?[index], -1)
                } else if x < 32 {
                    XCTAssertEqual(cleared.pixels[index * 4..<index * 4 + 4], initial.pixels[index * 4..<index * 4 + 4])
                    XCTAssertEqual(cleared.depths?[index], initial.depths?[index])
                } else {
                    XCTAssertEqual(cleared.known?[index], 0)
                }
            }
        }
        await map.stop()
    }

    func testSurfaceDropsTilesOutsideTheCurrentLocalRadiusWithoutReadingWorldData() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let map = MapOverview(store: store, materials: MaterialLibrary(textures: [], layers: [:]))
        let address = ColumnAddress(x: TerrainRange.chunks + 3, z: 0)
        let tile = MapOverviewColumn(
            address: address, sections: [:], surface: Array(repeating: 0xff55_aa55, count: 256), heights: Array(repeating: 15, count: 256))
        let geometry = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: address.x * 16, y: 0, z: 0), BlockPosition(x: address.x * 16 + 15, y: 15, z: 15)), projection: .top,
            mode: .surface, plane: 0)
        await map.record(tile)
        let outside = await map.project(geometry, view: DocumentView(), revision: 1)
        XCTAssertEqual(outside?.total, 0)
        await map.setLocalCenter(address)
        await map.record(tile)
        let inside = await map.project(geometry, view: DocumentView(), revision: 2)
        XCTAssertEqual(inside?.total, 1)
        await map.setLocalCenter(ColumnAddress(x: 0, z: 0))
        let retired = await map.project(geometry, view: DocumentView(), revision: 3)
        XCTAssertEqual(retired?.total, 0)
        let statistics = await store.statistics()
        XCTAssertEqual(statistics.reads, 0)
        await map.stop()
    }

    func testOverviewSummaryCannotDropASingleOccupiedVoxelInAnyCell() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let materials = MaterialLibrary(textures: [], layers: [:])
        for offset in 0..<64 {
            var indices = [UInt16](repeating: 0, count: 4096)
            for y in 0..<4 {
                for z in 0..<4 {
                    for x in 0..<4 {
                        let dx = offset & 3
                        let dz = offset >> 2 & 3
                        let dy = offset >> 4
                        indices[x * 4 + dx + (z * 4 + dz) * 16 + (y * 4 + dy) * 256] = 1
                    }
                }
            }
            let page = SectionPage(y: -1, palette: [BlockState.air, stone], indices: indices)
            let column = ChunkColumn(address: ColumnAddress(x: -2, z: -3), dataVersion: 3955, sections: [-1: page], sourceBytes: 0, fingerprint: 0)
            var colors: [BlockState: UInt32] = [:]
            let summary = try MapOverviewColumn.build(column, materials: materials, colors: &colors)
            XCTAssertTrue(summary.sections[-1]!.allSatisfy { $0 != 0 }, "Offset \(offset)")
        }
    }

}
