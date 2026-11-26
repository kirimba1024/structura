import Assets
import Document
import Editing
import Foundation
import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class VisibleMovePreviewTests: XCTestCase {
    func testCheckerboardMovePublishesExactDestinationThenApplyUndoAndRedoPreserveBothPlaces() async throws {
        var indices = [UInt32](repeating: 0, count: 32 * 32 * 32)
        for y in 0..<32 {
            for z in 0..<32 {
                for x in 0..<32 where (x + y + z).isMultiple(of: 2) { indices[x + z * 32 + y * 1024] = 1 }
            }
        }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 32), palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices, objects: [])
        let source = try ClipboardColumns.build(value)
        let zero = SavedLightSection(sky: Data(count: 2048), block: Data(count: 2048))
        let light = Dictionary(uniqueKeysWithValues: (-4...20).map { ($0, zero) })
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/visible-move-budget")) { address in
            var column = source[address] ?? ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
            column.light = light
            return DocumentSource(column: column, digest: Data([1]))
        }
        let sink = VisibleMoveGeometrySink()
        let editing = EditingSession(document: document, showPreview: { await sink.show($0) }, changed: { _ in })
        defer { Task { await editing.finish() } }
        editing.exportMaterials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        editing.setApplyImmediately(false)
        let captured = try await document.readSelection(SelectionRequest(selection: value.selection(at: .zero)))
        let destination = BlockPosition(x: 64, y: 0, z: 0)
        editing.replacePreview(.placement(PlacementPlan(clipboard: captured.value, origin: destination, source: captured)), accepting: nil)
        await editing.previewWork.wait()
        let shown = try XCTUnwrap(editing.presentedPreview, editing.previewDetail)
        XCTAssertFalse(shown.isPlacementBody, editing.previewFailure ?? editing.previewDetail)
        XCTAssertNil(editing.previewFailure)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        let command = try XCTUnwrap(shown.edit?.identifier)
        let latest = await sink.latest
        let geometry = try XCTUnwrap(latest)
        XCTAssertEqual(geometry.vertices.count / 6, 98_304)
        XCTAssertEqual(geometry.changedCells, 32_768)
        var expected = Set<BlockPosition>()
        for index in indices.indices where indices[index] == 1 {
            let point = BlockPosition(x: index % 32, y: index / 1024, z: index / 32 % 32)
            expected.insert(point)
            expected.insert(point + SIMD3(destination.x, destination.y, destination.z))
        }
        XCTAssertEqual(Set(geometry.replacedBlocks), expected)
        editing.apply()
        await editing.waitForAction()
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.commandID, command)
        let placed = try await document.readSelection(value.selection(at: destination))
        let removed = try await document.readSelection(value.selection(at: .zero))
        XCTAssertTrue(placed.hasSameBlocks(as: value))
        XCTAssertTrue(removed.palette.allSatisfy(\.isAir))
        editing.undo()
        await editing.waitForAction()
        let restored = try await document.readSelection(value.selection(at: .zero))
        let empty = try await document.readSelection(value.selection(at: destination))
        let status = await document.status()
        XCTAssertTrue(restored.hasSameBlocks(as: value))
        XCTAssertTrue(empty.palette.allSatisfy(\.isAir))
        XCTAssertFalse(status.isDirty)
        editing.redo()
        await editing.waitForAction()
        let redone = try await document.readSelection(value.selection(at: destination))
        XCTAssertTrue(redone.hasSameBlocks(as: value))
        await editing.finish()
    }
}

private actor VisibleMoveGeometrySink {
    private(set) var latest: PreviewGeometry?
    func show(_ geometry: PreviewGeometry?) -> PreparedPreview? {
        latest = geometry
        return geometry.map { PreparedPreview(origin: $0.origin) }
    }
}
