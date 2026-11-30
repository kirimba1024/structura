import Assets
import Document
import Editing
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class WorldLightingStabilityTests: XCTestCase {
    func testMovingBodyKeepsPreparedWorldLightDuringTwoHundredPosesAndRefreshesAtTheDestination() async throws {
        let began = expectation(description: "Lit destination read held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try PlacementLightingFixture(readGate: gate)
        let editing = fixture.editing
        let point = fixture.point
        let dark = try await fixture.reference(0)
        editing.replacePreview(.placement(PlacementPlan(clipboard: fixture.value, origin: point)), accepting: nil)
        await editing.previewWork.wait()
        let ready = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        try await fixture.assertPixels(ready, equalTo: dark)
        XCTAssertTrue(editing.movePreview(to: .init(x: 80, y: 8, z: 8)))
        await fulfillment(of: [began], timeout: 5)
        let held = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        let preparations = fixture.probe.snapshot.preparations
        try await fixture.assertPixels(held, equalTo: dark)
        for x in 81...280 {
            let target = BlockPosition(x: x, y: 8, z: 8)
            XCTAssertTrue(editing.movePreview(to: target))
            let presentation = try XCTUnwrap(editing.presentedPreview)
            let render = try XCTUnwrap(fixture.scene.renderer.resolvePreview(presentation.render))
            XCTAssertTrue(presentation.isPlacementBody)
            XCTAssertEqual(presentation.proposal.placement?.origin, target)
            XCTAssertEqual(render.origin, target)
            XCTAssertEqual(render.mask.origin, target)
            XCTAssertTrue(render.geometry?.buffer === held.geometry?.buffer)
            XCTAssertTrue(render.mask.buffer === held.mask.buffer)
            XCTAssertNil(presentation.edit)
        }
        XCTAssertEqual(fixture.probe.snapshot.preparations, preparations)
        await gate.release()
        await editing.previewWork.wait()
        let lit = try await fixture.reference(0x09)
        XCTAssertNotEqual(lit, dark)
        let destination = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        try await fixture.assertPixels(destination, equalTo: lit)
        let target = BlockPosition(x: 281, y: 8, z: 8)
        XCTAssertTrue(editing.movePreview(to: target))
        XCTAssertTrue(editing.presentedPreview?.isPlacementBody == true)
        let moving = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertEqual(moving.origin, target)
        XCTAssertEqual(moving.mask.origin, target)
        try await fixture.assertPixels(moving, equalTo: lit)
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        let selection = fixture.value.selection(at: target)
        let pasted = try await editing.document.readSelection(selection)
        XCTAssertEqual(pasted.state(.zero), fixture.value.state(.zero))
        let acceptedColumn = try await editing.document.column(target.column)
        let acceptedLight = try XCTUnwrap(acceptedColumn?.light)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(selection)
        XCTAssertTrue(undone.state(.zero)?.isAir == true)
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.readSelection(selection)
        XCTAssertEqual(redone.state(.zero), pasted.state(.zero))
        let source = try await editing.document.column(point.column)
        let saved = try await editing.document.column(target.column)
        XCTAssertEqual(source?.light, PlacementLightingFixture.light(0))
        XCTAssertEqual(saved?.light, acceptedLight)
        XCTAssertNil(editing.previewFailure, editing.previewDetail)
        await editing.finish()
        await fixture.scene.renderer.finish()
    }

    func testMoveBodyKeepsItsFixedSourceMaskWhenWorldLightRefreshes() async throws {
        let began = expectation(description: "Move light destination held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let source = BlockPosition(x: -17, y: 8, z: 8)
        let fixture = try PlacementLightingFixture(readGate: gate, source: source)
        let editing = fixture.editing
        let receipt = try await editing.document.readSelection(SelectionRequest(selection: fixture.value.selection(at: source)))
        let plan = PlacementPlan(clipboard: fixture.value, origin: fixture.point, source: receipt)
        editing.replacePreview(.placement(plan), accepting: nil)
        await editing.previewWork.wait()
        let before = await editing.document.snapshot()
        let dark = try await fixture.reference(0)
        XCTAssertTrue(editing.movePreview(to: .init(x: 80, y: 8, z: 8)))
        await fulfillment(of: [began], timeout: 5)
        let body = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertEqual(body.origin, .init(x: 80, y: 8, z: 8))
        XCTAssertEqual(body.mask.origin, body.origin)
        XCTAssertEqual(body.sourceMaskOrigin, source)
        XCTAssertEqual(body.sourceMaskedColumns, [source.column])
        try await fixture.assertPixels(body, equalTo: dark)
        await gate.release()
        await editing.previewWork.wait()
        let lit = try await fixture.reference(0x09)
        XCTAssertNotEqual(lit, dark)
        XCTAssertTrue(editing.movePreview(to: .init(x: 81, y: 8, z: 8)))
        let refreshed = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertEqual(refreshed.origin, .init(x: 81, y: 8, z: 8))
        XCTAssertEqual(refreshed.mask.origin, refreshed.origin)
        XCTAssertEqual(refreshed.sourceMaskOrigin, source)
        XCTAssertEqual(refreshed.sourceMaskedColumns, [source.column])
        try await fixture.assertPixels(refreshed, equalTo: lit)
        editing.cancel()
        await editing.previewWork.wait()
        let after = await editing.document.snapshot()
        let history = await editing.document.history()
        let original = try await editing.document.column(source.column)
        let captured = try await editing.document.readSelection(fixture.value.selection(at: source))
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(captured.state(.zero), fixture.value.state(.zero))
        XCTAssertEqual(original?.light, PlacementLightingFixture.light(0))
        await editing.finish()
        await fixture.scene.renderer.finish()
    }

    func testImmediateAcceptanceKeepsTheWorldLitBodyWhileDetailedUploadIsHeld() async throws {
        let uploading = expectation(description: "Detailed lit upload held")
        let upload = PlacementBodyReadGate(uploading)
        let accepted = expectation(description: "Lit body accepted before detailed upload")
        defer { Task { await upload.release() } }
        let fixture = try PlacementLightingFixture(uploadGate: upload, heldUpload: 3, changed: accepted)
        let editing = fixture.editing
        let dark = try await fixture.reference(0)
        editing.replacePreview(.placement(PlacementPlan(clipboard: fixture.value, origin: fixture.point)), accepting: nil)
        await fulfillment(of: [uploading], timeout: 5)
        XCTAssertTrue(editing.presentedPreview?.isPlacementBody == true)
        let body = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        try await fixture.assertPixels(body, equalTo: dark)
        editing.apply()
        await fulfillment(of: [accepted], timeout: 5)
        let state = await editing.document.status()
        XCTAssertEqual(state.revision, 1)
        let probe = fixture.probe.snapshot
        XCTAssertEqual(probe.accepted, [try XCTUnwrap(probe.change?.commandID)])
        let render = try XCTUnwrap(probe.acceptedRender)
        XCTAssertTrue(render.geometry?.buffer === body.geometry?.buffer)
        XCTAssertTrue(try XCTUnwrap(probe.change).affected.contains(render.origin.column))
        try await fixture.assertPixels(render, equalTo: dark)
        await upload.release()
        await editing.waitForAction()
        await editing.previewWork.wait()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertNil(editing.preview)
        await editing.finish()
        await fixture.scene.renderer.finish()
    }

    func testOldContextUploadCannotReplaceTheNextDestination() async throws {
        let uploading = expectation(description: "Old context upload held")
        let upload = PlacementBodyReadGate(uploading)
        defer { Task { await upload.release() } }
        let fixture = try PlacementLightingFixture(uploadGate: upload, heldUpload: 4)
        let editing = fixture.editing
        let dark = try await fixture.reference(0)
        editing.replacePreview(.placement(PlacementPlan(clipboard: fixture.value, origin: fixture.point)), accepting: nil)
        await editing.previewWork.wait()
        XCTAssertTrue(editing.movePreview(to: .init(x: 80, y: 8, z: 8)))
        await fulfillment(of: [uploading], timeout: 5)
        let old = editing.placementBodyWork.task
        XCTAssertTrue(editing.movePreview(to: fixture.point))
        await editing.previewWork.wait()
        let current = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        await upload.release()
        await old?.value
        let shown = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertEqual(shown.origin, fixture.point)
        XCTAssertTrue(shown.geometry?.buffer === current.geometry?.buffer)
        try await fixture.assertPixels(shown, equalTo: dark)
        XCTAssertNil(editing.previewFailure, editing.previewDetail)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
        await fixture.scene.renderer.finish()
    }

    func testImmediateAcceptanceDoesNotWaitForTheFirstContextUpload() async throws {
        let uploading = expectation(description: "First context upload held")
        let upload = PlacementBodyReadGate(uploading)
        let accepted = expectation(description: "Placement accepted before first context upload")
        defer { Task { await upload.release() } }
        let fixture = try PlacementLightingFixture(uploadGate: upload, heldUpload: 2, changed: accepted)
        let editing = fixture.editing
        editing.replacePreview(.placement(PlacementPlan(clipboard: fixture.value, origin: fixture.point)), accepting: nil)
        await fulfillment(of: [uploading], timeout: 5)
        let old = editing.placementBodyWork.task
        let body = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
        editing.apply()
        await fulfillment(of: [accepted], timeout: 5)
        let state = await editing.document.status()
        XCTAssertEqual(state.revision, 1)
        XCTAssertTrue(fixture.probe.snapshot.acceptedRender?.geometry?.buffer === body.geometry?.buffer)
        await upload.release()
        await old?.value
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await editing.finish()
        await fixture.scene.renderer.finish()
    }

    func testTrackpadRotationKeepsSavedLightForSelectionsAndPreparedCopiesWithoutChangingTheDocument() async throws {
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        for level: UInt8? in [0, 0x30, 0x09, 0xf0, nil] {
            for copying in [false, true] {
                let scene = try LightingStabilityScene(focus: point.vector + SIMD3(repeating: 0.5))
                var indices = [UInt16](repeating: 0, count: 4096)
                indices[point.index] = 1
                let light = level.map {
                    [0: SavedLightSection(sky: Data(repeating: ($0 >> 4) * 17, count: 2048), block: Data(repeating: ($0 & 15) * 17, count: 2048))]
                }
                let expected = ChunkColumn(
                    address: point.column, dataVersion: 3955,
                    sections: [0: SectionPage(y: 0, palette: [.air, stone], indices: indices)], sourceBytes: 1, fingerprint: 0, light: light)
                try await scene.install(TerrainMesher.build(expected, neighbors: [point.column: expected], materials: scene.materials, merge: false))
                var referencePixels: [[UInt8]] = []
                for reference in [false, true] { for time in 0..<2 { referencePixels.append(try await scene.render(time, reference: reference)) } }
                if copying { indices[point.index] = 0 }
                let column = ChunkColumn(
                    address: point.column, dataVersion: 3955,
                    sections: [0: SectionPage(y: 0, palette: [.air, stone], indices: indices)], sourceBytes: 1, fingerprint: 0, light: light)
                try await scene.install(TerrainMesher.build(column, neighbors: [point.column: column], materials: scene.materials, merge: false))
                let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/rotation-light-" + UUID().uuidString)) { address in
                    address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
                }
                let renderer = scene.renderer
                let editing = EditingSession(document: document, showPreview: { try await renderer.prepareEditorPreview($0) }) { _ in }
                editing.exportMaterials = scene.materials
                editing.setApplyImmediately(false)
                if copying {
                    editing.replacePreview(.placement(PlacementPlan(clipboard: value, origin: point)), accepting: nil)
                    await editing.previewWork.wait()
                } else {
                    editing.select(BlockSelection(point, point))
                }
                editing.rotationAxes = [.y]
                _ = try await document.column(point.column)
                let before = await document.snapshot().stateDigest
                let gesture = TrackpadRotationSession()
                let camera = CameraSnapshot(
                    position: point.vector + SIMD3(0.5, 0.5, -3), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil, orthographicSpan: 2)
                XCTAssertTrue(gesture.update(0, camera: camera, counterclockwise: 1, in: editing))
                await gesture.waitForPreview()
                let preview = try XCTUnwrap(renderer.resolvePreview(gesture.preview))
                let buffer = try XCTUnwrap(preview.geometry?.buffer)
                for (index, reference) in [false, true].enumerated() {
                    for time in 0..<2 {
                        let actual = try await scene.render(time, reference: reference, preview: preview)
                        XCTAssertEqual(actual, referencePixels[index * 2 + time])
                    }
                }
                XCTAssertTrue(gesture.update(22, camera: camera, counterclockwise: 1, in: editing))
                XCTAssertTrue(gesture.update(-22, camera: camera, counterclockwise: 1, in: editing))
                XCTAssertTrue(renderer.resolvePreview(gesture.preview)?.geometry?.buffer === buffer)
                let returned = try await scene.render(0, preview: renderer.resolvePreview(gesture.preview))
                XCTAssertEqual(returned, referencePixels[0])
                if level == 0 {
                    let legacy = try PreviewGeometry.placement(value, at: point, materials: scene.materials)
                    let old = try await renderer.preparePreview(legacy)
                    let pixels = try await scene.render(0, preview: old)
                    XCTAssertNotEqual(pixels, referencePixels[0])
                    print("ROTATION_SAVED_LIGHT copying=\(copying) legacy=\(pixels) physical=\(referencePixels[0])")
                }
                XCTAssertTrue(gesture.cancel())
                if copying { XCTAssertNotNil(editing.preview?.placement) } else { XCTAssertNil(editing.preview) }
                let after = await document.snapshot().stateDigest
                XCTAssertEqual(after, before)
                let history = await document.history()
                XCTAssertTrue(history.entries.isEmpty)
                let retained = try await document.column(point.column)
                XCTAssertEqual(retained?.light, column.light)
                await editing.finish()
                await scene.renderer.finish()
            }
        }
    }

    func testBlockPreviewAndAcceptedPreviewKeepSavedZeroAcrossTerrainPaths() async throws {
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let scene = try LightingStabilityScene(focus: point.vector + SIMD3(repeating: 0.5))
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        let page = SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)
        let column = ChunkColumn(
            address: point.column, dataVersion: 3955, sections: [0: page], sourceBytes: 1, fingerprint: 0,
            light: [0: SavedLightSection(sky: Data(repeating: 0, count: 2048), block: Data(repeating: 0, count: 2048))])
        try await scene.install(TerrainMesher.build(column, neighbors: [point.column: column], materials: scene.materials, merge: false))
        let geometry = try PreviewBlocks.build(changed: [point], columns: [point.column: column], origin: point, materials: scene.materials, check: {})
        let prepared = try await scene.renderer.preparePreview(geometry)
        let preview = try XCTUnwrap(prepared)
        var expected: [[UInt8]] = []
        for reference in [false, true] {
            for time in [0, 1] {
                let terrain = try await scene.render(time, reference: reference)
                expected.append(terrain)
                let shown = try await scene.render(time, reference: reference, preview: preview)
                XCTAssertEqual(shown, terrain)
            }
        }
        let editor = try await scene.render(0, editor: true)
        XCTAssertLessThan(expected[0][0], editor[0])
        await scene.renderer.commitPreview(preview, revision: 1, addresses: [point.column])
        for (index, reference) in [false, true].enumerated() {
            for time in [0, 1] {
                let accepted = try await scene.render(time, reference: reference)
                XCTAssertEqual(accepted, expected[index * 2 + time])
            }
        }
        await scene.renderer.finish()
    }

    func testClippedPreviewKeepsFourLightSamplesAfterSortingAndInOverlays() async throws {
        for overlay in [false, true] {
            let scene = try LightingStabilityScene()
            let address = ColumnAddress(x: 0, z: 0)
            let quads = (0..<(overlay ? 1 : 2)).map { index in
                TerrainQuad(
                    position: RenderPackPosition(0, 0, UInt32(index)),
                    surface: 1 | 4 << RenderTerrainFaceShift | (overlay ? 5 : 6) << RenderTerrainKindShift,
                    tint: .max, shape: RenderPackFaceClip(1, 15, 2, 14), light: index == 0 ? 0x7ff0_8000 : 0xf00f_4f20)
            }
            let packet = TerrainPacket(
                address: address, opaque: [], translucent: overlay ? [] : quads,
                minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [], overlays: overlay ? quads : [])
            try await scene.install(packet)
            let pixel = SIMD2(48, 72)
            var expected: [[UInt8]] = []
            for reference in [false, true] {
                for time in [0, 1] {
                    expected.append(try await scene.render(time, reference: reference, pixel: pixel))
                }
            }
            for reverse in [false, true] {
                var vertices: [PreviewVertex] = []
                for quad in reverse ? Array(quads.reversed()) : quads {
                    let face = try SurfaceMesh.unpack(quad, offset: .zero, models: [])
                    let flags = RenderPackPreviewFlags(UInt32(face.previewFlags), 1, 1)
                    for vertex in 0..<RenderPreviewVertexCount {
                        let corner = Int(RenderPreviewCorner(vertex))
                        let uv = face.uv[corner]
                        let sample = RenderPreviewVertexLight(quad.light, quad.surface, vertex, 1)
                        let reference = RenderPackPreviewReference(overlay ? RenderPreviewOverlay : 0, 0, sample)
                        vertices.append(
                            PreviewVertex(
                                position: SIMD4(face.points[corner], Float(flags)),
                                texture: SIMD4(uv.x, uv.y, Float(face.texture), Float(reference)), color: face.color(at: corner)))
                    }
                }
                let geometry = PreviewGeometry(
                    vertices: vertices, origin: .zero, changedCells: 0,
                    replacedBlocks: quads.map { BlockPosition(x: 0, y: 0, z: Int(RenderPositionZ($0.position))) })
                let prepared = try await scene.renderer.preparePreview(geometry)
                let preview = try XCTUnwrap(prepared)
                for (index, reference) in [false, true].enumerated() {
                    for time in [0, 1] {
                        let shown = try await scene.render(time, reference: reference, preview: preview, pixel: pixel)
                        XCTAssertEqual(shown, expected[index * 2 + time])
                    }
                }
                await scene.renderer.commitPreview(preview, revision: 1, addresses: [address])
                for (index, reference) in [false, true].enumerated() {
                    for time in [0, 1] {
                        let accepted = try await scene.render(time, reference: reference, pixel: pixel)
                        XCTAssertEqual(accepted, expected[index * 2 + time])
                    }
                }
            }
            await scene.renderer.finish()
        }
    }

    func testPreviewRejectsIncompleteFacesAndInconsistentMetadataBeforeUpload() async throws {
        let scene = try LightingStabilityScene()
        let vertex = PreviewVertex(
            position: SIMD4(0, 0, 0, Float(RenderPackPreviewFlags(RenderSurfaceOpaque, 1, 1))),
            texture: SIMD4(0, 0, 1, 0), color: SIMD4(repeating: 1))
        let face = [PreviewVertex](repeating: vertex, count: Int(RenderPreviewVertexCount))
        var mode = face
        var flags = face
        var billboard = face
        var nonfinite = face
        mode[3] = PreviewVertex(position: vertex.position, texture: SIMD4(0, 0, 1, Float(RenderPreviewRemoved)), color: vertex.color)
        flags[4] = PreviewVertex(position: .zero, texture: vertex.texture, color: vertex.color)
        billboard[0] = PreviewVertex(
            position: vertex.position, texture: SIMD4(0, 0, 1, Float(RenderPackPreviewReference(0, RenderBillboardLimit + 1, 0))), color: vertex.color)
        nonfinite[5] = PreviewVertex(position: vertex.position, texture: SIMD4(0, 0, 1, Float.infinity), color: vertex.color)
        for vertices in [Array(face.dropLast()), mode, flags, billboard, nonfinite] {
            do {
                _ = try await scene.renderer.preparePreview(PreviewGeometry(vertices: vertices, origin: .zero, changedCells: 0))
                XCTFail("Invalid preview face was accepted")
            } catch let error as WorldError {
                guard case .invalid = error else { throw error }
            }
        }
        await scene.renderer.finish()
    }

    func testLavaKeepsItsOwnBrightnessAtNightWithAndWithoutSavedLight() async throws {
        let scene = try LightingStabilityScene()
        for saved in [false, true] {
            try await scene.install(lava: true, saved: saved)
            for reference in [false, true] {
                for phase in [0, 1] {
                    let day = try await scene.render(0, reference: reference, phase: phase)
                    let night = try await scene.render(1, reference: reference, phase: phase)
                    XCTAssertEqual(day, night)
                    XCTAssertGreaterThan(Int(night[0]), 200)
                }
            }
        }
        try await scene.install(lava: false, saved: true)
        let day = try await scene.render(0)
        let night = try await scene.render(1)
        XCTAssertGreaterThan(Int(day[0]), Int(night[0]) + 40)
        await scene.renderer.finish()
    }

    func testIncompleteLightWarningDoesNotChangeHealthyFaces() async throws {
        let scene = try LightingStabilityScene()
        try await scene.install(lava: false, saved: true, blockLight: true)
        let ready = try await scene.render(1)
        try await scene.install(lava: false, saved: true, blockLight: true, incomplete: true)
        let incomplete = try await scene.render(1)
        XCTAssertEqual(ready, incomplete)
        await scene.renderer.finish()
    }

    func testPendingAndAcceptedEditsDoNotReplaceSavedChunkLightWithEditorLight() async throws {
        let scene = try LightingStabilityScene()
        try await scene.install(lava: false, saved: true)
        let address = ColumnAddress(x: 0, z: 0)
        let geometry = PreviewGeometry(
            vertices: [], origin: .zero, changedCells: 1,
            replacedBlocks: [.init(x: 15, y: 15, z: 15)])
        let prepared = try await scene.renderer.preparePreview(geometry)
        let preview = try XCTUnwrap(prepared)
        for reference in [false, true] {
            let original = try await scene.render(1, reference: reference)
            let pending = try await scene.render(1, reference: reference, preview: preview)
            XCTAssertEqual(pending, original)
        }
        await scene.renderer.commitPreview(preview, revision: 1, addresses: [address])
        for reference in [false, true] {
            let accepted = try await scene.render(1, reference: reference)
            let editor = try await scene.render(1, reference: reference, editor: true)
            XCTAssertNotEqual(accepted, editor)
        }
        await scene.renderer.finish()
    }

    func testUnavailableOverworldLightMatchesTheSkyAcrossAChunkSeamAndKeepsLocalShadow() async throws {
        let scene = try LightingStabilityScene(focus: SIMD3(-256, 1, 0.5), brightness: 0.23)
        let front = UInt32(1) | 4 << RenderTerrainFaceShift
        let covered = front | 0xaa << RenderAmbientShift
        let missing = TerrainPacket(
            address: ColumnAddress(x: -17, z: 0),
            opaque: [
                TerrainQuad(position: RenderPackPosition(15, 1, 0), surface: front, tint: .max, shape: 0),
                TerrainQuad(position: RenderPackPosition(15, 0, 0), surface: covered, tint: .max, shape: 0),
            ], translucent: [], minimumY: 0, maximumY: 2, sourceFingerprint: 0, approximateStates: [])
        let saved = TerrainPacket(
            address: ColumnAddress(x: -16, z: 0),
            opaque: [
                TerrainQuad(position: RenderPackPosition(0, 1, 0), surface: front, tint: .max, shape: 0, light: 0xf0f0_f0f0),
                TerrainQuad(position: RenderPackPosition(0, 0, 0), surface: front, tint: .max, shape: 0, light: 0),
            ], translucent: [], minimumY: 0, maximumY: 2, sourceFingerprint: 0, approximateStates: [])
        try await scene.install([missing, saved])
        let pixels = [SIMD2(96, 32), SIMD2(32, 32), SIMD2(96, 96), SIMD2(32, 96)]
        let stone = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let geometry = try PlacementPreview.build(stone, includeAir: true, creatures: false, materials: scene.materials, origin: .init(x: -257, y: 1, z: 0))
        let prepared = try await scene.renderer.preparePreview(geometry.geometry)
        let preview = try XCTUnwrap(prepared)
        for reference in [false, true] {
            let day = try await scene.renderSamples(0, reference: reference, pixels: pixels)
            let night = try await scene.renderSamples(1, reference: reference, pixels: pixels)
            XCTAssertGreaterThan(Int(day[0][0]), Int(night[0][0]) + 40)
            XCTAssertEqual(day[3], night[3])
            for (time, colors) in [day, night].enumerated() {
                XCTAssertEqual(colors[0], colors[1])
                XCTAssertGreaterThan(Int(colors[0][0]), Int(colors[2][0]) + 5)
                XCTAssertGreaterThan(Int(colors[2][0]), Int(colors[3][0]) + 5)
                let pending = try await scene.render(time, reference: reference, preview: preview, pixel: pixels[0])
                XCTAssertEqual(pending, colors[0])
            }

            let flat = try await scene.renderSamples(1, reference: reference, ambientOcclusion: false, pixels: pixels)
            XCTAssertEqual(flat[2], night[0])
            XCTAssertEqual(flat[3], night[3])
            let editor = try await scene.render(0, reference: reference, editor: true, pixel: pixels[0])
            XCTAssertGreaterThan(Int(editor[0]), Int(night[0][0]) + 40)
            for dimension in ["minecraft:the_nether", "minecraft:the_end"] {
                let working = try await scene.render(1, reference: reference, dimension: dimension, pixel: pixels[0])
                XCTAssertEqual(working, editor)
            }
            let explicitTime = try await scene.render(1, reference: reference, savedLighting: false, pixel: pixels[0])
            let unchangedTime = try await scene.render(
                1, reference: reference, dimension: "example:unknown_dimension", savedLighting: false, pixel: pixels[0])
            XCTAssertEqual(explicitTime, unchangedTime)
        }
        await scene.renderer.finish()
    }

    func testUnknownDimensionFallsBackToEditorWhileExplicitTimePreviewStillDims() async throws {
        let scene = try LightingStabilityScene()
        let dimension = "example:unknown_dimension"
        for saved in [false, true] {
            try await scene.install(lava: false, saved: saved)
            for reference in [false, true] {
                let editor = try await scene.render(0, reference: reference, editor: true, dimension: dimension)
                for time in [0, 1] {
                    let fallback = try await scene.render(time, reference: reference, dimension: dimension)
                    XCTAssertEqual(fallback, editor)
                }
            }
        }
        let day = try await scene.render(0, dimension: dimension, savedLighting: false)
        let night = try await scene.render(1, dimension: dimension, savedLighting: false)
        XCTAssertLessThan(night[0], day[0])
        await scene.renderer.finish()
    }
}

