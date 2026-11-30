import DataEditing
import Document
import Editing
import Foundation
import WorldModel
import XCTest

@MainActor final class HeadlessNBTEditingTests: XCTestCase {
    func testNBTPreviewCancelApplyAndOneUndoPreserveTypedDataWithoutPresentation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let position = BlockPosition(x: 1, y: 1, z: 1)
        let chest = BlockState(name: "minecraft:chest", properties: ["facing": "north", "type": "single"])
        let object = BlockEntity(
            position: position,
            data: .compound([
                "id": .string("minecraft:chest"), "Items": .list(type: 10, []), "CustomName": .string("Original"),
                "Foreign": .long(9_007_199_254_740_993), "ForeignEmpty": .list(type: 4, []),
            ])
        ).moved(to: position)
        let column = ChunkColumn(
            address: position.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [chest], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0, blockEntities: [object])
        let document = WorldDocument(world: directory) { target in
            target == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document) { _ in }
        editing.setCorner(position, second: false)
        editing.inspectBlock()
        await editing.waitForDataChange()
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "Original", with: "Changed")
        editing.proposeNBT(immediately: false)
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.presentedPreview?.edit, editing.previewDetail)
        XCTAssertNil(editing.presentedPreview?.render)
        editing.cancel()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.objectModel.dataInput.current(.block(position))?.isDirty == true)
        var current = try await document.column(column.address)
        XCTAssertEqual(current?.blockEntities, [object])
        var history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        editing.proposeNBT(immediately: false)
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.presentedPreview?.edit, editing.previewDetail)
        editing.apply()
        await editing.waitForAction()
        current = try await document.column(column.address)
        let changed = try XCTUnwrap(current?.blockEntities.first?.data)
        XCTAssertEqual(changed["CustomName"], .string("Changed"))
        XCTAssertEqual(changed["Foreign"], object.data["Foreign"])
        XCTAssertEqual(changed["ForeignEmpty"], .list(type: 4, []))
        XCTAssertEqual(changed["Items"], .list(type: 10, []))
        history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.cursor, 1)
        editing.undo()
        await editing.waitForAction()
        current = try await document.column(column.address)
        XCTAssertEqual(current?.blockEntities, [object])
        editing.redo()
        await editing.waitForAction()
        current = try await document.column(column.address)
        XCTAssertEqual(current?.blockEntities.first?.data, changed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        await editing.finish()
    }
}
