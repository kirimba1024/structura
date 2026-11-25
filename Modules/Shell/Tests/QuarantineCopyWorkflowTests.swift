import Document
import Editing
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class QuarantineCopyWorkflowTests: XCTestCase {
    func testFailedCopyAndMoveKeepTheEarlierClipboardAndDoNotCreateAPreview() async throws {
        let (fixture, document) = try fixture()
        defer { fixture.remove() }
        let editing = EditingSession(document: document) { _ in }
        editing.select(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point))
        await editing.waitForSelection()
        editing.copy()
        await editing.waitForAction()
        let earlier = try XCTUnwrap(editing.clipboard)
        let point = BlockPosition(x: 2, y: 1, z: 2)
        editing.select(BlockSelection(point, point))
        await editing.waitForSelection()
        let path = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let bytes = try Data(contentsOf: path)
        let before = await document.snapshot()
        for intent in [CopyIntent.copy, .move] {
            editing.copy(intent)
            await editing.waitForAction()
            await editing.previewWork.wait()
            XCTAssertNil(editing.preview)
            XCTAssertEqual(editing.clipboard?.indices, earlier.indices)
            XCTAssertEqual(editing.clipboard?.palette, earlier.palette)
            XCTAssertEqual(editing.clipboard?.objects, earlier.objects)
            XCTAssertTrue(editing.statusModel.message.contains("Issues"), editing.statusModel.message)
            let current = await document.snapshot()
            XCTAssertEqual(current.stateDigest, before.stateDigest)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
        }
        await editing.finish()
    }

    func testCopyToIsolateRefusesTheSameUnreadableContentsWithoutChangingTheSource() async throws {
        let (fixture, document) = try fixture()
        defer { fixture.remove() }
        let editing = EditingSession(document: document) { _ in }
        let point = BlockPosition(x: 2, y: 1, z: 2)
        editing.select(BlockSelection(point, point))
        await editing.waitForSelection()
        let request = try XCTUnwrap(editing.selectionRequest)
        let path = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let bytes = try Data(contentsOf: path)
        do {
            _ = try await editing.readIsolationCopy(request)
            XCTFail("Isolate accepted a chest without its unreadable inventory")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Issues"), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: path), bytes)
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(editing.preview)
        await editing.finish()
    }

    func testSingleBlockIsolateDoesNotCaptureAnUnrelatedUnreadableEntityContainer() async throws {
        let (fixture, document) = try fixture(unreadableBlock: false)
        defer { fixture.remove() }
        let editing = EditingSession(document: document) { _ in }
        let point = BlockPosition(x: 2, y: 1, z: 2)
        editing.select(BlockSelection(point, point))
        await editing.waitForSelection()
        let request = try XCTUnwrap(editing.selectionRequest)
        do {
            _ = try await document.readSelection(request)
            XCTFail("Complete copy silently omitted unreadable entities")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Issues"), error.localizedDescription) }
        let copy = try await editing.readIsolationCopy(request)
        XCTAssertEqual(copy.value.state(.zero)?.name, "minecraft:chest")
        XCTAssertEqual(copy.value.objects.first?.data["test:container"], SaveWorldFixture.typed)
        XCTAssertNil(copy.value.entities)
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    private func fixture(unreadableBlock: Bool = true) throws -> (SaveWorldFixture, WorldDocument) {
        let fixture = try SaveWorldFixture()
        var fields = try SaveWorldFixture.fields(fixture.root())
        let object = try XCTUnwrap(fields["block_entities"]?.items.first)
        if unreadableBlock { fields["block_entities"] = .list(type: 10, [object, object]) }
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(fields))], to: fixture.world.appendingPathComponent("region"))
        if !unreadableBlock {
            var entities = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
            entities["Entities"] = .list(
                type: 10,
                [.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(.nan), .double(1), .double(2)])])])
            try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(entities))], to: fixture.world.appendingPathComponent("entities"))
        }
        return (fixture, fixture.document())
    }
}
