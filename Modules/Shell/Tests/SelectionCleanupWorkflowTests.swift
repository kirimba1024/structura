import Document
import Editing
import Formats
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionCleanupWorkflowTests: XCTestCase {
    private enum Cleanup: CaseIterable { case largest, small, blocks, expand, shrink }
    private let bedrock = BlockState(name: "minecraft:bedrock", properties: [:])
    private let bounds = BlockSelection(.zero, .init(x: 10, y: 3, z: 10))
    private let stray = BlockPosition(x: 8, y: 1, z: 8)
    private let outside = BlockPosition(x: 9, y: 1, z: 8)
    private let above = BlockPosition(x: 4, y: 2, z: 3)
    private let growth = BlockPosition(x: 3, y: 1, z: 2)
    private var group: [BlockPosition] {
        (3...6).flatMap { x in (3...4).map { z in BlockPosition(x: x, y: 1, z: z) } }
    }

    private func prepare(_ cleanup: Cleanup, in editing: EditingSession) {
        switch cleanup {
        case .largest: editing.proposePreparation(largest: true)
        case .small: editing.filterSmallParts()
        case .blocks: editing.proposePreparation(largest: false)
        case .expand: editing.proposeMorphology(dilate: true)
        case .shrink: editing.proposeMorphology(dilate: false)
        }
    }

    private func writeSource(_ fixture: EditorFeedbackFixture, points: [BlockPosition]) throws -> BlockClipboard {
        let original = fixture.value
        var indices = original.indices
        for p in points { indices[p.x + p.z * original.size.x + p.y * original.size.x * original.size.z] = UInt32(original.palette.count) }
        let value = BlockClipboard(
            dataVersion: original.dataVersion, size: original.size, palette: original.palette + [bedrock], indices: indices,
            objects: original.objects, entities: original.entities)
        try StructureFormat.write(value, to: fixture.file)
        return value
    }

    func testMaskedCleanupInBothApplyModesKeepsUnselectedDataThroughUndoRedoAndSave() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        _ = try writeSource(fixture, points: group + [stray, outside, above])
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let original = try await editing.document.readSelection(bounds)
        editing.groundModel.morphologyRadius = 1
        editing.groundModel.shapeMaterial = "gold_block"
        for immediate in [false, true] {
            for cleanup in Cleanup.allCases {
                editing.setApplyImmediately(immediate)
                editing.select(bounds)
                editing.selectionModel.shape = .floor
                editing.selectionModel.thickness = 2
                editing.selectedCells = Set(group + [stray, growth, above])
                let history = await editing.document.history()
                prepare(cleanup, in: editing)
                await editing.waitForAction()
                if !immediate {
                    XCTAssertNotNil(editing.preview, "\(cleanup): \(editing.statusModel.message)")
                    let pending = try await editing.document.readSelection(bounds)
                    for p in group + [stray, outside, above, growth] { XCTAssertEqual(pending.state(p), original.state(p)) }
                    XCTAssertEqual(pending.objects, original.objects)
                    XCTAssertEqual(pending.entities, original.entities)
                    let beforeApply = await editing.document.history()
                    XCTAssertEqual(beforeApply, history)
                    editing.apply()
                    await editing.waitForAction()
                }
                let changed = try await editing.document.readSelection(bounds)
                let expected = cleanup == .shrink ? BlockState.air : cleanup == .blocks ? BlockState(name: "minecraft:cobblestone", properties: [:]) : bedrock
                for p in group { XCTAssertEqual(changed.state(p), expected, "\(cleanup)") }
                XCTAssertEqual(changed.state(stray), cleanup == .blocks ? expected : cleanup == .expand ? bedrock : .air, "\(cleanup)")
                XCTAssertEqual(changed.state(growth)?.name, cleanup == .expand ? "minecraft:gold_block" : "minecraft:air")
                XCTAssertEqual(changed.state(outside), bedrock)
                XCTAssertEqual(changed.state(above), bedrock)
                XCTAssertEqual(changed.state(.init(x: 4, y: 1, z: 2)), .air)
                XCTAssertEqual(changed.objects, original.objects)
                XCTAssertEqual(changed.entities, original.entities)
                let accepted = await editing.document.history()
                XCTAssertEqual(accepted.cursor, 1)
                XCTAssertEqual(accepted.entries.count, 1)
                XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
                editing.undo()
                await editing.waitForAction()
                let undone = try await editing.document.readSelection(bounds)
                for p in group + [stray, outside, above, growth] { XCTAssertEqual(undone.state(p), original.state(p)) }
                XCTAssertEqual(undone.objects, original.objects)
                XCTAssertEqual(undone.entities, original.entities)
            }
        }
        editing.redo()
        await editing.waitForAction()
        editing.save()
        await editing.settleCurrentAction()
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty, editing.statusModel.fileMessage)
        let saved = try StructureSource(file: fixture.file).clipboard
        XCTAssertEqual(saved.state(stray), .air)
        XCTAssertEqual(saved.state(outside), bedrock)
        XCTAssertEqual(saved.state(above), bedrock)
        XCTAssertEqual(saved.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(saved.objects.first?.data["Items"], .list(type: 10, []))
        XCTAssertEqual(saved.entities?.count, 2)
        XCTAssertTrue(saved.entities?.allSatisfy { $0["CustomCow"] == .long(42) } == true)
        await fixture.session.shutdown()
    }

    func testBlockCleanupCannotClearAnUnselectedEnclosedCell() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        let cube = (1...3).flatMap { y in (11...13).flatMap { z in (11...13).map { x in BlockPosition(x: x, y: y, z: z) } } }
        _ = try writeSource(fixture, points: cube)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let center = BlockPosition(x: 12, y: 2, z: 12)
        editing.select(BlockSelection(.init(x: 11, y: 1, z: 11), .init(x: 13, y: 3, z: 13)))
        editing.selectedCells = Set(cube).subtracting([center])
        editing.proposePreparation(largest: false)
        await editing.waitForAction()
        editing.apply()
        await editing.waitForAction()
        let changed = try await editing.document.readSelection(fixture.value.selection(at: .zero))
        XCTAssertEqual(changed.state(center), bedrock)
        XCTAssertEqual(changed.state(.init(x: 11, y: 2, z: 12))?.name, "minecraft:cobblestone")
        await fixture.session.shutdown()
    }

    func testVirtualCleanupUsesItsOwnContentsAndKeepsEntitiesWithoutEditingTheDocument() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        _ = try writeSource(fixture, points: group + [stray, outside, above])
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(bounds)
        editing.groundModel.morphologyRadius = 1
        editing.groundModel.shapeMaterial = "gold_block"
        let origin = BlockPosition(x: 40, y: 5, z: 40)
        for cleanup in Cleanup.allCases {
            editing.showVirtual(fixture.value, name: "Separate copy", origin: origin)
            let id = editing.virtualStructure?.id
            prepare(cleanup, in: editing)
            await editing.waitForAction()
            let result = try XCTUnwrap(editing.virtualStructure)
            XCTAssertNotEqual(result.id, id)
            XCTAssertEqual(result.name, "Separate copy")
            XCTAssertEqual(result.origin, origin)
            XCTAssertEqual(result.value.entities, fixture.value.entities)
            XCTAssertEqual(result.value.objects.count, cleanup == .small || cleanup == .shrink ? 0 : 1)
            XCTAssertFalse(result.value.palette.contains(bedrock))
            XCTAssertNil(editing.preview)
            let status = await editing.document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        }
        await fixture.session.shutdown()
    }

    func testChangedSelectionCancellationAndRetirementRejectDelayedCleanup() async throws {
        for (index, cleanup) in [Cleanup.largest, .small, .blocks].enumerated() {
            let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
            defer { fixture.remove() }
            _ = try writeSource(fixture, points: group + [stray, outside])
            let bytes = try Data(contentsOf: fixture.file)
            await fixture.open()
            let editing = try XCTUnwrap(fixture.session.editing)
            editing.select(bounds)
            let release = DispatchSemaphore(value: 0)
            let started = expectation(description: "Cleanup worker held")
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [started], timeout: 5)
            prepare(cleanup, in: editing)
            if index == 0 { editing.selectionModel.shape = .floor }
            if index == 1 { editing.cancel() }
            if index == 2 { editing.retire() }
            release.signal()
            try await holding.value
            await editing.settleCurrentAction()
            XCTAssertNil(editing.preview)
            let status = await editing.document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await fixture.session.shutdown()
        }
    }
}
