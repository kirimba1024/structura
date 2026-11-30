import Assets
import Document
import Formats
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class DistantPreviewContinuityTests: XCTestCase {
    func testMoveKeepsStoneAndGlassAtBothWorldBoundariesThroughPreviewCancelApplyAndHistory() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        for axis in [0, 2] {
            for sign in [-1, 1] {
                for name in ["stone", "glass"] {
                    try await verify(axis: axis, sign: sign, name: name, materials: materials)
                }
            }
        }
    }

    private func verify(axis: Int, sign: Int, name: String, materials: MaterialLibrary) async throws {
        var a = SIMD3<Int>.zero
        var b = SIMD3<Int>.zero
        a[axis] = sign * -29_999_983
        b[axis] = sign * 29_999_979
        let source = BlockPosition(x: a.x, y: a.y, z: a.z)
        let destination = BlockPosition(x: b.x, y: b.y, z: b.z)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:" + name, properties: [:])], indices: [0], objects: [])
        let originals = try ClipboardColumns.build(value, at: source)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/distant-preview-" + UUID().uuidString)) { address in
            DocumentSource(
                column: originals[address] ?? ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1])
            )
        }
        let edits = [
            RegionEdit(selection: value.selection(at: source), state: .air),
            RegionEdit(selection: value.selection(at: destination), pasting: value),
        ]
        let addresses = Set([source.column, destination.column] + source.column.neighbors + destination.column.neighbors)
        let prepared = try await document.prepareEdit(edits, label: "Move", context: addresses)
        var geometry = try EditPreview.geometry(EditPreview.groups(edits), before: prepared.before, after: prepared.after, materials: materials)
            .destinationOnly()
        geometry.remeshColumns = prepared.edit.remeshColumns
        let positions = geometry.vertices.indices.map { geometry.position(at: $0) }
        XCTAssertEqual(positions.map { $0[axis] }.max()! - positions.map { $0[axis] }.min()!, 1)
        XCTAssertEqual(positions.map { $0[axis] }.min(), Double(b[axis]))
        let before = try packets(prepared.before, materials: materials)
        let after = try packets(prepared.after, materials: materials)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        do {
            _ = await renderer.retain(addresses, revision: 1)
            _ = await reference.retain(addresses, revision: 1)
            _ = try await renderer.install(before, documentRevision: 0)
            _ = try await reference.install(after, documentRevision: 0)
            let uploaded = try await renderer.preparePreview(geometry)
            let exact = try XCTUnwrap(uploaded)
            let raw = try PlacementPreview.build(
                value, includeAir: true, creatures: true, source: value.selection(at: source), materials: materials,
                origin: destination, context: prepared.after)
            let rawUpload = try await renderer.preparePreview(raw.geometry)
            let body = RenderPlacementBody(try XCTUnwrap(rawUpload), size: value.size).placed(at: destination)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let cameras = [source, destination].map { point in
                let focus = point.vector + SIMD3(repeating: 0.5)
                let eye = focus + SIMD3(3.125, 2.25, 4.375)
                return CameraSnapshot(
                    position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 1, inputAt: nil, orthographicSpan: 4)
            }
            var expected: [[UInt8]] = []
            var original: [[UInt8]] = []
            for camera in cameras {
                expected.append(try await pixels(reference, texture: texture, camera: camera))
                original.append(try await pixels(renderer, texture: texture, camera: camera))
            }
            for index in cameras.indices {
                XCTAssertGreaterThan(difference(original[index], expected[index]), 0, "Invisible \(name) control")
                let rawFrame = try await pixels(renderer, texture: texture, camera: cameras[index], preview: body)
                let exactFrame = try await pixels(renderer, texture: texture, camera: cameras[index], preview: exact)
                let cancelled = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(rawFrame, expected[index]), 0, "Raw \(name), axis \(axis), sign \(sign), end \(index)")
                XCTAssertEqual(difference(exactFrame, expected[index]), 0, "Exact \(name), axis \(axis), sign \(sign), end \(index)")
                XCTAssertEqual(difference(cancelled, original[index]), 0)
            }
            let applied = try await document.apply(prepared.edit, id: UUID())
            let change = try XCTUnwrap(applied)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
            await renderer.commitPreview(exact, revision: change.revision, addresses: change.affected)
            for index in cameras.indices {
                let accepted = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(accepted, expected[index]), 0, "Accepted \(name)")
            }
            _ = try await renderer.install(after.filter { $0.address == destination.column }, documentRevision: change.revision)
            for index in cameras.indices {
                let partial = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(partial, expected[index]), 0, "Partial \(name)")
            }
            _ = try await renderer.install(after.filter { $0.address != destination.column }, documentRevision: change.revision)
            for index in cameras.indices {
                let installed = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(installed, expected[index]), 0, "Installed \(name)")
            }
            let pending = await renderer.pendingPreviewBounds
            XCTAssertTrue(pending.isEmpty)
            let undo = try await document.undo(id: UUID())
            let undone = try await packets(document, addresses: addresses, materials: materials)
            await renderer.invalidate(undo.affected, documentRevision: undo.revision)
            _ = try await renderer.install(undone, documentRevision: undo.revision)
            for index in cameras.indices {
                let frame = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(frame, original[index]), 0, "Undo \(name)")
            }
            let redo = try await document.redo(id: UUID())
            let redone = try await packets(document, addresses: addresses, materials: materials)
            await renderer.invalidate(redo.affected, documentRevision: redo.revision)
            _ = try await renderer.install(redone, documentRevision: redo.revision)
            for index in cameras.indices {
                let frame = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(frame, expected[index]), 0, "Redo \(name)")
            }
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            print("DISTANT_PREVIEW_FRAMES material=\(name) axis=\(axis) sign=\(sign) frames=20")
        } catch {
            await renderer.finish()
            await reference.finish()
            throw error
        }
        await renderer.finish()
        await reference.finish()
    }

    private func packets(_ document: WorldDocument, addresses: Set<ColumnAddress>, materials: MaterialLibrary) async throws -> [TerrainPacket] {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in addresses { columns[address] = try await document.column(address) }
        return try packets(columns, materials: materials)
    }

    private func packets(_ columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) throws -> [TerrainPacket] {
        try columns.keys.sorted().map { address in
            let column = try XCTUnwrap(columns[address])
            return try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(
                to: TerrainMesher.build(column, neighbors: columns, materials: materials), column: column, neighbors: columns)
        }
    }

    private func pixels(_ renderer: MetalRenderer, texture: any MTLTexture, camera: CameraSnapshot, preview: RenderPreview? = nil) async throws -> [UInt8] {
        var frame = DrawableFrame(texture: texture, camera: camera, preview: preview)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.weatherMode = .clear
        frame.view.clouds = false
        frame.view.distanceFog = false
        let submission = frame
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(submission) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: min(a.count, b.count), by: 4).reduce(0) { count, offset in
            count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }
}
