import Document
import Editing
import Maps
import MapsCore
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class FirstActionMeasurementsTests: XCTestCase {
    private let width = 320
    private let height = 180
    private let target = BlockPosition(x: 8, y: 0, z: 2)

    func testFirstMapOpenAndTenReopens() async throws {
        try await measure { benchmark, fixture, input in
            let session = fixture.session
            let maps = session.maps
            let device = try XCTUnwrap(session.device)
            maps.radius = 1
            session.camera.position = SIMD3(8.5, 7, 6.5)
            session.updateMap()
            await maps.waitUntilIdle()
            var renderer: MapMetalRenderer?
            try await benchmark.measure(
                "first-map-open", fixture: input, units: 1, cache: "first-expanded-map-then-ten-reopens", budget: 12_000, viewport: "320x180 offscreen",
                warmUp: false,
                operation: {
                    session.openMap(.top)
                    await maps.waitUntilIdle()
                    let frame = try XCTUnwrap(maps.frame)
                    let drawing = try renderer ?? MapMetalRenderer(device: device)
                    renderer = drawing
                    let image = try drawing.snapshot(frame: frame, region: maps.region(.top), width: width, height: height)
                    return (frame, image)
                },
                verify: { frame, image in
                    XCTAssertTrue(maps.shown)
                    XCTAssertTrue(frame.isComplete)
                    XCTAssertEqual(frame.geometry?.mode, .surface)
                    let point = frame.coordinates(target)
                    XCTAssertEqual(frame.exactPosition(x: point.x, z: point.y), target)
                    XCTAssertEqual(image.pixels.count, width * height * 4)
                    XCTAssertGreaterThan(try XCTUnwrap(renderer).uploads, 0)
                },
                cleanup: { session.showScene() },
                counters: {
                    let renderer = try XCTUnwrap(renderer)
                    return ["uploads": renderer.uploads, "uploaded_bytes": renderer.uploadedBytes]
                })
        }
    }

    func testFirstImmediatePaintAndTenRepeats() async throws { try await measurePaint(immediate: true) }

    func testFirstPaintPreviewAndTenRepeats() async throws { try await measurePaint(immediate: false) }

    private func measurePaint(immediate: Bool) async throws {
        try await measure { benchmark, fixture, input in
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let viewport = MetalViewport(session: session)
            viewport.setFrameSize(CGSize(width: width, height: height))
            XCTAssertNil(viewport.window)
            let texture = try SceneCapture.texture(in: session, width: width, height: height)
            let camera = CameraSnapshot(
                position: target.vector + SIMD3(0.5, 5, 6.5), forward: simd_normalize(SIMD3<Float>(0, -5, -6)),
                aspect: Float(width) / Float(height), inputAt: nil, orthographicSpan: 6)
            session.viewOptions.animatedTextures = false
            session.viewOptions.clouds = false
            session.viewOptions.weatherMode = .clear
            let ray = fixture.ray(8.5)
            let selection = BlockSelection(target, target)
            let material = "minecraft:gold_block"
            @MainActor func draw() async throws -> ([UInt8], Bool) {
                var frame = viewport.sceneFrame(texture: texture, camera: camera)
                frame.time = 0
                return (try await SceneCapture.pixels(frame, in: session), frame.previewHasPreparedEdit)
            }
            session.choosePointerTool(.paint)
            editing.brushModel.brushRadius = 0
            editing.brushModel.placeBlocks = false
            editing.chooseMaterial(material)
            editing.setApplyImmediately(immediate)
            let (baseline, _) = try await draw()
            var revision: UInt64 = 0
            try await benchmark.measure(
                immediate ? "first-immediate-paint" : "first-paint-preview", fixture: input, units: 1,
                cache: "ready-scene-first-gesture-then-ten-repeats", budget: 12_000, viewport: "320x180 offscreen", warmUp: false,
                prepare: { revision = editing.documentRevision },
                operation: {
                    editing.beginStroke(ray)
                    editing.releaseStroke()
                    await editing.waitForStroke()
                    await editing.waitForAction()
                    await editing.previewWork.wait()
                    return try await draw()
                },
                verify: { pixels, prepared in
                    let actual = try await editing.document.readSelection(selection)
                    XCTAssertNotEqual(pixels, baseline)
                    if immediate {
                        XCTAssertEqual(actual.state(.zero)?.name, material)
                        XCTAssertEqual(editing.documentRevision, revision + 1)
                        XCTAssertNil(editing.preview)
                    } else {
                        XCTAssertEqual(actual.state(.zero)?.name, "minecraft:stone")
                        XCTAssertEqual(editing.documentRevision, revision)
                        XCTAssertTrue(prepared)
                        XCTAssertTrue(editing.canApplyPreview)
                        let change = try XCTUnwrap(try editing.preview?.validatedEdits().first)
                        XCTAssertEqual(change.state.name, material)
                        XCTAssertTrue(change.selection.contains(target))
                    }
                },
                cleanup: {
                    if immediate {
                        editing.undo()
                        await editing.waitForAction()
                    } else {
                        XCTAssertTrue(session.cancelGhost())
                        await editing.previewWork.wait()
                    }
                })
        }
    }

    private func measure(_ run: (ScenarioBenchmark, EditorFeedbackFixture, Data) async throws -> Void) async throws {
        let benchmark = try ScenarioBenchmark(test: self, repetitions: 11)
        let fixture = try EditorFeedbackFixture(mode: benchmark.mode, size: SIMD3(16, 6, 16))
        defer { fixture.remove() }
        let input = try Data(contentsOf: fixture.file)
        await fixture.open()
        do {
            try await run(benchmark, fixture, input)
            XCTAssertEqual(try Data(contentsOf: fixture.file), input)
        } catch {
            await fixture.session.shutdown()
            throw error
        }
        await fixture.session.shutdown()
    }
}
