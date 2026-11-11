import Document
import Editing
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class EntityPreservationTests: XCTestCase {
    private func pig(identity: [String: NBT] = [:], rotation: NBT? = nil) -> NBT {
        var fields = identity
        fields["id"] = .string("minecraft:pig")
        fields["Pos"] = .list(type: 6, [.double(0.5), .double(0), .double(0.5)])
        fields["Rotation"] = rotation
        return .compound(fields)
    }

    func testDuplicateEntityUUIDsCannotCreateAnAmbiguousCopy() throws {
        let first = pig(identity: ["UUID": .ints([1, 2, 3, 4])])
        let second = pig(identity: ["UUIDMost": .long(0x0000_0001_0000_0002), "UUIDLeast": .long(0x0000_0003_0000_0004)])
        XCTAssertThrowsError(try EntityTree.translated([first, second], by: SIMD3(1, 0, 0), copy: true)) {
            XCTAssertTrue($0.localizedDescription.contains("duplicate UUID"))
        }
        XCTAssertEqual(try EntityTree.translated([first, second], by: .zero, copy: false), [first, second])
    }

    func testLegacyCopiesRetainLongUUIDFieldsAndRemapInternalOwnerReferences() throws {
        let first = pig(identity: ["UUIDMost": .long(1), "UUIDLeast": .long(2)])
        let uuid = try XCTUnwrap(EntityIdentity(first)).uuid.uuidString
        let second = pig(identity: ["UUIDMost": .long(3), "UUIDLeast": .long(4), "OwnerUUID": .string(uuid)])
        let copied = try EntityTree.translated([first, second], by: SIMD3(1, 0, 0), copy: true)
        for (old, new) in zip([first, second], copied) {
            XCTAssertNil(new["UUID"])
            XCTAssertEqual(new["UUIDMost"]?.tag, 4)
            XCTAssertEqual(new["UUIDLeast"]?.tag, 4)
            XCTAssertNotEqual(EntityIdentity(old), EntityIdentity(new))
        }
        XCTAssertEqual(copied[1]["OwnerUUID"]?.text, try XCTUnwrap(EntityIdentity(copied[0])).uuid.uuidString.lowercased())
    }

    func testBlockRotationAndMirrorKeepDoubleAndFloatAngleTags() throws {
        for rotation: NBT in [.list(type: 6, [.double(0.123456789), .double(10.123456789)]), .list(type: 5, [.float(0.5), .float(10.5)])] {
            let original = pig(rotation: rotation)
            let rotated = try BlockTransform(axis: .y, mirror: false).entity(original, size: SIMD3(1, 2, 1))
            let mirrored = try BlockTransform(axis: .x, mirror: true).entity(original, size: SIMD3(1, 2, 1))
            XCTAssertEqual(rotated["Rotation"]?.items.map(\.tag), rotation.items.map(\.tag))
            XCTAssertEqual(mirrored["Rotation"]?.items.map(\.tag), rotation.items.map(\.tag))
            XCTAssertEqual(
                try XCTUnwrap(rotated["Rotation"]?.items.last?.number), rotation.items.last?.number ?? 0,
                accuracy: rotation.items.first?.tag == 6 ? 1e-12 : 1e-5)
        }
    }

    func testEntityPlacementRejectsHugeAndNonFiniteCoordinatesWithoutIntegerConversion() throws {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [.max], objects: [], entities: [pig()])
        let plan = PlacementPlan(clipboard: value, origin: .zero)
        let stamp = StampPlacement(clipboard: value, anchor: .zero, predicate: .any, includeAir: true)
        for point: SIMD3<Double> in [
            SIMD3(1e19, 0, 0), SIMD3(-1e19, 0, 0), SIMD3(.nan, 0, 0), SIMD3(0, .infinity, 0), SIMD3(0, 2048, 0), SIMD3(30_000_001, 0, 0),
        ] {
            XCTAssertThrowsError(try plan.movingEntity(to: point))
            XCTAssertThrowsError(try stamp.edit(at: point, blocks: false, creatures: true))
        }
        let point = SIMD3(-1.125, 70.25, 2.875)
        let moved = try plan.movingEntity(to: point)
        XCTAssertEqual(moved.position, point)
        XCTAssertEqual(moved.origin, BlockPosition(x: -2, y: 70, z: 2))
    }

    @MainActor func testEntityTextEditKeepsEmptyListTypesThroughApplyAndUndo() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let original = pig(identity: ["UUID": .ints([1, 2, 3, 4]), "Items": .list(type: 10, []), "Health": .float(13)])
        let entities = try WorldEntity.read(.list(type: 10, [original]))
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
        let document = WorldDocument(world: world) { target in target == address ? DocumentSource(column: column, digest: Data([1])) : nil }
        let editing = EditingSession(document: document) { _ in }
        editing.select(entities[0])
        editing.inspectEntities()
        await editing.settleCurrentAction()
        editing.objectModel.entitiesNBT = editing.objectModel.entitiesNBT.replacingOccurrences(of: "13.0f", with: "14.0f")
        editing.proposeEntities()
        await editing.settleCurrentAction()
        XCTAssertNotNil(editing.preview)
        editing.apply()
        await editing.waitForAction()
        let changed = try await document.column(address)
        XCTAssertEqual(changed?.entities.first?.data["Items"], .list(type: 10, []))
        XCTAssertEqual(changed?.entities.first?.data["Health"], .float(14))
        editing.undo()
        await editing.waitForAction()
        let restored = try await document.column(address)
        XCTAssertEqual(restored?.entities.first?.data, original)
        await editing.finish()
    }
}
