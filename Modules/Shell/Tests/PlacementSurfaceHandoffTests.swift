import Assets
import Document
import Editing
import Foundation
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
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
        let provisional = ready.placed(at: point, size: .init(repeating: 1), masksTerrain: false)
        let complete = ready.placed(at: point, size: .init(repeating: 1))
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

    func testIsolateWetSandMovePublishesOneCoherentFramePerCell() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let sandLayer = try XCTUnwrap(materials.layers["sand"])
        let sand = BlockState(name: "minecraft:sand", properties: [:])
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let size = SIMD3(17, 8, 8)
        let source = BlockPosition(x: 13, y: 3, z: 3)
        let first = source + SIMD3(1, 0, 0)
        let superseded = source + SIMD3(2, 0, 0)
        let destination = source + SIMD3(3, 0, 0)
        func index(_ point: BlockPosition) -> Int { point.x + point.z * size.x + point.y * size.x * size.z }
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for x in 11..<size.x {
            for z in 2...4 {
                indices[index(.init(x: x, y: 2, z: z))] = 1
                indices[index(.init(x: x, y: 3, z: z))] = 2
                indices[index(.init(x: x, y: 4, z: z))] = 2
            }
        }
        indices[index(source)] = 3
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: [.air, stone, water, sand], indices: indices, objects: [])
        let file = URL(fileURLWithPath: "/in-memory/isolate-wet-sand.nbt")
        let structure = try StructureSource(value: value, file: file)
        let document = DocumentContent(world: file, structure: structure).document
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let firstExact = expectation(description: "First exact upload held")
        let uploads = IsolateMoveUploads()
        await uploads.holdNext(after: 1, for: firstExact)
        let editing = EditingSession(
            document: document, structure: structure,
            showPreview: { geometry in
                guard let geometry else { return nil }
                let attempt = await uploads.begin(geometry)
                try Task.checkCancellation()
                let ready = try await renderer.prepareEditorPreview(geometry)
                if let ready { await uploads.uploaded(ready, attempt: attempt) }
                return ready
            },
            acceptPreview: { ready, change, erasing in
                await renderer.invalidate(change.affected, documentRevision: change.revision)
                await renderer.commitPreview(ready, revision: change.revision, addresses: change.affected, erasing: erasing)
                await uploads.accepted(ready, change: change)
            }
        ) { _ in }
        addTeardownBlock {
            await uploads.releaseAll()
            await editing.finish()
            await renderer.finish()
        }
        editing.exportMaterials = materials
        editing.setApplyImmediately(false)
        editing.select(BlockSelection(source, source))
        await editing.waitForSelection()
        let initialGeneration = editing.previewGeneration
        _ = await renderer.retain(Set(structure.columns.keys), revision: 1)
        _ = try await renderer.install(packets(structure.columns, materials: materials), documentRevision: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let focus = SIMD3(14.5, 3.6, 3.5)
        let eye = focus + SIMD3(2.125, 4.25, 7.375)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 1, inputAt: nil, orthographicSpan: 7)
        let original = try await pixels(renderer, texture: texture, camera: camera)

        editing.blockTransform.move(first, in: editing)
        await fulfillment(of: [firstExact], timeout: 10)
        let quick = try XCTUnwrap(renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertEqual(quick.origin, first)
        XCTAssertEqual(quick.mask.count, 0)
        XCTAssertTrue(quick.maskedColumns.isEmpty)
        let firstAttempts = await uploads.attempts
        let fastUV = try sandTopUV(XCTUnwrap(firstAttempts.first), at: first, layer: sandLayer)
        let exactUV = try sandTopUV(XCTUnwrap(firstAttempts.last), at: first, layer: sandLayer)
        XCTAssertEqual(fastUV.count, 4)
        XCTAssertEqual(exactUV, fastUV)
        await uploads.release(2)
        await editing.previewWork.wait()
        let exact = try XCTUnwrap(renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertGreaterThan(exact.mask.count, 0)
        let exactFrame = try await pixels(renderer, texture: texture, camera: camera, preview: exact)
        XCTAssertGreaterThan(difference(original, exactFrame), 0)
        let exactIdentity = try XCTUnwrap(editing.presentedPreview?.render?.identity)
        let repeatedGeneration = editing.previewGeneration
        for _ in 0..<8 {
            editing.blockTransform.move(first, in: editing)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
        }
        let repeatedAttempts = await uploads.attempts.count
        XCTAssertEqual(editing.previewGeneration, repeatedGeneration)
        XCTAssertEqual(repeatedAttempts, 2)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, exactIdentity)

        let older = expectation(description: "Superseded upload held")
        await uploads.holdNext(for: older)
        editing.blockTransform.move(superseded, in: editing)
        await fulfillment(of: [older], timeout: 10)
        let olderTask = try XCTUnwrap(editing.previewWork.task)
        XCTAssertEqual(editing.preview?.placement?.origin, superseded)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, exactIdentity)
        XCTAssertFalse(editing.canApplyPreview)
        let held = try XCTUnwrap(renderer.resolvePreview(editing.presentedPreview?.render))
        let heldFrame = try await pixels(renderer, texture: texture, camera: camera, preview: held)
        XCTAssertEqual(difference(heldFrame, exactFrame), 0)

        let latest = expectation(description: "New cell reaches preparation while the old upload is held")
        await uploads.holdNext(for: latest)
        editing.blockTransform.move(destination, in: editing)
        await fulfillment(of: [latest], timeout: 10)
        XCTAssertEqual(editing.preview?.placement?.origin, destination)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, exactIdentity)
        let attempts = await uploads.attempts
        XCTAssertEqual(attempts.count, 4)
        let destinationUV = try sandTopUV(XCTUnwrap(attempts.last), at: destination, layer: sandLayer)
        XCTAssertEqual(destinationUV.count, 4)
        XCTAssertNotEqual(destinationUV, exactUV)
        let requests = editing.previewGeneration - initialGeneration
        XCTAssertEqual(requests, 3)
        editing.blockTransform.finish(in: editing, immediately: true)
        let heldRevision = await document.revision
        XCTAssertEqual(heldRevision, 0)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, exactIdentity)
        await uploads.release(attempts.count)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        await uploads.release(repeatedAttempts + 1)
        await olderTask.value

        let prepared = await uploads.completed
        XCTAssertEqual(prepared.keys.sorted(), [1, 2, 4])
        print("ISOLATE_WET_MOVE requests=\(requests) preparations=\(attempts.count) uploads=\(prepared.count)")
        let current = try XCTUnwrap(prepared[4])
        let receipt = await uploads.receipt
        XCTAssertEqual(receipt?.preview.identity, current.identity)
        let command = try XCTUnwrap(receipt?.command)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.commandID, command)
        let final = try XCTUnwrap(renderer.resolvePreview(current))
        let finalFrame = try await pixels(renderer, texture: texture, camera: camera, preview: final, acceptedRevision: editing.documentRevision)
        XCTAssertGreaterThan(difference(finalFrame, exactFrame), 0)
        let captured = try structure.capture(await document.snapshot())
        indices[index(source)] = 0
        indices[index(destination)] = 3
        let expected = BlockClipboard(dataVersion: value.dataVersion, size: size, palette: value.palette, indices: indices, objects: [])
        XCTAssertTrue(captured.hasSameBlocks(as: expected), "Apply changed the source, target or neighboring water incorrectly")
        let accepted = try await pixels(renderer, texture: texture, camera: camera)
        XCTAssertEqual(difference(accepted, finalFrame), 0)
        let installed = try packets(ClipboardColumns.build(expected), materials: materials)
        _ = try await renderer.install(installed, documentRevision: editing.documentRevision)
        let terrain = try await pixels(renderer, texture: texture, camera: camera)
        XCTAssertEqual(difference(terrain, finalFrame), 0, "Preview must agree with the final water and sand surfaces")
    }

    private func sandTopUV(_ geometry: PreviewGeometry, at point: BlockPosition, layer: UInt16) throws -> [SIMD4<Float>] {
        for start in stride(from: 0, to: geometry.vertices.count, by: 6) where geometry.vertices[start].texture.z == Float(layer) {
            var corners: [SIMD4<Float>] = []
            for index in start..<start + 6 {
                let position = geometry.position(at: index) - point.vector
                guard abs(position.y - 1) < 0.0001, abs(position.x - position.x.rounded()) < 0.0001,
                    abs(position.z - position.z.rounded()) < 0.0001, (0...1).contains(position.x.rounded()), (0...1).contains(position.z.rounded())
                else { break }
                let uv = geometry.vertices[index].texture
                let corner = SIMD4(Float(position.x.rounded()), Float(position.z.rounded()), uv.x, uv.y)
                if !corners.contains(corner) { corners.append(corner) }
            }
            if corners.count == 4 { return corners.sorted { ($0.x, $0.y) < ($1.x, $1.y) } }
        }
        throw WorldError.invalid("The moving sand has no top face at the requested coordinate")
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
            let legacy = renderer.resolvePreview(ready.placed(at: destination, size: value.size))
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

    private func pixels(
        _ renderer: MetalRenderer, texture: any MTLTexture, camera: CameraSnapshot, preview: RenderPreview? = nil, acceptedRevision: UInt64? = nil
    ) async throws -> [UInt8] {
        var frame = DrawableFrame(texture: texture, camera: camera, preview: preview)
        frame.previewAcceptedRevision = acceptedRevision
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

private actor IsolateMoveUploads {
    private(set) var attempts: [PreviewGeometry] = []
    private(set) var completed: [Int: PreparedPreview] = [:]
    private(set) var receipt: (preview: PreparedPreview, command: UUID?)?
    private var gates: [Int: XCTestExpectation] = [:]
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]

    func holdNext(after additionalAttempts: Int = 0, for expectation: XCTestExpectation) {
        gates[attempts.count + 1 + additionalAttempts] = expectation
    }

    func begin(_ geometry: PreviewGeometry) async -> Int {
        attempts.append(geometry)
        let attempt = attempts.count
        if let gate = gates.removeValue(forKey: attempt) {
            gate.fulfill()
            await withCheckedContinuation { waiters[attempt] = $0 }
        }
        return attempt
    }

    func uploaded(_ preview: PreparedPreview, attempt: Int) { completed[attempt] = preview }

    func accepted(_ preview: PreparedPreview, change: DocumentChange) {
        receipt = (preview, change.commandID)
    }

    func release(_ attempt: Int) {
        gates.removeValue(forKey: attempt)
        waiters.removeValue(forKey: attempt)?.resume()
    }

    func releaseAll() {
        gates.removeAll()
        for waiter in waiters.values { waiter.resume() }
        waiters.removeAll()
    }
}
