import Assets
import Document
import Formats
import Foundation
import Meshing
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

final class EntityEnvironmentPreviewTests: XCTestCase {
    func testPreparedBedChangesMatchTerrainWithoutChangingCreatureDataOrKnownZeroLight() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 8, y: 4, z: 8)
        for (beforeFacing, afterFacing) in [("north", nil), (nil, "north"), ("north", "east"), ("north", "south")] as [(String?, String?)] {
            for dying in [false, true] {
                var node = try sleeper(at: point)
                if dying, case .compound(var fields) = node {
                    fields["DeathTime"] = .short(7)
                    node = .compound(fields)
                }
                let entities = try WorldEntity.read(.list(type: 10, [node]), containerColumn: point.column)
                let before = scene(owner: point.column, point: point, facing: beforeFacing, entities: entities)
                let after = scene(owner: point.column, point: point, facing: afterFacing, entities: entities)
                let geometry = try preview(before: before, after: after, point: point, materials: materials)
                let packets = try native(after, materials: materials)
                XCTAssertEqual(geometry.replacedEntities, [try EntityTree.renderKey(XCTUnwrap(entities.first))])
                XCTAssertEqual(
                    geometry.changedCells,
                    Set(bed(at: point, facing: beforeFacing).keys).union(bed(at: point, facing: afterFacing).keys).filter {
                        bed(at: point, facing: beforeFacing)[$0] != bed(at: point, facing: afterFacing)[$0]
                    }.count)
                XCTAssertEqual(faces(geometry), try faces(packets, materials: materials))
                XCTAssertTrue(geometry.vertices.allSatisfy { RenderPreviewHasLight(UInt32($0.position.w)) != 0 })
                XCTAssertEqual(Set(geometry.vertices.map { RenderPreviewLightSample(UInt32($0.texture.w)) }), [0])
                XCTAssertEqual(after[point.column]?.entities.first?.data, node)
            }
        }
    }

    func testStorageOwnerAndPhysicalBedColumnShareTheSamePoseAcrossColumnAndRegionSeams() throws {
        let materials = try TestResources.java1211Materials()
        for owner in [ColumnAddress(x: 0, z: 0), .init(x: -1, z: -1), .init(x: 31, z: 31)] {
            let point = BlockPosition(x: (owner.x + 1) * 16 + 1, y: 4, z: owner.z * 16 + 8)
            let node = try sleeper(at: point)
            let entities = try WorldEntity.read(.list(type: 10, [node]), containerColumn: owner)
            let before = scene(owner: owner, point: point, facing: "north", entities: entities)
            let after = scene(owner: owner, point: point, facing: nil, entities: entities)
            let geometry = try preview(before: before, after: after, point: point, materials: materials)
            XCTAssertEqual(geometry.replacedEntities, [try EntityTree.renderKey(XCTUnwrap(entities.first))])
            XCTAssertEqual(faces(geometry), try faces(native(after, materials: materials), materials: materials))
            let actual = try XCTUnwrap(native(before, materials: materials).first { $0.address == owner })
            let entity = try XCTUnwrap(entities.first)
            let individual = try EntityPreview.build(before: entity, after: entity, materials: materials, columns: before).geometry
            XCTAssertEqual(faces(individual), objectFaces(actual, range: try XCTUnwrap(actual.entityRanges.first).quads))
            XCTAssertEqual(after[owner]?.entities.first?.data, node)
        }
    }

    func testUnrelatedSectionChangeDoesNotRebuildTheUnchangedSleeper() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 8, y: 4, z: 8)
        let entities = try WorldEntity.read(.list(type: 10, [sleeper(at: point)]), containerColumn: point.column)
        let before = scene(owner: point.column, point: point, facing: "north", entities: entities)
        var states = bed(at: point, facing: "north")
        let other = BlockPosition(x: 13, y: 4, z: 13)
        states[other] = BlockState(name: "minecraft:stone", properties: [:])
        let after = MeshColumnsFixture.replacingBlocks(states, in: before)
        let geometry = try EditPreview.geometry(
            EditPreview.groups([RegionEdit(selection: BlockSelection(other, other), state: states[other]!)]),
            before: before, after: after, materials: materials
        ).destinationOnly()
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        XCTAssertEqual(after[point.column]?.entities, entities)
    }

    func testOnlyTheBedDependentPassengerIsRebuiltAndKeepsItsVehicle() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 8, y: 4, z: 8)
        let child = try sleeper(at: point)
        guard case .compound(var root) = try EntityCreation(identifier: "minecraft:pig").build(at: SIMD3(6.5, 4, 8.5), dataVersion: 3955) else {
            return XCTFail("Invalid vehicle fixture")
        }
        root["UUID"] = .ints([0, 0, 0, 2])
        root["Rotation"] = .list(type: 5, [.float(37), .float(0)])
        root["Passengers"] = .list(type: 10, [child])
        let entities = try WorldEntity.read(.list(type: 10, [.compound(root)]), containerColumn: point.column)
        let passenger = try XCTUnwrap(entities.last)
        XCTAssertNotNil(passenger.vehicle)
        let before = scene(owner: point.column, point: point, facing: "north", entities: entities)
        let after = scene(owner: point.column, point: point, facing: nil, entities: entities)
        let geometry = try preview(before: before, after: after, point: point, materials: materials)
        let key = try EntityTree.renderKey(passenger)
        XCTAssertEqual(geometry.replacedEntities, [key])
        let packet = try XCTUnwrap(native(after, materials: materials).first { $0.address == point.column })
        let range = try XCTUnwrap(packet.entityRanges.first { $0.key == key }).quads
        XCTAssertEqual(faces(geometry), objectFaces(packet, range: range))
        XCTAssertEqual(after[point.column]?.entities, entities)
        XCTAssertEqual(after[point.column]?.entities.first?.data, .compound(root))
    }

    func testUnavailableBedContextKeepsTheNativeFallbackAndDoesNotChangeSavedFields() throws {
        let materials = try TestResources.java1211Materials()
        let owner = ColumnAddress(x: 0, z: 0)
        let point = BlockPosition(x: 17, y: 4, z: 8)
        guard case .compound(var node) = try sleeper(at: point) else { return XCTFail("Invalid sleeper fixture") }
        node["Pos"] = .list(type: 6, [.double(8.5), .double(4.6875), .double(8.5)])
        let entities = try WorldEntity.read(.list(type: 10, [.compound(node)]), containerColumn: owner)
        var before = scene(owner: owner, point: point, facing: nil, entities: entities)
        before.removeValue(forKey: point.column)
        let other = BlockPosition(x: 2, y: 4, z: 2)
        let after = MeshColumnsFixture.replacingBlocks([other: BlockState(name: "minecraft:stone", properties: [:])], in: before)
        let geometry = try EditPreview.geometry(
            EditPreview.groups([RegionEdit(selection: BlockSelection(other, other), state: BlockState(name: "minecraft:stone", properties: [:]))]),
            before: before, after: after, materials: materials
        ).destinationOnly()
        XCTAssertTrue(geometry.replacedEntities.isEmpty)
        let oldPacket = try XCTUnwrap(native(before, materials: materials).first { $0.address == owner })
        let newPacket = try XCTUnwrap(native(after, materials: materials).first { $0.address == owner })
        XCTAssertFalse(oldPacket.entityRanges.isEmpty)
        XCTAssertEqual(
            objectFaces(oldPacket, range: try XCTUnwrap(oldPacket.entityRanges.first).quads),
            objectFaces(newPacket, range: try XCTUnwrap(newPacket.entityRanges.first).quads))
        XCTAssertEqual(after[owner]?.entities.first?.data, .compound(node))
    }

    private func sleeper(at point: BlockPosition) throws -> NBT {
        guard
            case .compound(var node) = try EntityCreation(identifier: "minecraft:villager").build(
                at: point.vector + SIMD3(0.5, 0.6875, 0.5), dataVersion: 3955)
        else { throw WorldError.invalid("Invalid sleeper fixture") }
        node["UUID"] = .ints([0, 0, 0, 1])
        node["SleepingX"] = .int(Int32(point.x))
        node["SleepingY"] = .int(Int32(point.y))
        node["SleepingZ"] = .int(Int32(point.z))
        node["ForeignLong"] = .long(9_007_199_254_740_993)
        node["ForeignEmpty"] = .list(type: 4, [])
        return .compound(node)
    }

    private func bed(at point: BlockPosition, facing: String?) -> [BlockPosition: BlockState] {
        guard let facing else { return [:] }
        let step = ["north": SIMD3(0, 0, 1), "east": SIMD3(-1, 0, 0), "south": SIMD3(0, 0, -1), "west": SIMD3(1, 0, 0)][facing]!
        return [
            point: BlockState(name: "minecraft:red_bed", properties: ["facing": facing, "part": "head", "occupied": "true"]),
            point + step: BlockState(name: "minecraft:red_bed", properties: ["facing": facing, "part": "foot", "occupied": "true"]),
        ]
    }

    private func scene(owner: ColumnAddress, point: BlockPosition, facing: String?, entities: [WorldEntity]) -> [ColumnAddress: ChunkColumn] {
        let anchor = BlockPosition(x: owner.x * 16 + 8, y: point.y, z: owner.z * 16 + 8)
        var columns = MeshColumnsFixture.columns(bed(at: point, facing: facing), around: anchor) { _ in 0 }
        columns[owner]?.entities = entities
        return columns
    }

    private func preview(
        before: [ColumnAddress: ChunkColumn], after: [ColumnAddress: ChunkColumn], point: BlockPosition, materials: MaterialLibrary
    ) throws -> PreviewGeometry {
        let bounds = BlockSelection(point + SIMD3(-1, 0, -1), point + SIMD3(1, 0, 1))
        return try EditPreview.geometry(
            EditPreview.groups([RegionEdit(selection: bounds, state: .air)]), before: before, after: after, materials: materials
        ).destinationOnly()
    }

    private func native(_ columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) throws -> [TerrainPacket] {
        let models = try XCTUnwrap(materials.objects)
        return try columns.keys.sorted().map { address in
            let column = columns[address]!
            return try ObjectMesher(library: models, materials: materials).attach(
                to: TerrainMesher.build(column, neighbors: columns, materials: materials), column: column, neighbors: columns)
        }
    }

    private func faces(_ geometry: PreviewGeometry) -> [[SIMD3<Int>]: Int] {
        Dictionary(
            grouping: stride(from: 0, to: geometry.vertices.count, by: 6).map { start in
                [0, 1, 2, 5].map { index in
                    quantized(geometry.position(at: start + index))
                }
            }, by: { $0 }
        ).mapValues(\.count)
    }

    private func faces(_ packets: [TerrainPacket], materials: MaterialLibrary) throws -> [[SIMD3<Int>]: Int] {
        var faces: [[SIMD3<Int>]] = []
        for packet in packets {
            let offset = SIMD3<Double>(Double(packet.address.x * 16), 0, Double(packet.address.z * 16))
            for quad in packet.opaque + packet.translucent + packet.overlays {
                let face = try SurfaceMesh.unpack(quad, offset: .zero, models: materials.models?.quads ?? [])
                faces.append(face.points.map { quantized(SIMD3<Double>($0) + offset) })
            }
            for object in packet.objects {
                faces.append(object.points.map { quantized(SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z)) + offset) })
            }
        }
        return Dictionary(grouping: faces, by: { $0 }).mapValues(\.count)
    }

    private func objectFaces(_ packet: TerrainPacket, range: Range<Int>) -> [[SIMD3<Int>]: Int] {
        let offset = SIMD3<Double>(Double(packet.address.x * 16), 0, Double(packet.address.z * 16))
        return Dictionary(
            grouping: packet.objects[range].map { object in
                object.points.map { quantized(SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z)) + offset) }
            }, by: { $0 }
        ).mapValues(\.count)
    }

    private func quantized(_ point: SIMD3<Double>) -> SIMD3<Int> {
        SIMD3(Int((point.x * 4096).rounded()), Int((point.y * 4096).rounded()), Int((point.z * 4096).rounded()))
    }
}
