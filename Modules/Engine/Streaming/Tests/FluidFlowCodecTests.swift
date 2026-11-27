import Assets
import Meshing
import RenderStyle
import Streaming
import TestSupport
import WorldModel
import XCTest

final class FluidFlowCodecTests: XCTestCase {
    func testNativeFlowPacketsKeepTextureAngleHeightAndLightAfterCaching() throws {
        let materials = try FluidFlowFixture.materials()
        let point = BlockPosition(x: 15, y: 15, z: 15)
        for row in try FluidFlowFixture.load().rows {
            let columns = row.columns(at: point)
            let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials)
            let data = try XCTUnwrap(TerrainPacketCodec.encode(packet))
            let restored = try TerrainPacketCodec.decode(
                data, address: point.column, layerCount: materials.textures.count, modelCount: materials.models?.quads.count ?? 0)
            for (before, after) in [(packet.opaque, restored.opaque), (packet.translucent, restored.translucent)] {
                XCTAssertEqual(before.count, after.count)
                for (a, b) in zip(before, after) {
                    XCTAssertEqual(a.position, b.position)
                    XCTAssertEqual(a.surface, b.surface)
                    XCTAssertEqual(a.shape, b.shape)
                    XCTAssertEqual(a.tint, b.tint)
                    XCTAssertEqual(a.light, b.light)
                }
            }
        }
    }

    func testFlowFlagIsValidOnlyOnTheTopAndTheOtherReservedBitIsRejected() throws {
        let point = ColumnAddress(x: 0, z: 0)
        for (face, flags, valid) in [(3, RenderFluidFlowFlag, true), (4, RenderFluidFlowFlag, false), (3, UInt32(1 << 29), false)] {
            let q = TerrainQuad(
                position: RenderPackPosition(0, 0, 0), surface: UInt32(face) << 16 | UInt32(192) << RenderFluidFlowShift, tint: 0xffff_ffff,
                shape: RenderFluidShape | flags)
            let packet = TerrainPacket(address: point, opaque: [q], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [])
            let data = try XCTUnwrap(TerrainPacketCodec.encode(packet))
            if valid {
                XCTAssertNoThrow(try TerrainPacketCodec.decode(data, address: point, layerCount: 1))
            } else {
                XCTAssertThrowsError(try TerrainPacketCodec.decode(data, address: point, layerCount: 1))
            }
        }
    }
}
