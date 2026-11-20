import Assets
import Foundation
import Meshing
import Streaming
import TestSupport
import WorldModel
import XCTest

final class EntityShapeCacheTests: XCTestCase {
    private actor Requests {
        var positions: [BlockPosition] = []
        func append(_ position: BlockPosition) { positions.append(position) }
    }

    func testSleepingShapesFollowTheBedAtTheSavedCell() async throws {
        let materials = try TestResources.java1211Materials()
        let sleeper = try entity("villager", extra: ["SleepingX": .int(3), "SleepingY": .int(64), "SleepingZ": .int(5)])
        let awake = try entity("villager")
        let cell = BlockPosition(x: 3, y: 64, z: 5)
        let cache = EntityShapeCache()
        let requests = Requests()
        func faces(_ bed: BlockState?) throws -> [[SIMD3<Float>]]? { try EntityShape.build(sleeper, materials: materials, bed: bed)?.faces }
        for facing in ["south", "east"] {
            let state = Self.bed(facing)
            await cache.connect(materials) { position in
                await requests.append(position)
                return position == cell ? state : .air
            }
            let shape = try await cache.shape(sleeper)
            let standing = try await cache.shape(awake)
            XCTAssertEqual(shape?.faces, try faces(state), facing)
            XCTAssertNotEqual(shape?.faces, try faces(nil), facing)
            XCTAssertEqual(standing?.faces, try EntityShape.build(awake, materials: materials)?.faces, facing)
        }
        XCTAssertNotEqual(try faces(Self.bed("south")), try faces(Self.bed("east")))
        let asked = await requests.positions
        XCTAssertEqual(asked, [cell, cell])
        await cache.connect(materials)
        let bedless = try await cache.shape(sleeper)
        XCTAssertEqual(bedless?.faces, try faces(nil))
    }

    func testIdenticalPassengerNBTWithDifferentVehiclesKeepsSeparatePickingShapes() async throws {
        let materials = try TestResources.java1211Materials()
        let standing = try entity("skeleton")
        let mounted = WorldEntity(
            id: standing.id, position: standing.position, yaw: standing.yaw, data: standing.data, vehicle: .init(id: "minecraft:horse", yaw: -90))
        let turned = WorldEntity(
            id: standing.id, position: standing.position, yaw: standing.yaw, data: standing.data, vehicle: .init(id: "minecraft:horse", yaw: 90))
        let cache = EntityShapeCache()
        await cache.connect(materials)
        let a = try await cache.shape(standing)
        let b = try await cache.shape(mounted)
        let c = try await cache.shape(turned)
        XCTAssertNotEqual(a?.faces, b?.faces)
        XCTAssertNotEqual(b?.faces, c?.faces)
        XCTAssertEqual(b?.faces, try EntityShape.build(mounted, materials: materials)?.faces)
        let again = try await cache.shape(mounted)
        XCTAssertTrue(again === b)
        XCTAssertEqual(mounted.data, standing.data)
    }

    private static func bed(_ facing: String) -> BlockState {
        BlockState(name: "minecraft:red_bed", properties: ["facing": facing, "occupied": "true", "part": "head"])
    }

    private func entity(_ kind: String, extra: [String: NBT] = [:]) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]), "Rotation": .list(type: 5, [.float(41), .float(0)]),
            "Pos": .list(type: 6, [.double(3.5), .double(64.6875), .double(5.5)]),
        ]
        fields.merge(extra) { _, last in last }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