@MainActor private final class PlacementLightingFixture {
    let point = BlockPosition(x: 8, y: 8, z: 8)
    let scene: LightingStabilityScene
    let editing: EditingSession
    let value: BlockClipboard
    let probe = PlacementBodyProbe()

    init(
        readGate: PlacementBodyReadGate? = nil, uploadGate: PlacementBodyReadGate? = nil, heldUpload: Int = 0, changed: XCTestExpectation? = nil,
        source: BlockPosition? = nil
    ) throws {
        let scene = try LightingStabilityScene(focus: point.vector + SIMD3(repeating: 0.5))
        self.scene = scene
        value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let stone = value.palette[0]
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/placement-light-" + UUID().uuidString)) { address in
            if address.x >= 4, let readGate { await readGate.wait() }
            var sections: [Int: SectionPage] = [:]
            if let source, source.column == address {
                var indices = [UInt16](repeating: 0, count: 4096)
                indices[source.index] = 1
                sections[source.section] = SectionPage(y: source.section, palette: [.air, stone], indices: indices)
            }
            return DocumentSource(
                column: ChunkColumn(
                    address: address, dataVersion: 3955, sections: sections, sourceBytes: 1, fingerprint: 0,
                    light: Self.light(address.x >= 4 ? 0x09 : 0)), digest: Data([1]))
        }
        let renderer = scene.renderer
        let probe = probe
        editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil, probe.prepare() == heldUpload, let uploadGate { await uploadGate.wait() }
                return try await renderer.prepareEditorPreview(geometry)
            },
            acceptPreview: { render, change, _ in
                if let ready = renderer.resolvePreview(render) { probe.accept(ready, change: change) }
            }
        ) { change in
            probe.change(change)
            changed?.fulfill()
        }
        editing.exportMaterials = scene.materials
        editing.setApplyImmediately(false)
    }

    nonisolated static func light(_ level: UInt8) -> [Int: SavedLightSection] {
        Dictionary(
            uniqueKeysWithValues: (-1...1).map {
                ($0, SavedLightSection(sky: Data(repeating: (level >> 4) * 17, count: 2048), block: Data(repeating: (level & 15) * 17, count: 2048)))
            })
    }

    func reference(_ level: UInt8) async throws -> [[UInt8]] {
        let columns = MeshColumnsFixture.columns([point: value.palette[0]], around: point) { _ in level }
        let column = try XCTUnwrap(columns[point.column])
        try await scene.install(TerrainMesher.build(column, neighbors: columns, materials: scene.materials, merge: false))
        var pixels: [[UInt8]] = []
        for reference in [false, true] { for time in 0..<2 { pixels.append(try await scene.render(time, reference: reference)) } }
        return pixels
    }

    func assertPixels(_ render: RenderPreview, equalTo pixels: [[UInt8]], file: StaticString = #filePath, line: UInt = #line) async throws {
        let placed = RenderPlacementBody(render, size: value.size).placed(at: point)
        for (index, reference) in [false, true].enumerated() {
            for time in 0..<2 {
                let actual = try await scene.render(time, reference: reference, preview: placed)
                XCTAssertEqual(actual, pixels[index * 2 + time], file: file, line: line)
            }
        }
    }
}

