import Analysis
import AppKit
import Assets
import Document
import Editing
import Formats
import Meshing
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class EditorFeedbackRegressionTests: XCTestCase {
    func testCancelledPalettePreparationCannotCreateALateGhost() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let editing = try await open(fixture)
        let session = fixture.session
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Palette worker held")
        defer { gate.signal() }
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        session.choosePalette("minecraft:zombie", kind: .entity)
        let pending = try XCTUnwrap(session.palettePlacement.task)
        session.escapeWorkspace()
        gate.signal()
        _ = try await holding.value
        await pending.value
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.isStamping)
        XCTAssertNil(editing.placement.hint)
        XCTAssertNil(session.sheet)
        await session.shutdown()
    }

    func testSavedTimeIsReadWithoutChangingTheWorldMetadata() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let file = world.appendingPathComponent("level.dat")
        let root: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "DayTime": .long(-6000), "Custom": .byte(7)])])
        let bytes = try Deflater.encode(NBTWriter.encode(root), gzip: true)
        try bytes.write(to: file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("logs").path]))
        session.open(world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        session.viewOptions.useWorldTime = true
        XCTAssertEqual(session.sceneViewOptions.dayTime, 18000)
        session.viewOptions.useWorldTime = nil
        session.viewOptions.dayTime = 6000
        XCTAssertEqual(session.sceneViewOptions.dayTime, 6000)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await session.shutdown()
    }
    func testMovingOneBlockKeepsTheReadySidebarModelInsteadOfReadingTheVacatedCell() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let editing = try await open(fixture)
        let session = fixture.session
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        editing.projections.mode = .model
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        let revision = editing.projections.modelRevision
        editing.copy(.move)
        await editing.waitForAction()
        XCTAssertTrue(editing.movePreview(to: .init(x: 4, y: 3, z: 3)))
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.selection?.lower, .init(x: 4, y: 3, z: 3))
        XCTAssertEqual(editing.projections.modelRevision, revision)
        XCTAssertEqual(editing.projections.model?.faces, 6)
        let old = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(old?.sections[0]?.state(1, 0, 1), .air)
        XCTAssertEqual(old?.sections[0]?.state(4, 3, 3).name, "minecraft:stone")
        editing.undo()
        await editing.waitForAction()
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.selection?.lower, .init(x: 1, y: 0, z: 1))
        XCTAssertEqual(editing.projections.modelRevision, revision)
        await session.shutdown()
    }
    private func open(_ fixture: EditorFeedbackFixture) async throws -> EditingSession {
        let materials = try await Task.detached { try TestResources.materials() }.value
        fixture.session.open(fixture.file, preparedMaterials: materials)
        await fixture.session.waitForOpening()
        return try XCTUnwrap(fixture.session.editing, fixture.session.details)
    }

    func testEntityMovementKeepsPreviewRevisionOrbitAndStatusButAppearanceRefreshes() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:zombie")
        defer { fixture.remove() }
        let editing = try await open(fixture)
        let session = fixture.session
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        editing.projections.mode = .model
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        XCTAssertNotNil(editing.projections.model)
        let revision = editing.projections.modelRevision
        let status = editing.projections.status
        editing.projections.rotationPaused = true
        let orbit = editing.projections.orbit
        for index in 1...20 {
            var pose = EntityPose(entity)
            pose.position += SIMD3(Double(index), 0.25, 0)
            pose.yaw = Double(index) * 7
            pose.pitch = 12
            let moved = try EntityTransform.applying(pose, to: entity)
            editing.projections.showEntity(moved)
            XCTAssertNotNil(editing.projections.model)
            await editing.projections.waitUntilIdle()
            XCTAssertEqual(editing.projections.modelRevision, revision)
            XCTAssertEqual(editing.projections.status, status)
            XCTAssertEqual(editing.projections.orbit, orbit)
        }
        guard case .compound(var data) = entity.data else { return XCTFail("Entity data is not a compound") }
        data["IsBaby"] = .byte(1)
        let baby = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)])).first)
        editing.projections.showEntity(baby)
        XCTAssertNotNil(editing.projections.model)
        await editing.projections.waitUntilIdle()
        XCTAssertGreaterThan(editing.projections.modelRevision, revision)
        await session.shutdown()
    }

    func testEmptyStructureStartsAtGridAndPalettePlacesBlocksAndEntitiesWithUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        _ = try await open(fixture)
        let parent = fixture.session
        let disk = try Data(contentsOf: fixture.file)
        parent.workshop.createEmpty()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing, child.details)
        XCTAssertNil(editing.selection)
        XCTAssertEqual(editing.brushModel.pointerTool, .paint)
        XCTAssertTrue(editing.brushModel.placeBlocks)
        XCTAssertFalse(child.input.prefersLook)
        XCTAssertLessThan(child.camera.position.y, 60)
        let aiming = CameraSnapshot(position: child.camera.position, forward: child.camera.forward, aspect: 1, inputAt: nil).ray(x: 0, y: 0)
        let initialTarget = try XCTUnwrap(aiming.planePoint(y: 0, inside: XCTUnwrap(editing.documentBounds)))
        XCTAssertTrue((7...8).contains(initialTarget.x) && (7...8).contains(initialTarget.z))
        child.choosePalette("minecraft:copper_block", kind: .block)
        await child.palettePlacement.wait()
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:copper_block")
        let ray = BlockRay(origin: SIMD3(4.25, 30, 5.75), direction: SIMD3(0, -1, 0))
        editing.brushModel.applyImmediately = true
        editing.beginStroke(ray)
        await editing.waitForStroke()
        XCTAssertEqual(try editing.preview?.validatedEdits().first?.cells, [.init(x: 4, y: 0, z: 5)], editing.statusModel.message)
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        editing.releaseStroke()
        await editing.waitForAction()
        let first = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(first?.sections[0]?.state(4, 0, 5).name, "minecraft:copper_block", editing.statusModel.message)
        editing.beginStroke(ray)
        await editing.waitForStroke()
        editing.releaseStroke()
        await editing.waitForAction()
        let second = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(second?.sections[0]?.state(4, 1, 5).name, "minecraft:copper_block", editing.statusModel.message)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(undone?.sections[0]?.state(4, 1, 5), .air)
        child.choosePalette("minecraft:zombie", kind: .entity)
        await child.palettePlacement.wait()
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        editing.stamp(BlockRay(origin: SIMD3(8.5, 30, 8.5), direction: SIMD3(0, -1, 0)))
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let placed = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(
            placed?.entities.first?.position, SIMD3(8.5, 0, 8.5),
            editing.statusModel.message + " · " + editing.statusModel.fileMessage + " · " + editing.previewDetail)
        editing.undo()
        await editing.waitForAction()
        let removed = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertTrue(removed?.entities.isEmpty == true)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        XCTAssertTrue(child.returnToParentWorkspace())
        XCTAssertNil(parent.workshop.activeEditor)
        XCTAssertTrue(parent.workshop.editor === child)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertNil(parent.sheet)
        XCTAssertFalse(parent.exit.closed)
        await parent.shutdown()
    }

    func testPlainBlockUsesBrushInsteadOfOfferingAnEmptyDataCopy() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let editing = try await open(fixture)
        let session = fixture.session
        session.choosePaletteTab(.effects)
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        session.openDataEditor()
        await editing.waitForDataChange()
        XCTAssertFalse(editing.objectModel.inspectedObject)
        session.useSelectedBlockForPainting()
        XCTAssertTrue(session.showsScene)
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:stone")
        XCTAssertEqual(editing.brushModel.pointerTool, .paint)
        XCTAssertEqual(session.paletteTab, .blocks)
        await session.shutdown()
    }

    func testBuildGridIsBoundedAndUnknownColumnsCannotBecomePlacementSpace() async throws {
        let bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        let grid = GuideLines(chunks: false, sections: false, height: 0...15, buildPlane: bounds).vertices(camera: .zero)
        XCTAssertEqual(grid.count, 2)
        XCTAssertTrue(grid.allSatisfy { $0.w == 4 })
        let ray = BlockRay(origin: SIMD3(4.25, 20, 8.75), direction: SIMD3(0, -1, 0))
        XCTAssertEqual(ray.planePoint(y: 0, inside: bounds), .init(x: 4, y: 0, z: 8))
        XCTAssertNil(BlockRay(origin: SIMD3(4, 20, 8), direction: SIMD3(0, 1, 0)).planePoint(y: 0, inside: bounds))
        do {
            _ = try await ray.brushPoint(placing: true, planeY: 0, inside: bounds) { _ in nil }
            XCTFail("An unknown column was treated as empty")
        } catch { XCTAssertTrue(error.localizedDescription.contains("unavailable")) }
    }

    func testBuildGridCoversTheVisiblePlaneBeyondTheOldCameraPatch() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        _ = try await open(fixture)
        let session = fixture.session
        let texture = try SceneCapture.texture(in: session, width: 1600, height: 1200)
        let bounds = BlockSelection(.init(x: -10000, y: 0, z: -10000), .init(x: 10000, y: 15, z: 10000))
        let guides = GuideLines(chunks: false, sections: false, height: 0...15, buildPlane: bounds)
        let camera = CameraSnapshot(position: SIMD3(0, 60, 100), forward: simd_normalize(SIMD3(200, -60, 100)), aspect: 4 / 3, inputAt: nil)
        let empty = try await SceneCapture.pixels(DrawableFrame(texture: texture, camera: camera), in: session)
        let frame = DrawableFrame(texture: texture, camera: camera, guides: guides)
        let grid = try await SceneCapture.pixels(frame, in: session)
        var visible = 0
        for y in 580..<620 {
            for x in 780..<820 {
                let offset = (y * 1600 + x) * 4
                if (0..<3).contains(where: { empty[offset + $0] != grid[offset + $0] }) { visible += 1 }
            }
        }
        XCTAssertGreaterThan(visible, 20, "The work plane is visible at (200, 0, 200), beyond the former 64-block patch")
        for camera in [
            CameraSnapshot(position: SIMD3(0, -60, 100), forward: simd_normalize(SIMD3(200, 60, 100)), aspect: 4 / 3, inputAt: nil),
            CameraSnapshot(position: SIMD3(0, 60, -100), forward: simd_normalize(SIMD3(-200, -60, -100)), aspect: 4 / 3, inputAt: nil),
            CameraSnapshot(position: SIMD3(200, 60, 300), forward: simd_normalize(SIMD3(0, -60, -100)), aspect: 4 / 3, inputAt: nil, orthographicSpan: 400),
        ] {
            let empty = try await SceneCapture.pixels(DrawableFrame(texture: texture, camera: camera), in: session)
            let grid = try await SceneCapture.pixels(DrawableFrame(texture: texture, camera: camera, guides: guides), in: session)
            var changed = 0
            for y in 580..<620 {
                for x in 780..<820 {
                    let offset = (y * 1600 + x) * 4
                    if (0..<3).contains(where: { empty[offset + $0] != grid[offset + $0] }) { changed += 1 }
                }
            }
            XCTAssertGreaterThan(changed, 20)
        }
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_GRID_MEASUREMENTS"] {
            let renderer = try XCTUnwrap(session.renderer)
            var gpu: [Double] = []
            var wall: [Double] = []
            for index in 0..<25 {
                let started = ProcessInfo.processInfo.systemUptime
                let result: (Double, String?) = await withCheckedContinuation { done in
                    Task { await renderer.draw(frame) { time, error in done.resume(returning: (time, error)) } }
                }
                XCTAssertNil(result.1)
                if index >= 5 {
                    gpu.append(result.0)
                    wall.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
                }
            }
            let report: [String: Any] = ["pixels": [1600, 1200], "visible_center_pixels": visible, "gpu_ms": gpu, "wall_ms": wall]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output))
            var rgba = grid
            for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
            let image = try XCTUnwrap(PixelImage.rgba(Data(rgba), width: 1600, height: 1200))
            try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: output + ".png"))
        }
        await session.shutdown()
    }
}
