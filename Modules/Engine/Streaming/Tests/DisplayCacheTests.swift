import Assets
import Formats
import Meshing
import Streaming
import TestSupport
import WorldModel
import XCTest

final class DisplayCacheTests: XCTestCase {
    func testCachedBillboardsPreserveTheirTransformAndRotatedPickingBounds() async throws {
        let materials = try TestResources.java1211Materials()
        let data: NBT = .compound([
            "id": .string("minecraft:block_display"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.25), .double(2), .double(0.75)]),
            "billboard": .string("center"), "block_state": .compound(["Name": .string("minecraft:stone")]),
            "transformation": .compound(["translation": .list(type: 5, [.float(2), .float(0), .float(0)])]),
        ])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let empty = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
        let saved = try XCTUnwrap(TerrainPacketCodec.encode(packet))
        let loaded = try TerrainPacketCodec.decode(
            saved, address: address, layerCount: materials.textures.count, modelCount: materials.models?.quads.count ?? 0)
        XCTAssertEqual(loaded.billboards, packet.billboards)
        XCTAssertEqual(loaded.entityRanges, packet.entityRanges)
        XCTAssertEqual(loaded.objects.flatMap(\.points), packet.objects.flatMap(\.points))
        let shapes = EntityShapeCache()
        await shapes.connect(materials)
        let ready = try await shapes.shape(entity, forward: SIMD3(0, 0, 1))
        let facing = try XCTUnwrap(ready)
        XCTAssertEqual(facing.lower.x, -2.75, accuracy: 0.00001)
        let index = EntityColumnIndex()
        index.retain([address])
        index.remember(loaded)
        let ray = BlockRay(origin: SIMD3(-2.25, 2.5, -4), direction: SIMD3(0, 0, 1))
        XCTAssertEqual(index.columns(for: ray, limit: 10), [address])
        XCTAssertNotNil(facing.intersection(origin: ray.origin, direction: ray.direction))
        XCTAssertEqual(entity.data, data)
    }
}
