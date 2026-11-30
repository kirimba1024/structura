import Document
import Editing
import Formats
import Foundation
import Maps
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IndependentCommandInputsTests: XCTestCase {
    func testMoveAndItsCancellationKeepTheCompletedCopyAnchorAndPasteOptionsInBothDocuments() async throws {
        for apply in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let area = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 3, z: 6))
            editing.select(area)
            session.copySelection()
            await editing.waitForAction()
            let copied = try XCTUnwrap(editing.clipboard)
            let origin = editing.clipboardOrigin
            let anchor = BlockPosition(x: 1, y: 0, z: 1)
            editing.clipboardAnchor = anchor
            editing.clipboardCopied?(copied, nil)
            let shared = try XCTUnwrap(session.application.clipboard)
            editing.pasteOptions.includeAir = false
            let options = editing.pasteOptions
            let bytes = try Data(contentsOf: fixture.file)
            let before = await editing.document.snapshot()
            editing.setApplyImmediately(false)
            editing.select(.init(.init(x: 10, y: 0, z: 1), .init(x: 11, y: 0, z: 2)))
            session.copySelection(.move)
            await editing.waitForAction()
            await editing.previewWork.wait()
            XCTAssertNotNil(editing.preview?.placement?.source)
            XCTAssertEqual(editing.placementAnchor, .zero)
            XCTAssertEqual(session.application.clipboard?.id, shared.id)
            editing.blockTransform.move(.init(x: 12, y: 2, z: 1), in: editing)
            editing.blockTransform.finish(in: editing)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            if apply {
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                editing.apply()
                await editing.waitForAction()
                editing.undo()
                await editing.waitForAction()
            } else {
                editing.cancel()
            }
            XCTAssertEqual(editing.clipboard?.indices, copied.indices)
            XCTAssertEqual(editing.clipboard?.objects, copied.objects)
            XCTAssertEqual(editing.clipboard?.entities, copied.entities)
            XCTAssertEqual(editing.clipboardAnchor, anchor)
            XCTAssertEqual(editing.clipboardOrigin, origin)
            XCTAssertEqual(editing.pasteOptions, options)
            XCTAssertEqual(session.application.clipboard?.id, shared.id)
            let after = await editing.document.snapshot()
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            session.restoreCopiedSelection()
            XCTAssertEqual(editing.selection, area)
            session.pasteClipboard()
            XCTAssertEqual(editing.paintClipboard?.indices, copied.indices)
            XCTAssertEqual(editing.placement.stamp?.anchor, anchor)
            session.showIsolate()
            await session.workshop.waitUntilReady()
            let other = try XCTUnwrap(session.workshop.activeEditor)
            other.pasteClipboard()
            XCTAssertEqual(other.editing?.paintClipboard?.indices, copied.indices)
            XCTAssertEqual(other.editing?.placement.stamp?.anchor, anchor)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await session.shutdown()
        }
    }

    func testLibraryInputSavesItsCapturedPayloadWithoutChangingCopyAndRejectsAnInvalidRecord() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 3, z: 6)))
        session.copySelection()
        await editing.waitForAction()
        let source = try XCTUnwrap(session.application.clipboard)
        let originalAnchor = editing.clipboardAnchor
        let workshop = session.workshop
        var input = try XCTUnwrap(workshop.makeLibraryCopyInput())
        XCTAssertEqual(input.name, "Copy")
        XCTAssertTrue(input.tags.isEmpty)
        XCTAssertEqual(input.anchor, originalAnchor)
        input.name = "Saved build"
        input.tags = "Typed, Test"
        input.anchor = .init(x: 1, y: 1, z: 1)
        XCTAssertEqual(editing.clipboardAnchor, originalAnchor)
        XCTAssertEqual(session.application.clipboard?.id, source.id)
        editing.select(.init(.init(x: 10, y: 0, z: 1), .init(x: 11, y: 0, z: 2)))
        session.copySelection()
        await editing.waitForAction()
        let newer = try XCTUnwrap(session.application.clipboard)
        XCTAssertNotEqual(newer.id, source.id)
        editing.pasteOptions.includeAir = false
        let options = editing.pasteOptions
        let directory = fixture.root.appendingPathComponent("saved-copies")
        workshop.collection.configureSavedCopies(directory: directory, legacy: fixture.root.appendingPathComponent("Legacy"))
        workshop.saveClipboardToLibrary(input)
        await workshop.waitForAcceptedWrites()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let stored = try FragmentLibrary.load(XCTUnwrap(files.first))
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(stored.name, input.name)
        XCTAssertEqual(stored.tags, ["Typed", "Test"])
        XCTAssertEqual(stored.anchor, input.anchor)
        XCTAssertEqual(stored.clipboard.indices, source.value.indices)
        XCTAssertEqual(stored.clipboard.objects, source.value.objects)
        XCTAssertEqual(stored.clipboard.entities, source.value.entities)
        XCTAssertEqual(session.application.clipboard?.id, newer.id)
        XCTAssertEqual(editing.clipboard?.indices, newer.value.indices)
        XCTAssertEqual(editing.clipboardAnchor, newer.anchor)
        XCTAssertEqual(editing.pasteOptions, options)
        input.anchor = .init(x: input.clipboard.size.x, y: 0, z: 0)
        workshop.saveClipboardToLibrary(input)
        await workshop.waitForAcceptedWrites()
        XCTAssertTrue(workshop.librarySaveMessage.contains("Invalid fragment anchor"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil), files)
        XCTAssertEqual(session.application.clipboard?.id, newer.id)
        XCTAssertEqual(input.name, "Saved build")
        await session.shutdown()
    }

    func testUnifiedFromChangesOneSourceAndPreservesExactAndMaterialSemanticsThroughUndo() async throws {
        let points = (1...4).map { BlockPosition(x: $0, y: 1, z: 1) }
        let names = [
            "minecraft:oak_stairs[facing=north,half=bottom,shape=straight,waterlogged=false]",
            "minecraft:oak_stairs[facing=east,half=top,shape=straight,waterlogged=false]",
            "minecraft:birch_stairs[facing=west,half=bottom,shape=straight,waterlogged=false]", "minecraft:stone",
        ]
        let states = try names.map { try BlockState(identifier: $0) }
        var indices = [UInt16](repeating: 0, count: 4096)
        for (index, point) in points.enumerated() { indices[point.index] = UInt16(index + 1) }
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air] + states, indices: indices)], sourceBytes: 0, fingerprint: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/unified-source")) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = ScenarioFixture.materials
        editing.setApplyImmediately(false)
        editing.select(.init(points[0], points[3]))
        editing.materialModel.replacement.blockIdentifier = "minecraft:air"
        editing.chooseReplacementSource("minecraft:stone")
        var exact = BlockConditionSet()
        exact.included = [states[0].name]
        exact.properties = states[0].properties
        editing.setReplacementSourceExpression(exact.expression)
        editing.proposeReplacement()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        await editing.waitForAction()
        var result = try await document.column(column.address)
        XCTAssertEqual(result?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(result?.sections[0]?.state(2, 1, 1), states[1])
        XCTAssertEqual(result?.sections[0]?.state(4, 1, 1), states[3])
        editing.undo()
        await editing.waitForAction()
        editing.setReplacementSourceExpression("minecraft:oak_stairs | minecraft:birch_stairs")
        editing.setReplacementSourceMatch(.material)
        editing.materialModel.replacement.blockIdentifier = "minecraft:spruce_stairs"
        editing.proposeReplacement()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        await editing.waitForAction()
        result = try await document.column(column.address)
        for (index, point) in points.prefix(3).enumerated() {
            let state = result?.sections[0]?.state(point.x, point.y, point.z)
            XCTAssertEqual(state?.name, "minecraft:spruce_stairs")
            XCTAssertEqual(state?.properties, states[index].properties)
        }
        XCTAssertEqual(result?.sections[0]?.state(4, 1, 1), states[3])
        editing.undo()
        await editing.waitForAction()
        let restored = try await document.column(column.address)
        XCTAssertEqual(restored?.sections[0], column.sections[0])
        await editing.finish()
    }

    func testPreservedComplexSourceRemainsVisibleUntilExplicitClearAndKeepsTheDestination() {
        let editing = EditingSession(document: WorldDocument(world: URL(fileURLWithPath: "/in-memory/complex-source")) { _ in nil }) { _ in }
        editing.chooseReplacementSource("minecraft:stone")
        editing.materialModel.replacement.blockIdentifier = "minecraft:gold_block"
        editing.materialModel.replacement.filterExpression = "nbt.Custom=7"
        let original = editing.replacementSourceExpression
        XCTAssertNil(BlockConditionSet(expression: original))
        editing.chooseReplacementSource("minecraft:dirt")
        XCTAssertEqual(editing.replacementSourceExpression, original)
        editing.setReplacementSourceMatch(.material)
        XCTAssertEqual(editing.replacementSourceExpression, original)
        editing.setReplacementSourceExpression("")
        XCTAssertEqual(editing.replacementSourceExpression, "")
        XCTAssertTrue(editing.materialModel.replaceAll)
        XCTAssertEqual(editing.materialModel.replacement.blockIdentifier, "minecraft:gold_block")
        editing.materialModel.replacement.filterExpression = "minecraft:stone & y=0..1"
        editing.chooseReplacementSource("minecraft:dirt")
        XCTAssertEqual(BlockConditionSet(expression: editing.replacementSourceExpression)?.height, 0...1)
        XCTAssertEqual(BlockConditionSet(expression: editing.replacementSourceExpression)?.included, ["minecraft:dirt"])
        editing.setReplacementSourceExpression("")
        XCTAssertEqual(editing.replacementSourceExpression, "")
    }

    func testMapFilterChangesItsTypesWithoutChangingAnyMarkerStyle() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        for style in CreatureMarkers.allCases {
            session.maps.creatures = style
            let panel = MapEntityFilterPanel(session: session)
            panel.add("minecraft:cow")
            panel.add("minecraft:boat")
            XCTAssertEqual(session.maps.creatures, style)
            XCTAssertTrue(session.maps.entityFilter.matches("minecraft:cow"))
            XCTAssertFalse(session.maps.entityFilter.matches("minecraft:pig"))
            session.maps.entityFilter.remove("minecraft:cow")
            session.maps.entityFilter.remove("minecraft:boat")
            XCTAssertEqual(session.maps.creatures, style)
            XCTAssertTrue(session.maps.entityFilter.isAll)
        }
        await session.shutdown()
    }
}
