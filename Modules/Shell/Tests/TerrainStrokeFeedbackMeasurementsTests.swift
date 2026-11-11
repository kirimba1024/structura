import Editing
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class TerrainStrokeFeedbackMeasurementsTests: XCTestCase {
    func testMeasureAcceptedInputCPUOutlineAndReadyFrameSeparately() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let renderer = try XCTUnwrap(session.renderer)
        session.startSelecting()
        editing.clear()
        session.choosePointerTool(.paint, terrain: true)
        editing.brushModel.brushRadius = 2
        editing.brushModel.moveWithTerrain = false
        let rays = [8.5, 19.5, 24.5].map { x in
            var ray = fixture.ray(x)
            ray.terrain = true
            return ray
        }
        var work: [String: Int] = [:]
        try await benchmark.measure(
            "terrain-stroke-accepted-rays", fixture: Data("flat stone; disk r2; x8,19,24; z2; accepted rays to CPU intent; v1".utf8),
            units: rays.count, cache: "warm-document-no-terrain-build", budget: 50, viewport: "none-accepted-rays-to-outline",
            operation: {
                editing.beginStroke(rays[0])
                await editing.waitForStroke()
                for ray in rays.dropFirst() {
                    editing.sampleStroke(ray)
                    await editing.waitForStroke()
                }
                return try XCTUnwrap(editing.terrainStrokeOutline)
            },
            verify: { outline in
                XCTAssertTrue(outline.footprint.contains(SIMD2(8, 2)))
                XCTAssertTrue(outline.footprint.contains(SIMD2(24, 2)))
                XCTAssertNil(editing.preview)
                XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
                work = ["columns": outline.columns, "line_points": outline.lines.count, "outline_bytes": outline.byteCount]
            }, cleanup: { editing.cancelStroke() }, counters: { work })

        for shape in [BrushShape.disk, .square] {
            var stroke = BrushStroke(settings: BrushSettings(radius: 16, shape: shape))
            try stroke.append(.init(x: -16, y: 0, z: -16))
            try stroke.append(.init(x: 240, y: 0, z: -16))
            let cells = stroke.cells
            let name = shape.rawValue.lowercased()
            let fingerprint = Data("\(name) r16; 256 blocks; XZ union; v1".utf8)
            try await benchmark.measure(
                "terrain-stroke-outline-\(name)-r16-256", fixture: fingerprint,
                units: cells.count, cache: "ready-stroke-cells", budget: 100, viewport: "none-cpu-outline",
                operation: {
                    try await editing.previewPool.runCancellable { check in try BrushStrokeOutline.build(cells, check: check) }
                },
                verify: { result in
                    let outline = try XCTUnwrap(result)
                    XCTAssertFalse(outline.simplified)
                    XCTAssertEqual(outline.columns, cells.count)
                    XCTAssertLessThanOrEqual(outline.byteCount, BrushStrokeOutline.pointLimit * 16)
                    work = ["stroke_cells": cells.count, "columns": outline.columns, "line_points": outline.lines.count, "outline_bytes": outline.byteCount]
                }, counters: { work })
            let outline = try XCTUnwrap(BrushStrokeOutline.build(cells))
            let camera = CameraSnapshot(
                position: SIMD3(128, 100, 0), forward: simd_normalize(SIMD3(0, -1, -0.05)), aspect: 1, inputAt: nil, orthographicSpan: 350)
            var empty = DrawableFrame(texture: try SceneCapture.texture(in: session, width: 256, height: 256), camera: camera)
            empty.view.clouds = false
            empty.view.distanceFog = false
            empty.view.animatedTextures = false
            empty.time = 0
            var frame = empty
            frame.terrainStroke = outline
            let base = empty
            let ready = frame
            try await benchmark.measure(
                "terrain-stroke-first-frame-\(name)-r16-256", fixture: fingerprint,
                units: outline.lines.count, cache: "ready-cpu-outline-new-gpu-buffer", budget: 50, viewport: "256x256-offscreen-including-readback",
                prepare: { _ = try await SceneCapture.pixels(base, in: session) },
                operation: {
                    try await SceneCapture.pixels(ready, in: session)
                },
                verify: { pixels in
                    XCTAssertEqual(pixels.count, 256 * 256 * 4)
                    let bytes = await renderer.strokeOutlineBytes
                    XCTAssertEqual(bytes, outline.byteCount)
                    work = ["columns": outline.columns, "line_points": outline.lines.count, "gpu_outline_bytes": bytes]
                }, cleanup: { _ = try await SceneCapture.pixels(base, in: session) }, counters: { work })
        }
        await session.shutdown()
    }
}
