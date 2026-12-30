import AppKit
import Document
import Editing
import Formats
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SemanticTaskBoundaryTests: XCTestCase {
    func testRegionNeverSubstitutesABlockAndScopeChangesCancelOldInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(try XCTUnwrap(editing.documentBounds))
        await editing.waitForSelection()
        let before = await editing.document.snapshot()
        session.openDataEditor()
        let blocks = try XCTUnwrap(session.dataEditor)
        XCTAssertEqual(blocks.target, .block)
        XCTAssertTrue(blocks.bulkBlocks)
        XCTAssertNil(blocks.draft(in: editing))
        let blockForm = DataWorkspace(session: session, editing: editing, players: session.players, context: blocks)
        blockForm.text.wrappedValue = "{CustomChest:0L}"
        session.applyDataEditorChanges(blocks)
        session.previewDataRemoval(blocks)
        await session.waitForDataAcceptance()
        XCTAssertNil(editing.preview)
        session.changeDataScope(.entities, from: blocks)
        await editing.waitForDataChange()
        let entities = try XCTUnwrap(session.dataEditor)
        let draft = try XCTUnwrap(entities.draft(in: editing))
        let form = DataWorkspace(session: session, editing: editing, players: session.players, context: entities)
        let text = try SNBT.encode(NBTPath("Entities[0].CustomCow").replacing(in: SNBT.decode(draft.text), with: .long(123)))
        form.text.wrappedValue = text
        session.changeDataScope(.block, from: entities)
        XCTAssertEqual(session.dataEditor?.target, .block)
        XCTAssertNil(editing.objectModel.dataInput.current(draft.target))
        form.text.wrappedValue = "{Entities:[]}"
        session.previewSelectedNBTChanges(entities)
        session.applyDataEditorChanges(entities)
        XCTAssertNil(editing.objectModel.dataInput.current(draft.target))
        XCTAssertNil(editing.preview)
        let current = try XCTUnwrap(session.dataEditor)
        for tab in DataEditorTab.allCases {
            session.updateDataContext(tab: tab)
            XCTAssertEqual(session.dataEditor?.id, current.id)
            XCTAssertEqual(session.dataEditor?.target, .block)
            XCTAssertEqual(session.dataEditor?.request, blocks.request)
        }
        session.changeDataScope(.entities, from: try XCTUnwrap(session.dataEditor))
        await editing.waitForDataChange()
        let fresh = try XCTUnwrap(session.dataEditor?.draft(in: editing))
        XCTAssertNotEqual(fresh.id, draft.id)
        XCTAssertEqual(try SNBT.decode(fresh.text)["Entities"]?.items.first?["CustomCow"], .long(42))
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testStructureTasksUseIndependentIsolateSettingsAndProtectedSpaceNeverEditsTheSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let source = try XCTUnwrap(session.editing)
        source.select(try XCTUnwrap(source.documentBounds))
        await source.waitForSelection()
        let bytes = try Data(contentsOf: fixture.file)
        let before = await source.document.snapshot()
        session.openTools(.space)
        await session.workshop.waitUntilReady()
        let room = try XCTUnwrap(session.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        XCTAssertTrue(room.isIsolatedWorkspace)
        XCTAssertEqual(room.toolWorkspace, .space)
        editing.groundModel.cleanupOperation = .foliage
        editing.shapeModel.operation = .shrink
        editing.shapeModel.radius = 2
        editing.layerModel.operation = .erase
        editing.layerModel.minimum = 1
        editing.spaceModel.mode = .aura
        for section in ToolSection.structureTasks {
            room.openTools(section)
            XCTAssertEqual(room.toolWorkspace, section)
            XCTAssertTrue(room.showsScene)
        }
        XCTAssertEqual(editing.groundModel.cleanupOperation, .foliage)
        XCTAssertEqual(editing.shapeModel.operation, .shrink)
        XCTAssertEqual(editing.shapeModel.radius, 2)
        XCTAssertEqual(editing.layerModel.operation, .erase)
        XCTAssertEqual(editing.layerModel.minimum, 1)
        XCTAssertEqual(editing.spaceModel.mode, .aura)
        let isolated = await editing.document.snapshot()
        for mode in PlacementSpace.allCases {
            editing.spaceModel.mode = mode
            editing.prepareProtectedSpace(mode)
            await editing.waitForAction()
            XCTAssertNotNil(editing.clipboard, editing.statusModel.fileMessage)
            XCTAssertEqual(editing.clipboard?.objects.first?.data["CustomChest"], .long(99))
            XCTAssertNil(editing.preview)
            let current = await editing.document.snapshot()
            XCTAssertEqual(current.stateDigest, isolated.stateDigest)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        }
        let after = await source.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testSeparateFormsExposeOnlyTheirOwnParametersAndKeepCommandsInsideThePanel() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(try XCTUnwrap(editing.documentBounds))
        await editing.waitForSelection()
        editing.selectionModel.shape = .shell
        let cases: [(AnyView, String, [String], [String])] = [
            (AnyView(SelectionToolsPanel(editing: editing)), "", [], ["Trim empty margins", "Clear inside", "Prepare copy"]),
            (AnyView(ReplaceSelectionPanel(session: session, editing: editing)), "Preview replacement", ["Clear inside"], ["Trim empty margins"]),
            (AnyView(StructureShapePanel(editing: editing)), "Preview", ["Shape distance"], ["Minimum height", "Protected space"]),
            (AnyView(MaterialLayersPanel(editing: editing)), "Preview", ["Minimum height", "Maximum height"], ["Shape distance", "Protected space"]),
            (AnyView(ProtectedSpacePanel(editing: editing)), "Prepare copy", [], ["Shape distance", "Minimum height"]),
        ]
        for (view, command, required, excluded) in cases {
            let host = NSHostingView(rootView: AnyView(view.font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()))
            host.frame = CGRect(x: 0, y: 0, width: 304, height: 400)
            await waitForLayout(host)
            let views = descendants(host)
            let hints = views.compactMap { $0.accessibilityHelp() }
            for title in required { XCTAssertTrue(hints.contains { $0.hasPrefix(title) }, title) }
            for title in excluded { XCTAssertFalse(hints.contains { $0.hasPrefix(title) }, title) }
            if !command.isEmpty {
                let button = try XCTUnwrap(views.first { $0.accessibilityHelp()?.hasPrefix(command + "\n") == true })
                XCTAssertTrue(host.bounds.contains(button.convert(button.bounds, to: host)))
            }
            host.rootView = AnyView(EmptyView())
        }
        await session.shutdown()
    }

    func testLayersOpenedFromWorldUseLocalYThroughApply() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let original = try XCTUnwrap(session.editing)
        let selection = BlockSelection(.init(x: 4, y: 72, z: 4), .init(x: 4, y: 74, z: 4))
        let stone = try BlockCatalog.resolve("stone")
        original.perform { document, id in try await document.fill(selection, with: stone, id: id) }
        await original.waitForAction()
        original.select(selection)
        await original.waitForSelection()
        let originalView = await original.document.snapshot()
        session.openTools(.layers)
        await session.workshop.waitUntilReady()

        let isolate = try XCTUnwrap(session.workshop.activeEditor)
        let editing = try XCTUnwrap(isolate.editing)
        XCTAssertEqual(isolate.toolWorkspace, .layers)
        let localSelection = BlockSelection(.zero, .init(x: 0, y: 2, z: 0))
        XCTAssertEqual(editing.selection, localSelection)
        let host = NSHostingView(rootView: AnyView(MaterialLayersPanel(editing: editing).font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()))
        host.frame = CGRect(x: 0, y: 0, width: 304, height: 400)
        await waitForLayout(host)
        let hints = descendants(host).compactMap { $0.accessibilityHelp() }
        for title in ["Minimum height", "Maximum height"] {
            XCTAssertTrue(hints.contains { $0.hasPrefix(title + " · Y\n") && $0.contains("A selection opened in Isolate starts at Y=0.") })
        }
        host.rootView = AnyView(EmptyView())

        editing.setApplyImmediately(false)
        editing.layerModel.minimum = 0
        editing.layerModel.maximum = 0
        editing.layerModel.filter = "stone"
        editing.layerModel.replacement = "minecraft:gold_block"
        editing.changeGroundLayer(erase: false)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        editing.apply()
        await editing.waitForDataChange()
        let actual = try await editing.document.readSelection(localSelection)
        XCTAssertEqual(actual.state(.zero)?.name, "minecraft:gold_block")
        XCTAssertEqual(actual.state(.init(x: 0, y: 1, z: 0)), stone)
        XCTAssertEqual(actual.state(.init(x: 0, y: 2, z: 0)), stone)
        let unchanged = await original.document.snapshot()
        XCTAssertEqual(unchanged.stateDigest, originalView.stateDigest)
        await session.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
