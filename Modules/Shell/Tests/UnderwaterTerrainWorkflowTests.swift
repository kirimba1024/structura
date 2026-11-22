import Analysis
import Editing
import Formats
import Meshing
import Metal
import Rendering
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class UnderwaterTerrainWorkflowTests: XCTestCase {
    func testUnderwaterHoverPreviewApplyUndoRedoAndSaveAcrossAChunkSeam() async throws {
        try await verify(immediate: false)
    }

    func testUnderwaterImmediateStrokeUsesTheSameFloorAndKeepsTheWater() async throws {
        try await verify(immediate: true)
    }

    private func verify(immediate: Bool) async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 16))
        defer { fixture.remove() }
        let sand = BlockState(name: "minecraft:sand", properties: [:])
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let seagrass = BlockState(name: "minecraft:seagrass", properties: [:])
        var indices = [UInt32](repeating: 0, count: 32 * 16 * 16)
        for z in 0..<16 {
            for x in 0..<32 {
                for y in 0...4 { indices[x + z * 32 + y * 512] = 1 }
                for y in 5...8 { indices[x + z * 32 + y * 512] = 2 }
            }
        }
        indices[16 + 8 * 32 + 5 * 512] = 3
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(32, 16, 16), palette: [.air, sand, water, seagrass], indices: indices, objects: [])
        try StructureFormat.write(source, to: fixture.file)
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint, terrain: true)
        editing.brushModel.brushRadius = 0
        editing.brushModel.terrainShape = .disk
        editing.brushModel.terrainAmount = 1
        editing.brushModel.moveWithTerrain = true
        editing.setApplyImmediately(immediate)
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 192, height: 192)
        let camera = CameraSnapshot(
            position: SIMD3(15.5, 14, 18), forward: SIMD3(0, -0.74, -0.67), aspect: 1, inputAt: nil)
        let texture = try SceneCapture.texture(in: session, width: 192, height: 192)
        func ray(_ x: Int) -> BlockRay {
            var ray = BlockRay(origin: SIMD3(Double(x) + 0.5, 12, 8.5), direction: SIMD3(0, -1, 0), terrain: true)
            ray.terrainCatalog = editing.exportMaterials?.blockCatalog
            return ray
        }
        for operation in [BrushOperation.raise, .lower, .level, .smooth] {
            editing.brushModel.brushOperation = operation
            for x in [15, 16] {
                session.hover(ray(x))
                await session.inspection.waitUntilIdle()
                let frame = viewport.sceneFrame(texture: texture, camera: camera)
                XCTAssertEqual(frame.brush?.center, .init(x: x, y: 4, z: 8))
                XCTAssertEqual(frame.brush?.erase, operation == .lower)
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.placement.hint)
            }
        }
        session.hover(ray(15))
        await session.inspection.waitUntilIdle()
        var frame = viewport.sceneFrame(texture: texture, camera: camera)
        frame.selection = nil
        frame.hover = nil
        frame.view.clouds = false
        frame.view.distanceFog = false
        frame.view.fluidFog = false
        frame.view.savedLighting = false
        frame.time = 0
        let brush = try XCTUnwrap(frame.brush)
        let renderer = try XCTUnwrap(session.renderer)
        await renderer.prepareBrush(brush.settings)
        frame.brush = nil
        let without = try await SceneCapture.pixels(frame, in: session)
        frame.brush = brush
        let with = try await SceneCapture.pixels(frame, in: session)
        var visible = 0
        for index in stride(from: 0, to: with.count, by: 4) {
            if (0..<3).contains(where: { abs(Int(with[index + $0]) - Int(without[index + $0])) > 8 }) { visible += 1 }
        }
        XCTAssertGreaterThan(visible, 4, "The terrain footprint must be visible through the water")
        if !immediate, let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let directory = URL(fileURLWithPath: folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var rgba = with
            for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
            try ExportImages.png(rgba, width: 192, height: 192).write(to: directory.appendingPathComponent("terrain-underwater.png"))
            try JSONSerialization.data(withJSONObject: ["visible_pixels": visible, "width": 192, "height": 192], options: [.sortedKeys])
                .write(to: directory.appendingPathComponent("terrain-underwater.json"))
        }
        let initialHistory = await editing.document.history()
        XCTAssertTrue(initialHistory.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        editing.brushModel.brushOperation = .lower
        for x in [15, 16] {
            editing.beginStroke(ray(x))
            await editing.waitForStroke()
            XCTAssertEqual(editing.strokeOutline?.columns, 1)
            editing.releaseStroke()
            await editing.waitForAction()
            await editing.previewWork.wait()
            if !immediate {
                XCTAssertNotNil(editing.preview, editing.statusModel.message)
                let pending = try await editing.document.copy(source.selection(at: .zero), id: UUID())
                XCTAssertEqual(pending.state(.init(x: x, y: 4, z: 8)), sand)
                editing.apply()
                await editing.waitForAction()
            }
            XCTAssertNil(editing.preview, editing.statusModel.message)
        }
        let changed = try await editing.document.copy(source.selection(at: .zero), id: UUID())
        for x in [15, 16] {
            XCTAssertEqual(changed.state(.init(x: x, y: 3, z: 8)), sand)
            XCTAssertEqual(changed.state(.init(x: x, y: 4, z: 8)), x == 16 ? seagrass : water)
            for y in 5...8 { XCTAssertEqual(changed.state(.init(x: x, y: y, z: 8)), water) }
        }
        XCTAssertEqual(changed.state(.init(x: 14, y: 4, z: 8)), sand)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 2)
        for _ in 0..<2 {
            editing.undo()
            await editing.waitForAction()
        }
        let restored = try await editing.document.copy(source.selection(at: .zero), id: UUID())
        for x in [15, 16] {
            XCTAssertEqual(restored.state(.init(x: x, y: 4, z: 8)), sand)
            XCTAssertEqual(restored.state(.init(x: x, y: 5, z: 8)), x == 16 ? seagrass : water)
        }
        for _ in 0..<2 {
            editing.redo()
            await editing.waitForAction()
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        _ = try await editing.document.save()
        let saved = try StructureSource(file: fixture.file).clipboard
        for x in [15, 16] {
            XCTAssertEqual(saved.state(.init(x: x, y: 3, z: 8)), sand)
            XCTAssertEqual(saved.state(.init(x: x, y: 4, z: 8)), x == 16 ? seagrass : water)
            XCTAssertEqual(saved.state(.init(x: x, y: 5, z: 8)), water)
            XCTAssertEqual(saved.state(.init(x: x, y: 8, z: 8)), water)
        }
        await session.shutdown()
    }
}
