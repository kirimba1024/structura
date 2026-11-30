import Document
import Editing
import Formats
import Foundation
import Meshing
import WorldFiles
import WorldModel
import XCTest

@MainActor final class MaterialPreparationTests: XCTestCase {
    private let unavailable = "minecraft:pale_oak_planks"
    private let unknownReason = "Unknown block in the Minecraft 1.21.1 catalog: minecraft:pale_oak_planks"

    func testExpandChecksMaterialBeforeReadingAndShrinkIgnoresIt() async throws {
        let fixture = try MaterialFixture()
        let editing = fixture.editing
        await fixture.select(BlockSelection(fixture.lower, fixture.lower))
        editing.shapeModel.material = unavailable
        editing.proposeMorphology(dilate: true)
        await editing.waitForAction()
        let reads = await fixture.reader.reads
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(editing.statusModel.actionError?.contains(unknownReason) == true)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.busy)

        editing.shapeModel.operation = .shrink
        editing.proposeMorphology(dilate: false)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        XCTAssertEqual(editing.shapeModel.material, unavailable)
        let edits = try XCTUnwrap(editing.preview).validatedEdits()
        XCTAssertEqual(edits.first?.clipboard?.state(.zero), .air)
        await editing.finish()
    }

    func testLayerValidatesRangeAndReplacementBeforeCaptureThenAppliesOnlyY70() async throws {
        let fixture = try MaterialFixture()
        let editing = fixture.editing
        await fixture.select(fixture.bounds)
        editing.layerModel.filter = "stone"
        editing.layerModel.minimum = 70
        editing.layerModel.maximum = 60
        editing.layerModel.replacement = "minecraft:gold_block"
        XCTAssertEqual(editing.layerHeightProblem, "Layer minimum Y must not exceed maximum Y")
        editing.changeGroundLayer(erase: false)
        await editing.waitForAction()
        let reversedReads = await fixture.reader.reads
        XCTAssertEqual(reversedReads, 0)
        XCTAssertTrue(editing.statusModel.actionError?.contains("Layer minimum Y must not exceed maximum Y") == true)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.busy)

        editing.layerModel.maximum = 70
        XCTAssertNil(editing.layerHeightProblem)
        editing.layerModel.replacement = unavailable
        editing.changeGroundLayer(erase: false)
        await editing.waitForAction()
        let unsupportedReads = await fixture.reader.reads
        XCTAssertEqual(unsupportedReads, 0)
        XCTAssertTrue(editing.statusModel.actionError?.contains(unknownReason) == true)
        XCTAssertNil(editing.preview)

        editing.layerModel.operation = .erase
        editing.changeGroundLayer(erase: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        XCTAssertEqual(editing.layerModel.replacement, unavailable)
        let erase = try XCTUnwrap(editing.preview).validatedEdits()
        XCTAssertEqual(erase.first?.clipboard?.state(fixture.lower), .air)
        editing.cancel()
        await editing.waitForAction()

        editing.layerModel.operation = .replace
        editing.layerModel.replacement = "minecraft:gold_block"
        editing.changeGroundLayer(erase: false)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        editing.apply()
        await editing.waitForDataChange()
        let actual = try await editing.document.readSelection(fixture.bounds)
        let history = await editing.document.history()
        XCTAssertEqual(actual.state(fixture.lower)?.name, "minecraft:gold_block")
        XCTAssertEqual(actual.state(fixture.lower + SIMD3(0, 1, 0))?.name, "minecraft:stone")
        XCTAssertEqual(history.entries.count, 1)
        await editing.finish()
    }

    func testVirtualLayerUsesTheOriginWhenKnownAndZeroOtherwise() async throws {
        let fixture = try MaterialFixture()
        let editing = fixture.editing
        await fixture.select(fixture.bounds)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 3, 1), palette: [try BlockCatalog.resolve("stone")], indices: [0, 0, 0], objects: [])
        let origin = BlockPosition(x: 2, y: 72, z: 2)
        let targets: [(BlockPosition?, Int)] = [(origin, 72), (nil, 0)]
        for (copyOrigin, height) in targets {
            editing.showVirtual(value, name: "Layer copy", origin: copyOrigin)
            editing.layerModel.minimum = height
            editing.layerModel.maximum = height
            editing.layerModel.filter = "stone"
            editing.changeGroundLayer(erase: true)
            await editing.waitForAction()
            let changed = try XCTUnwrap(editing.virtualStructure)
            XCTAssertEqual(changed.origin, copyOrigin)
            XCTAssertEqual(changed.value.state(.zero), .air)
            XCTAssertEqual(changed.value.state(.init(x: 0, y: 1, z: 0))?.name, "minecraft:stone")
            XCTAssertEqual(changed.value.state(.init(x: 0, y: 2, z: 0))?.name, "minecraft:stone")
        }
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }
}

@MainActor private struct MaterialFixture {
    let editing: EditingSession
    let bounds: BlockSelection
    let reader: MaterialColumnReader
    let lower = BlockPosition(x: 2, y: 70, z: 2)

    init() throws {
        let size = SIMD3(16, 72, 16)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for point in [lower, lower + SIMD3(0, 1, 0)] {
            indices[try XCTUnwrap(BlockVolumeIndex.index(point, size: size))] = 1
        }
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, try BlockCatalog.resolve("stone")], indices: indices, objects: [])
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/material-preparation.nbt"))
        bounds = source.bounds
        let reader = MaterialColumnReader(source.columns)
        self.reader = reader
        let document = WorldDocument(world: source.file, bounds: source.bounds, context: DocumentPersistence.structure(source)) {
            await reader.read($0)
        }
        editing = EditingSession(
            document: document, structure: source, showPreview: { $0.map { PreparedPreview(origin: $0.origin) } }, changed: { _ in })
        editing.setApplyImmediately(false)
    }

    func select(_ selection: BlockSelection) async {
        await editing.refreshStatus()
        editing.select(selection)
        await editing.waitForSelection()
        await editing.rotationWork.wait()
        await editing.projections.waitUntilIdle()
        await reader.reset()
    }
}

private actor MaterialColumnReader {
    let columns: [ColumnAddress: ChunkColumn]
    private(set) var reads = 0

    init(_ columns: [ColumnAddress: ChunkColumn]) { self.columns = columns }

    func read(_ address: ColumnAddress) -> DocumentSource? {
        reads += 1
        return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
    }

    func reset() { reads = 0 }
}
