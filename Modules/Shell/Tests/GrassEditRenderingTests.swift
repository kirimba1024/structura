import Assets
import Document
import Editing
import Formats
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class GrassEditRenderingTests: XCTestCase {
    func testRepeatedExpansionAndMoveKeepWorldLightingAcrossPreviewAcceptanceAndInstallation() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 192, height: 144, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let initial = try columns()
        let addresses = Set(initial.keys)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-grass/" + UUID().uuidString)) { address in
            initial[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain(addresses, revision: 1)
        _ = await reference.retain(addresses, revision: 1)
        func packets(_ columns: [ColumnAddress: ChunkColumn]) -> [TerrainPacket] {
            columns.keys.sorted().map { TerrainMesher.build(columns[$0]!, neighbors: columns, materials: materials) }
        }
        _ = try await renderer.install(packets(initial), documentRevision: 0)
        let editing = EditingSession(document: document, showPreview: { try await renderer.prepareEditorPreview($0) }) { _ in }
        editing.exportMaterials = materials
        editing.setApplyImmediately(false)
        let source = BlockSelection(.init(x: 0, y: 80, z: 2), .init(x: 15, y: 80, z: 3))
        var baseline = try await frames(renderer, target: target)
        var baselineColumns = initial
        for step in 0..<4 {
            editing.select(step < 2 ? source : BlockSelection(.init(x: 4, y: 80, z: 2), .init(x: 4, y: 80, z: 2)))
            if step < 2 {
                editing.blockTransform.expand(along: .x, by: (step + 1) * 16, in: editing)
            } else {
                editing.blockTransform.move(.init(x: 4, y: 82, z: 2), in: editing)
            }
            editing.blockTransform.finish(in: editing, immediately: false)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            let preview = try XCTUnwrap(renderer.resolvePreview(editing.presentedPreview?.render), editing.previewFailure ?? editing.previewDetail)
            let active = try await frames(renderer, target: target, preview: preview)
            if step == 2 {
                editing.cancel()
                await editing.waitForAction()
                await editing.previewWork.wait()
                let cancelled = try await frames(renderer, target: target)
                assertFrames(cancelled, baseline, label: "Cancel")
                continue
            }
            editing.apply()
            await editing.waitForAction()
            await editing.previewWork.wait()
            let revision = await document.revision
            var current: [ColumnAddress: ChunkColumn] = [:]
            for address in addresses { current[address] = try await document.column(address) }
            let changed = try changedBounds(from: baselineColumns, to: current)
            let installedPackets = packets(current)
            _ = try await reference.install(installedPackets, documentRevision: revision)
            let expected = try await frames(reference, target: target)
            assertFrames(active, expected, label: "Active preview, step \(step)")
            await renderer.invalidate(addresses, documentRevision: revision)
            await renderer.commitPreview(preview, revision: revision, addresses: addresses)
            let accepted = try await frames(renderer, target: target)
            assertFrames(accepted, expected, label: "Accepted preview, step \(step)")
            _ = try await renderer.install(installedPackets.filter { $0.address.x == 1 }, documentRevision: revision)
            let partial = try await frames(renderer, target: target)
            assertFrames(partial, expected, label: "Partial installation, step \(step)")
            _ = try await renderer.install(installedPackets, documentRevision: revision)
            let installed = try await frames(renderer, target: target)
            assertFrames(installed, expected, label: "Installed terrain, step \(step)")
            for (state, pixels) in [("Preview", active), ("Accepted", accepted), ("Partial", partial), ("Installed", installed)] {
                try assertLocalEdit(pixels, baseline: baseline, changed: changed, target: target, label: "\(state), step \(step)")
            }
            editing.undo()
            await editing.waitForAction()
            var undone: [ColumnAddress: ChunkColumn] = [:]
            for address in addresses { undone[address] = try await document.column(address) }
            _ = try await renderer.install(packets(undone), documentRevision: await document.revision)
            let undo = try await frames(renderer, target: target)
            assertFrames(undo, baseline, label: "Undo, step \(step)")
            editing.redo()
            await editing.waitForAction()
            _ = try await renderer.install(installedPackets, documentRevision: await document.revision)
            let redo = try await frames(renderer, target: target)
            assertFrames(redo, expected, label: "Redo, step \(step)")
            baseline = expected
            baselineColumns = current
        }
        let untouched = try await document.column(.init(x: 5, z: 0))
        XCTAssertEqual(untouched, initial[.init(x: 5, z: 0)])
        await editing.finish()
        await renderer.finish()
        await reference.finish()
    }

    private func columns() throws -> [ColumnAddress: ChunkColumn] {
        let grass = try BlockCatalog.resolve("grass_block")
        let dirt = try BlockCatalog.resolve("dirt")
        let light = Dictionary(
            uniqueKeysWithValues: (4...6).map { ($0, SavedLightSection(sky: Data(repeating: 255, count: 2048), block: Data(repeating: 0, count: 2048))) })
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in -1...1 {
            for x in -1...6 {
                let address = ColumnAddress(x: x, z: z)
                var floor = [UInt16](repeating: 0, count: 4096)
                var surface = floor
                for index in 3840..<4096 { floor[index] = 1 }
                if z == 0, x == 0 || x == 5 { for z in 2...3 { for x in 0..<16 { surface[x + z * 16] = 2 } } }
                surface[1 + 4 * 16] = x == 1 && z == 0 ? 1 : 0
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955,
                    sections: [
                        4: SectionPage(y: 4, palette: [.air, dirt, grass], indices: floor),
                        5: SectionPage(y: 5, palette: [.air, dirt, grass], indices: surface),
                    ], sourceBytes: 1, fingerprint: 1, light: light)
            }
        }
        return columns
    }

    private var cameras: [CameraSnapshot] {
        let focus = SIMD3<Double>(24, 80, 3)
        return [SIMD3<Float>(0.8, 0.4, 1), SIMD3(0.81, 0.41, 1), SIMD3(-0.8, 0.4, -1)].map { direction in
            let eye = focus + SIMD3<Double>(simd_normalize(direction)) * 40
            return CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 4 / 3, inputAt: nil, orthographicSpan: 26)
        }
    }

    private func frames(_ renderer: MetalRenderer, target: any MTLTexture, preview: RenderPreview? = nil) async throws -> [[UInt8]] {
        var result: [[UInt8]] = []
        for reference in [false, true] {
            for camera in cameras {
                var frame = DrawableFrame(texture: target, camera: camera, preview: preview)
                frame.dimensionID = "minecraft:overworld"
                frame.referenceTerrain = reference
                frame.time = 0
                frame.view.dayTime = 267
                frame.view.brightness = 0.24
                frame.view.savedLighting = true
                frame.view.animatedTextures = false
                frame.view.weatherMode = .clear
                frame.view.clouds = false
                frame.view.distanceFog = false
                let failure: String? = await withCheckedContinuation { done in
                    Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
                }
                if let failure { throw WorldError.invalid(failure) }
                var pixels = [UInt8](repeating: 0, count: target.width * target.height * 4)
                target.getBytes(&pixels, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
                result.append(pixels)
            }
        }
        return result
    }

    private func changedBounds(from before: [ColumnAddress: ChunkColumn], to after: [ColumnAddress: ChunkColumn]) throws -> BlockSelection {
        var bounds: BlockSelection?
        for (address, column) in after {
            for (y, page) in column.sections {
                let old = try XCTUnwrap(before[address]?.sections[y])
                guard old != page else { continue }
                for index in 0..<4096 where old.palette[Int(old.indices[index])] != page.palette[Int(page.indices[index])] {
                    let point = BlockPosition(x: address.x * 16 + index % 16, y: y * 16 + index / 256, z: address.z * 16 + index / 16 % 16)
                    let cell = BlockSelection(point, point)
                    bounds = bounds?.union(cell) ?? cell
                }
            }
        }
        return try XCTUnwrap(bounds, "The operation must change real blocks")
    }

    private func assertLocalEdit(
        _ actual: [[UInt8]], baseline: [[UInt8]], changed: BlockSelection, target: any MTLTexture, label: String, file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertEqual(actual.count, baseline.count, file: file, line: line)
        let lo = changed.lower.vector - SIMD3(repeating: 1)
        let hi = changed.upper.vector + SIMD3(repeating: 2)
        let cameras = self.cameras
        var minimumCompared = target.width * target.height
        var maximumOutsideChanges = 0
        var visibleChanges = 0
        for (view, (pixels, before)) in zip(actual, baseline).enumerated() {
            let camera = cameras[view % cameras.count]
            let points = try (0..<8).map { corner in
                let point = SIMD3(corner & 1 == 0 ? lo.x : hi.x, corner & 2 == 0 ? lo.y : hi.y, corner & 4 == 0 ? lo.z : hi.z)
                let projected = try XCTUnwrap(camera.project(point), file: file, line: line)
                return CGPoint(x: Double(projected.x + 1) * Double(target.width) / 2, y: Double(1 - projected.y) * Double(target.height) / 2)
            }
            let minX = try XCTUnwrap(points.map(\.x).min())
            let maxX = try XCTUnwrap(points.map(\.x).max())
            let minY = try XCTUnwrap(points.map(\.y).min())
            let maxY = try XCTUnwrap(points.map(\.y).max())
            let mask = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -2, dy: -2)
            var compared = 0
            var outsideChanges = 0
            for pixel in 0..<(target.width * target.height) {
                let offset = pixel * 4
                let differs = (0..<3).contains { abs(Int(pixels[offset + $0]) - Int(before[offset + $0])) > 8 }
                if differs { visibleChanges += 1 }
                guard !mask.contains(CGPoint(x: Double(pixel % target.width) + 0.5, y: Double(pixel / target.width) + 0.5)) else { continue }
                compared += 1
                if differs { outsideChanges += 1 }
            }
            minimumCompared = min(minimumCompared, compared)
            maximumOutsideChanges = max(maximumOutsideChanges, outsideChanges)
            XCTAssertGreaterThan(compared, target.width * target.height / 4, "\(label), view \(view): mask hides too much", file: file, line: line)
            XCTAssertEqual(outsideChanges, 0, "\(label), view \(view): unrelated pixels changed", file: file, line: line)
        }
        XCTAssertGreaterThan(visibleChanges, 0, "\(label): the edit must be visible", file: file, line: line)
        print("LOCAL_EDIT \(label): compared >= \(minimumCompared), outside changes = \(maximumOutsideChanges), visible changes = \(visibleChanges)")
    }

    private func assertFrames(_ actual: [[UInt8]], _ expected: [[UInt8]], label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (view, (a, b)) in zip(actual, expected).enumerated() {
            let changed = stride(from: 0, to: a.count, by: 4).reduce(0) { count, offset in
                count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
            }
            XCTAssertEqual(changed, 0, "\(label), view \(view)", file: file, line: line)
        }
    }
}
