import Document
import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class EntityStructureGrowthTests: XCTestCase {
    private let bounds = BlockSelection(.zero, .zero)

    func testSingleEntityMoveGrowsStructureAtApplyAndUndoRestoresTheOriginalVolume() async throws {
        for delta in [SIMD3(2, 0, 0), SIMD3(5, 0, 0), SIMD3(-17, 3, -1), SIMD3(18, -2, 17)] {
            let (document, entities) = try fixture()
            let original = await document.snapshot()
            var pose = EntityPose(entities[0])
            pose.position += SIMD3<Double>(delta)
            let moved = try EntityTransform.applying(pose, to: entities[0], dataVersion: 3955)
            let plan = EntityTransformPlan(before: entities[0], after: moved, label: "Move ghast")
            let prepared = try await document.prepareEdit(EditProposal.entity(plan).validatedEdits(), label: plan.label)
            let beforeApply = await document.snapshot()
            let beforeBounds = await document.bounds
            XCTAssertEqual(beforeApply.stateDigest, original.stateDigest)
            XCTAssertEqual(beforeBounds, bounds)
            _ = try await document.apply(prepared.edit, id: UUID())
            let grown = bounds.union(BlockSelection(.zero + delta, .zero + delta))
            let afterBounds = await document.bounds
            XCTAssertEqual(afterBounds, grown)
            let actual = try await roots(document, in: grown)
            XCTAssertEqual(actual.count, 2)
            XCTAssertEqual(actual.first { $0["id"]?.text == "minecraft:ghast" }, moved.data)
            XCTAssertEqual(actual.first { $0["id"]?.text == "minecraft:pig" }, entities[2].data)
            let column = try await document.column(.init(x: 0, z: 0))
            XCTAssertEqual(column?.sections[0]?.state(0, 0, 0).name, "minecraft:stone")
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            _ = try await document.undo(id: UUID())
            let restored = await document.snapshot()
            let restoredBounds = await document.bounds
            XCTAssertEqual(restored.stateDigest, original.stateDigest)
            XCTAssertEqual(restoredBounds, bounds)
            _ = try await document.redo(id: UUID())
            let redoneBounds = await document.bounds
            XCTAssertEqual(redoneBounds, grown)
            let redone = try await roots(document, in: grown)
            XCTAssertEqual(Set(redone), Set(actual))
        }
    }

    func testGroupMoveAndDeleteUseTheSameStructureExtentAndUndoRestoresBoth() async throws {
        let (document, entities) = try fixture()
        let group = try EntitySelection([entities[0], entities[2]])
        let moved = try group.moved(by: SIMD3(-17, 2, 17))
        let proposal = EditProposal.entityGroup(EntityGroupEdit(before: group, after: moved))
        _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
        let grown = bounds.union(moved.bounds)
        let movedBounds = await document.bounds
        XCTAssertEqual(movedBounds, grown)
        let actual = try await roots(document, in: grown)
        XCTAssertEqual(Set(actual), Set(moved.entities.map(\.data)))
        let deleting = EditProposal.entityGroup(EntityGroupEdit(before: moved, after: nil))
        _ = try await document.edit(deleting.validatedEdits(), label: deleting.label, id: UUID())
        let deleted = try await roots(document, in: grown)
        let deletedBounds = await document.bounds
        XCTAssertTrue(deleted.isEmpty)
        XCTAssertEqual(deletedBounds, grown)
        _ = try await document.undo(id: UUID())
        let restoredGroup = try await roots(document, in: grown)
        XCTAssertEqual(Set(restoredGroup), Set(actual))
        _ = try await document.undo(id: UUID())
        let originalBounds = await document.bounds
        let original = try await roots(document, in: bounds)
        XCTAssertEqual(originalBounds, bounds)
        XCTAssertEqual(Set(original), Set([entities[0].data, entities[2].data]))
    }

    func testEntityMoveStillRejectsAnUnavailableWorldColumnAndInvalidWorldHeight() async throws {
        for delta in [SIMD3(32, 0, 0), SIMD3(0, 400, 0)] {
            let (document, entities) = try fixture(isWorld: true)
            let original = await document.snapshot()
            var pose = EntityPose(entities[0])
            pose.position += SIMD3<Double>(delta)
            let plan = EntityTransformPlan(before: entities[0], after: try EntityTransform.applying(pose, to: entities[0]), label: "Move ghast")
            do {
                _ = try await document.prepareEdit(EditProposal.entity(plan).validatedEdits(), label: plan.label)
                XCTFail("Moved an entity into unavailable world data")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(delta.y == 0 ? "unavailable" : "height range"), error.localizedDescription)
            }
            let after = await document.snapshot()
            let status = await document.status()
            XCTAssertEqual(after.stateDigest, original.stateDigest)
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
        }
    }

    private func roots(_ document: WorldDocument, in bounds: BlockSelection) async throws -> [NBT] {
        var entities: [WorldEntity] = []
        for address in bounds.columns {
            if let column = try await document.column(address) { entities += column.entities }
        }
        return try EntityTree.roots(entities)
    }

    private func fixture(isWorld: Bool = false) throws -> (WorldDocument, [WorldEntity]) {
        func node(_ id: String, uuid: Int32) -> NBT {
            .compound([
                "id": .string("minecraft:" + id), "UUID": .ints([0, 0, 0, uuid]),
                "Pos": .list(type: 6, [.double(0.5), .double(0.25), .double(0.5)]),
                "Rotation": .list(type: 5, [.float(13), .float(0)]), "Health": .float(7),
                "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 8, []),
            ])
        }
        guard case .compound(var ghast) = node("ghast", uuid: 1) else { throw WorldError.invalid("Invalid fixture") }
        ghast["Passengers"] = .list(type: 10, [node("chicken", uuid: 2)])
        let entities = try WorldEntity.read(.list(type: 10, [.compound(ghast), node("pig", uuid: 3)]), dataVersion: 3955)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        let source = DocumentSource(
            column: ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices)],
                sourceBytes: 0, fingerprint: 0, entities: entities), digest: Data([1]))
        let context = EntityGrowthContext(isWorld: isWorld)
        let document = WorldDocument(world: context.url, bounds: isWorld ? nil : bounds, context: context) { address in
            address == source.column.address ? source : nil
        }
        return (document, entities)
    }
}

private struct EntityGrowthContext: DocumentContext {
    let isWorld: Bool
    let url = URL(fileURLWithPath: "/in-memory/entity-growth/" + UUID().uuidString)
    var structureVersion: Int? { isWorld ? nil : 3955 }
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: 3955, height: .overworld) }
    func editingHeight() throws -> WorldHeight? { isWorld ? .overworld : nil }
}
