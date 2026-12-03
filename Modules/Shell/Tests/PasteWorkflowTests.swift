import AppKit
import Document
import Editing
import Formats
import Meshing
import PixelUI
import Streaming
import SwiftUI
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PasteWorkflowTests: XCTestCase {
    func testRejectedPasteKeepsPreviewAndAlignedCopyCanBeArmed() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let anchor = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.select(BlockSelection(.zero, .zero))
        editing.retainClipboard(fixture.value)
        XCTAssertTrue(editing.submit(.edit(RegionEdit(selection: BlockSelection(anchor, anchor), state: glass), label: "Previous edit"), immediately: false))
        await editing.waitForAction()
        let priorPreview = editing.previewHistoryID
        let priorTool = session.selectedPointerTool
        func clipboard(side: Int) -> ClipboardSnapshot {
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(side, 1, side), palette: [glass], indices: Array(repeating: 0, count: side * side), objects: [])
            return ClipboardSnapshot(value: value, anchor: anchor)
        }
        session.application.clipboard = clipboard(side: 129)
        session.pasteClipboard()
        XCTAssertEqual(editing.previewHistoryID, priorPreview)
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(session.selectedPointerTool, priorTool)
        XCTAssertEqual(editing.clipboard?.size, fixture.value.size)
        XCTAssertTrue(try XCTUnwrap(editing.statusModel.actionError).contains("81 chunk columns"))

        session.application.clipboard = clipboard(side: 128)
        session.pasteClipboard()
        XCTAssertTrue(editing.isStamping)
        XCTAssertEqual(session.selectedPointerTool, .paint)
        XCTAssertNil(editing.preview)
        let stamp = try XCTUnwrap(editing.placement.stamp)
        XCTAssertEqual(stamp.anchor, anchor)
        XCTAssertThrowsError(try stamp.edit(at: anchor, blocks: true, creatures: true))
        XCTAssertNoThrow(try stamp.edit(at: BlockPosition.zero, blocks: true, creatures: true))
        XCTAssertTrue(editing.isStamping)
        await session.shutdown()
    }

    func testChangingCopyCountKeepsTheCurrentBrushAndItsSeparateClipboard() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let content = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: [])
        editing.retainClipboard(content)
        editing.paste(stamping: true)
        let brush = try XCTUnwrap(editing.placement.stamp)
        editing.retainClipboard(fixture.value)
        editing.placement.beginStamping(brush)
        editing.choosePointerTool(.paint)
        try await acceptPasteOptions(PasteOptions(copies: 2, step: SIMD3(4, 0, 0)), for: .placement, in: editing)
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(plan.repeatCount, 2)
        XCTAssertEqual(plan.clipboard.size, content.size)
        XCTAssertEqual(plan.clipboard.state(.zero), glass)
        XCTAssertEqual(editing.clipboard?.size, fixture.value.size)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await fixture.session.shutdown()
    }

    func testPasteUsesAcceptedClipboardOptionsAndAcceptingDefaultsReturnsToOneCursorCopy() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(BlockSelection(.zero, .zero))
        session.copySelection()
        await editing.waitForAction()
        var options = PasteOptions(includeAir: false, copies: 3, step: SIMD3(4, 0, 0), filter: "gold_block")
        options.blocks = true
        options.creatures = true
        try await acceptPasteOptions(options, for: .clipboard, in: editing)
        session.pasteClipboard()
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(plan.repeatCount, 3)
        XCTAssertFalse(plan.includeAir)
        XCTAssertEqual(editing.pasteOptions, options)
        XCTAssertFalse(editing.isStamping)
        XCTAssertEqual(editing.presentedPreview?.awaitingSurface, true)
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertFalse(editing.submitPreview(immediately: true))
        XCTAssertTrue(editing.movePreview(to: plan.origin))
        await editing.previewWork.wait()
        XCTAssertNotEqual(editing.presentedPreview?.awaitingSurface, true)
        editing.cancel()
        let defaults = editing.pasteOptionsInput(for: .clipboard, reset: true)
        try editing.preparePasteOptions(defaults, target: editing.pasteOptionsTarget(for: .clipboard))
        await editing.waitForAction()
        session.pasteClipboard()
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(try XCTUnwrap(editing.placement.stamp).includeAir)
        XCTAssertEqual(editing.pasteOptions, defaults.options)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testChangingToolsWithZeroOrTwoCopiesPreservesPaintContentWithoutPlacingAnother() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.setApplyImmediately(true)
        let source = BlockSelection(.zero, .zero)
        for copies in [0, 2] {
            editing.select(source)
            session.copySelection()
            await editing.waitForAction()
            session.pasteClipboard()
            XCTAssertTrue(editing.isStamping)
            for index in 0..<copies {
                try editing.stamp(at: .init(x: 10 + index, y: 2, z: 2))
                await editing.waitForAction()
            }
            let history = await editing.document.history()
            let revision = await editing.document.revision
            session.choosePointerTool(.select)
            XCTAssertFalse(editing.isStamping)
            XCTAssertNil(editing.preview)
            XCTAssertEqual(session.editorMode, .select)
            XCTAssertFalse(session.canBrushScene)
            let after = await editing.document.history()
            let finished = await editing.document.revision
            XCTAssertEqual(after.cursor, history.cursor)
            XCTAssertEqual(after.entries.count, copies)
            XCTAssertEqual(finished, revision)
            XCTAssertNotNil(editing.paintClipboard)
            session.choosePointerTool(.paint)
            XCTAssertTrue(editing.isStamping)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testPasteKeepsTheClipboardActiveForTheNextClickInsteadOfThePreviousBrush() async throws {
        for immediate in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let grass = try BlockCatalog.resolve("grass_block")
            editing.chooseMaterial("stone")
            editing.brushModel.brushWidth = 5
            editing.setApplyImmediately(immediate)
            editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [grass], indices: [0], objects: []))
            session.pasteClipboard()
            for (index, x) in [10, 13].enumerated() {
                let ray = fixture.ray(Double(x) + 0.5)
                XCTAssertTrue(editing.beginStructureStroke(ray))
                editing.releaseStructureStroke(ray)
                await editing.placement.waitForStamping()
                await editing.waitForAction()
                await editing.previewWork.wait()
                if !immediate {
                    editing.apply()
                    await editing.waitForAction()
                }
                XCTAssertNil(editing.preview)
                XCTAssertTrue(editing.isStamping)
                XCTAssertFalse(session.canBrushScene)
                XCTAssertEqual(editing.paintClipboard?.state(.zero), grass)
                let column = try await editing.document.column(.init(x: 0, z: 0))
                XCTAssertEqual(column?.sections[0]?.state(x, 1, 2), grass)
                for neighbor in [x - 1, x + 1] { XCTAssertEqual(column?.sections[0]?.state(neighbor, 1, 2), .air) }
                let history = await editing.document.history()
                XCTAssertEqual(history.cursor, index + 1)
            }
            editing.cancel()
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.column(.init(x: 0, z: 0))
            XCTAssertEqual(undone?.sections[0]?.state(10, 1, 2), grass)
            XCTAssertEqual(undone?.sections[0]?.state(13, 1, 2), .air)
            XCTAssertEqual(editing.brushModel.brushWidth, 5)
            await session.shutdown()
        }
    }

    func testCancelPreservesPaintContentAndANewCopyDoesNotChangeTheDocument() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        await fixture.copy()
        let before = await editing.document.snapshot().stateDigest
        editing.paste(stamping: true)
        editing.cancel()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.canPaintStructure)
        XCTAssertNotNil(editing.paintClipboard)
        editing.copy()
        await editing.waitForAction()
        editing.paste(stamping: true)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.canPaintStructure)
        XCTAssertEqual(editing.placement.stamp?.label, "Paste")
        editing.cancel()
        let after = await editing.document.snapshot().stateDigest
        let history = await editing.document.history()
        XCTAssertEqual(after, before)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.bytes)
        await editing.finish()
    }

    func testExpansionCommitsOnlyOnceAndPreservesTheSelectedPaintContent() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        await fixture.copy()
        let before = await editing.document.snapshot().stateDigest
        editing.paste(stamping: true)
        editing.choosePointerTool(.select)
        editing.blockTransform.expand(along: .x, by: 3, in: editing)
        editing.blockTransform.finish(in: editing, immediately: true)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.beginStructureStroke(BlockRay(origin: SIMD3(10.5, 3, 1.5), direction: SIMD3(0, -1, 0))))
        editing.choosePointerTool(.paint)
        XCTAssertTrue(editing.canPaintStructure)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.label, "Expand")
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone, before)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.bytes)
        await editing.finish()
    }

    func testAcceptedPasteCannotRestoreItsGhostAfterCancelOrANewClipboard() async throws {
        for replacement in [false, true] {
            let began = expectation(description: "Accepted placement is refreshing")
            let gate = ExecutionGate()
            let fixture = try PasteFixture { _ in
                began.fulfill()
                await gate.wait()
            }
            defer { fixture.remove() }
            let editing = fixture.editing
            await fixture.copy()
            editing.paste(stamping: true)
            editing.paste()
            editing.movePreview(to: fixture.destination)
            editing.apply()
            await fulfillment(of: [began], timeout: 2)
            if replacement {
                editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: []))
            } else {
                editing.cancel()
            }
            await gate.release()
            await editing.waitForAction()
            XCTAssertNil(editing.preview)
            XCTAssertFalse(editing.placement.followsCursor)
            if replacement { XCTAssertEqual(editing.clipboard?.size, SIMD3(repeating: 1)) } else { XCTAssertNotNil(editing.paintClipboard) }
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.bytes)
            await editing.finish()
        }
    }

    func testPinnedTransformsKeepCoordinatesAndTheSourceThroughApplySaveUndoAndRedo() async throws {
        for (axis, mirror, quarters) in [(BlockAxis.x, true, 1), (.z, true, 1), (.y, false, 1), (.y, false, -1)] {
            let fixture = try PasteFixture()
            defer { fixture.remove() }
            let editing = fixture.editing
            let destination = BlockPosition(x: 4, y: 1, z: 1)
            await fixture.copy()
            editing.choose(destination, extending: false)
            editing.paste()
            editing.setPlacementCoordinate(.x, to: Double(destination.x))
            XCTAssertFalse(editing.placement.followsCursor)
            if mirror { editing.mirrorAxis = axis } else { editing.transformAxis = axis }
            editing.transform(mirror: mirror, quarters: quarters)
            await editing.waitForAction()
            let plan = try XCTUnwrap(editing.preview?.placement)
            XCTAssertEqual(plan.origin, destination, "\(axis) mirror=\(mirror) quarters=\(quarters)")
            XCTAssertFalse(editing.placement.followsCursor)
            let before = await editing.document.history()
            XCTAssertTrue(before.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.bytes)
            editing.apply()
            await editing.waitForAction()
            _ = try await editing.document.save()
            let saved = try StructureFormat.read(fixture.file)
            for y in 1...2 {
                for x in 1...3 {
                    let point = BlockPosition(x: x, y: y, z: 1)
                    XCTAssertEqual(saved.state(point), fixture.value.state(point))
                }
            }
            for object in fixture.value.objects { XCTAssertEqual(saved.objects.first { $0.position == object.position }, object) }
            let original = try XCTUnwrap(fixture.value.entities?.first)
            XCTAssertEqual(saved.entities?.first { $0["UUID"] == original["UUID"] }, original)
            for y in 0..<plan.clipboard.size.y {
                for z in 0..<plan.clipboard.size.z {
                    for x in 0..<plan.clipboard.size.x {
                        let p = BlockPosition(x: x, y: y, z: z)
                        XCTAssertEqual(saved.state(destination + p), plan.clipboard.state(p))
                    }
                }
            }
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            editing.undo()
            await editing.waitForAction()
            _ = try await editing.document.save()
            let undone = try StructureFormat.read(fixture.file)
            XCTAssertEqual(undone.objects, fixture.value.objects)
            XCTAssertEqual(undone.entities, fixture.value.entities)
            for y in 0..<fixture.value.size.y {
                for z in 0..<fixture.value.size.z {
                    for x in 0..<fixture.value.size.x {
                        let p = BlockPosition(x: x, y: y, z: z)
                        XCTAssertEqual(undone.state(p), fixture.value.state(p))
                    }
                }
            }
            editing.redo()
            await editing.waitForAction()
            _ = try await editing.document.save()
            let redone = try StructureFormat.read(fixture.file)
            XCTAssertEqual(redone.size, saved.size)
            XCTAssertEqual(redone.objects, saved.objects)
            XCTAssertEqual(redone.entities, saved.entities)
            for y in 0..<saved.size.y {
                for z in 0..<saved.size.z {
                    for x in 0..<saved.size.x {
                        let p = BlockPosition(x: x, y: y, z: z)
                        XCTAssertEqual(redone.state(p), saved.state(p))
                    }
                }
            }
            await editing.finish()
        }
    }

    func testNewCopyResetsPasteOptionsAndKeepsPaintConditionsAndOneUndo() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        await fixture.copy()
        try await acceptPasteOptions(PasteOptions(includeAir: false, copies: 5, step: SIMD3(4, 0, 0), filter: "stone"), for: .clipboard, in: editing)
        editing.materialModel.filterExpression = "diamond_block"
        XCTAssertTrue(editing.placement.setContents(blocks: false))
        await fixture.copy()
        editing.choose(fixture.destination, extending: false)
        editing.paste()
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(plan.repeatCount, 1)
        XCTAssertTrue(plan.includeAir)
        XCTAssertTrue(plan.blocks)
        XCTAssertTrue(plan.creatures)
        XCTAssertTrue(plan.predicate.matches(.air, at: .zero, object: nil))
        XCTAssertEqual(editing.pasteOptions, PasteOptions())
        XCTAssertEqual(editing.materialModel.filterExpression, "diamond_block")
        try await snapshot(PlacementSettings(editing: editing).padding(8), name: "paste-defaults")
        editing.apply()
        await editing.waitForAction()
        let pasted = try await fixture.read(at: fixture.destination)
        XCTAssertEqual(pasted.state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(pasted.state(BlockPosition(x: 1, y: 0, z: 0))?.name, "minecraft:glass")
        XCTAssertEqual(pasted.state(BlockPosition(x: 0, y: 1, z: 0)), .air)
        XCTAssertEqual(pasted.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(pasted.entities?.first?["CustomMob"], .long(42))
        let untouched = try await fixture.read(at: fixture.destination + BlockPosition(x: 4, y: 0, z: 0))
        XCTAssertEqual(untouched.state(.zero)?.name, "minecraft:gold_block")
        XCTAssertNil(editing.preview)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await fixture.read(at: fixture.destination)
        for y in 0...1 { for x in 0...2 { XCTAssertEqual(restored.state(BlockPosition(x: x, y: y, z: 0))?.name, "minecraft:gold_block") } }
        XCTAssertTrue(restored.objects.isEmpty)
        XCTAssertTrue(restored.entities?.isEmpty != false)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.bytes)
        await editing.finish()
    }

    func testExplicitOptionsRepeatOnlyThePreviewAndPreserveDestinationAirAndUndo() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        await fixture.copy()
        editing.choose(fixture.destination, extending: false)
        try await acceptPasteOptions(PasteOptions(includeAir: false, copies: 3, step: SIMD3(4, 0, 0), filter: "gold_block"), for: .clipboard, in: editing)
        editing.paste()
        XCTAssertEqual(editing.pasteOptions.copies, 3)
        XCTAssertFalse(editing.pasteOptions.includeAir)
        XCTAssertEqual(editing.pasteOptions.filter, "gold_block")
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        try await snapshot(PlacementSettings(editing: editing).padding(8), name: "paste-explicit-options")
        try await snapshot(PasteOptionsEditor(editing: editing) {}, name: "paste-options-editor")
        editing.apply()
        await editing.waitForAction()
        for offset in [0, 4, 8] {
            let pasted = try await fixture.read(at: fixture.destination + BlockPosition(x: offset, y: 0, z: 0))
            XCTAssertEqual(pasted.state(.zero)?.name, "minecraft:stone")
            XCTAssertEqual(pasted.state(BlockPosition(x: 0, y: 1, z: 0))?.name, "minecraft:gold_block")
            XCTAssertEqual(pasted.objects.first?.data["CustomChest"], .long(99))
            XCTAssertEqual(pasted.entities?.first?["CustomMob"], .long(42))
        }
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        for offset in [0, 4, 8] {
            let restored = try await fixture.read(at: fixture.destination + BlockPosition(x: offset, y: 0, z: 0))
            XCTAssertEqual(restored.state(.zero)?.name, "minecraft:gold_block")
            XCTAssertTrue(restored.objects.isEmpty)
            XCTAssertTrue(restored.entities?.isEmpty != false)
        }
        let defaults = editing.pasteOptionsInput(for: .clipboard, reset: true)
        try editing.preparePasteOptions(defaults, target: editing.pasteOptionsTarget(for: .clipboard))
        await editing.waitForAction()
        editing.paste()
        XCTAssertEqual(editing.preview?.placement?.repeatCount, 1)
        XCTAssertEqual(editing.pasteOptions, defaults.options)
        editing.cancel()
        await editing.finish()
    }

    func testAcceptingDefaultPlacementOptionsKeepsTheTransformedGhostAndItsPositionWithoutApplyingIt() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        await fixture.copy()
        editing.choose(fixture.destination, extending: false)
        editing.paste()
        editing.transformAxis = .y
        editing.transform(mirror: false)
        await editing.waitForAction()
        try await acceptPasteOptions(PasteOptions(includeAir: false, copies: 3, step: SIMD3(4, 0, 0), filter: "gold_block"), for: .placement, in: editing)
        editing.setPlacement(blocks: false)
        let original = AsyncTestCheckpoint(try XCTUnwrap(editing.preview?.placement))
        let followsCursor = editing.placement.followsCursor
        let defaults = editing.pasteOptionsInput(for: .placement, reset: true)
        try editing.preparePasteOptions(defaults, target: editing.pasteOptionsTarget(for: .placement))
        await editing.waitForAction()
        let reset = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(reset.origin, original.value.origin)
        XCTAssertEqual(reset.clipboard.size, original.value.clipboard.size)
        XCTAssertEqual(reset.clipboard.indices, original.value.clipboard.indices)
        XCTAssertEqual(reset.clipboard.objects, original.value.clipboard.objects)
        XCTAssertEqual(editing.placement.followsCursor, followsCursor)
        XCTAssertEqual(editing.pasteOptions, PasteOptions())
        XCTAssertTrue(reset.blocks)
        XCTAssertTrue(reset.creatures)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        editing.cancel()
        await editing.finish()
    }

    func testInvalidOptionsLeaveTheExistingPreviewAndAcceptedOptionsUnchanged() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        await fixture.copy()
        editing.choose(fixture.destination, extending: false)
        editing.paste()
        for options in [PasteOptions(copies: 0), PasteOptions(step: SIMD3(Int.max, 0, 0)), PasteOptions(filter: "stone[")] {
            var input = editing.pasteOptionsInput(for: .placement)
            input.options = options
            XCTAssertThrowsError(try editing.preparePasteOptions(input, target: editing.pasteOptionsTarget(for: .placement)))
            XCTAssertEqual(editing.pasteOptions, PasteOptions())
            XCTAssertEqual(editing.preview?.placement?.origin, fixture.destination)
            XCTAssertEqual(editing.preview?.placement?.repeatCount, 1)
        }
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        editing.cancel()
        await editing.finish()
    }

    func testOriginalPositionPreviewsTheKnownSourceWithoutRestoringSelectionOrApplying() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        await fixture.copy()
        XCTAssertEqual(editing.clipboardOrigin, fixture.source.lower)
        editing.choose(fixture.destination, extending: false)
        editing.pasteAtOriginalPosition()
        XCTAssertEqual(editing.preview?.placement?.origin, fixture.source.lower)
        XCTAssertEqual(editing.selection, BlockSelection(fixture.destination, fixture.destination))
        XCTAssertFalse(editing.placement.followsCursor)
        XCTAssertEqual(editing.preview?.placement?.repeatCount, 1)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        editing.cancel()
        editing.retainClipboard(fixture.value)
        XCTAssertNil(editing.clipboardOrigin)
        XCTAssertNotNil(editing.originalPasteUnavailable)
        editing.pasteAtOriginalPosition()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("no known source position"))
        await editing.finish()
    }

    func testVirtualSourceAndUpgradeKeepKnownCoordinatesButANewClipboardClearsThem() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        let origin = BlockPosition(x: 40, y: 1, z: 8)
        editing.showVirtual(fixture.value, name: "Copy", origin: origin)
        editing.copy()
        XCTAssertEqual(editing.clipboardOrigin, origin)
        editing.clipboardAnchor = BlockPosition(x: 1, y: 0, z: 1)
        editing.upgradeClipboard()
        await editing.settleCurrentAction()
        XCTAssertTrue(editing.statusModel.fileMessage.contains("upgraded"))
        XCTAssertEqual(editing.clipboardOrigin, origin)
        XCTAssertEqual(editing.clipboardAnchor, BlockPosition(x: 1, y: 0, z: 1))
        editing.pasteAtOriginalPosition()
        XCTAssertEqual(editing.preview?.placement?.origin, origin)
        editing.cancel()
        editing.showVirtual(fixture.value, name: "Imported file")
        XCTAssertNil(editing.clipboardOrigin)
        XCTAssertNotNil(editing.originalPasteUnavailable)
        await editing.finish()
    }

    func testVirtualCopyAndPasteKeepExplicitAirAndDestinationFilterOptions() async throws {
        let fixture = try PasteFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        let copied = AsyncTestCheckpoint(try await editing.document.readSelection(fixture.source))
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        _ = try await editing.document.fill(BlockSelection(fixture.destination, fixture.destination), with: dirt, id: UUID())
        await editing.refreshStatus()
        editing.showVirtual(copied.value, name: "House", origin: fixture.source.lower)
        editing.copy()
        try await acceptPasteOptions(PasteOptions(includeAir: false, copies: 5, step: SIMD3(4, 0, 0), filter: "gold_block"), for: .clipboard, in: editing)
        editing.paste(stamping: true)
        XCTAssertTrue(editing.isStamping)
        XCTAssertFalse(try XCTUnwrap(editing.placement.stamp).includeAir)
        editing.setApplyImmediately(true)
        try editing.stamp(at: fixture.destination)
        await editing.waitForAction()
        let pasted = try await fixture.read(at: fixture.destination)
        XCTAssertEqual(pasted.state(.zero), dirt)
        XCTAssertEqual(pasted.state(BlockPosition(x: 0, y: 1, z: 0))?.name, "minecraft:gold_block")
        XCTAssertEqual(pasted.state(BlockPosition(x: 1, y: 0, z: 0))?.name, "minecraft:glass")
        XCTAssertEqual(pasted.objects.first?.data["CustomChest"], .long(99))
        let untouched = try await fixture.read(at: fixture.destination + BlockPosition(x: 4, y: 0, z: 0))
        XCTAssertEqual(untouched.state(.zero)?.name, "minecraft:gold_block")
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 2)
        editing.undo()
        await editing.waitForAction()
        let restored = try await fixture.read(at: fixture.destination)
        XCTAssertEqual(restored.state(.zero), dirt)
        XCTAssertEqual(restored.state(BlockPosition(x: 1, y: 0, z: 0))?.name, "minecraft:gold_block")
        XCTAssertTrue(restored.objects.isEmpty)
        await editing.finish()
    }

    private func snapshot<V: View>(_ view: V, name: String) async throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let host = NSHostingView(
            rootView: VStack(alignment: .leading) {
                view
                Spacer(minLength: 0)
            }
            .frame(width: 320, height: 650).font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light)
            .buttonStyle(PixelButtonStyle()).background(Appearance.paper))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 650)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}

