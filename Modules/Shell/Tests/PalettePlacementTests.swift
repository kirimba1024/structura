import Document
import Editing
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PalettePlacementTests: XCTestCase {
    func testPaletteChoiceNeverPlacesAtThePreviousSelectionAndImmediateNeedsOnlyASceneClick() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let originalData = try XCTUnwrap(fixture.value.entities?.first)
        let existing = try await [ColumnAddress(x: 0, z: 0)].asyncEntities(in: editing.document)
        let original = try XCTUnwrap(existing.first { $0.data == originalData })
        editing.select(original)
        await editing.waitForSelection()
        editing.setApplyImmediately(true)
        var placed: [WorldEntity] = []
        for (index, choice) in [
            (ScenePaletteTab.items, "minecraft:diamond"), (.effects, "minecraft:lightning_bolt"), (.entities, "minecraft:pig"), (.items, "minecraft:blue_bed"),
        ].enumerated() {
            session.choosePaletteTab(choice.0)
            session.choosePalette(choice.1, kind: choice.0.kind)
            await session.palettePlacement.wait()
            XCTAssertTrue(editing.isStamping)
            if choice.0 == .entities { XCTAssertEqual(editing.placementName, "Pig") }
            XCTAssertNil(editing.preview)
            XCTAssertNil(editing.placement.hint)
            let before = await editing.document.history()
            XCTAssertEqual(before.entries.count, index)
            let ray = fixture.ray(10.5 + Double(index) * 2)
            editing.trackPlacement(ray)
            await editing.placement.waitForTracking()
            await editing.previewWork.wait()
            XCTAssertNotNil(editing.placement.hint)
            XCTAssertEqual(editing.placement.hint?.label, "Place")
            editing.stamp(ray)
            await editing.placement.waitForStamping()
            await editing.waitForAction()
            XCTAssertNil(editing.preview, editing.statusModel.message)
            let all = try await [ColumnAddress(x: 0, z: 0), .init(x: 1, z: 0)].asyncEntities(in: editing.document)
            XCTAssertTrue(all.contains(original))
            for prior in placed { XCTAssertTrue(all.contains(prior)) }
            let added = try XCTUnwrap(all.first { $0 != original && !placed.contains($0) && $0.position.x == 10.5 + Double(index) * 2 })
            XCTAssertEqual(added.position.y, 1)
            XCTAssertEqual(added.id, choice.0 == .items ? "minecraft:item" : choice.1)
            if choice.0 == .items { XCTAssertEqual(added.data["Item"]?["id"], .string(choice.1)) }
            placed.append(added)
        }
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 4)
        XCTAssertEqual(history.entries.map(\.label), ["Place", "Place", "Place", "Place"])
        XCTAssertEqual(Set(placed.compactMap { EntityIdentity($0.data) }).count, 4)
        await session.shutdown()
    }

    func testDroppedItemHoverKeepsItsIdentityThroughPlacement() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(true)
        session.choosePalette("minecraft:oak_wood", kind: .item)
        await session.palettePlacement.wait()
        var hovering: [EntityIdentity] = []
        for x in [10.5, 11.5, 12.5] {
            editing.trackPlacement(fixture.ray(x))
            await editing.placement.waitForTracking()
            await editing.previewWork.wait()
            guard case .edit(let hint, _, _) = editing.placement.hint else { return XCTFail("Expected a dropped item at \(x)") }
            XCTAssertTrue(hint.preserveEntityIDs)
            let item = try XCTUnwrap(hint.clipboard?.entities?.first)
            hovering.append(try XCTUnwrap(EntityIdentity(item)))
        }
        XCTAssertEqual(Set(hovering).count, 1)
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        for x in [12.5, 14.5] {
            editing.stamp(fixture.ray(x))
            await editing.placement.waitForStamping()
            await editing.waitForAction()
        }
        let placed = try await [ColumnAddress(x: 0, z: 0)].asyncEntities(in: editing.document).filter {
            $0.id == "minecraft:item" && $0.data["Item"]?["id"]?.text == "minecraft:oak_wood"
        }
        XCTAssertEqual(Set(placed.map(\.position.x)), [12.5, 14.5])
        let first = try XCTUnwrap(placed.first { $0.position.x == 12.5 })
        XCTAssertEqual(EntityIdentity(first.data), hovering.first)
        XCTAssertEqual(Set(placed.compactMap { EntityIdentity($0.data) }).count, 2)
        await session.shutdown()
    }

    func testDraggingRepeatedEntityStampsKeepsTheFirstCopiesAndUsesFreshIdentities() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(true)
        session.choosePalette("minecraft:pig", kind: .entity)
        await session.palettePlacement.wait()
        for (index, x) in [10.5, 12.5, 14.5, 16.5].enumerated() {
            editing.stamp(fixture.ray(x), spaced: index != 0)
            await editing.placement.waitForStamping()
            await editing.waitForAction()
        }
        let entities = try await [ColumnAddress(x: 0, z: 0), .init(x: 1, z: 0)].asyncEntities(in: editing.document).filter { $0.id == "minecraft:pig" }
        XCTAssertEqual(Set(entities.map { $0.position.x }), [10.5, 12.5, 14.5, 16.5])
        XCTAssertEqual(Set(entities.compactMap { EntityIdentity($0.data) }).count, 4)
        editing.undo()
        await editing.waitForAction()
        let undone = try await [ColumnAddress(x: 0, z: 0), .init(x: 1, z: 0)].asyncEntities(in: editing.document).filter { $0.id == "minecraft:pig" }
        XCTAssertEqual(undone.count, 3)
        await session.shutdown()
    }

    func testChangingPaletteTabsRetiresTheOldBrushStampAndLateTemplateWithoutWriting() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.chooseMaterial("minecraft:gold_block")
        editing.hoverBrush(at: .init(x: 10, y: 0, z: 2))
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.placement.hint)
        session.palettePlacement.start { ticket in
            await Task.yield()
            if session.palettePlacement.accepts(ticket) { editing.chooseMaterial("minecraft:dirt") }
        }
        let lateTemplate = try XCTUnwrap(session.palettePlacement.task)
        for tab in [ScenePaletteTab.entities, .items, .effects] {
            session.choosePaletteTab(tab)
            XCTAssertEqual(session.paletteTab, tab)
            XCTAssertEqual(editing.brushModel.pointerTool, .paint)
            XCTAssertNil(editing.brushHoverPoint)
            XCTAssertNil(editing.placement.hint)
            XCTAssertFalse(editing.isStamping)
            XCTAssertEqual(session.palettePrompt, tab.prompt)
            XCTAssertTrue(session.paintCatalogShown)
        }
        await lateTemplate.value
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:gold_block")
        session.choosePointerTool(.select)
        session.choosePointerTool(.paint)
        XCTAssertEqual(editing.brushModel.pointerTool, .paint)
        XCTAssertEqual(session.palettePrompt, ScenePaletteTab.effects.prompt)
        session.palettePlacement.start { ticket in
            await Task.yield()
            if session.palettePlacement.accepts(ticket) { editing.chooseMaterial("minecraft:dirt") }
        }
        let closedTemplate = try XCTUnwrap(session.palettePlacement.task)
        session.choosePointerTool(.select)
        await closedTemplate.value
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:gold_block")
        session.choosePointerTool(.paint)
        session.choosePalette("minecraft:pig", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertTrue(editing.isStamping)
        session.choosePaletteTab(.items)
        XCTAssertFalse(editing.isStamping)
        XCTAssertNil(editing.placement.hint)
        session.choosePaletteTab(.blocks)
        XCTAssertEqual(editing.brushModel.pointerTool, .paint)
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:gold_block")
        XCTAssertNil(session.palettePrompt)
        let status = await editing.document.status()
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(editing.documentRevision, 0)
        await session.shutdown()
    }

    func testPreviewModeKeepsAStampUncommittedUntilApplyAndCancelDoesNotChangeTheWorld() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        session.choosePalette("minecraft:diamond", kind: .item)
        await session.palettePlacement.wait()
        editing.stamp(fixture.ray(10.5))
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        let before = await editing.document.status()
        XCTAssertFalse(before.canUndo)
        XCTAssertTrue(session.canChoosePalette)
        editing.cancel()
        await editing.previewWork.wait()
        session.choosePaletteTab(.effects)
        session.choosePalette("minecraft:lightning_bolt", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.placement.hint)
        editing.stamp(fixture.ray(14.5))
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        let all = try await [ColumnAddress(x: 0, z: 0)].asyncEntities(in: editing.document)
        XCTAssertFalse(all.contains { $0.id == "minecraft:item" })
        XCTAssertEqual(all.first { $0.id == "minecraft:lightning_bolt" }?.position, SIMD3(14.5, 1, 2.5))
        await session.shutdown()
    }
}

extension Array where Element == ColumnAddress {
    fileprivate func asyncEntities(in document: WorldDocument) async throws -> [WorldEntity] {
        var result: [WorldEntity] = []
        for address in self { result += try await document.column(address)?.entities ?? [] }
        return result
    }
}
