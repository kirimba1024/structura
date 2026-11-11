import Editing
import Formats
import Inspection
import Meshing
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class ReadOnlyToolsContractTests: XCTestCase {
    func testReadOnlyToolsPreserveAnAcceptedUnsavedEdit() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let source = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let document = editing.document
        let changed = BlockPosition(x: 1, y: 1, z: 1)
        let chest = BlockPosition(x: 5, y: 1, z: 5)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.perform { document, id in try await document.fill(BlockSelection(changed, changed), with: glass, id: id) }
        await editing.waitForAction()
        let bounds = BlockSelection(.zero, .init(x: 31, y: 7, z: 7))
        func selectAll() async {
            editing.choose(bounds.lower, extending: false)
            editing.choose(bounds.upper, extending: true)
            await editing.waitForSelection()
        }
        await selectAll()
        let snapshot = await document.snapshot()
        let history = await document.history()
        let accepted = try await document.readSelection(SelectionRequest(selection: bounds)).value
        XCTAssertEqual(accepted.state(changed), glass)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.cursor, 1)
        let initialStatus = await document.status()
        XCTAssertTrue(initialStatus.isDirty)
        XCTAssertEqual(accepted.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(accepted.entities?.first?["CustomCow"], .long(42))

        func assertContents(_ actual: BlockClipboard, _ step: String) {
            XCTAssertEqual(actual.size, accepted.size, step)
            XCTAssertEqual(actual.dataVersion, accepted.dataVersion, step)
            XCTAssertEqual(actual.indices.map { actual.palette[Int($0)] }, accepted.indices.map { accepted.palette[Int($0)] }, step)
            XCTAssertEqual(actual.objects, accepted.objects, step)
            XCTAssertEqual(actual.entities, accepted.entities, step)
        }
        func assertUnchanged(_ step: String) async throws {
            let current = await document.snapshot()
            let status = await document.status()
            let currentHistory = await document.history()
            XCTAssertEqual(current.revision, snapshot.revision, step)
            XCTAssertEqual(current.stateDigest, snapshot.stateDigest, step)
            XCTAssertEqual(currentHistory, history, step)
            XCTAssertTrue(status.isDirty, step)
            XCTAssertTrue(editing.statusModel.isDirty, step)
            XCTAssertEqual(try Data(contentsOf: fixture.file), source, step)
            assertContents(try await document.readSelection(SelectionRequest(selection: bounds)).value, step)
        }
        let exported = fixture.root.appendingPathComponent("exported.nbt")
        let steps: [(String, () async throws -> Void)] = [
            (
                "Inspect",
                {
                    editing.choose(chest, extending: false)
                    await editing.waitForSelection()
                    editing.inspectBlock()
                    await editing.waitForAction()
                    XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(99))
                    session.inspection.update(BlockRay(origin: SIMD3(1.5, 5, 1.5), direction: SIMD3(0, -1, 0)), entities: false)
                    await session.inspection.waitUntilIdle()
                    XCTAssertEqual(session.inspection.block, changed)
                    await selectAll()
                }
            ),
            (
                "Search",
                {
                    editing.search.kind = .blocks
                    editing.search.text = "minecraft:glass"
                    editing.search.inSelection = true
                    editing.search.find(selection: bounds, cells: nil, center: .zero, documentRevision: snapshot.revision)
                    await editing.search.waitUntilIdle()
                    XCTAssertEqual(editing.search.result?.total, 1)
                    XCTAssertEqual(editing.search.rows.first?.block, changed)
                }
            ),
            (
                "Copy",
                {
                    editing.copy()
                    await editing.waitForAction()
                    assertContents(try XCTUnwrap(editing.clipboard), "Copy output")
                }
            ),
            (
                "Preview",
                {
                    editing.setApplyImmediately(false)
                    editing.blockTransform.rotate(around: .y, quarters: 1, from: .identity, in: editing)
                    await editing.blockTransform.waitUntilIdle()
                    await editing.previewWork.wait()
                    XCTAssertNotNil(editing.preview)
                    XCTAssertGreaterThan(try XCTUnwrap(editing.presentedPreview?.edit).command.changedBlocks, 0)
                }
            ),
            (
                "Cancel",
                {
                    editing.cancel()
                    await editing.blockTransform.waitUntilIdle()
                    await editing.previewWork.wait()
                    XCTAssertNil(editing.preview)
                    XCTAssertNil(editing.presentedPreview)
                }
            ),
            (
                "Export",
                {
                    editing.exportSelection(to: exported)
                    await editing.waitForDataChange()
                    XCTAssertTrue(FileManager.default.fileExists(atPath: exported.path))
                    let output = try StructureFormat.read(exported)
                    assertContents(output, "Export output")
                    XCTAssertEqual(output.state(changed), glass)
                }
            ),
        ]
        for (name, operation) in steps {
            try await operation()
            try await assertUnchanged(name)
        }
        await session.shutdown()
    }
}
