import Assets
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class BrushPreviewContinuityTests: XCTestCase {
    func testHeldPaintAndEraseKeepTheirOutlineAcrossExactUploads() async throws {
        for tool in [PointerTool.paint, .erase] {
            let fixture = try await BrushFrameFixture(tool: tool, immediate: false)
            let editing = fixture.editing
            editing.beginStroke(fixture.ray(4))
            await editing.waitForStroke()
            await editing.previewWork.wait()
            let initial = try XCTUnwrap(editing.strokeOutline)
            XCTAssertNotNil(editing.presentedPreview?.render)
            let began = expectation(description: "Next exact stroke upload is held")
            let gate = BrushFrameGate(began)
            defer { Task { await gate.release() } }
            fixture.probe.uploadGate = gate
            editing.sampleStroke(fixture.ray(8))
            await editing.waitForStroke()
            await fulfillment(of: [began], timeout: 3)
            let extended = try XCTUnwrap(editing.strokeOutline)
            XCTAssertTrue(initial.footprint.isStrictSubset(of: extended.footprint))
            XCTAssertEqual(extended.erase, tool == .erase)
            await gate.release()
            await editing.previewWork.wait()
            XCTAssertEqual(editing.strokeOutline?.id, extended.id)
            let body = try XCTUnwrap(editing.presentedPreview?.render)
            let withOutline = await fixture.pixels(preview: body, outline: extended)
            let bodyOnly = await fixture.pixels(preview: body)
            XCTAssertGreaterThan(fixture.gpu.difference(withOutline, bodyOnly), 0)
            editing.releaseStroke()
            await editing.waitForStroke()
            XCTAssertNil(editing.strokeOutline)
            XCTAssertEqual(editing.presentedPreview?.render?.identity, body.identity)
            await fixture.finish()
        }
    }

    func testImmediateStrokeOfSeveralSlabsKeepsStoneUntilTheExpandedIsolationIsReady() async throws {
        let (gpu, editing, probe) = try await isolatedRoom(layers: 1)
        let document = editing.document
        let initial = try XCTUnwrap(editing.isolationPresentation)
        let eye = gpu.focus + SIMD3(7, 7, 12)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(gpu.focus - eye)), aspect: 4 / 3, inputAt: nil)
        func pixels() async throws -> [UInt8] {
            let shown = try XCTUnwrap(editing.isolationPresentation)
            var frame = DrawableFrame(texture: gpu.target, camera: camera, preview: gpu.renderer.resolvePreview(editing.presentedPreview?.render))
            frame.previewAcceptedRevision = editing.presentedPreview?.acceptedRevision
            frame.isolation = editing.isolation
            frame.isolatedTerrain = try XCTUnwrap(gpu.renderer.resolveIsolation(shown.terrain))
            frame.isolatedTerrainRevision = shown.revision
            frame.time = 0
            frame.view.savedLighting = false
            frame.view.animatedTextures = false
            frame.view.weatherMode = .clear
            frame.view.clouds = false
            try await SceneCapture.draw(frame, using: gpu.renderer)
            return SceneCapture.pixels(gpu.target)
        }
        let stone = try await pixels()
        func ray(_ x: Double) -> BlockRay { BlockRay(origin: SIMD3(x, 5, 4.5), direction: SIMD3(0, -1, 0)) }
        editing.choosePointerTool(.paint)
        editing.setApplyImmediately(true)
        editing.chooseMaterial("minecraft:oak_slab[type=bottom,waterlogged=false]")
        let began = expectation(description: "Expanded isolation upload is held")
        let gate = BrushFrameGate(began)
        defer { Task { await gate.release() } }
        probe.isolationGate = gate
        editing.beginStroke(ray(4.5))
        editing.sampleStroke(ray(6.5))
        editing.releaseStroke(ray(8.5))
        await editing.waitForAction()
        await fulfillment(of: [began], timeout: 3)
        XCTAssertEqual(editing.documentBounds?.upper.y, 1)
        XCTAssertTrue(editing.isolationPresentation?.terrain === initial.terrain)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertEqual(probe.acceptedCommands.count, 1)
        let pending = try await pixels()
        XCTAssertGreaterThan(gpu.difference(stone, pending), 10)
        await gate.release()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationPresentation?.revision, editing.documentRevision)
        let installed = try await pixels()
        XCTAssertEqual(gpu.difference(pending, installed), 0)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        let row = try await document.readSelection(BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 8, y: 1, z: 4)))
        for x in 0..<5 { XCTAssertEqual(row.state(.init(x: x, y: 0, z: 0))?.name, "minecraft:oak_slab") }

        let nextUpload = expectation(description: "Second isolation upload is held")
        let nextGate = BrushFrameGate(nextUpload)
        defer { Task { await nextGate.release() } }
        probe.isolationGate = nextGate
        editing.beginStroke(ray(10.5))
        editing.releaseStroke(ray(11.5))
        await editing.waitForAction()
        await fulfillment(of: [nextUpload], timeout: 3)
        let beforeQueuedStroke = try await pixels()
        editing.beginStroke(ray(13.5))
        editing.releaseStroke(ray(14.5))
        XCTAssertEqual(editing.pendingBrushGestures, 1)
        let stillWaiting = try await pixels()
        XCTAssertEqual(gpu.difference(beforeQueuedStroke, stillWaiting), 0)
        let during = await document.history()
        XCTAssertEqual(during.entries.count, 2)
        await nextGate.release()
        await editing.waitForBrushGestures()
        await editing.isolationWork.wait()
        let finished = await document.history()
        XCTAssertEqual(finished.entries.count, 3)
        XCTAssertEqual(editing.isolationPresentation?.revision, editing.documentRevision)
        for x in [10, 11, 13, 14] {
            let point = BlockPosition(x: x, y: 1, z: 4)
            let block = try await document.readSelection(BlockSelection(point, point))
            XCTAssertEqual(block.state(.zero)?.name, "minecraft:oak_slab")
        }
        await editing.finish()
        await gpu.renderer.finish()
    }

    func testImmediateTerrainKeepsTheReleasedFootprintUntilIsolationIsInstalled() async throws {
        let (gpu, editing, probe) = try await isolatedRoom(layers: 2)
        let initial = try XCTUnwrap(editing.isolationPresentation)
        editing.choosePointerTool(.terrain)
        editing.brushModel.terrainOperation = .lower
        editing.brushModel.terrainAmount = 1
        editing.brushModel.brushRadius = 0
        editing.brushModel.moveWithTerrain = false
        editing.setApplyImmediately(true)
        var ray = BlockRay(origin: SIMD3(4.5, 5, 4.5), direction: SIMD3(0, -1, 0))
        ray.terrain = true
        editing.beginStroke(ray)
        await editing.waitForStroke()
        let outline = try XCTUnwrap(editing.strokeOutline)
        let began = expectation(description: "Terrain isolation upload is held")
        let gate = BrushFrameGate(began)
        defer { Task { await gate.release() } }
        probe.isolationGate = gate
        editing.releaseStroke()
        editing.brushModel.applyImmediately = false
        await editing.waitForAction()
        await fulfillment(of: [began], timeout: 3)
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.strokeOutline)
        XCTAssertEqual(editing.isolatedStrokeFeedback?.outline?.id, outline.id)
        XCTAssertTrue(editing.isolationPresentation?.terrain === initial.terrain)
        probe.failNextIsolationUpload = true
        await gate.release()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolatedStrokeFeedback?.outline?.id, outline.id)
        XCTAssertTrue(editing.isolationPresentation?.terrain === initial.terrain)
        XCTAssertTrue(editing.statusModel.message.contains("Controlled isolation upload failure"))
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertNil(editing.isolatedStrokeFeedback)
        XCTAssertEqual(editing.isolationPresentation?.revision, editing.documentRevision)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        let point = BlockPosition(x: 4, y: 1, z: 4)
        let block = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(block.state(.zero)?.name, "minecraft:air")
        await editing.finish()
        await gpu.renderer.finish()
    }

    func testReadyStructureStampMovesItsBodyAndBoundsTogetherAndWaitsForExactAcceptance() async throws {
        let fixture = try await BrushFrameFixture(tool: .paint, immediate: true)
        let editing = fixture.editing
        editing.retainClipboard(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("minecraft:stone")], indices: [0], objects: []))
        editing.paste(stamping: true)
        editing.trackPlacement(fixture.ray(4))
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        let first = try XCTUnwrap(editing.presentedPreview)
        XCTAssertEqual(editing.presentedStampBounds, first.proposal.extent)

        let moved = expectation(description: "New stamp target upload is held")
        let moveGate = BrushFrameGate(moved)
        defer { Task { await moveGate.release() } }
        fixture.probe.uploadGate = moveGate
        editing.trackPlacement(fixture.ray(8))
        await editing.placement.waitForTracking()
        await fulfillment(of: [moved], timeout: 3)
        XCTAssertEqual(editing.placement.hint?.extent.lower.x, 8)
        XCTAssertEqual(editing.presentedStampBounds, first.proposal.extent)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, first.render?.identity)
        await moveGate.release()
        await editing.previewWork.wait()
        let second = try XCTUnwrap(editing.presentedPreview)
        XCTAssertEqual(editing.presentedStampBounds?.lower.x, 8)
        let before = await fixture.pixels(preview: second.render)

        let released = expectation(description: "Released stamp upload is held")
        let releaseGate = BrushFrameGate(released)
        defer { Task { await releaseGate.release() } }
        fixture.probe.uploadGate = releaseGate
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8)))
        editing.releaseStructureStroke(fixture.ray(8))
        await editing.placement.waitForStamping()
        await fulfillment(of: [released], timeout: 3)
        XCTAssertTrue(editing.waitsToApplyBrushPreview)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, second.render?.identity)
        let waiting = await fixture.pixels(preview: editing.presentedPreview?.render)
        XCTAssertEqual(fixture.gpu.difference(waiting, before), 0)
        let beforeAcceptance = await editing.document.history()
        XCTAssertTrue(beforeAcceptance.entries.isEmpty)
        await releaseGate.release()
        await editing.waitForAction()
        XCTAssertNil(editing.presentedStampBounds)
        XCTAssertEqual(fixture.probe.acceptedCommands.count, 1)
        let accepted = await fixture.pixels()
        XCTAssertEqual(fixture.gpu.difference(accepted, before), 0)
        let afterAcceptance = await editing.document.history()
        XCTAssertEqual(afterAcceptance.entries.count, 1)
        await fixture.finish()
    }

    private func isolatedRoom(layers: Int) async throws -> (HandoffRenderFixture, EditingSession, BrushFrameProbe) {
        let materials = try TestResources.java1211Materials()
        let gpu = try await HandoffRenderFixture(
            focus: SIMD3(6, 1, 4), materials: materials, showsAcceptedChangeBounds: false, usesIsolatedTerrain: true)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(16, layers, 8), palette: [try BlockCatalog.resolve("minecraft:stone")],
            indices: Array(repeating: 0, count: 128 * layers), objects: [])
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/isolated-brush-room.nbt"))
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: source.file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let probe = BrushFrameProbe(renderer: gpu.renderer)
        let editing = EditingSession(
            document: document, structure: source, showPreview: { try await probe.show($0) },
            showIsolation: { try await probe.isolate($0) },
            acceptPreview: { await probe.accept($0, change: $1, erasing: $2) },
            acceptBounds: { await probe.acceptBounds($0, change: $1, erasing: $2) }
        ) { await probe.changed($0) }
        probe.editing = editing
        editing.exportMaterials = materials
        editing.isolationTracksSelection = false
        await editing.refreshStatus()
        editing.isolation = source.bounds
        await editing.isolationWork.wait()
        return (gpu, editing, probe)
    }

    func testReadyHoverSurvivesFirstAndRepeatedStrokesThroughBothApplyModes() async throws {
        for tool in [PointerTool.paint, .erase] {
            for immediate in [false, true] {
                let fixture = try await BrushFrameFixture(tool: tool, immediate: immediate)
                let editing = fixture.editing
                for cycle in 0..<2 {
                    let ray = fixture.ray(tool == .paint || cycle == 0 ? 4 : 8)
                    let target = try await fixture.requestHover(ray)
                    await editing.brushHoverWork.wait()
                    await editing.previewWork.wait()
                    let hover = try XCTUnwrap(editing.presentedPreview)
                    let hoverBody = try XCTUnwrap(hover.render)
                    XCTAssertEqual(editing.brushCursorTarget, target)
                    let shown = await fixture.pixels(preview: hoverBody)
                    let upload = expectation(description: "Stroke upload held")
                    let uploadGate = BrushFrameGate(upload)
                    fixture.probe.uploadGate = uploadGate
                    let changed = expectation(description: "Accepted change delivery held")
                    let changeGate = BrushFrameGate(changed)
                    fixture.probe.changeGate = changeGate
                    let clears = fixture.probe.clears
                    editing.beginStroke(ray)
                    XCTAssertTrue(editing.brushModel.strokeActive)
                    XCTAssertNil(editing.placement.hint)
                    XCTAssertEqual(editing.presentedPreview?.render?.identity, hoverBody.identity)
                    let began = await fixture.pixels(preview: editing.presentedPreview?.render)
                    XCTAssertEqual(fixture.gpu.difference(began, shown), 0)
                    editing.releaseStroke(ray)
                    await editing.waitForStroke()
                    await fulfillment(of: [upload], timeout: 3)
                    XCTAssertTrue(editing.brushModel.strokeActive)
                    XCTAssertEqual(editing.canApplyPreview, !immediate)
                    XCTAssertNil(editing.brushCursorTarget)
                    XCTAssertEqual(editing.presentedPreview?.render?.identity, hoverBody.identity)
                    XCTAssertEqual(fixture.probe.clears, clears)
                    let before = await editing.document.history()
                    XCTAssertEqual(before.cursor, cycle)
                    let waiting = await fixture.pixels(preview: editing.presentedPreview?.render)
                    XCTAssertEqual(fixture.gpu.difference(waiting, shown), 0)
                    await uploadGate.release()
                    await editing.previewWork.wait()
                    if !immediate {
                        XCTAssertFalse(editing.brushModel.strokeActive)
                        XCTAssertTrue(editing.canApplyPreview)
                        XCTAssertEqual(fixture.probe.uploads, (cycle + 1) * 2)
                        XCTAssertNotEqual(editing.presentedPreview?.edit?.identifier, hover.edit?.identifier)
                        let prepared = await fixture.pixels(preview: editing.presentedPreview?.render)
                        XCTAssertEqual(fixture.gpu.difference(prepared, shown), 0)
                        editing.apply()
                    }
                    await fulfillment(of: [changed], timeout: 3)
                    XCTAssertTrue(editing.busy)
                    XCTAssertNil(editing.brushCursorTarget)
                    XCTAssertEqual(fixture.probe.acceptedCommands.last ?? nil, editing.presentedPreview?.edit?.identifier)
                    let accepted = await fixture.pixels()
                    let context = "\(tool.rawValue) immediate=\(immediate) cycle=\(cycle)"
                    if tool == .paint {
                        XCTAssertEqual(fixture.gpu.difference(accepted, shown), 0, context)
                    } else {
                        let expected = try await fixture.referencePixels()
                        let differences = stride(from: 0, to: accepted.count, by: 4).filter { offset in
                            (0..<3).contains { abs(Int(accepted[offset + $0]) - Int(expected[offset + $0])) > 8 }
                        }
                        let values = differences.prefix(4).map { offset in
                            "(\(offset / 4 % fixture.gpu.target.width),\(offset / 4 / fixture.gpu.target.width)): \(Array(accepted[offset..<offset+3])) / \(Array(expected[offset..<offset+3]))"
                        }
                        let changed = differences.filter { !fixture.isDistantRasterEdge($0, from: target) }
                        XCTAssertEqual(changed.count, 0, context + " " + values.joined(separator: "; "))
                        print("BRUSH_ERASE_REFERENCE \(context) changed=\(changed.count) distant_subpixel_edges=\(differences.count - changed.count)")
                        XCTAssertGreaterThan(fixture.gpu.difference(accepted, shown), 0, context)
                    }
                    await changeGate.release()
                    await editing.waitForAction()
                    XCTAssertNil(editing.preview)
                    XCTAssertNil(editing.brushCursorTarget)
                    XCTAssertEqual(fixture.probe.acceptedCommands.count, cycle + 1)
                    let pending = await fixture.pixels()
                    XCTAssertEqual(fixture.gpu.difference(pending, accepted), 0, context)
                    let history = await editing.document.history()
                    XCTAssertEqual(history.cursor, cycle + 1)
                    let value = try await editing.document.readSelection(BlockSelection(target, target))
                    XCTAssertEqual(value.state(.zero)?.name, tool == .paint ? "minecraft:stone" : "minecraft:air")
                    try await fixture.installCurrentTerrain()
                    let installed = await fixture.pixels()
                    let expected = try await fixture.referencePixels()
                    XCTAssertEqual(fixture.gpu.difference(installed, expected), 0)
                    if tool == .paint { XCTAssertEqual(fixture.gpu.difference(installed, shown), 0) }
                    let bounds = await fixture.gpu.renderer.pendingPreviewBounds
                    XCTAssertTrue(bounds.isEmpty)
                }
                editing.undo()
                await editing.waitForAction()
                let undone = await editing.document.history()
                XCTAssertEqual(undone.cursor, 1)
                editing.redo()
                await editing.waitForAction()
                let redone = await editing.document.history()
                XCTAssertEqual(redone.cursor, 2)
                await fixture.finish()
            }
        }
    }

    func testDifferentFirstHitAndCancelNeverPublishOrAcceptThePreviousHover() async throws {
        let fixture = try await BrushFrameFixture(tool: .paint, immediate: false)
        let editing = fixture.editing
        _ = try await fixture.requestHover(fixture.ray(4))
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        let hover = try XCTUnwrap(editing.presentedPreview?.render)
        let began = expectation(description: "Different target upload held")
        let gate = BrushFrameGate(began)
        fixture.probe.uploadGate = gate
        editing.beginStroke(fixture.ray(8))
        editing.releaseStroke()
        await editing.waitForStroke()
        await fulfillment(of: [began], timeout: 3)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertTrue(editing.canApplyPreview)
        XCTAssertTrue(editing.strokeOutline?.footprint.contains(SIMD2(8, 4)) == true)
        let work = editing.previewWork.task
        editing.cancelActiveStroke()
        await gate.release()
        await work?.value
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertTrue(fixture.probe.acceptedCommands.isEmpty)
        XCTAssertNotEqual(editing.presentedPreview?.render?.identity, hover.identity)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.finish()
    }

    func testPausingAnUnfinishedReadyStrokeRejectsItsHeldUpload() async throws {
        let fixture = try await BrushFrameFixture(tool: .paint, immediate: true)
        let editing = fixture.editing
        _ = try await fixture.requestHover(fixture.ray(4))
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        let began = expectation(description: "Paused stroke upload held")
        let gate = BrushFrameGate(began)
        fixture.probe.uploadGate = gate
        editing.beginStroke(fixture.ray(4))
        editing.releaseStroke()
        await editing.waitForStroke()
        await fulfillment(of: [began], timeout: 3)
        let work = editing.previewWork.task
        editing.pauseBackgroundWork()
        await gate.release()
        await work?.value
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertTrue(fixture.probe.acceptedCommands.isEmpty)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.finish()
    }

    func testLosingFocusDiscardsUnreleasedPaintAndEraseButKeepsACompletedPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        editing.chooseMaterial("minecraft:dirt")
        editing.brushModel.placeBlocks = false
        let ray = fixture.ray(12.5)
        let point = BlockPosition(x: 12, y: 0, z: 2)
        let area = BlockSelection(point, point)
        for tool in [PointerTool.paint, .erase] {
            session.choosePointerTool(tool)
            editing.beginStroke(ray)
            await editing.waitForStroke()
            await editing.previewWork.wait()
            XCTAssertTrue(editing.brushModel.strokeActive)
            XCTAssertNotNil(editing.presentedPreview?.render)
            XCTAssertFalse(editing.canApplyPreview)

            session.releaseInput()
            editing.releaseStroke(ray)
            await editing.waitForStroke()
            await editing.previewWork.wait()
            XCTAssertFalse(editing.brushModel.strokeActive)
            XCTAssertNil(editing.preview)
            XCTAssertNil(editing.presentedPreview)
            XCTAssertFalse(editing.canApplyPreview)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            let value = try await editing.document.readSelection(area)
            XCTAssertEqual(value.state(.zero)?.name, "minecraft:stone")

            editing.beginStroke(ray)
            editing.releaseStroke(ray)
            await editing.waitForStroke()
            await editing.previewWork.wait()
            let completed = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
            session.releaseInput()
            await editing.previewWork.wait()
            XCTAssertTrue(editing.canApplyPreview)
            XCTAssertEqual(editing.presentedPreview?.edit?.identifier, completed)
            editing.cancel()
        }
        await session.shutdown()
    }

    func testMissDropsTheHeldHoverWithoutCreatingAStrokeOrHistoryEntry() async throws {
        let fixture = try await BrushFrameFixture(tool: .paint, immediate: true)
        let editing = fixture.editing
        _ = try await fixture.requestHover(fixture.ray(4))
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.presentedPreview?.render)
        var ray = BlockRay(origin: SIMD3(4.5, 5, 4.5), direction: SIMD3(0, 1, 0))
        ray.maximumDistance = 8
        editing.beginStroke(ray)
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.previewWork.wait()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertTrue(fixture.probe.acceptedCommands.isEmpty)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.finish()
    }

    func testReleasedImmediateStrokeKeepsItsModeAndQueuesTheNextGestureWhileUploadIsHeld() async throws {
        let fixture = try await BrushFrameFixture(tool: .paint, immediate: true)
        let editing = fixture.editing
        _ = try await fixture.requestHover(fixture.ray(4))
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        let began = expectation(description: "First stroke upload held")
        let gate = BrushFrameGate(began)
        fixture.probe.uploadGate = gate
        editing.beginStroke(fixture.ray(4))
        editing.releaseStroke()
        await editing.waitForStroke()
        await fulfillment(of: [began], timeout: 3)
        editing.brushModel.applyImmediately = false
        editing.beginStroke(fixture.ray(8))
        editing.releaseStroke()
        XCTAssertEqual(editing.pendingBrushGestures, 1)
        await gate.release()
        await editing.waitForBrushGestures()
        await editing.previewWork.wait()
        let history = await editing.document.history()
        XCTAssertEqual(history.cursor, 1)
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.canApplyPreview)
        XCTAssertEqual(editing.preview?.extent.lower.x, 8)
        editing.apply()
        await editing.waitForAction()
        let accepted = await editing.document.history()
        XCTAssertEqual(accepted.cursor, 2)
        await fixture.finish()
    }

    func testFailedReplacementOfAShownImmediateBodyKeepsTheEditUnacceptedUntilRetry() async throws {
        let fixture = try await BrushFrameFixture(tool: .paint, immediate: true)
        let editing = fixture.editing
        _ = try await fixture.requestHover(fixture.ray(4))
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        fixture.probe.failNextUpload = true
        editing.beginStroke(fixture.ray(4))
        editing.releaseStroke()
        await editing.waitForAction()
        XCTAssertNotNil(editing.previewFailure)
        XCTAssertNotNil(editing.preview)
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertTrue(fixture.probe.acceptedCommands.isEmpty)
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        editing.updatePreviewGeometry()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview)
        editing.apply()
        await editing.waitForAction()
        let after = await editing.document.history()
        XCTAssertEqual(after.cursor, 1)
        await fixture.finish()
    }

    func testVersionedBrushCursorLookupCostWithSharedIsolationMask() async throws {
        let fixture = try await BrushFrameFixture(tool: .paint, immediate: false)
        let editing = fixture.editing
        editing.brushModel.placeBlocks = false
        let additions = Set((0..<10000).map { BlockPosition(x: $0 % 100, y: 0, z: $0 / 100) })
        editing.isolationMask = IsolationMask(source: .init(.zero, .init(x: 15, y: 2, z: 15)), additions: additions)
        let target = try await fixture.requestHover(fixture.ray(4))
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        var samples: [Double] = []
        var accepted = 0
        for sample in 0..<320 {
            let start = ProcessInfo.processInfo.systemUptime
            for _ in 0..<100 { if editing.brushCursorTarget == target { accepted += 1 } }
            if sample >= 20 { samples.append((ProcessInfo.processInfo.systemUptime - start) * 10) }
        }
        XCTAssertEqual(accepted, 32000)
        let sorted = samples.sorted()
        let median = sorted[sorted.count / 2]
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        print("BRUSH_CURSOR_COST mask_additions=10000 ms_per_lookup_median=\(median) p95=\(p95) samples=\(samples.count)")
        let report: [String: Any] = [
            "mask_additions": 10000, "samples": samples.count, "ms_per_lookup_median": median, "ms_per_lookup_p95": p95,
        ]
        try JSONSerialization.data(withJSONObject: report, options: .sortedKeys).write(
            to: URL(fileURLWithPath: "/tmp/structura-brush-cursor-cost.json"), options: .atomic)
        await fixture.finish()
    }

    func testAChangedHoverRequestRejectsItsLateUploadAndHidesTheUnreadyPaintCursor() async throws {
        for change in ["point", "materials", "mask", "plane", "revision"] {
            let fixture = try await BrushFrameFixture(tool: .paint, immediate: false)
            let editing = fixture.editing
            let maskScope = BlockSelection(.zero, .init(x: 15, y: 2, z: 15))
            if change == "mask" {
                editing.brushModel.placeBlocks = false
                editing.isolationMask = IsolationMask(source: maskScope)
            }
            let began = expectation(description: "Old hover upload held")
            let gate = BrushFrameGate(began)
            fixture.probe.uploadGate = gate
            let target = try await fixture.requestHover(fixture.ray(4))
            await editing.brushHoverWork.wait()
            let old = editing.previewWork.task
            await fulfillment(of: [began], timeout: 3)
            XCTAssertNil(editing.brushCursorTarget)
            if change == "point" {
                _ = try await fixture.requestHover(fixture.ray(8))
            } else if change == "materials" {
                editing.exportMaterials = MaterialLibrary(
                    textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
            } else if change == "mask" {
                let data: NBT = .compound(["id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(4), .double(0), .double(4)])])
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
                editing.isolationMask = IsolationMask(source: maskScope, entity: entity)
            } else if change == "plane" {
                editing.brushModel.planeY = 3
            } else {
                let occupied = BlockPosition(x: target.x, y: target.y - 1, z: target.z)
                let edit = RegionEdit(selection: BlockSelection(occupied, occupied), state: .air)
                let accepted = try await editing.document.edit([edit], label: "External edit", id: UUID())
                XCTAssertEqual(accepted.changedBlocks, 1)
                await editing.refreshStatus()
                XCTAssertGreaterThan(editing.documentRevision, 0)
                await editing.changed(accepted)
            }
            await gate.release()
            await old?.value
            if change == "point" {
                XCTAssertNotEqual(editing.presentedPreview?.proposal.extent.lower, target)
                XCTAssertNotEqual(editing.brushCursorTarget, target)
                await editing.brushHoverWork.wait()
                await editing.previewWork.wait()
                XCTAssertEqual(editing.brushCursorTarget?.x, 8)
            } else {
                XCTAssertNil(editing.presentedPreview, change)
                XCTAssertNil(editing.brushCursorTarget, change)
            }
            await fixture.finish()
        }
    }
}

@MainActor private final class BrushFrameFixture {
    let gpu: HandoffRenderFixture
    let editing: EditingSession
    let probe: BrushFrameProbe
    let tool: PointerTool
    let address = ColumnAddress(x: 0, z: 0)

    init(tool: PointerTool, immediate: Bool) async throws {
        self.tool = tool
        gpu = try await HandoffRenderFixture(focus: SIMD3(5, 1, 4))
        var points: [BlockPosition] = []
        for x in 0..<16 { for z in 0..<16 { points.append(.init(x: x, y: 0, z: z)) } }
        var indices = [UInt16](repeating: 0, count: 4096)
        for point in points { indices[point.index] = 1 }
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices)], sourceBytes: 0, fingerprint: 0
        )
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/brush-frames-" + UUID().uuidString)) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        probe = BrushFrameProbe(renderer: gpu.renderer)
        let probe = probe
        editing = EditingSession(
            document: document, showPreview: { try await probe.show($0) },
            acceptPreview: { await probe.accept($0, change: $1, erasing: $2) },
            acceptBounds: { await probe.acceptBounds($0, change: $1, erasing: $2) }
        ) { await probe.changed($0) }
        probe.editing = editing
        editing.exportMaterials = gpu.materials
        editing.choosePointerTool(tool)
        editing.brushModel.applyImmediately = immediate
        editing.brushModel.brushRadius = 0
        editing.materialModel.blockIdentifier = "minecraft:stone"
        _ = try await gpu.renderer.install([gpu.packet(points)], documentRevision: 0)
    }

    func ray(_ x: Int) -> BlockRay { BlockRay(origin: SIMD3(Double(x) + 0.5, 5, 4.5), direction: SIMD3(0, -1, 0)) }

    @discardableResult func requestHover(_ ray: BlockRay) async throws -> BlockPosition {
        let document = editing.document
        let hit =
            tool == .paint
            ? try await ray.brushHit(placing: editing.brushModel.placeBlocks, planeY: editing.buildPlaneY, inside: editing.brushBounds) {
                try await document.buildingColumn($0)
            }
            : try await ray.hit { try await document.column($0) }
        let value = try XCTUnwrap(hit)
        editing.hoverBrush(at: value.position, surface: value.placement)
        return value.position
    }

    func installCurrentTerrain() async throws {
        let column = try await editing.document.column(address)
        let source = try XCTUnwrap(column)
        let materials = gpu.materials
        let packet = await Task.detached { TerrainMesher.build(source, neighbors: [source.address: source], materials: materials) }.value
        _ = try await gpu.renderer.install([packet], documentRevision: editing.documentRevision)
    }

    func referencePixels() async throws -> [UInt8] {
        let renderer = try MetalRenderer(device: gpu.target.device, materials: gpu.materials, openedAt: 0)
        let column = try await editing.document.column(address)
        let source = try XCTUnwrap(column)
        let materials = gpu.materials
        let packet = await Task.detached { TerrainMesher.build(source, neighbors: [source.address: source], materials: materials) }.value
        _ = await renderer.retain([address], revision: 1)
        _ = try await renderer.install([packet], documentRevision: editing.documentRevision)
        let pixels = await pixels(using: renderer)
        await renderer.finish()
        return pixels
    }

    var camera: CameraSnapshot {
        let eye = gpu.focus + SIMD3(8, 9.5, 17.5)
        return CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(gpu.focus - eye)), aspect: 4 / 3, inputAt: nil)
    }

    func isDistantRasterEdge(_ offset: Int, from target: BlockPosition) -> Bool {
        let x = Float(offset / 4 % gpu.target.width) + 0.5
        let y = Float(offset / 4 / gpu.target.width) + 0.5
        let width = Float(gpu.target.width)
        let height = Float(gpu.target.height)
        let camera = camera
        let ray = camera.ray(x: Double(2 * x / width - 1), y: Double(1 - 2 * y / height))
        guard ray.direction.y < 0 else { return false }
        let distance = (Double(target.y + 1) - ray.origin.y) / ray.direction.y
        guard distance > 0 else { return false }
        let point = ray.origin + ray.direction * distance
        if point.x >= Double(target.x - 1), point.x <= Double(target.x + 2),
            point.z >= Double(target.z - 1), point.z <= Double(target.z + 2)
        {
            return false
        }
        for axis in [0, 2] {
            var edge = point
            edge[axis] = edge[axis].rounded()
            guard let projected = camera.project(edge) else { continue }
            let screen = SIMD2((projected.x + 1) * width / 2, (1 - projected.y) * height / 2)
            if simd_length(screen - SIMD2(x, y)) <= 1 / 256 { return true }
        }
        return false
    }

    func pixels(preview: PreparedPreview? = nil, using destination: MetalRenderer? = nil, outline: BrushStrokeOutline? = nil) async -> [UInt8] {
        let renderer = destination ?? gpu.renderer
        let camera = camera
        var frame = DrawableFrame(texture: gpu.target, camera: camera, preview: renderer.resolvePreview(preview))
        frame.strokeOutline = outline
        frame.time = 0
        frame.effectTime = 0
        frame.view.animatedTextures = false
        frame.view.savedLighting = false
        frame.view.weatherMode = .clear
        frame.view.clouds = false
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        XCTAssertNil(error)
        var pixels = [UInt8](repeating: 0, count: gpu.target.width * gpu.target.height * 4)
        gpu.target.getBytes(&pixels, bytesPerRow: gpu.target.width * 4, from: MTLRegionMake2D(0, 0, gpu.target.width, gpu.target.height), mipmapLevel: 0)
        return pixels
    }

    func finish() async {
        await editing.finish()
        await gpu.renderer.finish()
    }
}

