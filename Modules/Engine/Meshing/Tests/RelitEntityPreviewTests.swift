import Assets
import Formats
import Foundation
import Meshing
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest

final class RelitEntityPreviewTests: XCTestCase {
    func testOnlyThePassengerWithChangedPhysicalLightIsRebuiltAcrossColumnAndRegionSeams() throws {
        let materials = try TestResources.java1211Materials()
        for owner in [ColumnAddress(x: 0, z: 0), .init(x: -1, z: -1), .init(x: 31, z: 31)] {
            let fixture = try EntityLightFixture(owner: owner, ownerLight: 0, neighborLight: 11)
            var after = fixture.columns
            setLight(0, at: fixture.target, in: &after)
            let geometry = try preview(fixture, after: after, materials: materials)
            let passenger = try XCTUnwrap(fixture.entities.last)
            XCTAssertEqual(geometry.replacedEntities, [try EntityTree.renderKey(passenger)])
            XCTAssertEqual(geometry.changedCells, 0)
            XCTAssertFalse(geometry.vertices.isEmpty)
            XCTAssertTrue(geometry.vertices.allSatisfy { RenderPreviewHasLight(UInt32($0.position.w)) != 0 })
            XCTAssertEqual(Set(geometry.vertices.map { RenderPreviewLightSample(UInt32($0.texture.w)) }), [0])
            let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(
                to: empty(owner), column: XCTUnwrap(after[owner]), neighbors: after)
            let range = try XCTUnwrap(packet.entityRanges.last)
            XCTAssertEqual(geometry.vertices.count, range.quads.count * 6)
            XCTAssertEqual(after[owner]?.entities, fixture.entities)
            XCTAssertEqual(after[owner]?.entities.first?.data, fixture.root)
        }
    }

    func testKnownZeroAndUnknownSamplesKeepTheirDistinctFlags() throws {
        let materials = try TestResources.java1211Materials()
        for becomesKnown in [false, true] {
            let fixture = try EntityLightFixture(ownerLight: 0, neighborLight: 0)
            var before = fixture.columns
            var after = fixture.columns
            setLight(becomesKnown ? nil : 0, at: fixture.target, in: &before)
            setLight(becomesKnown ? 0 : nil, at: fixture.target, in: &after)
            let geometry = try preview(fixture, before: before, after: after, materials: materials)
            XCTAssertEqual(geometry.replacedEntities, [try EntityTree.renderKey(XCTUnwrap(fixture.entities.last))])
            XCTAssertFalse(geometry.vertices.isEmpty)
            XCTAssertTrue(geometry.vertices.allSatisfy { (RenderPreviewHasLight(UInt32($0.position.w)) != 0) == becomesKnown })
            XCTAssertEqual(Set(geometry.vertices.map { RenderPreviewLightSample(UInt32($0.texture.w)) }), [0])
        }
    }

    func testChangingAnotherSectionDoesNotRebuildAnUnchangedCreatureSample() throws {
        let fixture = try EntityLightFixture(ownerLight: 0, neighborLight: 11)
        var after = fixture.columns
        after[fixture.target]?.light?[0] = light(15)
        let geometry = try preview(fixture, after: after, materials: TestResources.java1211Materials())
        XCTAssertTrue(geometry.vertices.isEmpty)
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        XCTAssertEqual(geometry.changedCells, 0)
    }

    func testBlockPreviewWithoutEntityModelsKeepsTheExistingCapabilityBoundary() throws {
        let fixture = try EntityLightFixture(ownerLight: 0, neighborLight: 11)
        var after = fixture.columns
        setLight(0, at: fixture.target, in: &after)
        let geometry = try preview(fixture, after: after, materials: MaterialLibrary(textures: [], layers: ["stone": 0]))
        XCTAssertTrue(geometry.vertices.isEmpty)
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        XCTAssertEqual(after[fixture.owner]?.entities, fixture.entities)
    }

