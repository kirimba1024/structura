import Assets
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@MainActor final class IsolationBoundaryTests: XCTestCase {
    func testWorldCutMatchesASeparateStructureFromAboveBelowAndEverySide() async throws {
        let y =
            Int(
                ProcessInfo.processInfo.environment["TEST_RUNNER_STRUCTURA_ISOLATION_AUDIT_Y"] ?? ProcessInfo.processInfo.environment[
                    "STRUCTURA_ISOLATION_AUDIT_Y"] ?? "") ?? 99
        let bounds = BlockSelection(.init(x: -63, y: y, z: -405), .init(x: -57, y: y + 8, z: -392))
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let document: WorldDocument
        if let path = ProcessInfo.processInfo.environment["TEST_RUNNER_STRUCTURA_ISOLATION_AUDIT_WORLD"]
            ?? ProcessInfo.processInfo.environment["STRUCTURA_ISOLATION_AUDIT_WORLD"]
        {
            let backing = DocumentPersistence.world(URL(fileURLWithPath: path))
            document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/isolation-audit")) { try backing.source($0) }
        } else {
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(16, 32, 32), palette: [try BlockCatalog.resolve("stone")], indices: Array(repeating: 0, count: 16384),
                objects: [])
            let columns = try ClipboardColumns.build(value, at: .init(x: -64, y: 96, z: -416))
            document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/isolation-boundary")) { address in
                columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
            }
        }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let editing = EditingSession(document: document, showIsolation: { try await renderer.prepareEditorIsolation($0) }) { _ in }
        editing.exportMaterials = materials
        await editing.refreshStatus()
        editing.select(bounds)
        editing.isolation = bounds
        await editing.isolationWork.wait()
        let isolated = try XCTUnwrap(renderer.resolveIsolation(editing.isolatedTerrain), editing.statusModel.message)
        let value = try await document.readSelection(bounds)
        guard value.indices.contains(where: { $0 != BlockClipboard.omitted && !value.palette[Int($0)].isAir }) else {
            throw WorldError.invalid("The source cut is now empty; choose a nonempty audit area")
        }
        let columns = try ClipboardColumns.build(value, at: bounds.lower)
        let packets = try columns.values.map { column -> TerrainPacket in
            var packet = TerrainMesher.build(column, neighbors: columns, materials: materials)
            if let objects = materials.objects { packet = try ObjectMesher(library: objects, materials: materials).attach(to: packet, column: column) }
            return packet
        }
        let reference = try await renderer.prepareIsolation(packets)
        var uncut: [ColumnAddress: ChunkColumn] = [:]
        for address in bounds.columns { uncut[address] = try await document.column(address) }
        _ = await renderer.retain(Set(uncut.keys), revision: 1)
        _ = try await renderer.install(uncut.values.map { TerrainMesher.build($0, neighbors: uncut, materials: materials) }, documentRevision: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 192, height: 192, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        for direction in [
            SIMD3(1.0, 0, 0), SIMD3(-1.0, 0, 0), SIMD3(0.0, 1, 0.001), SIMD3(0.0, -1, 0.001), SIMD3(0.0, 0, 1), SIMD3(0.0, 0, -1), SIMD3(1.0, -1, 1),
        ] {
            let eye = center + simd_normalize(direction) * 25
            let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(center - eye)), aspect: 1, inputAt: nil)
            var images: [[Bool]] = []
            let geometries: [IsolatedTerrain?] = [nil, reference, isolated]
            for geometry in geometries {
                var frame = DrawableFrame(texture: texture, camera: camera)
                frame.isolation = bounds
                frame.isolatedTerrain = geometry
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task {
                        await renderer.draw(frame) { _, error in
                            XCTAssertNil(error)
                            done.resume()
                        }
                    }
                }
                var pixels = [UInt8](repeating: 0, count: 192 * 192 * 4)
                texture.getBytes(&pixels, bytesPerRow: 192 * 4, from: MTLRegionMake2D(0, 0, 192, 192), mipmapLevel: 0)
                let background = Array(pixels[0..<4])
                images.append(stride(from: 0, to: pixels.count, by: 4).map { Array(pixels[$0..<$0 + 4]) != background })
            }
            XCTAssertFalse(images[0].contains(true), "A pending isolate must not show the clipped world")
            XCTAssertEqual(images[1], images[2], "World cut differs from the separate structure from " + String(describing: direction))
            XCTAssertTrue(images[2].contains(true), "Empty view from " + String(describing: direction))
        }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        await editing.finish()
        await renderer.finish()
    }

    func testTransientSourceCancellationRetriesOnceAndRetargetingClearsTheOldGeometry() async throws {
        let source = IsolationReadSource(failures: 1)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/isolation-retry")) { try await source.read($0) }
        let editing = EditingSession(document: document, showIsolation: { try await renderer.prepareEditorIsolation($0) }) { _ in }
        editing.exportMaterials = materials
        editing.isolation = BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 2, y: 2, z: 2))
        await editing.isolationWork.wait()
        await editing.isolationWork.wait()
        XCTAssertNotNil(editing.isolatedTerrain, editing.statusModel.message)
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 2)
        editing.isolation = BlockSelection(.init(x: 3, y: 3, z: 3), .init(x: 4, y: 4, z: 4))
        XCTAssertNil(editing.isolatedTerrain)
        await editing.isolationWork.wait()
        XCTAssertNotNil(editing.isolatedTerrain)
        editing.isolation = nil
        XCTAssertNil(editing.isolatedTerrain)
        await editing.finish()
        await renderer.finish()
    }

    func testEnteringIsolateUsesTheDocumentSnapshotInsteadOfADelayedInspectorView() async throws {
        let source = IsolationReadSource(failures: 0)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/isolation-baseline")) { try await source.read($0) }
        let editing = EditingSession(document: document, showIsolation: { try await renderer.prepareEditorIsolation($0) }) { _ in }
        editing.exportMaterials = materials
        await editing.refreshStatus()
        let outside = BlockPosition(x: 8, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(outside, outside), with: .air, id: UUID())
        editing.isolation = BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 2, y: 2, z: 2))
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationMask?.additions, [])
        let added = BlockPosition(x: 9, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(added, added), with: .air, id: UUID())
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationMask?.additions, [added])
        await editing.finish()
        await renderer.finish()
    }

    func testUnknownOrIncompleteSourceCannotBecomeAnEmptyIsolatedChunk() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        for incomplete in [false, true] {
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/isolation-unknown")) { address in
                if !incomplete { return nil }
                return DocumentSource(
                    column: ChunkColumn(
                        address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, generationStatus: "minecraft:noise"),
                    digest: Data([1]))
            }
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            let editing = EditingSession(document: document, showIsolation: { try await renderer.prepareEditorIsolation($0) }) { _ in }
            editing.exportMaterials = materials
            editing.isolation = BlockSelection(.zero, .init(x: 1, y: 1, z: 1))
            await editing.isolationWork.wait()
            XCTAssertNil(editing.isolatedTerrain)
            XCTAssertTrue(editing.statusModel.message.contains("fully available"), editing.statusModel.message)
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            await editing.finish()
            await renderer.finish()
        }
    }

    func testRepeatedExternalCancellationStopsAfterTheSingleRetry() async {
        let source = IsolationReadSource(failures: 100)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/isolation-retry-limit")) { try await source.read($0) }
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        editing.isolation = BlockSelection(.zero, .init(x: 1, y: 1, z: 1))
        await editing.isolationWork.wait()
        await editing.isolationWork.wait()
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 2)
        XCTAssertFalse(editing.isolationWork.running)
        XCTAssertTrue(editing.statusModel.message.contains("stable source"), editing.statusModel.message)
        await editing.finish()
    }
}

private actor IsolationReadSource {
    let failures: Int
    private(set) var attempts = 0
    init(failures: Int) { self.failures = failures }
    func read(_ address: ColumnAddress) throws -> DocumentSource? {
        attempts += 1
        if attempts <= failures { throw CancellationError() }
        guard address == ColumnAddress(x: 0, z: 0) else { return nil }
        let page = SectionPage(y: 0, palette: [.init(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 4096))
        return DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
    }
}
