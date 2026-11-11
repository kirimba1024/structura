import Document
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ApplyFeedbackTests: XCTestCase {
    func testInvalidDestinationStaysUnchangedAndCanBeCorrectedBeforeApplyAndUndo() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("logs").path]))
        session.open(world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: []))
        editing.paste(followCursor: false)
        for (target, expected) in [
            (BlockPosition(x: 512, y: 1, z: 1), "unavailable"), (.init(x: 1, y: -65, z: 1), "height range"), (.init(x: 1, y: 320, z: 1), "height range"),
        ] {
            XCTAssertTrue(editing.movePreview(to: target))
            await editing.previewWork.wait()
            let reason = try XCTUnwrap(EditorCommand.apply.disabledReason(in: session))
            XCTAssertTrue(reason.contains(expected), reason)
            XCTAssertFalse(EditorCommand.apply.enabled(in: session))
            EditorCommand.apply.perform(in: session)
            await editing.waitForAction()
            XCTAssertNotNil(editing.preview)
            let unchanged = await editing.document.history()
            XCTAssertTrue(unchanged.entries.isEmpty)
            XCTAssertTrue(editing.movePreview(to: point))
            await editing.previewWork.wait()
            XCTAssertNil(editing.previewFailure)
            XCTAssertTrue(EditorCommand.apply.enabled(in: session))
            XCTAssertNil(EditorCommand.apply.disabledReason(in: session))
        }
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        let placed = try await editing.document.column(point.column)
        XCTAssertEqual(placed?.sections[0]?.state(1, 1, 1), glass)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        await session.shutdown()
    }
}
