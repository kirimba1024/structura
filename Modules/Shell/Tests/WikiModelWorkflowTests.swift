import Analysis
import AppKit
import Concurrency
import DataUI
import Diagnostics
import Formats
import MapsCore
import Meshing
import Metal
import Rendering
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Assets
@testable import Shell

@MainActor final class WikiModelWorkflowTests: XCTestCase {
    func testReadyWikiPresentationUsesTheCommonCanvasWithoutASelectionRequest() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let documentRevision = await editing.document.revision
        let resource = WikiSchema.Resource(resourceID: "minecraft:stone", kind: .block)
        let model = WikiModelSession()
        await model.load(.init(presentation: .model, resource: resource, blocker: nil), materials: try TestResources.materials())
        let presentation = model.presentation
        let revision = presentation.modelRevision
        presentation.orbit.drag(dx: 45, dy: 10)
        presentation.orbit.zoom(12)
        presentation.rotationPaused = true
        let orbit = presentation.orbit
        presentation.mode = .sides
        presentation.mode = .model
        editing.projections.update(nil)
        XCTAssertNotNil(presentation.model)
        XCTAssertEqual(presentation.modelRevision, revision)
        XCTAssertEqual(presentation.orbit, orbit)
        let canvas = SelectionModelCanvas(session: session, presentation: presentation)
        canvas.frame = CGRect(x: 0, y: 0, width: 96, height: 96)
        canvas.reduceMotion = true
        canvas.layoutSubtreeIfNeeded()
        canvas.render(texture: try SceneCapture.texture(in: session, width: 64, height: 64), at: 1)
        let frame = try XCTUnwrap(canvas.rendering)
        await frame.task.value
        XCTAssertNil(presentation.failure)
        XCTAssertEqual(presentation.orbit, orbit)
        model.reset(resource)
        XCTAssertEqual(presentation.orbit, WikiModelSession.initialOrbit(for: resource))
        model.cancel()
        XCTAssertNil(presentation.model)
        let finalRevision = await editing.document.revision
        XCTAssertEqual(finalRevision, documentRevision)
        await session.shutdown()
    }

    func testSuppliedCatalogFailureIsVisibleInTheWikiModel() async {
        let materials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Wiki preview refused")))
        let model = WikiModelSession()
        await model.load(
            .init(presentation: .model, resource: .init(resourceID: "minecraft:stone", kind: .block), blocker: nil), materials: materials)
        XCTAssertTrue(model.failure?.contains("Wiki preview refused") == true)
        XCTAssertNil(model.presentation.model)
        XCTAssertFalse(model.running)
    }

    func testResourcesUseTheCommonModelRendererAndAnIndependentOrbit() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let materials = try TestResources.java1211Materials()
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let revision = await editing.document.revision
        let camera = editing.projections.orbit
        let model = WikiModelSession()
        let renderer = try XCTUnwrap(session.renderer)
        let output = ProcessInfo.processInfo.environment["STRUCTURA_WIKI_MODEL_OUTPUT"]
        let width = output == nil ? 192 : 608
        let height = output == nil ? 168 : 336
        let texture = try SceneCapture.texture(in: session, width: width, height: height)
        let memoryBefore = ProcessMemory.read()?.fields ?? [:]
        var measurements: [[String: Any]] = []
        for (id, kind) in [("player", WikiSchema.Kind.entity), ("cow", .entity), ("stone", .block), ("player_head", .block), ("furnace", .block)] {
            let resource = WikiSchema.Resource(resourceID: "minecraft:" + id, kind: kind)
            let preparing = ProcessInfo.processInfo.systemUptime
            await model.load(.init(presentation: .model, resource: resource, blocker: nil), materials: materials)
            let preparationSeconds = ProcessInfo.processInfo.systemUptime - preparing
            let ready = try XCTUnwrap(model.presentation.model, id + " · " + model.message)
            let handle = try await renderer.prepareModel(ready)
            var frameMilliseconds: [Double] = []
            func pixels(animated: Bool = false, time: Double? = nil) async -> [UInt8] {
                var frame = ModelFrame(
                    texture: texture,
                    eye: model.presentation.orbit.eye(
                        center: ready.center, halfExtent: ready.halfExtent, aspect: Float(width) / Float(height), projectionTangent: CameraSnapshot.tangent),
                    center: ready.center, aspect: Float(width) / Float(height), animatedTextures: animated, animatedEntities: animated, time: time,
                    transparentBackground: true)
                frame.presentationIsPrimary = false
                let started = ProcessInfo.processInfo.systemUptime
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task { await renderer.drawModel(frame, model: handle, completion: { done.resume() }) }
                }
                frameMilliseconds.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
                var result = [UInt8](repeating: 0, count: width * height * 4)
                texture.getBytes(&result, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                return result
            }
            let original = await pixels()
            XCTAssertGreaterThan(stride(from: 3, to: original.count, by: 4).filter { original[$0] > 0 }.count, 300, id)
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                var rgba = original
                for index in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(index, index + 2) }
                try ExportImages.png(rgba, width: width, height: height).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("wiki-model-" + id + ".png"))
            }
            model.presentation.rotationPaused = true
            model.presentation.orbit.drag(dx: 100, dy: 15)
            model.presentation.orbit.zoom(12)
            let turned = await pixels()
            XCTAssertNotEqual(turned, original, id)
            model.reset(resource)
            let reset = await pixels()
            XCTAssertEqual(reset, original, id)
            XCTAssertEqual(editing.projections.orbit, camera)
            if output != nil {
                frameMilliseconds = []
                for tick in 0..<30 { _ = await pixels(animated: true, time: Double(tick) / 30) }
                measurements.append([
                    "resource": resource.resourceID, "kind": kind.rawValue, "preparation_seconds": preparationSeconds,
                    "render_completion_ms": frameMilliseconds, "faces": ready.faces,
                ])
            }
        }
        if let output {
            let report: [String: Any] = [
                "scenario": "Wiki models, common renderer, 2x 304x168 point viewport; 30 animated offscreen frames per resource after warmup",
                "pid": ProcessInfo.processInfo.processIdentifier, "width": width, "height": height,
                "models": measurements, "memory_before": memoryBefore, "memory_after": ProcessMemory.read()?.fields ?? [:],
                "timing": "Wall time from submission to GPU completion callback, excluding pixel readback; not isolated GPU execution or live input-to-present",
                "energy_measured": false, "peak_memory_measured": false, "visible_windows": false,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output))
        }
        model.cancel()
        XCTAssertNil(model.presentation.model)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testUnknownMissingClientAndIntentionalInvisibilityHaveDifferentResults() async throws {
        let model = WikiModelSession()
        let materials = try TestResources.java1211Materials()
        let stone = WikiSchema.Preview(presentation: .model, resource: .init(resourceID: "minecraft:stone", kind: .block), blocker: nil)
        await model.load(stone, materials: materials)
        XCTAssertNotNil(model.presentation.model)
        await model.load(stone, materials: nil)
        XCTAssertNil(model.presentation.model)
        XCTAssertTrue(model.message.contains("Minecraft client"))
        await model.load(.init(presentation: .model, resource: .init(resourceID: "example:missing", kind: .entity), blocker: nil), materials: materials)
        XCTAssertNil(model.presentation.model)
        XCTAssertTrue(model.message.contains("No supported"))
        await model.load(.init(presentation: .unavailable, resource: nil, blocker: "Air is invisible."), materials: materials)
        XCTAssertEqual(model.message, "Air is invisible.")
        XCTAssertFalse(model.running)
    }

    func testLatePreparationCannotReplaceANewerUnavailableResource() async throws {
        let model = WikiModelSession()
        let materials = try TestResources.java1211Materials()
        let began = expectation(description: "Inventory worker held")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let holding = Task {
            try await WorkPool.inventory.run {
                began.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [began], timeout: 5)
        let old = Task {
            await model.load(.init(presentation: .model, resource: .init(resourceID: "minecraft:cow", kind: .entity), blocker: nil), materials: materials)
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while WorkPool.inventory.outstanding < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThanOrEqual(WorkPool.inventory.outstanding, 2)
        await model.load(.init(presentation: .unavailable, resource: nil, blocker: "No visible model."), materials: materials)
        release.signal()
        _ = try await holding.value
        await old.value
        XCTAssertNil(model.presentation.model)
        XCTAssertEqual(model.message, "No visible model.")
        XCTAssertFalse(model.running)
    }
}
