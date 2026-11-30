import Document
import Editing
import Formats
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

    private func prepareClipboardOptions(in editing: EditingSession) async throws -> PasteOptionsInput {
        var input = editing.pasteOptionsInput(for: .clipboard)
        input.options.includeAir = false
        input.options.copies = 2
        input.options.step = SIMD3(4, 0, 0)
        input.creatures = false
        input.spacing = 5
        input.transforms = [.init(axis: .y, mirror: false), .init(axis: .x, mirror: true)]
        try editing.preparePasteOptions(input, target: editing.pasteOptionsTarget(for: .clipboard))
        await editing.waitForAction()
        return input
    }

    func testUpgradeKeepsThePreparedCopyPoseSpacingAndAnotherPaintContent() async throws {
        let editing = editor()
        let original = BlockClipboard(
            dataVersion: 3953, size: SIMD3(2, 1, 3),
            palette: [.init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:oak_planks", properties: [:])],
            indices: [0, 1, 1, 0, 0, 1], objects: [])
        let source = BlockPosition(x: 5, y: 0, z: 6)
        let anchor = BlockPosition(x: 1, y: 0, z: 2)
        editing.retainClipboard(original, origin: source)
        editing.clipboardAnchor = anchor
        let input = try await prepareClipboardOptions(in: editing)
        editing.paste(stamping: true)
        let prepared = try XCTUnwrap(editing.paintClipboard)
        let preparedAnchor = editing.placementAnchor
        let expected = try JavaTranslation.upgrade(prepared).value
        let paint = value("minecraft:gold_block")
        try editing.placeCopy(paint, blocks: true, creatures: false, stamping: true)
        let paintOptions = editing.placement.options
        let paintSpacing = editing.placement.spacing
        editing.upgradeClipboard()
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.dataVersion, 3955, editing.statusModel.fileMessage)
        XCTAssertEqual(editing.clipboard?.size, original.size)
        XCTAssertEqual(editing.clipboardOrigin, source)
        XCTAssertEqual(editing.clipboardAnchor, anchor)
        XCTAssertEqual(editing.pasteOptionsInput(for: .clipboard), input)
        XCTAssertTrue(try XCTUnwrap(editing.paintClipboard).hasSameBlocks(as: paint))
        XCTAssertEqual(editing.placement.options, paintOptions)
        XCTAssertEqual(editing.placement.spacing, paintSpacing)
        editing.paste(followCursor: false)
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(plan.repeatCount, 2)
        XCTAssertEqual(plan.step, SIMD3(4, 0, 0))
        XCTAssertEqual(plan.clipboard.dataVersion, 3955)
        XCTAssertTrue(plan.clipboard.hasSameBlocks(as: expected))
        XCTAssertEqual(editing.placementAnchor, preparedAnchor)
        XCTAssertEqual(editing.placement.spacing, 5)
        XCTAssertFalse(plan.includeAir)
        XCTAssertFalse(plan.creatures)
        XCTAssertTrue(try XCTUnwrap(editing.paintClipboard).hasSameBlocks(as: expected))
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await editing.finish()
    }

    func testRepeatedPasteKeepsItsOwnAnchorAndRotationAfterAnotherStamp() async throws {
        let editing = editor()
        editing.retainClipboard(value("minecraft:stone"))
        editing.clipboardAnchor = .init(x: 1, y: 0, z: 0)
        _ = try await prepareClipboardOptions(in: editing)
        editing.paste(stamping: true)
        let prepared = try XCTUnwrap(editing.paintClipboard)
        let anchor = editing.placementAnchor
        try editing.placeCopy(value("minecraft:gold_block"), blocks: true, creatures: false, stamping: true)
        editing.paste(followCursor: false)
        XCTAssertEqual(editing.placementAnchor, anchor)
        XCTAssertTrue(try XCTUnwrap(editing.paintClipboard).hasSameBlocks(as: prepared))
        editing.setPlacementCoordinate(.x, to: 12)
        XCTAssertEqual(editing.preview?.placement?.origin.x, 12)
        XCTAssertEqual(editing.placementAnchor, anchor)
        var input = editing.pasteOptionsInput(for: .placement)
        input.transforms = [.init(axis: .y, mirror: false)]
        let expected = BlockTransform(axis: .y, mirror: false).point(anchor, size: prepared.size)
        try editing.preparePasteOptions(input, target: editing.pasteOptionsTarget(for: .placement))
        await editing.waitForAction()
        XCTAssertEqual(editing.placementAnchor, expected)
        XCTAssertEqual(editing.preview?.placement?.origin.x, 12)
        await editing.finish()
    }

    func testLateUpgradeKeepsNewerAcceptedPasteOptions() async throws {
        let editing = editor()
        let original = value("minecraft:stone", version: 3953)
        editing.retainClipboard(original)
        let input = try await prepareClipboardOptions(in: editing)
        let release = DispatchSemaphore(value: 0)
        let started = expectation(description: "Upgrade held")
        defer { release.signal() }
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editing.upgradeClipboard()
        let newer = PasteOptions(includeAir: true, copies: 3, step: SIMD3(0, 1, 0))
        editing.pasteOptions = newer
        release.signal()
        try await holding.value
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.dataVersion, original.dataVersion)
        XCTAssertEqual(editing.pasteOptions, newer)
        XCTAssertEqual(editing.pasteOptionsInput(for: .clipboard).transforms, input.transforms)
        XCTAssertEqual(editing.pasteOptionsInput(for: .clipboard).spacing, input.spacing)
        XCTAssertTrue(editing.statusModel.fileMessage.contains("Paste options changed"))
        await editing.finish()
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
        let input = try await prepareClipboardOptions(in: editing)
        let paint = value("minecraft:gold_block")
        try editing.placeCopy(paint, blocks: true, creatures: false, stamping: true)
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
        XCTAssertEqual(editing.pasteOptionsInput(for: .clipboard), input)
        XCTAssertTrue(try XCTUnwrap(editing.paintClipboard).hasSameBlocks(as: paint))
        release.signal()
        try await holding.value
        editing.upgradeClipboard()
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.dataVersion, 3955)
        XCTAssertEqual(editing.pasteOptionsInput(for: .clipboard), input)
        XCTAssertTrue(try XCTUnwrap(editing.paintClipboard).hasSameBlocks(as: paint))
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
        editing.pasteStructure(from: item.file, saved: item)
        retainClipboard("minecraft:gold_block", in: editing)
        release.signal()
        try await holding.value
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.palette, newer)
        XCTAssertEqual(editing.clipboardAnchor, .zero)
        editing.pasteStructure(from: item.file, saved: item)
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.palette, original)
        XCTAssertEqual(editing.clipboardAnchor, anchor)
        await editing.finish()
    }
}