    func testDisplayBrightnessOverrideDoesNotAddAnUnnecessaryRelitPreview() throws {
        let materials = try TestResources.java1211Materials()
        let fixture = try EntityLightFixture(ownerLight: 0, neighborLight: 11)
        let passenger = try XCTUnwrap(fixture.entities.last)
        guard case .compound(var data) = EntityTree.renderNode(passenger.data) else { return XCTFail("Invalid display fixture") }
        data["id"] = .string("minecraft:block_display")
        data["block_state"] = .compound(["Name": .string("minecraft:stone")])
        data["brightness"] = .compound(["sky": .int(3), "block": .int(11)])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)]), containerColumn: fixture.owner).first)
        var before = fixture.columns
        before[fixture.owner]?.entities = [entity]
        var after = before
        setLight(0, at: fixture.target, in: &after)
        let geometry = try preview(fixture, before: before, after: after, materials: materials)
        XCTAssertTrue(geometry.vertices.isEmpty)
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(
            to: empty(fixture.owner), column: XCTUnwrap(after[fixture.owner]), neighbors: after)
        XCTAssertFalse(packet.objects.isEmpty)
        XCTAssertTrue(packet.objects.allSatisfy { $0.material.x >> 24 == 0x3b })
    }

    func testChangedEntityAndRelitPassengerAreNotAppendedTwice() throws {
        let materials = try TestResources.java1211Materials()
        let fixture = try EntityLightFixture(ownerLight: 0, neighborLight: 11)
        guard case .compound(var root) = fixture.root else { return XCTFail("Invalid riding fixture") }
        root["Health"] = .float(7)
        var after = fixture.columns
        after[fixture.owner]?.entities = try WorldEntity.read(.list(type: 10, [.compound(root)]))
        setLight(5, at: fixture.owner, in: &after)
        setLight(0, at: fixture.target, in: &after)
        let point = try EntityTree.block(fixture.root)
        let geometry = try EditPreview.geometry(
            EditPreview.groups([RegionEdit(selection: BlockSelection(point, point), state: .air)]),
            before: fixture.columns, after: after, materials: materials
        ).destinationOnly()
        let old = try XCTUnwrap(fixture.entities.first)
        let new = try XCTUnwrap(after[fixture.owner]?.entities.first)
        let passenger = try XCTUnwrap(fixture.entities.last)
        XCTAssertEqual(geometry.replacedEntities, [try EntityTree.renderKey(old), try EntityTree.renderKey(new), try EntityTree.renderKey(passenger)])
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(
            to: empty(fixture.owner), column: XCTUnwrap(after[fixture.owner]), neighbors: after)
        XCTAssertEqual(geometry.vertices.count, packet.objects.count * 6)
    }

    func testUnchangedEffectsAndMetadataAreNotRepublishedForAChangeInWorldLight() throws {
        let fixture = try EntityLightFixture(ownerLight: 0, neighborLight: 11)
        let passenger = try XCTUnwrap(fixture.entities.last)
        let identifiers = ["minecraft:marker", "minecraft:interaction", "minecraft:area_effect_cloud", "minecraft:lightning_bolt"]
        let nodes = try identifiers.map { identifier -> NBT in
            guard case .compound(var fields) = EntityTree.renderNode(passenger.data) else { throw WorldError.invalid("Invalid effect fixture") }
            fields["id"] = .string(identifier)
            return .compound(fields)
        }
        var before = fixture.columns
        before[fixture.owner]?.entities = try WorldEntity.read(.list(type: 10, nodes), containerColumn: fixture.owner)
        var after = before
        setLight(0, at: fixture.target, in: &after)
        let geometry = try preview(fixture, before: before, after: after, materials: TestResources.java1211Materials())
        XCTAssertTrue(geometry.vertices.isEmpty)
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        XCTAssertTrue(geometry.effects.isEmpty)
        XCTAssertEqual(after[fixture.owner]?.entities.map(\.data), nodes)
    }

    func testEntitiesOutsideTheTerrainGeometryBoundsStayExcluded() throws {
        let materials = try TestResources.java1211Materials()
        let fixture = try EntityLightFixture(ownerLight: 0, neighborLight: 11)
        for position in [SIMD3<Double>(64.25, 15.25, 8.25), .init(8.25, 2048, 8.25)] {
            guard case .compound(var root) = EntityTree.renderNode(fixture.root) else { return XCTFail("Invalid entity fixture") }
            root["Pos"] = .list(type: 6, [.double(position.x), .double(position.y), .double(position.z)])
            var before = fixture.columns
            before[fixture.owner]?.entities = try WorldEntity.read(.list(type: 10, [.compound(root)]))
            var after = before
            setLight(15, at: fixture.owner, in: &after)
            let geometry = try preview(fixture, before: before, after: after, materials: materials)
            XCTAssertTrue(geometry.vertices.isEmpty)
            XCTAssertTrue(geometry.replacedEntities.isEmpty)
        }
    }

    private func preview(
        _ fixture: EntityLightFixture, before: [ColumnAddress: ChunkColumn]? = nil, after: [ColumnAddress: ChunkColumn], materials: MaterialLibrary
    ) throws -> PreviewGeometry {
        let point = BlockPosition(x: fixture.target.x * 16 + 1, y: 0, z: fixture.target.z * 16 + 1)
        return try EditPreview.geometry(
            EditPreview.groups([RegionEdit(selection: BlockSelection(point, point), state: .air)]),
            before: before ?? fixture.columns, after: after, materials: materials
        ).destinationOnly()
    }

    private func light(_ value: UInt8) -> SavedLightSection {
        SavedLightSection(sky: Data(repeating: (value >> 4) * 17, count: 2048), block: Data(repeating: (value & 15) * 17, count: 2048))
    }

    private func setLight(_ value: UInt8?, at address: ColumnAddress, in columns: inout [ColumnAddress: ChunkColumn]) {
        columns[address]?.light = value.map { value in Dictionary(uniqueKeysWithValues: (-1...1).map { ($0, light(value)) }) }
    }

    private func empty(_ address: ColumnAddress) -> TerrainPacket {
        TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 32, sourceFingerprint: 0, approximateStates: [])
    }
}
