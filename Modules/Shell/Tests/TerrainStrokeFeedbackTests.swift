import Analysis
import Editing
import Formats
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class TerrainStrokeFeedbackTests: XCTestCase {
    func testAllOperationsAccumulateTheWholeGestureAndKeepOneUndo() async throws {
        for shape in [BrushShape.disk, .square] {
            for operation in [BrushOperation.raise, .lower, .level, .smooth] {
                let fixture = try groundFixture()
                defer { fixture.remove() }
                let bytes = try Data(contentsOf: fixture.file)
                await fixture.open()
                let session = fixture.session
                let editing = try XCTUnwrap(session.editing)
                configure(session, shape: shape, operation: operation)
                let bounds = try XCTUnwrap(editing.documentBounds)
                let before = try await editing.document.copy(bounds, id: UUID())
                let immediate = operation == .lower || operation == .smooth
                editing.setApplyImmediately(immediate)
                let first = ray(13, 8)
                editing.beginStroke(first)
                await editing.waitForStroke()
                let initial = try XCTUnwrap(editing.terrainStrokeOutline)
                for target in [ray(19, 8), ray(19, 12), first] {
                    editing.sampleStroke(target)
                    await editing.waitForStroke()
                    let outline = try XCTUnwrap(editing.terrainStrokeOutline)
                    XCTAssertTrue(initial.footprint.isSubset(of: outline.footprint))
                    XCTAssertTrue(outline.footprint.contains(SIMD2(15, 8)))
                }
                let outline = try XCTUnwrap(editing.terrainStrokeOutline)
                XCTAssertTrue(outline.footprint.contains(SIMD2(16, 8)))
                editing.sampleStroke(first)
                await editing.waitForStroke()
                XCTAssertEqual(editing.terrainStrokeOutline?.id, outline.id)
                editing.hoverBrush(at: nil)
                editing.sampleStroke(BlockRay(origin: SIMD3(13.5, 20, 8.5), direction: SIMD3(0, 1, 0)))
                await editing.waitForStroke()
                XCTAssertEqual(editing.terrainStrokeOutline?.id, outline.id)
                XCTAssertNil(editing.preview)
                let activeHistory = await editing.document.history()
                XCTAssertTrue(activeHistory.entries.isEmpty)
                let untouched = try await editing.document.copy(bounds, id: UUID())
                XCTAssertEqual(untouched.indices, before.indices)
                editing.releaseStroke()
                await editing.waitForStroke()
                await editing.waitForAction()
                await editing.previewWork.wait()
                XCTAssertNil(editing.terrainStrokeOutline)
                if !immediate {
                    XCTAssertNotNil(editing.presentedPreview?.render, "\(shape) \(operation): \(editing.statusModel.message)")
                    let previewHistory = await editing.document.history()
                    XCTAssertTrue(previewHistory.entries.isEmpty)
                    editing.apply()
                    await editing.waitForAction()
                }
                let acceptedHistory = await editing.document.history()
                XCTAssertEqual(acceptedHistory.entries.count, 1, "\(shape) \(operation): \(editing.statusModel.message)")
                let changed = try await editing.document.copy(bounds, id: UUID())
                XCTAssertNotEqual(changed.indices, before.indices)
                editing.undo()
                await editing.waitForAction()
                let restored = try await editing.document.copy(bounds, id: UUID())
                XCTAssertEqual(restored.indices, before.indices)
                XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
                await session.shutdown()
            }
        }
    }

    func testFootprintRemainsDuringTerrainAndExactPreviewPreparation() async throws {
        let fixture = try groundFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        configure(session)
        editing.beginStroke(ray(13, 8))
        await editing.waitForStroke()
        let outline = try XCTUnwrap(editing.terrainStrokeOutline)
        let fileHeld = expectation(description: "Terrain worker held")
        let fileGate = DispatchSemaphore(value: 0)
        let previewHeld = expectation(description: "Exact preview worker held")
        let previewGate = DispatchSemaphore(value: 0)
        defer {
            fileGate.signal()
            previewGate.signal()
        }
        let fileBlock = Task {
            try await editing.files.run {
                fileHeld.fulfill()
                fileGate.wait()
            }
        }
        let previewBlock = Task {
            try await editing.previewPool.run {
                previewHeld.fulfill()
                previewGate.wait()
            }
        }
        await fulfillment(of: [fileHeld, previewHeld], timeout: 3)
        editing.releaseStroke()
        XCTAssertTrue(editing.preparing)
        XCTAssertEqual(editing.terrainStrokeOutline?.id, outline.id)
        XCTAssertTrue(editing.statusModel.message.contains("requested area"))
        fileGate.signal()
        _ = try await fileBlock.value
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertEqual(editing.terrainStrokeOutline?.id, outline.id)
        previewGate.signal()
        _ = try await previewBlock.value
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.presentedPreview?.render)
        XCTAssertNil(editing.terrainStrokeOutline)
        editing.cancel()
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testCancelFocusLossAndToolChangeRejectLateOutlinesAndTerrainResults() async throws {
        let fixture = try groundFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for transition in 0..<3 {
            configure(session)
            editing.beginStroke(ray(13, 8))
            await editing.waitForStroke()
            XCTAssertNotNil(editing.terrainStrokeOutline)
            let held = expectation(description: "Pending stroke held")
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            let pool = transition == 1 ? editing.files : editing.previewPool
            let blocker = Task {
                try await pool.run {
                    held.fulfill()
                    gate.wait()
                }
            }
            await fulfillment(of: [held], timeout: 3)
            if transition == 1 { editing.releaseStroke() } else { editing.sampleStroke(ray(19, 8)) }
            switch transition {
            case 0: editing.cancel()
            case 1: session.releaseInput()
            default: session.choosePointerTool(.select)
            }
            XCTAssertNil(editing.terrainStrokeOutline)
            gate.signal()
            _ = try await blocker.value
            await editing.waitForStroke()
            await editing.waitForAction()
            await editing.previewWork.wait()
            XCTAssertNil(editing.terrainStrokeOutline)
            XCTAssertNil(editing.preview)
            let cancelledHistory = await editing.document.history()
            XCTAssertTrue(cancelledHistory.entries.isEmpty)
        }
        await session.shutdown()
    }

    func testNoOpProtectedColumnsAndErrorsClearTheIntentWithoutClaimingAnEdit() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for operation in [BrushOperation.level, .smooth, .raise] {
            configure(session, operation: operation)
            editing.brushModel.brushRadius = 0
            editing.brushModel.terrainTargetY = 0
            editing.beginStroke(operation == .raise ? ray(5, 5) : ray(13, 3))
            await editing.waitForStroke()
            XCTAssertNotNil(editing.terrainStrokeOutline)
            editing.releaseStroke()
            await editing.waitForAction()
            await editing.previewWork.wait()
            XCTAssertNil(editing.terrainStrokeOutline)
            XCTAssertNil(editing.preview)
            XCTAssertTrue(editing.statusModel.message.hasPrefix("No terrain changed"), editing.statusModel.message)
            let noOpHistory = await editing.document.history()
            XCTAssertTrue(noOpHistory.entries.isEmpty)
        }
        editing.brushModel.terrainFill = "stone["
        editing.beginStroke(ray(13, 3))
        await editing.waitForStroke()
        XCTAssertNil(editing.terrainStrokeOutline)
        XCTAssertFalse(editing.brushModel.strokeActive)
        let invalidHistory = await editing.document.history()
        XCTAssertTrue(invalidHistory.entries.isEmpty)
        await session.shutdown()
    }

    func testOffscreenFramesShowTheOldFootprintAndUploadEachRevisionOnce() async throws {
        let fixture = try groundFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let renderer = try XCTUnwrap(session.renderer)
        configure(session)
        let materials = try XCTUnwrap(editing.exportMaterials)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for x in 0...1 {
            let address = ColumnAddress(x: x, z: 0)
            columns[address] = try await editing.document.column(address)
        }
        _ = await renderer.retain(Set(columns.keys), revision: 1)
        _ = try await renderer.install(columns.values.map { TerrainMesher.build($0, neighbors: columns, materials: materials) }, documentRevision: 1)
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 256, height: 256)
        for shape in [BrushShape.disk, .square] {
            editing.brushModel.terrainShape = shape
            editing.beginStroke(ray(8, 8))
            await editing.waitForStroke()
            editing.sampleStroke(ray(24, 8))
            await editing.waitForStroke()
            editing.hoverBrush(at: nil)
            for scale in [1, 2] {
                for distance in [24.0, 48.0] {
                    let camera = CameraSnapshot(position: SIMD3(16, distance, 8), forward: simd_normalize(SIMD3(0, -1, -0.05)), aspect: 1, inputAt: nil)
                    var frame = viewport.sceneFrame(texture: try SceneCapture.texture(in: session, width: 256 * scale, height: 256 * scale), camera: camera)
                    frame.bounds = nil
                    frame.hover = nil
                    frame.selection = nil
                    frame.guides = nil
                    frame.auras = []
                    frame.view.clouds = false
                    frame.view.distanceFog = false
                    frame.view.fluidFog = false
                    frame.view.animatedTextures = false
                    frame.time = 0
                    XCTAssertNil(frame.brush)
                    let outline = try XCTUnwrap(frame.terrainStroke)
                    let visible = try await SceneCapture.pixels(frame, in: session)
                    let uploaded = await renderer.strokeOutlineUploads
                    let same = try await SceneCapture.pixels(frame, in: session)
                    let repeated = await renderer.strokeOutlineUploads
                    let bytes = await renderer.strokeOutlineBytes
                    XCTAssertEqual(uploaded, repeated)
                    XCTAssertEqual(visible, same)
                    XCTAssertEqual(bytes, outline.byteCount)
                    if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                        var rgba = visible
                        for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) }
                        let url = URL(fileURLWithPath: directory).appendingPathComponent(
                            "terrain-stroke-\(shape.rawValue.lowercased())-\(scale)x-\(Int(distance)).png")
                        try ExportImages.png(rgba, width: frame.texture.width, height: frame.texture.height).write(to: url)
                    }
                    frame.terrainStroke = nil
                    let base = try await SceneCapture.pixels(frame, in: session)
                    let released = await renderer.strokeOutlineBytes
                    XCTAssertEqual(released, 0)
                    let split = try XCTUnwrap(camera.project(SIMD3(16, 4, 8)))
                    let splitX = Int((split.x + 1) * Float(frame.texture.width) / 2)
                    let changed = stride(from: 0, to: visible.count, by: 4).filter { Array(visible[$0..<$0 + 4]) != Array(base[$0..<$0 + 4]) }
                    XCTAssertGreaterThan(changed.filter { $0 / 4 % frame.texture.width < splitX }.count, 10, "The old half of the stroke must remain visible")
                    XCTAssertGreaterThan(
                        changed.filter { $0 / 4 % frame.texture.width >= splitX }.count, 10, "The newest half of the stroke must remain visible")
                }
            }
            editing.cancelStroke()
        }
        await session.shutdown()
    }

    private func configure(_ session: DocumentSession, shape: BrushShape = .disk, operation: BrushOperation = .raise) {
        session.startSelecting()
        session.editing?.clear()
        session.choosePointerTool(.paint, terrain: true)
        guard let editing = session.editing else { return }
        editing.brushModel.terrainShape = shape
        editing.brushModel.brushRadius = 2
        editing.brushModel.brushOperation = operation
        editing.brushModel.terrainAmount = 1
        editing.brushModel.terrainTargetY = 4
        editing.brushModel.moveWithTerrain = false
        editing.setApplyImmediately(false)
    }

    private func ray(_ x: Int, _ z: Int) -> BlockRay {
        var ray = BlockRay(origin: SIMD3(Double(x) + 0.5, 12, Double(z) + 0.5), direction: SIMD3(0, -1, 0))
        ray.terrain = true
        return ray
    }

    private func groundFixture() throws -> EditorFeedbackFixture {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 12, 16))
        let size = SIMD3(32, 12, 16)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z {
            for x in 0..<size.x {
                let top = x == 19 && z == 8 ? 5 : 3
                for y in 0...top { indices[x + z * size.x + y * size.x * size.z] = 1 }
            }
        }
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices, objects: [])
        try StructureFormat.write(value, to: fixture.file)
        return fixture
    }
}
