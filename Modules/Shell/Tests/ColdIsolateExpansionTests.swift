import AppKit
import Assets
import CryptoKit
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class ColdIsolateExpansionTests: XCTestCase {
    func testFirstCircleDragShowsCopiesWhileIsolateGeometryIsPendingAndKeepsCancelAndOneUndo() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let value = BlockClipboard(
            dataVersion: 3955, size: .init(2, 1, 1), palette: [try BlockCatalog.resolve("minecraft:stone"), try BlockCatalog.resolve("minecraft:dirt")],
            indices: [0, 1], objects: [])
        let columns = try ClipboardColumns.build(value)
        let source = value.selection(at: .zero)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cold-expand")) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain(Set(columns.keys), revision: 1)
        _ = try await renderer.install(columns.values.map { TerrainMesher.build($0, neighbors: [:], materials: materials) }, documentRevision: 0)
        let editing = EditingSession(document: document, showPreview: { try await renderer.prepareEditorPreview($0) }) { _ in }
        editing.exportMaterials = materials
        editing.isolationTracksSelection = false
        editing.isolation = source
        editing.select(source)
        await editing.isolationWork.wait()
        await editing.waitForSelection()
        let before = await document.snapshot().stateDigest
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 400, height: 200, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: .init(2.5, 0.5, -8), forward: .init(0, 0, 1), aspect: 2, inputAt: nil, orthographicSpan: 4)
        var frame = DrawableFrame(texture: target, camera: camera)
        frame.isolation = source
        frame.time = 0
        frame.view.savedLighting = false
        frame.view.distanceFog = false
        frame.view.animatedTextures = false
        let original = await pixels(renderer, frame)
        let gizmo = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        gizmo.expand = { editing.blockTransform.expand(along: $0, by: $1, in: editing) }
        gizmo.finished = { editing.blockTransform.finish(in: editing) }
        editing.setApplyImmediately(false)
        try drag(gizmo, source: source, camera: camera)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.repeatCount, 2)
        frame.preview = try XCTUnwrap(renderer.resolvePreview(editing.presentedPreview?.render), editing.previewFailure ?? editing.previewDetail)
        let pending = await pixels(renderer, frame)
        var changed = 0
        for x in [2.5, 3.5, 4.5, 5.5] {
            let p = try XCTUnwrap(camera.project(SIMD3(x, 0.5, 0.5)))
            let cx = Int((p.x + 1) * 200)
            let cy = Int((1 - p.y) * 100)
            for y in (cy - 8)...(cy + 8) {
                for column in (cx - 8)...(cx + 8) {
                    let i = (column + y * 400) * 4
                    if (0..<3).contains(where: { abs(Int(original[i + $0]) - Int(pending[i + $0])) > 20 }) { changed += 1 }
                }
            }
        }
        XCTAssertGreaterThan(changed, 400, "The first correct drag must display the new cells beyond the old isolation bounds")
        editing.cancel()
        await editing.previewWork.wait()
        frame.preview = nil
        let afterCancel = await pixels(renderer, frame)
        XCTAssertEqual(SHA256.hash(data: Data(afterCancel)), SHA256.hash(data: Data(original)))
        let cancelled = await document.snapshot().stateDigest
        XCTAssertEqual(cancelled, before)
        editing.setApplyImmediately(true)
        try drag(gizmo, source: source, camera: camera)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.label, "Expand")
        let expanded = try await document.readSelection(BlockSelection(.zero, .init(x: 5, y: 0, z: 0)))
        for x in 0..<6 { XCTAssertEqual(expanded.state(.init(x: x, y: 0, z: 0)), value.state(.init(x: x % 2, y: 0, z: 0))) }
        editing.undo()
        await editing.waitForAction()
        let restored = await document.snapshot().stateDigest
        XCTAssertEqual(restored, before)
        XCTAssertEqual(columns.values.flatMap(\.entities).count, 0)
        await editing.finish()
        await renderer.finish()
    }

    private func drag(_ view: PlacementGizmo, source: BlockSelection, camera: CameraSnapshot) throws {
        view.update(camera: camera, selection: source, canExpand: true)
        let handle = try XCTUnwrap(view.handles.first { $0.axis == 0 })
        let circle = try XCTUnwrap(handle.expansion)
        let projection = try XCTUnwrap(view.projection)
        let center = (source.lower.vector + source.upper.vector + 1) / 2
        let a = try XCTUnwrap(projection.project(center))
        let b = try XCTUnwrap(projection.project(center + SIMD3(4, 0, 0)))
        let end = CGPoint(x: circle.x + b.x - a.x, y: circle.y + b.y - a.y)
        let down = try event(.leftMouseDown, view.convert(circle, to: nil))
        XCTAssertEqual(view.convert(down.locationInWindow, from: nil), circle)
        view.mouseDown(with: down)
        XCTAssertTrue(
            view.isExpanding,
            "Circle \(circle); local \(view.convert(down.locationInWindow,from: nil)); turns \(view.quarterTurns.map(\.rect)); ray \(projection.ray(at: circle))"
        )
        view.mouseDragged(with: try event(.leftMouseDragged, view.convert(end, to: nil)))
        view.mouseUp(with: try event(.leftMouseUp, view.convert(end, to: nil)))
    }

    private func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        var bytes = [UInt8](repeating: 0, count: 400 * 200 * 4)
        frame.texture.getBytes(&bytes, bytesPerRow: 400 * 4, from: MTLRegionMake2D(0, 0, 400, 200), mipmapLevel: 0)
        return bytes
    }
}
