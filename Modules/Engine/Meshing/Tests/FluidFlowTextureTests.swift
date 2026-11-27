import Assets
import Formats
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest
import simd

final class FluidFlowTextureTests: XCTestCase {
    func testNativeFlowChoosesAndRotatesTheTopAcrossChunkAndSectionBoundaries() throws {
        let materials = try FluidFlowFixture.materials()
        for row in try FluidFlowFixture.load().rows {
            for point in [BlockPosition(x: 8, y: 8, z: 8), .init(x: 15, y: 15, z: 15), .init(x: -1, y: -1, z: -1)] {
                let columns = row.columns(at: point)
                let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
                let quad = try XCTUnwrap(
                    (packet.opaque + packet.translucent).first { q in
                        q.position == RenderPackPosition(UInt32(point.x & 15), Int32(point.y), UInt32(point.z & 15))
                            && q.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask == 3
                    })
                let flowing = row.flow.contains { $0 != 0 }
                let layer = try XCTUnwrap(materials.layers[row.kind + (flowing ? "_flow" : "_still")])
                XCTAssertEqual(quad.surface & RenderTextureMask, UInt32(layer), "\(row.kind) \(row.name)")
                XCTAssertEqual(quad.shape & RenderFluidFlowFlag != 0, flowing, "\(row.kind) \(row.name)")
                if flowing {
                    let angle = Double(quad.surface >> RenderFluidFlowShift & RenderFluidFlowMask) * Double.pi * 2 / 256
                    let native = atan2(row.flow[1], row.flow[0]) - Double.pi / 2
                    XCTAssertLessThanOrEqual(abs(atan2(sin(angle - native), cos(angle - native))), Double.pi / 256 + 0.00001)
                }
                let face = try SurfaceMesh.unpack(quad, offset: SIMD3(Float(point.column.x * 16), 0, Float(point.column.z * 16)), models: [])
                XCTAssertNil(face.ambient)
                for i in 0..<4 {
                    let local = face.points[i] - SIMD3<Float>(point.vector)
                    var expected = SIMD2(local.x, local.z)
                    if flowing {
                        let angle = atan2(row.flow[1], row.flow[0]) - Double.pi / 2
                        let s = Float(sin(angle)) * 0.5
                        let c = Float(cos(angle)) * 0.5
                        expected = SIMD2(0.5 + (local.x - 0.5) * c + (local.z - 0.5) * s, 0.5 + (local.z - 0.5) * c - (local.x - 0.5) * s)
                    }
                    XCTAssertLessThan(simd_length(face.uv[i] - expected), 0.0063, "\(row.kind) \(row.name)")
                }
            }
        }
    }

    func testWaterfallSidesUseHalfOfFlowAndTheBottomKeepsStill() throws {
        let materials = try FluidFlowFixture.materials()
        for row in try FluidFlowFixture.load().rows where row.name.hasPrefix("still_") {
            let point = BlockPosition(x: 8, y: 8, z: 8)
            let columns = row.columns(at: point)
            let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
            for quad in packet.opaque + packet.translucent {
                let side = Int(quad.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask)
                let face = try SurfaceMesh.unpack(quad, offset: .zero, models: [])
                if side == 2 {
                    XCTAssertEqual(quad.surface & RenderTextureMask, UInt32(materials.layers[row.kind + "_still"]!))
                } else if side != 3 {
                    XCTAssertEqual(quad.surface & RenderTextureMask, UInt32(materials.layers[row.kind + "_flow"]!))
                    XCTAssertEqual(face.uv.map(\.x).min(), 0)
                    XCTAssertEqual(face.uv.map(\.x).max(), 0.5)
                    for i in 0..<4 { XCTAssertEqual(face.uv[i].y, (1 - (face.points[i].y - Float(point.y))) * 0.5, accuracy: 0.000001) }
                }
            }
        }
    }

    func testFlatFlowFacesStaySeparateWhileStillWaterCanMerge() {
        let shape = RenderFluidShape | (0..<4).reduce(UInt32(0)) { $0 | RenderFluidCornerMask << ($1 * 7) }
        func quads(_ flowing: Bool) -> [TerrainQuad] {
            (0..<2).map { x in
                TerrainQuad(
                    position: RenderPackPosition(UInt32(x), 0, 0), surface: 3 << 16 | 2 << 19, tint: 0xffff_ffff,
                    shape: shape | (flowing ? RenderFluidFlowFlag : 0))
            }
        }
        XCTAssertEqual(QuadMerge.merge(quads(true)).count, 2)
        XCTAssertEqual(QuadMerge.merge(quads(false)).count, 1)
    }

    func testNativeMotionBlockingRemainsSeparateFromFluidCornerSolidity() throws {
        for version in [3700, 3837, 3955] {
            for input in ["minecraft:cobweb", "minecraft:bamboo_sapling"] {
                let value = try JavaBlockSupport.renderProperties(.init(name: input, properties: [:]), dataVersion: version)
                XCTAssertTrue(value.solid)
                XCTAssertEqual(value.motionBlocking, false)
            }
            XCTAssertEqual(try JavaBlockSupport.renderProperties(.init(name: "minecraft:glass", properties: [:]), dataVersion: version).motionBlocking, true)
        }
    }

    func testCPUProjectionsShowOppositeFlowAndASeparateStillTexture() throws {
        let materials = try FluidFlowFixture.materials()
        let point = BlockPosition(x: 8, y: 8, z: 8)
        var images: [String: [UInt8]] = [:]
        for row in try FluidFlowFixture.load().rows where ["east", "west", "north", "south", "still_0"].contains(row.name) {
            let columns = row.columns(at: point)
            let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
            let quad = try XCTUnwrap((packet.opaque + packet.translucent).first { $0.position == RenderPackPosition(8, 8, 8) && $0.surface >> 16 & 7 == 3 })
            let face = try SurfaceMesh.unpack(quad, offset: -SIMD3<Float>(point.vector), models: [])
            let image = try OrthographicRaster.tile(.init(faces: [face], limitations: []), materials: materials, projection: .top, side: 32)
            XCTAssertTrue(stride(from: 3, to: image.pixels.count, by: 4).contains { image.pixels[$0] > 0 })
            images[row.kind + row.name] = image.pixels
        }
        for kind in ["water", "lava"] {
            XCTAssertTrue(images[kind + "east"] != images[kind + "west"])
            XCTAssertTrue(images[kind + "north"] != images[kind + "south"])
            XCTAssertTrue(images[kind + "east"] != images[kind + "still_0"])
        }
    }
}