@MainActor private final class PasteFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let source = BlockSelection(BlockPosition(x: 1, y: 1, z: 1), BlockPosition(x: 3, y: 2, z: 1))
    let destination = BlockPosition(x: 9, y: 1, z: 1)
    let file: URL
    let value: BlockClipboard
    let bytes: Data
    let editing: EditingSession

    init(changed: @escaping @Sendable (DocumentChange) async -> Void = { _ in }) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        file = root.appendingPathComponent("house.nbt")
        let size = SIMD3(24, 4, 4)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        func set(_ x: Int, _ y: Int, _ palette: UInt32) { indices[x + size.x + y * size.x * size.z] = palette }
        set(1, 1, 1)
        set(2, 1, 2)
        set(3, 1, 3)
        set(2, 2, 1)
        for x in 9...19 {
            set(x, 1, 4)
            set(x, 2, 4)
        }
        let object = BlockEntity(
            position: BlockPosition(x: 3, y: 1, z: 1),
            data: .compound(["id": .string("minecraft:chest"), "x": .int(3), "y": .int(1), "z": .int(1), "CustomChest": .long(99)]))
        let entity = NBT.compound([
            "id": .string("minecraft:zombie"), "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(2.25), .double(1), .double(1.5)]),
            "CustomMob": .long(42),
        ])
        value = BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [BlockState.air] + ["stone", "glass", "chest", "gold_block"].map { BlockState(name: "minecraft:" + $0, properties: [:]) },
            indices: indices, objects: [object], entities: [entity])
        try StructureFormat.write(value, to: file)
        bytes = try Data(contentsOf: file)
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source)) {
            try await store.documentSource($0)
        }
        editing = EditingSession(document: document, structure: source, changed: changed)
    }

    func copy() async {
        await editing.refreshStatus()
        editing.select(source)
        editing.copy()
        await editing.waitForAction()
    }

    func read(at origin: BlockPosition) async throws -> BlockClipboard {
        try await editing.document.readSelection(BlockSelection(origin, origin + BlockPosition(x: 2, y: 1, z: 0)))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
