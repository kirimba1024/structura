import Document
import Editing
import Foundation
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class TerrainStrokeTests: XCTestCase {
    func testSparseWorldStrokeMovesOnlyIndependentTerrainAndKeepsOneUndo() async throws {
        let left = ColumnAddress(x: 0, z: 0)
        let unavailable = ColumnAddress(x: 1, z: 0)
        let right = ColumnAddress(x: 2, z: 0)
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let cow = NBT.compound([
            "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, 1]),
            "Pos": .list(type: 6, [.double(15.8), .double(4), .double(8.5)]),
        ])
        let size = SIMD3(16, 8, 16)
        let floor = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, dirt],
            indices: [UInt32](repeating: 1, count: 1024) + [UInt32](repeating: 0, count: 1024), objects: [])
        var occupied = floor
        occupied.entities = [cow]
        var near = try XCTUnwrap(ClipboardColumns.build(occupied)[left])
        near.light = [0: SavedLightSection(sky: Data(repeating: 0xff, count: 2048), block: nil)]
        let far = try XCTUnwrap(ClipboardColumns.build(floor, at: .init(x: 32, y: 0, z: 0))[right])
        let columns = [left: near, right: far]
        let context = SparseTerrainWorldContext(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let height = try XCTUnwrap(context.editingHeight())
        let document = WorldDocument(world: context.url, context: context) { address in
            if address == unavailable { throw WorldError.notGenerated }
            return columns[address].map { DocumentSource(column: $0, digest: Data([UInt8(address.x)])) }
        }
        let editing = EditingSession(document: document, height: height) { _ in }
        defer { editing.retire() }
        editing.exportMaterials = try await Task.detached { try TestResources.materials() }.value
        editing.choosePointerTool(.terrain)
        XCTAssertTrue(editing.brushModel.moveWithTerrain)
        XCTAssertEqual(editing.terrainTargetRange, -64...319)
        XCTAssertEqual(editing.terrainTargetY, 64)
        editing.brushModel.terrainOperation = .level
        editing.terrainTargetY = 319
        XCTAssertNoThrow(try editing.terrainSettings())
        editing.terrainTargetY = 320
        XCTAssertThrowsError(try editing.terrainSettings())
        editing.brushModel.terrainOperation = .raise

        func ray(_ x: Int) -> BlockRay {
            var ray = BlockRay(origin: SIMD3(Double(x) + 0.5, 8, 8.5), direction: SIMD3(0, -1, 0))
            ray.terrain = true
            return ray
        }

        func stroke(from x: Int, to end: Int? = nil) async {
            editing.beginStroke(ray(x))
            if let end { editing.sampleStroke(ray(end)) }
            await editing.waitForStroke()
            editing.releaseStroke()
            await editing.waitForAction()
            await editing.previewWork.wait()
        }

        await stroke(from: 8)
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        XCTAssertNil(editing.previewFailure)
        editing.apply()
        await editing.waitForAction()
        let center = try await document.column(left)
        XCTAssertEqual(center?.sections[0]?.state(8, 4, 8), dirt)
        editing.undo()
        await editing.waitForAction()

        await stroke(from: 15)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.hasPrefix("No terrain changed"), editing.statusModel.message)
        await stroke(from: 24)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.statusModel.actionError, WorldError.notGenerated.localizedDescription)

        await stroke(from: 14, to: 34)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertNil(editing.previewFailure)
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit)
        XCTAssertTrue(prepared.hasChanges)
        editing.apply()
        await editing.waitForAction()
        let appliedLeft = try await document.column(left)
        let appliedRight = try await document.column(right)
        XCTAssertEqual(appliedLeft?.sections[0]?.state(14, 4, 8), dirt)
        XCTAssertEqual(appliedRight?.sections[0]?.state(2, 4, 8), dirt)
        XCTAssertEqual(appliedLeft?.sections[0]?.state(15, 4, 8), .air)
        XCTAssertEqual(appliedLeft?.entities.first?.data, near.entities.first?.data)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        let action = try await document.inspectHistory(XCTUnwrap(history.entries.first?.commandID))
        let unknown = BlockPosition(x: 24, y: 4, z: 8) - action.bounds.lower
        XCTAssertNil(try XCTUnwrap(action.before).state(unknown))
        XCTAssertNil(try XCTUnwrap(action.after).state(unknown))
        editing.undo()
        await editing.waitForAction()
        let restoredLeft = try await document.column(left)
        let restoredRight = try await document.column(right)
        XCTAssertEqual(restoredLeft?.sections, near.sections)
        XCTAssertEqual(restoredRight?.sections, far.sections)
        XCTAssertFalse(editing.statusModel.canUndo)
    }
}

private struct SparseTerrainWorldContext: DocumentContext {
    let url: URL
    let isWorld = true
    let structureVersion: Int? = nil
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: 3955, height: .overworld) }
    func editingHeight() throws -> WorldHeight? { .overworld }
}
