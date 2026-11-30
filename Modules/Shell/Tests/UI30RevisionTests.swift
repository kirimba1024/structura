import Analysis
import AppKit
import Assets
import Document
import Editing
import Formats
import Inspection
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class UI30RevisionTests: XCTestCase {
    func testObjectEditingStaysWithSelectAndTheFormerStructureCommandOpensOnlyIsolate() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.clear()
        XCTAssertFalse(WorkspaceCommand.editData.enabled(in: session))
        WorkspaceCommand.editData.perform(in: session)
        XCTAssertNil(session.dataEditor)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(editing.selection)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.target, .block)
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        XCTAssertNil(session.toolWorkspace)
        let pending = "{id:'minecraft:chest',Foreign:99L,Items:[]}"
        editing.objectModel.objectNBT = pending
        WorkspaceCommand.structure.perform(in: session)
        await session.workshop.waitUntilReady()
        let room = try XCTUnwrap(session.workshop.activeEditor)
        XCTAssertTrue(room.isIsolatedWorkspace)
        XCTAssertNil(room.toolWorkspace)
        room.showWorld()
        XCTAssertEqual(editing.objectModel.dataInput.current(.block(point))?.text, pending)
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        XCTAssertEqual(editing.objectModel.objectNBT, pending)
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.target, .entities)
        XCTAssertEqual(editing.selectedEntity, entity)
        XCTAssertNil(session.toolWorkspace)
        await session.shutdown()
    }

    func testIndependentRoomPreservesTheSourcePreviewPoseAndPendingFieldsOnEntryAndReturn() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        let chest = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(chest, extending: false)
        await editing.waitForSelection()
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        let pending = "{id:'minecraft:chest',Foreign:99L,Items:[]}"
        editing.objectModel.objectNBT = pending
        XCTAssertEqual(editing.objectModel.objectNBT, pending)
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        session.closeDataEditor()
        editing.select(source)
        await editing.waitForSelection()
        editing.setApplyImmediately(false)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position.x += 1.25
        session.entityTransform.update(pose, in: session)
        await editing.previewWork.wait()
        let candidate = try XCTUnwrap(editing.preview?.displayedEntity)
        let bytes = try Data(contentsOf: fixture.file)
        let revision = editing.documentRevision
        let camera = session.cameraPresentation
        XCTAssertNil(session.isolateWorkspaceUnavailable)
        session.showIsolate()
        await session.workshop.waitUntilReady()
        let room = try XCTUnwrap(session.workshop.activeEditor)
        XCTAssertTrue(room.isIsolatedWorkspace)
        XCTAssertEqual(editing.preview?.displayedEntity, candidate)
        let roomEditing = try XCTUnwrap(room.editing)
        let block = try BlockCatalog.resolve("minecraft:gold_block")
        try roomEditing.placeIndividual(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [block], indices: [0], objects: []))
        await roomEditing.previewWork.wait()
        let roomPreview = try XCTUnwrap(roomEditing.preview?.placement)
        room.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertEqual(session.entityTransform.pose(in: session), pose)
        XCTAssertEqual(editing.preview?.displayedEntity, candidate)
        XCTAssertEqual(editing.objectModel.dataInput.current(.block(chest))?.text, pending)
        XCTAssertEqual(session.cameraPresentation, camera)
        session.showIsolate()
        await session.workshop.waitUntilReady()
        XCTAssertTrue(session.workshop.activeEditor === room)
        XCTAssertEqual(roomEditing.preview?.placement?.clipboard.palette, roomPreview.clipboard.palette)
        XCTAssertEqual(roomEditing.preview?.placement?.origin, roomPreview.origin)
        XCTAssertTrue(roomEditing.statusModel.history.entries.isEmpty)
        room.showWorld()
        editing.cancel()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selectedEntity, source)
        editing.choose(chest, extending: false)
        await editing.waitForSelection()
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        XCTAssertEqual(editing.objectModel.objectNBT, pending)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testHoldingPreviewTemporarilyStopsRotationAndReleasingKeepsTheExplicitPauseChoice() throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/preview-hold")) { _ in nil }
        let projections = ProjectionSession(document: document)
        let session = DocumentSession(options: try LaunchOptions([]))
        let canvas = SelectionModelCanvas(session: session, presentation: projections.presentation)
        canvas.reduceMotion = false
        for paused in [false, true] {
            projections.rotationPaused = paused
            canvas.mouseDown(with: try event(.leftMouseDown))
            XCTAssertFalse(canvas.advanceMotion(at: 10))
            XCTAssertEqual(projections.rotationPaused, paused)
            canvas.mouseUp(with: try event(.leftMouseUp))
            XCTAssertEqual(canvas.advanceMotion(at: 10.04), !paused)
            XCTAssertEqual(projections.rotationPaused, paused)
        }
    }

    func testSavedCrystalHasPositionEditingWithoutAMisleadingFacingControl() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:end_crystal")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        let bytes = try Data(contentsOf: fixture.file)
        editing.select(source)
        await editing.waitForSelection()
        XCTAssertFalse(session.entityTransform.supportsFacing(in: session))
        var pose = EntityPose(source)
        pose.yaw += 45
        session.entityTransform.update(pose, in: session)
        XCTAssertNil(editing.preview)
        pose = EntityPose(source)
        pose.position.x += 0.5
        session.entityTransform.update(pose, in: session)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.displayedEntity?.position, pose.position)
        XCTAssertEqual(editing.preview?.displayedEntity?.data["CustomCow"], .long(42))
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity, source)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testHoverUsesSavedGeometryAndAStableTransparentOrbitThenReleasesItsModel() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let data = try SNBT.decode("{id:'minecraft:enderman',Pos:[0.5d,0d,0.5d],UUID:[I;1,2,3,4],Health:40f,Foreign:42L}")
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/hover-model")) { _ in
            XCTFail("An entity's saved geometry does not need another world read")
            return nil
        }
        let preview = CursorPreview()
        preview.update(.init(selection: .init(.zero, .zero), entity: entity), revision: 0, document: document, materials: materials)
        await preview.waitUntilIdle()
        let model = try XCTUnwrap(preview.model)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let ready = try await renderer.prepareModel(model)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var images: [[UInt8]] = []
        var distance: Float?
        for angle in [35.0, 65, 95] {
            let orbit = ModelOrbit(azimuth: angle)
            let eye = orbit.eye(center: model.center, halfExtent: model.halfExtent, aspect: 1, projectionTangent: CameraSnapshot.tangent)
            if let distance { XCTAssertEqual(simd_length(eye - model.center), distance, accuracy: 0.0001) }
            distance = simd_length(eye - model.center)
            let frame = ModelFrame(
                texture: target, eye: eye, center: model.center, aspect: 1, animatedTextures: false, time: 0,
                transparentBackground: true)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    let accepted = await renderer.drawModel(frame, model: ready, onFailure: { XCTFail($0) }) { done.resume() }
                    XCTAssertTrue(accepted)
                }
            }
            var pixels = [UInt8](repeating: 0, count: 96 * 96 * 4)
            target.getBytes(&pixels, bytesPerRow: 96 * 4, from: MTLRegionMake2D(0, 0, 96, 96), mipmapLevel: 0)
            XCTAssertEqual(pixels[3], 0)
            XCTAssertGreaterThan(stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 0 }.count, 100)
            images.append(pixels)
        }
        XCTAssertTrue(images[0] != images[1])
        XCTAssertTrue(images[1] != images[2])
        preview.clear()
        XCTAssertNil(preview.model)
        XCTAssertNil(preview.image)
        XCTAssertFalse(preview.running)
        XCTAssertEqual(entity.data, data)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        await renderer.finish()
    }

    func testRepeatedHoverAndSelectionKeepNativeBodiesOpaqueWithoutChangingTheDocument() async throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        for kind in ["ender_dragon", "cow", "enderman"] {
            let fixture = try EditorFeedbackFixture(entityID: "minecraft:" + kind)
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let renderer = try XCTUnwrap(session.renderer)
            let entities = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
            let entity = try XCTUnwrap(entities.first)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            let model = try SelectionModel.build(mesh, materials: materials)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
            let packet = try ObjectMesher(library: library, materials: materials).attach(
                to: .init(address: column.address, opaque: [], translucent: [], minimumY: -32, maximumY: 48, sourceFingerprint: 0, approximateStates: []),
                column: column)
            let terrain = try await renderer.prepareIsolation([packet])
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 240, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let viewport = MetalViewport(session: session)
            viewport.frame = CGRect(x: 0, y: 0, width: 320, height: 240)
            let center = SIMD3<Double>(model.center) + entity.position
            let eye = center + SIMD3<Double>(simd_normalize(SIMD3<Float>(0.6, 0.35, -1)) * model.radius * 3.5)
            let camera = CameraSnapshot(position: eye, forward: SIMD3<Float>(simd_normalize(center - eye)), aspect: 4 / 3, inputAt: nil)
            let preparedShape = try await session.entityShapes?.shape(entity)
            let shape = try XCTUnwrap(preparedShape)
            var ray = BlockRay(
                origin: .init((shape.lower.x + shape.upper.x) / 2, shape.upper.y + 2, (shape.lower.z + shape.upper.z) / 2), direction: .init(0, -1, 0))
            if let shapes = session.entityShapes { ray.entityShape = { try await shapes.shape($0) } }
            let bytes = try Data(contentsOf: fixture.file)
            let revision = editing.documentRevision
            session.choosePointerTool(.select)
            func image() async -> [UInt8] {
                var frame = viewport.sceneFrame(texture: texture, camera: camera)
                frame.isolation = BlockSelection(.init(x: -32, y: -32, z: -32), .init(x: 48, y: 48, z: 48))
                frame.isolatedTerrain = terrain
                frame.bounds = nil
                frame.guides = nil
                frame.time = 0
                frame.view.savedLighting = false
                frame.view.distanceFog = false
                frame.view.fluidFog = false
                frame.view.animatedTextures = false
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task {
                        await renderer.draw(frame) { _, error in
                            XCTAssertNil(error)
                            done.resume()
                        }
                    }
                }
                var pixels = [UInt8](repeating: 0, count: 320 * 240 * 4)
                texture.getBytes(&pixels, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 240), mipmapLevel: 0)
                return pixels
            }
            editing.clear()
            session.clearHover()
            let baseline = await image()
            let background = Array(baseline[0..<3])
            let body = stride(from: 0, to: baseline.count, by: 4).filter { i in (0..<3).contains { abs(Int(baseline[i + $0]) - Int(background[$0])) > 12 } }
            XCTAssertGreaterThan(body.count, 100, kind)
            for _ in 0..<3 {
                session.hover(ray)
                await session.inspection.waitUntilIdle()
                XCTAssertNotNil(session.inspection.entity, kind)
                XCTAssertEqual(viewport.sceneFrame(texture: texture, camera: camera).auras.count, 1)
                let hovered = await image()
                editing.pick(ray, extending: false)
                await editing.waitForSelection()
                XCTAssertEqual(editing.selectedEntity, session.inspection.entity)
                XCTAssertEqual(viewport.sceneFrame(texture: texture, camera: camera).auras.count, 1)
                let selected = await image()
                for pixels in [hovered, selected] {
                    XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 }, kind)
                    let retained = body.filter { i in (0..<3).contains { abs(Int(pixels[i + $0]) - Int(background[$0])) > 12 } }.count
                    XCTAssertGreaterThanOrEqual(Double(retained) / Double(body.count), 0.95, kind)
                }
                editing.clear()
                session.clearHover()
                let cleared = await image()
                XCTAssertTrue(cleared == baseline, "Clearing selection restores the complete " + kind + " body")
            }
            XCTAssertEqual(editing.documentRevision, revision)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await session.shutdown()
            fixture.remove()
        }
    }

    func testHoverCanvasPreparesAfterAnUpdateBeforeAttachmentAndReleasesOnDetach() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:enderman")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let preview = CursorPreview()
        let entity = try XCTUnwrap(try WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        preview.update(
            .init(selection: .init(.zero, .zero), entity: entity), revision: 0, document: editing.document, materials: try XCTUnwrap(editing.exportMaterials))
        await preview.waitUntilIdle()
        XCTAssertNotNil(preview.model)
        let canvas = TargetModelCanvas()
        canvas.frame = CGRect(x: 0, y: 0, width: 52, height: 52)
        canvas.update(session: session, preview: preview, reduceMotion: true)
        XCTAssertNil(canvas.window)
        XCTAssertNil(canvas.ready)
        let window = NSWindow(contentRect: canvas.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        for _ in 0..<100 where canvas.ready == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(canvas.ready)
        let previous = preview.modelID
        let other = try XCTUnwrap(
            try WorldEntity.read(.list(type: 10, [.compound(["id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(1), .double(1), .double(1)])])]))
                .first)
        preview.update(
            .init(selection: .init(.zero, .zero), entity: other), revision: 0, document: editing.document, materials: try XCTUnwrap(editing.exportMaterials))
        await preview.waitUntilIdle()
        XCTAssertNotEqual(preview.modelID, previous)
        canvas.update(session: session, preview: preview, reduceMotion: true)
        XCTAssertNil(canvas.ready)
        for _ in 0..<100 where canvas.ready == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(canvas.ready)
        window.contentView = nil
        XCTAssertNil(canvas.window)
        XCTAssertNil(canvas.ready)
        window.close()
        await session.shutdown()
    }

    private func event(_ type: NSEvent.EventType) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
}
