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
    func testVolumeFogSectionAndOptionalContoursKeepTheStructureReadable() async throws {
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
        let plain = try await draw("fog-without-contours")
        let densityUploads = await renderer.volumeOverlayUploads
        frame.volumeDensity = 0
        let clear = try await draw("density-off")
        XCTAssertEqual(clear, baseline)
        frame.volumeDensity = VolumeOverlay.densityRange.upperBound
        let dense = try await draw("density-high")
        XCTAssertNotEqual(dense, plain)
        let densityBytes = await renderer.volumeOverlayBytes
        let uploadsAfterDensity = await renderer.volumeOverlayUploads
        XCTAssertEqual(uploadsAfterDensity, densityUploads)
        XCTAssertGreaterThan(densityBytes, 0)
        frame.volumeDensity = VolumeOverlay.defaultDensity
        let normal = try await draw("density-default")
        XCTAssertEqual(normal, plain)
        frame.volumeContours = true
        let outlined = try await draw("optional-contours")
        XCTAssertNotEqual(outlined, plain)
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
        let roofFog = try await draw("roof-envelope")
        XCTAssertNotEqual(roofFog, roofBaseline)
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
        XCTAssertEqual(projections.volumeDensity, VolumeOverlay.defaultDensity)
        projections.mode = .sides
        projections.layers = [.envelope, .aura, .cavern, .ground]
        projections.section = .init(axis: 1, position: 3)
        projections.showVirtual(courtyard())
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
            XCTAssertTrue(hints.contains { $0.hasPrefix("Volume fog") })
            XCTAssertTrue(hints.contains { $0.hasPrefix("Cutaway boundary · blocks\nKeep Y < 3") })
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
            let fog = try XCTUnwrap(hints.first { $0.hasPrefix("Volume fog\n") })
            let cutaway = try XCTUnwrap(hints.first { $0.hasPrefix("3D cutaway\n") })
            XCTAssertTrue(fog.contains("Unavailable:"))
            XCTAssertTrue(cutaway.contains(state.isAir ? "has no blocks" : "at least two block layers"))
            XCTAssertFalse(hints.contains { $0.hasPrefix("Cutaway boundary") })
            if state.isAir {
                for layer in ["Envelope", "Aura", "Cavern", "Ground guide"] {
                    XCTAssertTrue(hints.contains { $0.hasPrefix(layer + "\n") && $0.contains("Unavailable:") && $0.contains("has no blocks") }, layer)
                }
            } else {
                XCTAssertTrue(fog.contains("Enable Envelope, Aura or Cavern first"))
            }
            XCTAssertNil(projections.section)
        }
    }

    func testCutawayAxisMenuUsesInternalBoundariesAndKeepsTheVisibleSide() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-cutaway")) { _ in nil }
        let projections = ProjectionSession(document: document, scope: .structure)
        projections.mode = .sides
        projections.layers = [.envelope]
        projections.section = .init(axis: 1, position: 3, reversed: true)
        projections.showVirtual(courtyard())
        await projections.waitUntilIdle()
        let host = NSHostingView(rootView: IsolateProjectionPanel(projections: projections, height: 480).font(Appearance.body))
        host.frame = CGRect(x: 0, y: 0, width: Appearance.panelWidth, height: 480)
        await waitForLayout(host, until: { _ in self.controlHints(host).contains { $0.hasPrefix("Cutaway boundary · blocks\nKeep Y ≥ 3") } })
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
        projections.volumeDensity = 0.4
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
        XCTAssertFalse(controlHints(host).contains { $0.hasPrefix("Cutaway boundary") })
        XCTAssertEqual(try XCTUnwrap(controlDescendants(host).compactMap { $0 as? NSPopUpButton }.first).itemTitles, ["Z"])
        await projections.waitUntilIdle()
    }

    private func controlDescendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(controlDescendants) }

    private func controlHints(_ view: NSView) -> [String] {
        controlDescendants(view).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
    }

    func testFogUsesInteriorCellsWithoutSurfaceGeometryAndCapsOpacity() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: TestResources.java1211Materials(), openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(6, 6, -14), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.animatedTextures = false
        frame.time = 0
        func draw() async -> [UInt8] {
            let submission = frame
            let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(submission) { _, error in done.resume(returning: error) } }
            }
            XCTAssertNil(error, error ?? "")
            var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
            texture.getBytes(&pixels, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
            return pixels
        }
        let baseline = await draw()
        let color = SIMD4<Float>(190.0 / 255, 76.0 / 255, 226.0 / 255, 0.26)
        let part = VolumeOverlay.Part(points: [], color: color, kind: 1)
        let full = [UInt8](repeating: 1, count: 12 * 12 * 12)
        frame.volumeOverlay = .init(origin: .zero, parts: [part], field: .init(size: SIMD3(repeating: 12), cells: full))
        let filled = await draw()
        let bytes = await renderer.volumeOverlayBytes
        XCTAssertEqual(bytes, full.count)
        var hollow = full
        for y in 1..<11 { for z in 1..<11 { for x in 1..<11 { hollow[x + z * 12 + y * 144] = 0 } } }
        frame.volumeOverlay = .init(origin: .zero, parts: [part], field: .init(size: SIMD3(repeating: 12), cells: hollow))
        let shell = await draw()
        XCTAssertNotEqual(filled, baseline)
        XCTAssertNotEqual(filled, shell)
        XCTAssertEqual(Array(filled[0..<4]), Array(baseline[0..<4]))
        func linear(_ byte: UInt8) -> Double {
            let value = Double(byte) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let center = (32 + 32 * 64) * 4 + 1
        let alpha = (linear(baseline[center]) - linear(filled[center])) / (linear(baseline[center]) - linear(76))
        XCTAssertGreaterThan(alpha, 0.15)
        XCTAssertLessThan(alpha, 0.26)
        frame.volumeDensity = VolumeOverlay.densityRange.upperBound
        frame.volumeOverlay = .init(
            origin: .zero,
            parts: [1, 2, 4].map { .init(points: [], color: color, kind: $0) },
            field: .init(size: SIMD3(repeating: 12), cells: [UInt8](repeating: 7, count: full.count)))
        let strong = await draw()
        let strongAlpha = (linear(baseline[center]) - linear(strong[center])) / (linear(baseline[center]) - linear(76))
        XCTAssertEqual(strongAlpha, VolumeOverlay.densityRange.upperBound, accuracy: 0.01)
        XCTAssertGreaterThan(strongAlpha, alpha)
        frame.volumeDensity = 1
        let capped = await draw()
        XCTAssertEqual(capped, strong)
        frame.volumeDensity = 0
        let clear = await draw()
        XCTAssertEqual(clear, baseline)
        frame.volumeOverlay = nil
        let restored = await draw()
        XCTAssertEqual(restored, baseline)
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