@MainActor private final class BrushFrameProbe {
    let renderer: MetalRenderer
    weak var editing: EditingSession?
    var uploadGate: BrushFrameGate?
    var changeGate: BrushFrameGate?
    var isolationGate: BrushFrameGate?
    var uploads = 0
    var failNextUpload = false
    var failNextIsolationUpload = false
    var clears = 0
    var acceptedCommands: [UUID?] = []
    init(renderer: MetalRenderer) { self.renderer = renderer }
    func show(_ geometry: PreviewGeometry?) async throws -> PreparedPreview? {
        if geometry != nil {
            uploads += 1
            let gate = uploadGate
            uploadGate = nil
            await gate?.wait()
            if failNextUpload {
                failNextUpload = false
                throw WorldError.invalid("Controlled preview upload failure")
            }
        } else {
            clears += 1
        }
        return try await renderer.prepareEditorPreview(geometry)
    }
    func accept(_ preview: PreparedPreview, change: DocumentChange, erasing: Bool) async {
        acceptedCommands.append(change.commandID)
        guard let value = renderer.resolvePreview(preview) else { return XCTFail("Accepted body is unavailable") }
        await renderer.invalidate(change.affected, documentRevision: change.revision)
        await renderer.commitPreview(value, revision: change.revision, addresses: change.affected, erasing: erasing)
    }
    func isolate(_ packets: [TerrainPacket]) async throws -> PreparedIsolation? {
        let gate = isolationGate
        isolationGate = nil
        await gate?.wait()
        if failNextIsolationUpload {
            failNextIsolationUpload = false
            throw WorldError.invalid("Controlled isolation upload failure")
        }
        return try await renderer.prepareEditorIsolation(packets)
    }
    func acceptBounds(_ bounds: [BlockSelection], change: DocumentChange, erasing: Bool) async {
        await renderer.commitPreviewBounds(bounds, revision: change.revision, addresses: change.affected, erasing: erasing)
    }
    func changed(_ change: DocumentChange) async {
        await renderer.invalidate(change.affected, documentRevision: change.revision)
        let gate = changeGate
        changeGate = nil
        await gate?.wait()
    }
}

private actor BrushFrameGate {
    let began: XCTestExpectation
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(_ began: XCTestExpectation) { self.began = began }
    func wait() async {
        guard !released else { return }
        if waiters.isEmpty { began.fulfill() }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}
