import Analysis
import AppKit
import Assets
import Document
import Meshing
import Metal
import PixelUI
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class VolumeOverlayRenderingTests: XCTestCase {
    func testVoxelMeshesSectionAndOptionalContoursKeepTheStructureReadable() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = try TestResources.java1211Materials()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let value = courtyard()
        let columns = try ClipboardColumns.build(value)
        _ = await renderer.retain(Set(columns.keys), revision: 1)
        for column in columns.values { _ = try await renderer.install(TerrainMesher.build(column, neighbors: columns, materials: materials)) }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 640, height: 480, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let eye = SIMD3<Double>(18.12345, 13.23456, -10.34567)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(SIMD3<Double>(7.5, 3, 7.5) - eye)), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.animatedTextures = false
        frame.time = 0
        let output = ProcessInfo.processInfo.environment["STRUCTURA_VOLUME_CAPTURE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let output { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        var gpu: [String: Double] = [:]
        func draw(_ name: String) async throws -> [UInt8] {
            let submission = frame
            let result = await withCheckedContinuation { (done: CheckedContinuation<(Double, String?), Never>) in
                Task { await renderer.draw(submission) { done.resume(returning: ($0, $1)) } }
            }
            XCTAssertNil(result.1, result.1 ?? "")
            gpu[name] = result.0
            var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
            texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            XCTAssertGreaterThan(Set(pixels).count, 16)
            if let output {
                var rgba = pixels
                for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) }
                try ExportImages.png(rgba, width: texture.width, height: texture.height).write(to: output.appendingPathComponent(name + ".png"))
            }
            return pixels
        }
        let baseline = try await draw("structure")
        var images: [Data] = []
        var envelopeImage: [UInt8] = []
        for (name, layers): (String, ProjectionLayers) in [
            ("envelope", [.envelope]), ("aura", [.aura]), ("cavern", [.cavern]), ("ground", [.ground]),
            ("all", [.envelope, .aura, .cavern, .ground]),
        ] {
            let sheet = try SelectionProjections.render(value, origin: .zero, materials: nil, coloring: .blocks, layers: layers, scope: .structure)
            frame.volumeOverlay = sheet.volumeOverlay
            let pixels = try await draw(name)
            XCTAssertNotEqual(pixels, baseline)
            images.append(Data(pixels))
            if name == "envelope" { envelopeImage = pixels }
        }
        XCTAssertEqual(Set(images).count, 5)
        let uploadCount = await renderer.volumeOverlayUploads
        _ = try await draw("all-reused")
        let reusedCount = await renderer.volumeOverlayUploads
        XCTAssertEqual(reusedCount, uploadCount)
        let bytes = await renderer.volumeOverlayBytes
        XCTAssertLessThanOrEqual(bytes, (16 << 20) + (12 << 20))
        frame.volumeOverlay = try SelectionProjections.render(
            value, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure
        ).volumeOverlay
        XCTAssertFalse(frame.volumeContours)
        let plain = try await draw("mesh-without-contours")
        XCTAssertNotEqual(plain, baseline)
        let meshUploads = await renderer.volumeOverlayUploads
        frame.volumeContours = true
        let outlined = try await draw("optional-contours")
        XCTAssertNotEqual(outlined, plain)
        let uploadsAfterContours = await renderer.volumeOverlayUploads
        XCTAssertEqual(uploadsAfterContours, meshUploads)
        frame.volumeContours = false
        let reused = try await draw("mesh-reused")
        XCTAssertEqual(reused, plain)
        let section = VolumeSection(axis: 1, position: 3)
        frame.volumeSection = section
        frame.volumeContours = false
        frame.volumeOverlay = try SelectionProjections.render(
            value, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope, .aura, .cavern, .ground],
            scope: .structure, section: section
        ).volumeOverlay
        let sliced = try await draw("section")
        XCTAssertNotEqual(Data(sliced), images.last)
        let difference =
            zip(envelopeImage, baseline).enumerated().filter { $0.offset % 4 != 3 }.reduce(0.0) {
                $0 + abs(Double($1.element.0) - Double($1.element.1))
            } / Double(texture.width * texture.height * 3)
        XCTAssertLessThan(difference, 20)
        frame.volumeOverlay = nil
        frame.volumeSection = nil
        let restored = try await draw("restored")
        XCTAssertEqual(restored, baseline)
        let releasedBytes = await renderer.volumeOverlayBytes
        XCTAssertEqual(releasedBytes, 0)
        let roof = courtyard(roof: true)
        let roofColumns = try ClipboardColumns.build(roof)
        for column in roofColumns.values { _ = try await renderer.install(TerrainMesher.build(column, neighbors: roofColumns, materials: materials)) }
        let roofBaseline = try await draw("roof-structure")
        frame.volumeOverlay = try SelectionProjections.render(
            roof, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure
        ).volumeOverlay
        let roofMesh = try await draw("roof-envelope")
        XCTAssertNotEqual(roofMesh, roofBaseline)
        let largeDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 1648, height: 1408, mipmapped: false)
        largeDescriptor.storageMode = .shared
        largeDescriptor.usage = [.renderTarget, .shaderRead]
        let large = try XCTUnwrap(device.makeTexture(descriptor: largeDescriptor))
        let largeCamera = CameraSnapshot(position: eye, forward: camera.forward, aspect: Float(1648) / 1408, inputAt: nil)
        var largeFrame = DrawableFrame(texture: large, camera: largeCamera)
        largeFrame.volumeOverlay = frame.volumeOverlay
        largeFrame.view.animatedTextures = false
        largeFrame.time = 0
        let submission = largeFrame
        let largeResult = await withCheckedContinuation { (done: CheckedContinuation<(Double, String?), Never>) in
            Task { await renderer.draw(submission) { done.resume(returning: ($0, $1)) } }
        }
        XCTAssertNil(largeResult.1, largeResult.1 ?? "")
        gpu["envelope-1648x1408"] = largeResult.0
        if let output {
            let report: [String: Any] = ["gpu_ms": gpu, "overlay_bytes": bytes, "mean_rgb_change": difference, "pixels": [texture.width, texture.height]]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("result.json"))
        }
        await renderer.finish()
    }

    func testSectionControlsAndSixViewsFitWithoutAWindow() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-panel")) { _ in nil }
        let projections = ProjectionSession(document: document, scope: .structure)
        XCTAssertFalse(projections.volumeContours)
        projections.mode = .sides
        projections.layers = [.envelope, .aura, .cavern, .ground]
        projections.showVirtual(courtyard())
        projections.section = .init(axis: 1, position: 3)
        await projections.waitUntilIdle()
        XCTAssertNil(projections.failure, projections.status)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for height: CGFloat in [480, 900] {
            let panel = IsolateProjectionPanel(projections: projections, height: height)
                .font(Appearance.body).foregroundStyle(Appearance.ink).hoverHints()
            let host = NSHostingView(rootView: panel)
            host.frame = CGRect(x: 0, y: 0, width: Appearance.panelWidth, height: height)
            await waitForLayout(host, until: { _ in descendants(host).compactMap { $0 as? IsolateProjectionCanvas }.count == 6 })
            let children = descendants(host)
            for canvas in children.compactMap({ $0 as? IsolateProjectionCanvas }) {
                XCTAssertGreaterThan(canvas.bounds.height, 0)
                XCTAssertTrue(host.bounds.insetBy(dx: -1, dy: -1).contains(canvas.convert(canvas.bounds, to: host)))
            }
            let hints = children.compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
            XCTAssertTrue(hints.contains { $0.hasPrefix("3D cutaway") })
            XCTAssertTrue(hints.contains { $0.hasPrefix("Volume contours") })
            XCTAssertFalse(hints.contains { $0.hasPrefix("Volume fog") })
            XCTAssertFalse(children.contains { $0 is NSSlider })
            XCTAssertTrue(hints.contains { $0.hasPrefix("Envelope\n") && $0.contains("interior air") && $0.contains("block mesh") })
            XCTAssertTrue(hints.contains { $0.hasPrefix("Cutaway boundary · Y\n") && $0.contains("Keep Y < 3") })
            if let path = ProcessInfo.processInfo.environment["STRUCTURA_VOLUME_CAPTURE"] {
                try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("panel-section-\(Int(height)).png"))
            }
        }
    }

    func testUnavailableVolumeControlsExplainEmptyAndSingleBlockStructures() async throws {
        for state: BlockState in [.air, .init(name: "minecraft:stone", properties: [:])] {
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-controls")) { _ in nil }
            let projections = ProjectionSession(document: document, scope: .structure)
            projections.mode = .sides
            projections.layers = []
            projections.showVirtual(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: []))
            await projections.waitUntilIdle()
            let host = NSHostingView(rootView: IsolateProjectionPanel(projections: projections, height: 480).font(Appearance.body))
            host.frame = CGRect(x: 0, y: 0, width: Appearance.panelWidth, height: 480)
            await waitForLayout(host)
            let hints = controlHints(host)
            let contours = try XCTUnwrap(hints.first { $0.hasPrefix("Volume contours\n") })
            let cutaway = try XCTUnwrap(hints.first { $0.hasPrefix("3D cutaway\n") })
            XCTAssertTrue(contours.contains("Unavailable:"))
            XCTAssertTrue(cutaway.contains(state.isAir ? "has no blocks" : "at least two block layers"))
            XCTAssertFalse(hints.contains { $0.hasPrefix("Cutaway boundary") })
            if state.isAir {
                for layer in ["Envelope", "Aura", "Cavern", "Ground guide"] {
                    XCTAssertTrue(hints.contains { $0.hasPrefix(layer + "\n") && $0.contains("Unavailable:") && $0.contains("has no blocks") }, layer)
                }
            } else {
                XCTAssertTrue(contours.contains("Enable Envelope, Aura or Cavern first"))
            }
            XCTAssertNil(projections.section)
        }
    }

    func testCutawayAxisMenuUsesInternalBoundariesAndKeepsTheVisibleSide() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-cutaway")) { _ in nil }
        let projections = ProjectionSession(document: document, scope: .structure)
        projections.mode = .sides
        projections.layers = [.envelope]
        projections.showVirtual(courtyard())
        projections.section = .init(axis: 1, position: 3, reversed: true)
        await projections.waitUntilIdle()
        let host = NSHostingView(rootView: IsolateProjectionPanel(projections: projections, height: 480).font(Appearance.body))
        host.frame = CGRect(x: 0, y: 0, width: Appearance.panelWidth, height: 480)
        await waitForLayout(host, when: { self.controlHints(host).contains { $0.hasPrefix("Cutaway boundary · Y\n") && $0.contains("Keep Y ≥ 3") } })
        let menu = try XCTUnwrap(controlDescendants(host).compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertEqual(menu.itemTitles, ["X", "Y", "Z"])
        XCTAssertGreaterThanOrEqual(menu.bounds.width + 0.5, try XCTUnwrap(menu.cell).cellSize.width)
        XCTAssertTrue(host.bounds.contains(menu.convert(menu.bounds, to: host)))
        menu.selectItem(withTitle: "X")
        _ = menu.sendAction(menu.action, to: menu.target)
        XCTAssertEqual(projections.section?.axis, 0)
        XCTAssertEqual(projections.section?.position, 7)
        XCTAssertTrue(projections.section?.reversed == true)
        await projections.waitUntilIdle()
        let previousImages = projections.images
        let overlay = projections.volumeOverlay?.id
        projections.volumeContours = true
        XCTAssertEqual(projections.volumeOverlay?.id, overlay)
        XCTAssertFalse(projections.running)
        XCTAssertEqual(projections.images.map(ObjectIdentifier.init), previousImages.map(ObjectIdentifier.init))
        let flat = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 2), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0, 0], objects: [])
        projections.showVirtual(flat)
        await projections.waitUntilIdle()
        await waitForLayout(
            host,
            until: { _ in projections.section?.axis == 2 && self.controlHints(host).contains { $0.hasPrefix("Visible side of the 3D cutaway\nKeep Z ≥ 1") } })
        XCTAssertEqual(projections.section?.axis, 2)
        XCTAssertEqual(projections.section?.position, 1)
        XCTAssertTrue(projections.section?.reversed == true)
        XCTAssertTrue(controlHints(host).contains { $0.hasPrefix("Cutaway boundary · Z\n") && $0.contains("Range: 1…1.") })
        XCTAssertEqual(try XCTUnwrap(controlDescendants(host).compactMap { $0 as? NSPopUpButton }.first).itemTitles, ["Z"])
        await projections.waitUntilIdle()
    }

    private func controlDescendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(controlDescendants) }

    private func controlHints(_ view: NSView) -> [String] {
        controlDescendants(view).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
    }

    func testProtectedAirHasFixedMeshOpacityAndCoplanarBlocksDoNotFlicker() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = try TestResources.java1211Materials()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func camera(_ x: Double = 6.5, z: Double = -14) -> CameraSnapshot {
            CameraSnapshot(position: SIMD3(x, 6.5, z), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
        }
        var frame = DrawableFrame(texture: texture, camera: camera())
        frame.view.animatedTextures = false
        frame.view.savedLighting = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        frame.time = 0
        let view = frame.view
        func aim(_ camera: CameraSnapshot) {
            frame = DrawableFrame(texture: texture, camera: camera)
            frame.view = view
            frame.time = 0
        }
        func draw() async -> [UInt8] {
            let submission = frame
            let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(submission) { _, error in done.resume(returning: error) } }
            }
            XCTAssertNil(error, error ?? "")
            var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
            texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            return pixels
        }
        let style = try XCTUnwrap(SelectionProjections.styles.first { $0.layer == .envelope })
        let color = SIMD4(SIMD3<Float>(style.color / 255), Float(style.opacity))
        func overlay(depth: Int, origin: BlockPosition = .zero) throws -> VolumeOverlay {
            let size = SIMD3(12, 12, depth)
            let points = try VolumeOverlay.surface([Bool](repeating: true, count: size.x * size.y * size.z), size: size)
            return .init(origin: origin, parts: [.init(points: points, color: color, kind: 1)])
        }
        let baseline = await draw()
        frame.volumeOverlay = try overlay(depth: 1)
        let thin = await draw()
        for depth in [12, 24] {
            frame.volumeOverlay = try overlay(depth: depth)
            let thick = await draw()
            XCTAssertEqual(thick, thin)
        }
        XCTAssertNotEqual(thin, baseline)
        XCTAssertEqual(Array(thin[0..<4]), Array(baseline[0..<4]))
        func linear(_ byte: UInt8) -> Double {
            let value = Double(byte) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let center = (64 + 64 * texture.width) * 4 + 1
        let alpha = (linear(baseline[center]) - linear(thin[center])) / linear(baseline[center])
        XCTAssertGreaterThan(alpha, 0.2)
        XCTAssertLessThan(alpha, 0.4)
        aim(camera(z: 6.5))
        frame.volumeOverlay = nil
        let insideBaseline = await draw()
        frame.volumeOverlay = try overlay(depth: 12)
        let inside = await draw()
        XCTAssertNotEqual(inside, insideBaseline)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 12), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 0, count: 12 * 12 * 12), objects: [])
        let columns = try ClipboardColumns.build(value)
        _ = await renderer.retain(Set(columns.keys), revision: 1)
        for column in columns.values { _ = try await renderer.install(TerrainMesher.build(column, neighbors: columns, materials: materials)) }
        for x in [6.499, 6.5, 6.501] {
            aim(camera(x))
            frame.volumeOverlay = nil
            let stone = await draw()
            frame.volumeOverlay = try overlay(depth: 12)
            let tinted = await draw()
            for y in 59...69 {
                for x in 59...69 {
                    let pixel = (x + y * texture.width) * 4
                    let original = Int(stone[pixel + 2]) - Int(stone[pixel + 1])
                    let pink = Int(tinted[pixel + 2]) - Int(tinted[pixel + 1])
                    XCTAssertGreaterThan(pink - original, 10)
                }
            }
            let repeated = await draw()
            XCTAssertEqual(repeated, tinted)
            frame.volumeOverlay = try overlay(depth: 12, origin: .init(x: 0, y: 0, z: 2))
            let hidden = await draw()
            XCTAssertEqual(hidden, stone)
        }
        await renderer.finish()
    }

    private func courtyard(roof: Bool = false) -> BlockClipboard {
        let size = SIMD3(15, 9, 15)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 2...12 {
            for x in 2...12 {
                indices[x + z * size.x] = (x + z) % 2 == 0 ? 1 : 2
                let height = roof ? 8 : z >= 10 ? 7 : 5
                for y in 1..<height where x == 2 || x == 12 || z == 2 || z == 12 {
                    if z == 2, (6...8).contains(x), y < 4 { continue }
                    if z == 12, (5...6).contains(x), (2...3).contains(y) { continue }
                    indices[x + z * size.x + y * size.x * size.z] = 1
                }
            }
        }
        if roof {
            for z in 2...12 { for x in 2...12 { indices[x + z * size.x + 7 * size.x * size.z] = 2 } }
        }
        return BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [.air, .init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:oak_planks", properties: [:])],
            indices: indices, objects: [])
    }
}
