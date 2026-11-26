import Assets
import Document
import Editing
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class PlacementSurfaceHandoffTests: XCTestCase {
    func testDenseMoveAndAirPasteKeepTerrainUntilTheWholeSurfaceIsReadyAcrossChunkAndSectionSeams() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        for moving in [true, false] {
            for offset in [BlockPosition.zero, .init(x: -17, y: 15, z: -17)] {
                try await verify(moving: moving, offset: offset, materials: materials)
            }
        }
    }

    func testPlacementMaskModeParticipatesInResourceReuseWithoutNewBuffersOrEntityHiding() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [.init(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        var geometry = PreviewGeometry(vertices: [], origin: .zero, changedCells: 1, replacedBlocks: [.zero])
        let entity = Data([1, 2, 3])
        geometry.replacedEntities = [entity]
        geometry.sourceMask = .init(origin: .init(x: -17, y: 0, z: 0), blocks: [.init(x: -17, y: 0, z: 0)])
        let uploaded = try await renderer.prepareEditorPreview(geometry)
        let ready = try XCTUnwrap(uploaded)
        let point = BlockPosition(x: 32, y: 0, z: 0)
        let provisional = ready.placed(at: point, size: .init(repeating: 1), remeshColumns: [], masksTerrain: false)
        let complete = ready.placed(at: point, size: .init(repeating: 1), remeshColumns: [])
        let a = try XCTUnwrap(renderer.resolvePreview(provisional))
        let b = try XCTUnwrap(renderer.resolvePreview(complete))
        let again = try XCTUnwrap(renderer.resolvePreview(provisional))
        XCTAssertEqual(a.mask.count, 0)
        XCTAssertTrue(a.entities.isEmpty)
        XCTAssertEqual(again.mask.count, 0)
        XCTAssertTrue(again.entities.isEmpty)
        XCTAssertGreaterThan(b.mask.count, 0)
        XCTAssertEqual(b.entities, [entity])
        XCTAssertTrue(a.mask.buffer === b.mask.buffer)
        XCTAssertTrue(again.mask.buffer === a.mask.buffer)
        XCTAssertEqual(a.mask.origin, point)
        XCTAssertEqual(a.sourceMaskOrigin, .init(x: -17, y: 0, z: 0))
        await renderer.finish()
    }

    private func verify(moving: Bool, offset: BlockPosition, materials: MaterialLibrary) async throws {
        let source = offset + SIMD3(1, 1, 1)
        let destination = moving ? offset + SIMD3(33, 1, 1) : source
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var states: [BlockPosition: BlockState] = [:]
        for y in 0..<2 {
            for z in 0..<3 {
                for x in 0..<3 { states[offset + SIMD3(x, y, z)] = stone }
            }
        }
        let originals = MeshColumnsFixture.columns(states, around: source)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/placement-surface-" + UUID().uuidString)) { address in
            DocumentSource(
                column: originals[address] ?? ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1])
            )
        }
        let value = BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [moving ? stone : .air], indices: [0], objects: [])
        let captured = moving ? try await document.readSelection(SelectionRequest(selection: value.selection(at: source))) : nil
        let plan = PlacementPlan(clipboard: value, origin: destination, source: captured)
        let proposal = EditProposal.placement(plan)
        let addresses = Set([source.column, destination.column] + source.column.neighbors + destination.column.neighbors)
        let prepared = try await document.prepareEdit(proposal.validatedEdits(), label: "Surface handoff", context: addresses)
        let before = try packets(prepared.before, materials: materials)
        let after = try packets(prepared.after, materials: materials)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let held = expectation(description: "Complete surface upload held")
        let gate = PlacementSurfaceUploadGate(held)
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil { await gate.wait() }
                return try await renderer.prepareEditorPreview(geometry)
            },
            acceptPreview: { ready, change, erasing in
                await renderer.invalidate(change.affected, documentRevision: change.revision)
                await renderer.commitPreview(ready, revision: change.revision, addresses: change.affected, erasing: erasing)
            }
        ) { _ in }
        editing.exportMaterials = materials
        editing.setApplyImmediately(false)
        do {
            _ = await renderer.retain(addresses, revision: 1)
            _ = await reference.retain(addresses, revision: 1)
            _ = try await renderer.install(before, documentRevision: 0)
            _ = try await reference.install(after, documentRevision: 0)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let cameras = [source, destination].map { point in
                let focus = point.vector + SIMD3(repeating: 0.5)
                let eye = focus + SIMD3(3.125, 2.25, 4.375)
                return CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 1, inputAt: nil, orthographicSpan: 4)
            }
            var original: [[UInt8]] = []
            var expected: [[UInt8]] = []
            for camera in cameras {
                original.append(try await pixels(renderer, texture: texture, camera: camera))
                expected.append(try await pixels(reference, texture: texture, camera: camera))
            }
            XCTAssertGreaterThan(difference(original[0], expected[0]), 0)
            editing.replacePreview(proposal, accepting: nil)
            await fulfillment(of: [held], timeout: 10)
            let frame = try XCTUnwrap(editing.presentedPreview)
            let ready = try XCTUnwrap(frame.render)
            XCTAssertTrue(frame.isPlacementBody)
            XCTAssertNotNil(frame.edit?.identifier)
            XCTAssertEqual(ready.placement?.masksTerrain, false)
            let raw = try XCTUnwrap(renderer.resolvePreview(ready))
            XCTAssertEqual(raw.mask.count, 0)
            let pending = try await pixels(renderer, texture: texture, camera: cameras[0], preview: raw)
            XCTAssertEqual(difference(pending, original[0]), 0, "Pending surface changed the original platform")
            let legacy = renderer.resolvePreview(ready.placed(at: destination, size: value.size, remeshColumns: []))
            let broken = try await pixels(renderer, texture: texture, camera: cameras[0], preview: legacy)
            XCTAssertGreaterThan(difference(broken, original[0]), 20, "Legacy hole control did not reproduce")
            XCTAssertGreaterThan(difference(broken, expected[0]), 20, "Legacy hole unexpectedly matches the completed cavity")
            await gate.release()
            await editing.previewWork.wait()
            let complete = try XCTUnwrap(renderer.resolvePreview(editing.presentedPreview?.render))
            XCTAssertFalse(try XCTUnwrap(editing.presentedPreview).isPlacementBody)
            XCTAssertGreaterThan(complete.mask.count, 0)
            for index in cameras.indices {
                let exact = try await pixels(renderer, texture: texture, camera: cameras[index], preview: complete)
                XCTAssertEqual(difference(exact, expected[index]), 0, "Complete surface")
            }
            editing.cancel()
            XCTAssertNil(editing.presentedPreview)
            let cancelled = try await pixels(renderer, texture: texture, camera: cameras[0])
            XCTAssertEqual(difference(cancelled, original[0]), 0)
            editing.replacePreview(proposal, accepting: nil)
            await editing.previewWork.wait()
            let command = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
            editing.apply()
            await editing.waitForAction()
            let acceptedHistory = await document.history()
            XCTAssertEqual(acceptedHistory.entries.first?.commandID, command)
            for index in cameras.indices {
                let accepted = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(accepted, expected[index]), 0, "Accepted surface")
            }
            _ = try await renderer.install(after.filter { $0.address == destination.column }, documentRevision: editing.documentRevision)
            for index in cameras.indices {
                let partial = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(partial, expected[index]), 0, "Partial install")
            }
            _ = try await renderer.install(after.filter { $0.address != destination.column }, documentRevision: editing.documentRevision)
            for index in cameras.indices {
                let installed = try await pixels(renderer, texture: texture, camera: cameras[index])
                XCTAssertEqual(difference(installed, expected[index]), 0, "Complete install")
            }
            let undo = try await document.undo(id: UUID())
            await renderer.invalidate(undo.affected, documentRevision: undo.revision)
            _ = try await renderer.install(before, documentRevision: undo.revision)
            let undone = try await pixels(renderer, texture: texture, camera: cameras[0])
            XCTAssertEqual(difference(undone, original[0]), 0)
            let redo = try await document.redo(id: UUID())
            await renderer.invalidate(redo.affected, documentRevision: redo.revision)
            _ = try await renderer.install(after, documentRevision: redo.revision)
            let redone = try await pixels(renderer, texture: texture, camera: cameras[0])
            XCTAssertEqual(difference(redone, expected[0]), 0)
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            print("PLACEMENT_SURFACE_HANDOFF moving=\(moving) offset=\(offset) legacy_pixels=\(difference(broken, expected[0])) exact_pixels=0")
        } catch {
            await gate.release()
            await editing.finish()
            await renderer.finish()
            await reference.finish()
            throw error
        }
        await gate.release()
        await editing.finish()
        await renderer.finish()
        await reference.finish()
    }

    private func packets(_ columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) throws -> [TerrainPacket] {
        try columns.keys.sorted().map { address in
            let column = try XCTUnwrap(columns[address])
            return TerrainMesher.build(column, neighbors: columns, materials: materials)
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

private actor PlacementSurfaceUploadGate {
    private let began: XCTestExpectation
    private var count = 0
    private var released = false
    private var waiter: CheckedContinuation<Void, Never>?

    init(_ began: XCTestExpectation) { self.began = began }

    func wait() async {
        count += 1
        guard count == 2, !released else { return }
        began.fulfill()
        await withCheckedContinuation { waiter = $0 }
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
