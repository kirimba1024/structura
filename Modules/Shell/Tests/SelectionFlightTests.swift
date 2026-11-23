import Analysis
import Assets
import Foundation
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SelectionFlightTests: XCTestCase {
    func testShiftFlightKeepsTheSelectedRegionWithoutPublishingCursorTargets() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selected = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 3, y: 1, z: 3))
        editing.select(selected)
        let revision = await editing.document.revision
        let history = await editing.document.history()
        let original = try Data(contentsOf: fixture.file)
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let texture = try texture()
        func frame() -> DrawableFrame {
            viewport.sceneFrame(
                texture: texture,
                camera: CameraSnapshot(position: session.camera.position, forward: session.camera.forward, aspect: 16 / 9, inputAt: nil))
        }
        for temporaryLook in [false, true] {
            session.startSelecting()
            session.input.active = true
            session.input.shiftHeld = true
            session.hover(fixture.ray(12.5))
            await session.inspection.waitUntilIdle()
            XCTAssertNotNil(frame().pending)
            XCTAssertNotNil(frame().hover)
            if temporaryLook {
                session.freezePointerInput()
                session.input.rightButtonHeld = true
            } else {
                session.startLooking()
            }
            session.input.active = true
            session.input.shiftHeld = true
            session.camera.position = SIMD3(-230.3, 150.3, 450.7)
            session.camera.yaw = -5.3
            session.camera.pitch = -5
            session.camera.keys = [ViewportKey.w]
            let initial = session.camera.position
            for tick in 1...24 {
                session.tick(at: 10 + Double(tick) / 60, delta: 1 / 60, fast: true)
                let shown = frame()
                XCTAssertNil(shown.pending)
                XCTAssertNil(shown.hover)
                XCTAssertTrue(shown.auras.isEmpty)
                XCTAssertEqual(shown.selection?.outline.lower, selected.lower.vector)
                XCTAssertEqual(shown.selection?.outline.upper, selected.upper.vector + 1)
                XCTAssertEqual(editing.selection, selected)
            }
            XCTAssertNotEqual(session.camera.position, initial)
            session.input.rightButtonHeld = false
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        let afterRevision = await editing.document.revision
        let afterHistory = await editing.document.history()
        XCTAssertEqual(afterRevision, revision)
        XCTAssertEqual(afterHistory, history)
        await session.shutdown()
    }

    func testSelectedPendingAndHoverOutlinesBelowFlightCannotReachTheUpperSky() async throws {
        let texture = try texture()
        let renderer = try renderer()
        let flight = poses()
        let plain = DrawableFrame(texture: texture, camera: camera(flight[0]))
        let background = try await pixels(plain, renderer: renderer)
        let upperSky = (texture.height / 2 - 8) * texture.width * 4
        let bounds = BlockSelection(.init(x: -232, y: 149, z: 450), .init(x: -229, y: 149, z: 462))
        var visible = 0
        for (index, pose) in flight.enumerated() {
            for kind in ["selected", "pending", "hover"] {
                var frame = DrawableFrame(texture: texture, camera: camera(pose))
                switch kind {
                case "selected": frame.selection = SelectionOverlay(selection: bounds, preview: false, erase: false)
                case "pending": frame.pending = bounds
                default: frame.hover = OutlineBox(bounds)
                }
                let shown = try await pixels(frame, renderer: renderer)
                if shown != background { visible += 1 }
                let differences = zip(shown.prefix(upperSky), background.prefix(upperSky)).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
                if differences > 0 { try capture(shown, texture: texture, name: "below-\(kind)-\(index)") }
                XCTAssertEqual(differences, 0, "\(kind), flight pose \(index): a below-camera outline must not appear in the upper sky")
            }
        }
        XCTAssertGreaterThan(visible, 0, "The outline must actually be visible below the horizon in this flight")
        await renderer.finish()
    }

    func testSelectedPendingAndHoverOutlinesBehindFlightNeverReachTheFrame() async throws {
        let texture = try texture()
        let renderer = try renderer()
        let flight = poses()
        let plain = DrawableFrame(texture: texture, camera: camera(flight[0]))
        let background = try await pixels(plain, renderer: renderer)
        let bounds = BlockSelection(.init(x: -233, y: 150, z: 420), .init(x: -229, y: 154, z: 425))
        for (index, pose) in flight.enumerated() {
            for kind in ["selected", "pending", "hover"] {
                var frame = DrawableFrame(texture: texture, camera: camera(pose))
                switch kind {
                case "selected": frame.selection = SelectionOverlay(selection: bounds, preview: false, erase: false)
                case "pending": frame.pending = bounds
                default: frame.hover = OutlineBox(bounds)
                }
                let shown = try await pixels(frame, renderer: renderer)
                let differences = zip(shown, background).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
                if differences > 0 { try capture(shown, texture: texture, name: "behind-\(kind)-\(index)") }
                XCTAssertEqual(differences, 0, "\(kind), flight pose \(index): a behind-camera outline must not appear in the frame")
            }
        }
        await renderer.finish()
    }

    private func poses() -> [FlightCamera] {
        var flight = FlightCamera()
        flight.position = SIMD3(-230.3, 150.3, 450.7)
        flight.yaw = -5.3
        flight.pitch = -5
        flight.keys = [ViewportKey.w]
        var result = [flight]
        for tick in 1...24 {
            _ = flight.advance(seconds: 1 / 60, time: Double(tick) / 60, fast: true)
            if tick.isMultiple(of: 4) { result.append(flight) }
        }
        return result
    }

    private func camera(_ flight: FlightCamera) -> CameraSnapshot {
        CameraSnapshot(position: flight.position, forward: flight.forward, aspect: 16 / 9, inputAt: nil)
    }

    private func texture() throws -> any MTLTexture {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 180, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func renderer() throws -> MetalRenderer {
        try MetalRenderer(
            device: XCTUnwrap(MTLCreateSystemDefaultDevice()),
            materials: MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0]),
            openedAt: 0)
    }

    private func pixels(_ frame: DrawableFrame, renderer: MetalRenderer) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        let texture = frame.texture
        var result = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&result, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return result
    }

    private func capture(_ pixels: [UInt8], texture: any MTLTexture, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_SELECTION_FLIGHT_CAPTURE"] else { return }
        let directory = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var rgba = pixels
        for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
        try ExportImages.png(rgba, width: texture.width, height: texture.height).write(to: directory.appendingPathComponent(name + ".png"))
    }
}
