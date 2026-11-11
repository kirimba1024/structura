import Document
import Editing
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class EditProposalTests: XCTestCase {
    func testReplaceUsesAnyCatalogBlockAndMatchesItsExactState() async throws {
        let fixture = try ProposalFixture()
        defer { fixture.remove() }
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 2, y: 1, z: 1)
        let horizontal = try BlockCatalog.resolve("oak_log[axis=x]")
        let vertical = try BlockCatalog.resolve("oak_log[axis=y]")
        _ = try await fixture.document.fill(BlockSelection(first, first), with: horizontal, id: UUID())
        _ = try await fixture.document.fill(BlockSelection(second, second), with: vertical, id: UUID())
        fixture.editing.select(BlockSelection(first, second))
        fixture.editing.materialModel.replaceIdentifier = horizontal.identifier
        XCTAssertEqual(fixture.editing.materialModel.replaceMatch, .allStates)
        fixture.editing.materialModel.replaceMatch = .exactState
        fixture.editing.materialModel.replacement.blockIdentifier = "glass"
        fixture.editing.propose(erase: false, replace: true)
        XCTAssertNotNil(fixture.editing.preview)
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let column = try await fixture.document.column(first.column)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), try BlockCatalog.resolve("glass"))
        XCTAssertEqual(column?.sections[0]?.state(2, 1, 1), vertical)
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 3)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let undone = try await fixture.document.column(first.column)
        XCTAssertEqual(undone?.sections[0]?.state(1, 1, 1), horizontal)
        XCTAssertEqual(undone?.sections[0]?.state(2, 1, 1), vertical)
        await fixture.editing.finish(drainRendering: false)
    }

    func testExplicitExactReplacementDoesNotFlattenOtherStairOrientations() async throws {
        let fixture = try ProposalFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        var states: [BlockState] = []
        for facing in ["north", "east", "south", "west"] {
            for (half, shape, waterlogged) in [("bottom", "straight", "false"), ("top", "outer_left", "true"), ("bottom", "inner_right", "false")] {
                states.append(try BlockCatalog.resolve("oak_stairs[facing=\(facing),half=\(half),shape=\(shape),waterlogged=\(waterlogged)]"))
            }
        }
        for (index, state) in states.enumerated() {
            let point = BlockPosition(x: index + 1, y: 1, z: 1)
            _ = try await editing.document.fill(BlockSelection(point, point), with: state, id: UUID())
        }
        await editing.refreshStatus()
        editing.select(BlockSelection(BlockPosition(x: 1, y: 1, z: 1), BlockPosition(x: states.count, y: 1, z: 1)))
        editing.materialModel.replaceIdentifier = "oak_stairs"
        editing.materialModel.replacement.blockIdentifier = "spruce_stairs"
        XCTAssertEqual(editing.materialModel.replaceMatch, .allStates)
        editing.materialModel.replaceMatch = .exactState
        editing.propose(erase: false, replace: true)
        XCTAssertNotNil(editing.preview)
        editing.apply()
        await editing.waitForAction()
        let column = try await editing.document.column(ColumnAddress(x: 0, z: 0))
        let defaults = try BlockCatalog.resolve("oak_stairs")
        let replacement = try BlockCatalog.resolve("spruce_stairs")
        for (index, state) in states.enumerated() {
            XCTAssertEqual(column?.sections[0]?.state(index + 1, 1, 1), state == defaults ? replacement : state)
        }
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, states.count + 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(ColumnAddress(x: 0, z: 0))
        for (index, state) in states.enumerated() { XCTAssertEqual(undone?.sections[0]?.state(index + 1, 1, 1), state) }
        await editing.finish(drainRendering: false)
    }

    func testFailedApplyKeepsTheProposalAvailableForRetryOrCancel() async throws {
        let fixture = try ProposalFixture()
        defer { fixture.remove() }
        let point = BlockPosition(x: 48, y: 1, z: 48)
        let selection = BlockSelection(point, point)
        fixture.editing.acceptProposal(.edit(RegionEdit(selection: selection, state: try BlockCatalog.resolve("glass"))))
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        XCTAssertEqual(fixture.editing.preview?.selection, selection)
        let history = await fixture.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(fixture.editing.statusModel.message.isEmpty)
        fixture.editing.cancel()
        XCTAssertNil(fixture.editing.preview)
        await fixture.editing.finish(drainRendering: false)
    }

    func testClipboardEditStaysAtItsTargetAndIsAcceptedOnceWithSelectedPaintContent() async throws {
        let fixture = try ProposalFixture()
        defer { fixture.remove() }
        let point = BlockPosition(x: 2, y: 2, z: 2)
        let selection = BlockSelection(point, point)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: [])
        fixture.editing.retainClipboard(clipboard)
        fixture.editing.paste(stamping: true)
        fixture.editing.choosePointerTool(.select)
        fixture.editing.acceptProposal(.edit(RegionEdit(selection: selection, pasting: clipboard), label: "Paint stroke"))
        XCTAssertFalse(try XCTUnwrap(fixture.editing.preview).isPlacement)
        XCTAssertFalse(try XCTUnwrap(fixture.editing.overlay).brush, "Display text cannot turn an edit into a brush")
        fixture.editing.movePreview(to: BlockPosition(x: 8, y: 2, z: 2))
        fixture.editing.setPlacement(blocks: false)
        XCTAssertEqual(fixture.editing.preview?.selection, selection)
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        XCTAssertNil(fixture.editing.preview, "Paint content must not repeat unrelated edits")
        let changed = try await fixture.document.column(point.column)
        XCTAssertEqual(changed?.sections[0]?.state(2, 2, 2), glass)
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let undone = try await fixture.document.column(point.column)
        XCTAssertEqual(undone?.sections[0]?.state(2, 2, 2).name, "minecraft:stone")
        await fixture.editing.finish(drainRendering: false)
    }

    func testStructureGrowthUsesDocumentLimitsAndOneUndo() async throws {
        let fixture = try ProposalFixture(structure: true)
        defer { fixture.remove() }
        let initial = try XCTUnwrap(fixture.source?.bounds)
        let extent = BlockSelection(BlockPosition(x: -1, y: -1, z: -1), BlockPosition(x: 1025, y: 2, z: 2))
        XCTAssertThrowsError(try extent.validateEdit())
        fixture.editing.select(extent)
        fixture.editing.growStructure()
        XCTAssertEqual(fixture.editing.preview?.selection, extent)
        await fixture.editing.previewWork.wait()
        XCTAssertEqual(fixture.editing.projections.status, "Grow structure to selection · bounds preview")
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let grown = await fixture.document.bounds
        XCTAssertEqual(grown, extent)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let undone = await fixture.document.bounds
        XCTAssertEqual(undone, initial)
        await fixture.editing.finish(drainRendering: false)
    }

}

