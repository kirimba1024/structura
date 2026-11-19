import Assets
import Formats
import Foundation
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest

final class EntitySavedLightTests: XCTestCase {
    func testRootAndPassengerReadTheirPhysicalColumnsAcrossPositiveNegativeAndRegionSeams() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for owner in [ColumnAddress(x: 0, z: 0), .init(x: -1, z: -1), .init(x: 31, z: 31)] {
            for offset in [SIMD2(16.25, 8.25), SIMD2(-0.25, 8.25), SIMD2(8.25, 16.25), SIMD2(-0.25, -0.25)] {
                for levels: SIMD2<UInt8> in [SIMD2(0x20, 0xd0), SIMD2(0x02, 0x0b), SIMD2(0, 0x83)] {
                    let fixture = try EntityLightFixture(
                        owner: owner, passengerX: offset.x, passengerZ: offset.y, ownerLight: levels.x, neighborLight: levels.y)
                    let column = try XCTUnwrap(fixture.columns[owner])
                    for animate in [false, true] {
                        let packet = try ObjectMesher(library: models, materials: materials).attach(
                            to: empty(owner), column: column, neighbors: fixture.columns, animate: animate)
                        XCTAssertEqual(packet.entityRanges.count, 2)
                        for (index, range) in packet.entityRanges.enumerated() {
                            let quads = packet.objects[range.quads]
                            XCTAssertFalse(quads.isEmpty)
                            XCTAssertTrue(quads.allSatisfy { $0.material.z & RenderObjectSavedLight != 0 })
                            XCTAssertEqual(Set(quads.map { UInt8($0.material.x >> 24) }), [index == 0 ? levels.x : levels.y])
                        }
                        XCTAssertEqual(column.entities[0].data, fixture.root)
                        XCTAssertEqual(column.entities[1].containerColumn, owner)
                    }
                }
            }
        }
    }

    func testMissingOrOutOfCoverageNeighborKeepsGeometryAndNeverWrapsToOwnerLight() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for x in [16.25, -0.25, 32.25] {
            let fixture = try EntityLightFixture(passengerX: x)
            var columns = fixture.columns
            columns[fixture.target] = nil
            let base = try XCTUnwrap(columns[fixture.owner])
            let column = ChunkColumn(
                address: base.address, dataVersion: base.dataVersion, sections: base.sections, sourceBytes: 1, fingerprint: 0,
                entities: base.entities, light: base.light)
            let packet = try ObjectMesher(library: models, materials: materials).attach(
                to: empty(fixture.owner), column: column, neighbors: columns)
            let passenger = try XCTUnwrap(packet.entityRanges.last)
            XCTAssertFalse(packet.objects[passenger.quads].isEmpty)
            XCTAssertTrue(packet.objects[passenger.quads].allSatisfy { $0.material.z & RenderObjectSavedLight == 0 })
            XCTAssertTrue(packet.missingSavedLight)
        }
    }

    func testStationarySingleAndGroupPreviewPreserveEachEntitiesSavedSample() throws {
        let materials = try TestResources.java1211Materials()
        let fixture = try EntityLightFixture(ownerLight: 0, neighborLight: 0xa7)
        let entity = try XCTUnwrap(fixture.entities.first)
        let preview = try EntityPreview.build(before: entity, after: entity, materials: materials, columns: fixture.columns)
        let group = try EntityPreview.group(before: [entity], after: [entity], materials: materials, columns: fixture.columns)
        let world = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(
            to: empty(fixture.owner), column: XCTUnwrap(fixture.columns[fixture.owner]), neighbors: fixture.columns)
        let expected = world.objects.flatMap { object in Array(repeating: UInt32(object.material.x >> 24), count: 6) }
        for geometry in [preview.geometry, group] {
            XCTAssertEqual(geometry.vertices.count, world.objects.count * 6)
            XCTAssertTrue(geometry.vertices.allSatisfy { RenderPreviewHasLight(UInt32($0.position.w)) != 0 })
            XCTAssertEqual(geometry.vertices.map { RenderPreviewLightSample(UInt32($0.texture.w)) }, expected)
        }
        let unknown = try EntityPreview.build(before: entity, after: entity, materials: materials)
        XCTAssertTrue(unknown.geometry.vertices.allSatisfy { RenderPreviewHasLight(UInt32($0.position.w)) == 0 })
        XCTAssertEqual(unknown.geometry.vertices.count, preview.geometry.vertices.count)
        XCTAssertEqual(try EntityPreview.lightColumns(for: [entity]), [fixture.owner, fixture.target])
    }

    func testDisplayBrightnessOverrideDoesNotDependOnTheStorageColumnOrNeighborAvailability() throws {
        let materials = try TestResources.java1211Materials()
        let fixture = try EntityLightFixture()
        let passenger = try XCTUnwrap(fixture.entities.last)
        guard case .compound(var data) = passenger.data else { return XCTFail("Expected a saved entity") }
        data["id"] = .string("minecraft:block_display")
        data["block_state"] = .compound(["Name": .string("minecraft:stone")])
        data["brightness"] = .compound(["sky": .int(3), "block": .int(11)])
        let entity = WorldEntity(
            id: "minecraft:block_display", position: passenger.position, yaw: 0, data: .compound(data), containerColumn: fixture.owner)
        var column = try XCTUnwrap(fixture.columns[fixture.owner])
        column.entities = [entity]
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty(fixture.owner), column: column)
        XCTAssertFalse(packet.objects.isEmpty)
        XCTAssertTrue(packet.objects.allSatisfy { $0.material.z & RenderObjectSavedLight != 0 && $0.material.x >> 24 == 0x3b })
    }

    private func empty(_ address: ColumnAddress) -> TerrainPacket {
        TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 32, sourceFingerprint: 0, approximateStates: [])
    }
}
