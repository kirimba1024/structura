import AppKit
import Assets
import Formats
import Maps
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class WorkbenchRegressionTests: XCTestCase {
    @MainActor func testTerrainRangeIsFixedAndHasNoDistanceMenu() throws {
        XCTAssertEqual(TerrainRange.chunks, 32)
        XCTAssertEqual(TerrainRange.blocks, 512)
        XCTAssertThrowsError(try LaunchOptions(["--radius", "256"]))
        XCTAssertThrowsError(try LaunchOptions(["--far-radius", "1024"]))
        let session = DocumentSession(options: try LaunchOptions([]))
        let menus = ApplicationMenu(session: session)
        let view = try XCTUnwrap(menus.root.item(withTitle: "View")?.submenu)
        XCTAssertFalse(view.items.contains { $0.title.contains("distance") })
    }

    func testWindowStartsInsideUsableScreenIncludingNegativeMonitorOrigin() {
        for visible in [NSRect(x: 0, y: 72, width: 1440, height: 780), NSRect(x: -1280, y: 60, width: 1280, height: 620)] {
            let frame = WindowPlacement.initialFrame(visibleFrame: visible)
            XCTAssertTrue(visible.contains(frame))
            XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.01)
            XCTAssertEqual(frame.midY, visible.midY, accuracy: 0.01)
            let oversized = NSRect(x: visible.minX - 500, y: visible.minY - 1500, width: 2400, height: 3000)
            XCTAssertTrue(visible.contains(WindowPlacement.constrained(oversized, to: visible)))
        }
    }

    func testMapDirectionUsesTheSameAxesAsItsProjection() {
        var camera = FlightCamera()
        camera.yaw = 0
        camera.pitch = 0
        XCTAssertEqual(MapInteraction.cameraDirection(camera.forward, projection: .top), SIMD2(0, 1))
        camera.yaw = 90
        XCTAssertEqual(MapInteraction.cameraDirection(camera.forward, projection: .top).x, -1, accuracy: 0.001)
        XCTAssertEqual(MapInteraction.cameraDirection(camera.forward, projection: .north).x, -1, accuracy: 0.001)
        camera.pitch = 45
        XCTAssertGreaterThan(MapInteraction.cameraDirection(camera.forward, projection: .north).y, 0)
    }

    func testExactTerrainDoesNotRaiseAFlatGrassSurface() {
        let states = [
            BlockState.air, BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:dirt", properties: [:]),
            BlockState(name: "minecraft:grass_block", properties: [:]),
        ]
        let materials = MaterialLibrary(textures: [], layers: ["stone": 1, "dirt": 2, "grass_block_top": 3, "grass_block_side": 4])
        let page = SectionPage(
            y: 0, palette: states,
            indices: (0..<4096).map { i in
                let y = i / 256
                return UInt16(y > 5 ? 0 : y == 5 ? 3 : y == 4 ? 2 : 1)
            })
        let column = ChunkColumn(address: ColumnAddress(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
        let top = packet.opaque.filter { $0.surface >> 16 & 7 == 3 }
        XCTAssertFalse(top.isEmpty)
        XCTAssertTrue(top.allSatisfy { Int($0.position >> 8 & 65535) - 2048 == 5 && $0.surface & 65535 == 3 })
        XCTAssertEqual(packet.maximumY, 6)
    }

    func testMapFenceColorComesFromBakedModelTexture() {
        let face = ModelFace(shape: 0, texture: 1, direction: 3, cull: nil, coverage: .full, tinted: false)
        let model = BakedModel(
            faces: [face], boundary: Array(repeating: .full, count: 6), occlusion: Array(repeating: .full, count: 6), missing: false, contained: true)
        let group = ModelGroup(choices: [ModelChoice(model: model, weight: 1)], totalWeight: 1)
        let models = BlockModels(rules: ["minecraft:oak_fence": [ModelRule(condition: .all([]), group: group)]], multipart: [], quads: [], fingerprint: Data())
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "missing", rgba: [255, 0, 255, 255]), TexturePixels(name: "oak_planks", rgba: [160, 120, 70, 255])],
            layers: ["oak_planks": 1], models: models)
        XCTAssertEqual(materials.averageColor(for: BlockState(name: "minecraft:oak_fence", properties: [:])), SIMD4(160, 120, 70, 255))
    }

    @MainActor func testNativeMenuHasAllWorkspaceCommandsWithoutAnInnerFileMenu() throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        let menus = ApplicationMenu(session: session)
        XCTAssertEqual(
            menus.root.items.map(\.title), ["Structura", "File", "Edit", "View", "Tools", "Selection", "World", "Resources", "Window", "Help"])
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        XCTAssertEqual(file.items.filter { $0.title.hasPrefix("Open") }.map(\.title), ["Open…"])
        XCTAssertEqual(file.item(withTitle: "Open…")?.keyEquivalent, "o")
        XCTAssertEqual(file.items.filter { $0.title.hasPrefix("Find") }.map(\.title), ["Find…"])
        XCTAssertNotNil(file.item(withTitle: "New structure"))
        XCTAssertTrue(file.items.contains { $0.title == "Save" && $0.keyEquivalent == "s" })
        let tools = try XCTUnwrap(menus.root.item(withTitle: "Tools")?.submenu)
        XCTAssertEqual(tools.items.map(\.title), ["Select", "Paint", "Erase", "Terrain"])
        let edit = try XCTUnwrap(menus.root.item(withTitle: "Edit")?.submenu)
        for title in ["Find objects…", "Document history…", "Apply immediately"] { XCTAssertNotNil(edit.item(withTitle: title)) }
        let selection = try XCTUnwrap(menus.root.item(withTitle: "Selection")?.submenu)
        for title in ["Replace selected blocks…", "Isolate", WorkspaceCommand.editData.title] { XCTAssertNotNil(selection.item(withTitle: title)) }
        XCTAssertNil(tools.item(withTitle: "Apply immediately"))
    }

    @MainActor func testEditMenuUndoesAndRedoesAcceptedBlocksWhileDiscardingTheStalePreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let source = try Data(contentsOf: fixture.file)
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition.zero
        let selection = BlockSelection(point, point)
        let original = try await editing.document.readSelection(selection)
        for state in [BlockState.air, BlockState(name: "minecraft:gold_block", properties: [:])] {
            editing.perform { document, id in try await document.fill(selection, with: state, id: id) }
            await editing.waitForAction()
        }
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.canUndo)
        XCTAssertTrue(editing.statusModel.canRedo)
        let menu = ApplicationMenu(session: session)
        let edit = try XCTUnwrap(menu.root.item(withTitle: "Edit")?.submenu)
        let before = try await editing.document.readSelection(selection)
        let cursor = editing.statusModel.history.cursor
        editing.replacePreview(.edit(RegionEdit(selection: selection, state: .air), label: "Remove"), accepting: editing.previewDataInput)
        for undo in [true, false] {
            menu.refresh(edit)
            let command: EditorCommand = undo ? .undo : .redo
            let item = try XCTUnwrap(edit.item(withTitle: command.title(in: session)))
            let validation = try XCTUnwrap(item.target as? NSMenuItemValidation)
            XCTAssertTrue(validation.validateMenuItem(item))
            let target = try XCTUnwrap(item.target as? NSObject)
            let action = try XCTUnwrap(item.action)
            _ = target.perform(action, with: item)
            await editing.waitForAction()
            let current = try await editing.document.readSelection(selection)
            XCTAssertEqual(current.state(.zero), undo ? original.state(.zero) : before.state(.zero))
            XCTAssertEqual(editing.statusModel.history.cursor, undo ? cursor - 1 : cursor)
            XCTAssertNil(editing.preview)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }
}
