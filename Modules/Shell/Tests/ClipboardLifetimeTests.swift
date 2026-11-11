import Document
import Editing
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class ClipboardLifetimeTests: XCTestCase {
    private func value(_ name: String, version: Int = 3955) -> BlockClipboard {
        BlockClipboard(dataVersion: version, size: SIMD3(2, 1, 1), palette: [BlockState(name: name, properties: [:])], indices: [0, 0], objects: [])
    }

    private func editor() -> EditingSession {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return EditingSession(document: WorldDocument(world: world) { _ in nil }) { _ in }
    }

    func testDelayedUpgradeCannotReplaceANewerClipboardOrPublishAfterRetire() async throws {
        for retire in [false, true] {
            let editing = editor()
            let original = value("minecraft:stone", version: 3953)
            let newer = value("minecraft:gold_block")
            editing.retainClipboard(original)
            let release = DispatchSemaphore(value: 0)
            let started = expectation(description: "Clipboard worker held")
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [started], timeout: 5)
            editing.upgradeClipboard()
            XCTAssertTrue(editing.fileBusy)
            if retire { editing.retire() } else { editing.retainClipboard(newer) }
            release.signal()
            try await holding.value
            await editing.settleCurrentAction()
            let expected = retire ? original : newer
            XCTAssertEqual(editing.clipboard?.dataVersion, expected.dataVersion)
            XCTAssertEqual(editing.clipboard?.palette, expected.palette)
            XCTAssertEqual(editing.clipboard?.indices, expected.indices)
            XCTAssertFalse(editing.fileBusy)
            if !retire { XCTAssertTrue(editing.statusModel.fileMessage.contains("clipboard changed")) }
            let status = await editing.document.status()
            XCTAssertFalse(status.isDirty)
            await editing.finish()
        }
    }

    func testCurrentClipboardUpgradePublishesTheConvertedVersion() async throws {
        let editing = editor()
        let original = value("minecraft:stone", version: 3953)
        editing.retainClipboard(original)
        editing.upgradeClipboard()
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.dataVersion, 3955)
        XCTAssertEqual(editing.clipboard?.palette, original.palette)
        XCTAssertTrue(editing.statusModel.fileMessage.contains("upgraded"))
        await editing.finish()
    }

    func testCancellingQueuedUpgradeKeepsClipboardAndEndsTheFileStatus() async throws {
        let editing = editor()
        let original = value("minecraft:stone", version: 3953)
        editing.retainClipboard(original)
        editing.statusModel.message = "Ready"
        let release = DispatchSemaphore(value: 0)
        let started = expectation(description: "Upgrade worker held")
        defer { release.signal() }
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editing.upgradeClipboard()
        editing.cancel()
        XCTAssertEqual(editing.statusModel.fileMessage, "Cancelling file operation…")
        await editing.settleCurrentAction()
        XCTAssertFalse(editing.fileBusy)
        XCTAssertEqual(editing.statusModel.fileMessage, "File operation cancelled")
        XCTAssertEqual(editing.statusModel.message, "Ready")
        XCTAssertEqual(editing.clipboard?.dataVersion, original.dataVersion)
        release.signal()
        try await holding.value
        editing.upgradeClipboard()
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.dataVersion, 3955)
        await editing.finish()
    }

    private func fragment(anchor: BlockPosition, in root: URL) throws -> FragmentItem {
        let record = FragmentRecord(name: "Building", tags: [], anchor: anchor, clipboard: value("minecraft:stone"))
        let file = try FragmentLibrary.save(record, to: root)
        return FragmentItem(file: file, name: "Building", legacy: false)
    }

    private func retainClipboard(_ name: String, in editing: EditingSession) {
        editing.retainClipboard(value(name))
    }

    func testDelayedFragmentDoesNotReplaceNewCopyAndCanBeLoadedAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = [BlockState(name: "minecraft:stone", properties: [:])]
        let newer = [BlockState(name: "minecraft:gold_block", properties: [:])]
        let anchor = BlockPosition(x: 1, y: 0, z: 0)
        let item = try fragment(anchor: anchor, in: root)
        let editing = editor()
        let release = DispatchSemaphore(value: 0)
        let started = expectation(description: "Fragment worker held")
        defer { release.signal() }
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editing.loadFragment(item)
        retainClipboard("minecraft:gold_block", in: editing)
        release.signal()
        try await holding.value
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.palette, newer)
        XCTAssertEqual(editing.clipboardAnchor, .zero)
        editing.loadFragment(item)
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.palette, original)
        XCTAssertEqual(editing.clipboardAnchor, anchor)
        await editing.finish()
    }
}