@MainActor private final class ProposalFixture {
    let root: URL
    let world: URL
    let source: StructureSource?
    let draft: URL
    let document: WorldDocument
    let editing: EditingSession

    init(structure: Bool = false) throws {
        root = try makeTestWorld()
        if structure {
            world = root.appendingPathComponent("structure.nbt")
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 2), palette: [BlockState.air], indices: [UInt32](repeating: 0, count: 8), objects: [])
            try StructureFormat.write(value, to: world)
            source = try StructureSource(file: world)
        } else {
            world = root
            source = nil
            let metadata = NBT.compound(["Data": .compound(["DataVersion": .int(3955)])])
            try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: root.appendingPathComponent("level.dat"))
        }
        let store = WorldStore(world: world, structure: source)
        draft = (root.appendingPathComponent("draft")).appendingPathComponent("unused-draft.json")
        document = WorldDocument(
            world: world, bounds: source?.bounds, persistence: source.map(DocumentPersistence.structure) ?? DocumentPersistence.world(world)
        ) { try await store.documentSource($0) }
        editing = EditingSession(document: document, structure: source) { _ in }
    }

    func makeEditor(name: String) -> EditingSession {
        let store = WorldStore(world: world, structure: source)

        let document = WorldDocument(
            world: world, bounds: source?.bounds, persistence: source.map(DocumentPersistence.structure) ?? DocumentPersistence.world(world)
        ) { try await store.documentSource($0) }
        return EditingSession(document: document, structure: source) { _ in }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