@MainActor private final class LightingStabilityScene {
    let renderer: MetalRenderer
    let materials: MaterialLibrary
    private let texture: any MTLTexture
    private let frames: [DrawableFrame]

    init(focus: SIMD3<Double> = SIMD3(repeating: 0.5), brightness: Float? = nil) throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let library = MaterialLibrary(
            textures: [
                TexturePixels(name: "lava_still", rgba: Array(repeating: [UInt8(245), 130, 35, 255], count: 256).flatMap { $0 }),
                TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(220), 220, 220, 255], count: 256).flatMap { $0 }),
                TexturePixels(name: "lava_still_frame1", rgba: Array(repeating: [UInt8(245), 130, 35, 255], count: 256).flatMap { $0 }),
            ], layers: ["lava_still": 0, "stone": 1], animations: [TextureAnimation(base: 0, frames: [0, 2], durations: [1, 1], interpolate: true)])
        materials = library
        renderer = try MetalRenderer(device: device, materials: library, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        texture = target
        frames = [6000, 18000].flatMap { time in
            [false, true].flatMap { reference in
                [0, 1].map { phase in
                    let camera = CameraSnapshot(position: focus + SIMD3(0, 0, -3.5), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil, orthographicSpan: 2)
                    var frame = DrawableFrame(texture: target, camera: camera)
                    frame.dimensionID = "minecraft:overworld"
                    frame.view.dayTime = time
                    frame.view.savedLighting = true
                    frame.view.brightness = brightness
                    frame.referenceTerrain = reference
                    frame.view.animatedTextures = true
                    frame.view.clouds = false
                    frame.view.distanceFog = false
                    frame.time = phase == 0 ? 0 : 0.075
                    return frame
                }
            }
        }
    }

    func install(lava: Bool, saved: Bool, blockLight: Bool = false, incomplete: Bool = false) async throws {
        let address = ColumnAddress(x: 0, z: 0)
        let light: UInt32? = saved ? blockLight ? 0x0f0f_0f0f : 0xf0f0_f0f0 : nil
        var packet = TerrainPacket(
            address: address,
            opaque: [
                TerrainQuad(position: 2048 << 8, surface: (lava ? 0 : 1) | 4 << 16, tint: .max, shape: 0, light: light),
                TerrainQuad(position: 1 | 2048 << 8, surface: 1 | 4 << 16, tint: .max, shape: 0),
            ], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [])
        if incomplete { packet.issues.insert(TerrainPacket.missingSavedLightIssue) }
        try await install(packet)
    }

    func install(_ packet: TerrainPacket) async throws { try await install([packet]) }

    func install(_ packets: [TerrainPacket]) async throws {
        _ = await renderer.retain(Set(packets.map(\.address)), revision: 1)
        _ = try await renderer.install(packets, documentRevision: 0)
    }

    func render(
        _ time: Int, reference: Bool = false, phase: Int = 0, editor: Bool = false, dimension: String? = nil, savedLighting: Bool? = nil,
        preview: RenderPreview? = nil, pixel: SIMD2<Int> = SIMD2(64, 64)
    ) async throws -> [UInt8] {
        try await renderSamples(
            time, reference: reference, phase: phase, editor: editor, dimension: dimension, savedLighting: savedLighting,
            preview: preview, pixels: [pixel])[0]
    }

    func renderSamples(
        _ time: Int, reference: Bool = false, phase: Int = 0, editor: Bool = false, dimension: String? = nil, savedLighting: Bool? = nil,
        preview: RenderPreview? = nil, ambientOcclusion: Bool = true, pixels: [SIMD2<Int>]
    ) async throws -> [[UInt8]] {
        var requested = frames[time * 4 + (reference ? 2 : 0) + phase]
        requested.preview = preview
        requested.view.ambientOcclusion = ambientOcclusion
        if let dimension { requested.dimensionID = dimension }
        if let savedLighting { requested.view.savedLighting = savedLighting }
        if editor {
            requested.view.dayTime = nil
            requested.view.savedLighting = false
        }
        let frame = requested
        let error: String? = await withCheckedContinuation { done in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        return pixels.map { pixel in
            var color = [UInt8](repeating: 0, count: 4)
            texture.getBytes(&color, bytesPerRow: 4, from: MTLRegionMake2D(pixel.x, pixel.y, 1, 1), mipmapLevel: 0)
            return [color[2], color[1], color[0], color[3]]
        }
    }
}
