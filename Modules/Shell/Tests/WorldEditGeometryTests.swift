import Assets
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import Streaming
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorldEditGeometryTests: XCTestCase {
    func testEraseCancelApplyUndoRedoKeepExactFacesAcrossChunkAndSectionBoundaries() async throws {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: world) }
        let cells: [BlockPosition: UInt16] = [
            .init(x: -1, y: 15, z: 2): 0, .init(x: 0, y: 15, z: 2): 1,
            .init(x: 0, y: 16, z: 2): 0, .init(x: 5, y: 19, z: 7): 2,
        ]
        try write(cells, to: world)
        let files = try FileManager.default.contentsOfDirectory(at: world.appendingPathComponent("region"), includingPropertiesForKeys: nil)
        let originalFiles = try Dictionary(uniqueKeysWithValues: files.map { ($0, try Data(contentsOf: $0)) })
        let materials = MaterialLibrary(
            textures: ["stone", "dirt", "gold_block"].map {
                TexturePixels(name: $0, rgba: [UInt8](repeating: 255, count: 1024))
            }, layers: ["stone": 0, "dirt": 1, "gold_block": 2])
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let cache = TerrainCache(directory: world.appendingPathComponent("mesh-cache"), memoryLimit: 1 << 20, diskLimit: 1 << 20)
        let products = TerrainProducts(world: world, materials: materials, cache: cache, store: store)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = materials
        do {
            try await verify(cells, document: document, products: products, world: world, materials: materials, renderer: renderer)
            let before = await document.snapshot()
            XCTAssertFalse(EditorCommand.apply.enabled(in: editing))
            EditorCommand.apply.perform(in: editing)
            let initial = await document.status()
            XCTAssertEqual(initial.revision, 0)
            let point = BlockPosition(x: 0, y: 15, z: 2)
            editing.select(BlockSelection(point, point))
            editing.propose(erase: true)
            await editing.previewWork.wait()
            XCTAssertTrue(EditorCommand.cancel.enabled(in: editing))
            XCTAssertNotNil(editing.preview)
            EditorCommand.cancel.perform(in: editing)
            await editing.previewWork.wait()
            XCTAssertNil(editing.preview)
            let cancelled = await document.status()
            XCTAssertFalse(cancelled.canUndo)
            try await verify(cells, document: document, products: products, world: world, materials: materials, renderer: renderer)
            editing.propose(erase: true)
            await editing.previewWork.wait()
            XCTAssertTrue(EditorCommand.apply.enabled(in: editing))
            EditorCommand.apply.perform(in: editing)
            await editing.waitForAction()
            var erased = cells
            erased[point] = nil
            try await verify(erased, document: document, products: products, world: world, materials: materials, renderer: renderer, previous: before)
            let applied = await document.snapshot()
            XCTAssertEqual(editing.statusModel.history.entries.count, 1)
            EditorCommand.undo.perform(in: editing)
            await editing.waitForAction()
            try await verify(cells, document: document, products: products, world: world, materials: materials, renderer: renderer, previous: applied)
            EditorCommand.redo.perform(in: editing)
            await editing.waitForAction()
            try await verify(erased, document: document, products: products, world: world, materials: materials, renderer: renderer, previous: before)
            for (file, bytes) in originalFiles { XCTAssertEqual(try Data(contentsOf: file), bytes) }
            let stats = await cache.statistics()
            XCTAssertGreaterThan(stats.memoryHits, 0)
            XCTAssertNil(stats.warning)
        } catch {
            await renderer.finish()
            await editing.finish()
            await products.finish()
            await cache.stop()
            throw error
        }
        await renderer.finish()
        await editing.finish()
        await products.finish()
        await cache.stop()
    }

    private func verify(
        _ cells: [BlockPosition: UInt16], document: WorldDocument, products: TerrainProducts, world: URL, materials: MaterialLibrary,
        renderer: MetalRenderer, previous: DocumentView? = nil
    ) async throws {
        let view = await document.snapshot()
        let addresses = [ColumnAddress(x: -1, z: 0), ColumnAddress(x: 0, z: 0)]
        var cached: [TerrainPacket] = []
        for address in addresses {
            let prepared = try await products.prepare(address, using: view, previous: previous)
            cached.append(try XCTUnwrap(prepared).packet)
        }
        let fresh = TerrainProducts(world: world, materials: materials, store: WorldStore(world: world))
        var rebuilt: [TerrainPacket] = []
        for address in addresses {
            let prepared = try await fresh.prepare(address, using: view)
            rebuilt.append(try XCTUnwrap(prepared).packet)
        }
        await fresh.finish()
        let expected = faces(cells)
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(coverage(cached), expected, "Cached mesh does not match the edited cells")
        XCTAssertEqual(coverage(rebuilt), expected, "Clean mesh does not match the edited cells")
        XCTAssertTrue(cached.allSatisfy { $0.translucent.isEmpty })
        XCTAssertTrue(zip(cached, rebuilt).allSatisfy { pair in pair.0.hasSameRenderGeometry(as: pair.1) })
        let cachedPixels = try await render(cached, with: renderer)
        let freshPixels = try await render(rebuilt, with: renderer)
        XCTAssertEqual(cachedPixels, freshPixels)
        for (point, layer) in cells {
            let column = try await document.column(point.column)
            XCTAssertEqual(
                column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15).name,
                ["minecraft:stone", "minecraft:dirt", "minecraft:gold_block"][Int(layer)])
        }
    }

    private func render(_ packets: [TerrainPacket], with renderer: MetalRenderer) async throws -> Data {
        let size = 96
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: .init(0, 15.5, -3), forward: .init(0, 0, 1), aspect: 1, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.isolation = BlockSelection(.init(x: -16, y: 0, z: 0), .init(x: 15, y: 31, z: 15))
        frame.isolatedTerrain = try await renderer.prepareIsolation(packets)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        try await renderer.renderTexture(frame)
        var pixels = Data(count: size * size * 4)
        pixels.withUnsafeMutableBytes { buffer in
            texture.getBytes(buffer.baseAddress!, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        }
        return pixels
    }

    private func faces(_ cells: [BlockPosition: UInt16]) -> Set<String> {
        let offsets = [SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]
        var result = Set<String>()
        for (point, layer) in cells {
            for (face, offset) in offsets.enumerated() where cells[point + offset] == nil {
                result.insert("\(point.x),\(point.y),\(point.z):\(face):\(layer)")
            }
        }
        return result
    }

    private func coverage(_ packets: [TerrainPacket]) -> Set<String> {
        var result = Set<String>()
        var count = 0
        for packet in packets {
            for quad in packet.opaque {
                let face = Int(quad.surface >> 16 & 7)
                let layer = quad.surface & 65535
                let x = packet.address.x * 16 + Int(quad.position & 255)
                let y = Int(quad.position >> 8 & 65535) - 2048
                let z = packet.address.z * 16 + Int(quad.position >> 24)
                let merged = quad.shape & 0x8000_0000 != 0
                let width = merged ? Int(quad.shape & 15) + 1 : 1
                let height = merged ? Int(quad.shape >> 4 & 15) + 1 : 1
                for v in 0..<height {
                    for u in 0..<width {
                        let px = x + (face < 2 ? 0 : u)
                        let py = y + (face < 2 || face > 3 ? v : 0)
                        let pz = z + (face < 2 ? u : face < 4 ? v : 0)
                        result.insert("\(px),\(py),\(pz):\(face):\(layer)")
                        count += 1
                    }
                }
            }
        }
        XCTAssertEqual(result.count, count, "Duplicate unit faces")
        return result
    }

    private func write(_ cells: [BlockPosition: UInt16], to world: URL) throws {
        let palette = [BlockState.air] + ["minecraft:stone", "minecraft:dirt", "minecraft:gold_block"].map { BlockState(name: $0, properties: [:]) }
        var chunks: [ColumnAddress: Data] = [:]
        for address in [ColumnAddress(x: -1, z: 0), ColumnAddress(x: 0, z: 0)] {
            var sections: [NBT] = []
            for y in [0, 1] {
                var indices = [UInt16](repeating: 0, count: 4096)
                for (point, layer) in cells where point.column == address && point.section == y { indices[point.index] = layer + 1 }
                let page = SectionPage(y: y, palette: palette, indices: indices)
                sections.append(.compound(["Y": .byte(Int8(y)), "block_states": AnvilWriter.blockStates(page)]))
            }
            chunks[address] = try NBTWriter.encode(
                .compound([
                    "DataVersion": .int(3955), "xPos": .int(Int32(address.x)), "zPos": .int(Int32(address.z)),
                    "Status": .string("minecraft:full"), "sections": .list(type: 10, sections), "block_entities": .list(type: 10, []),
                ]))
        }
        try AnvilWriter.write(chunks, to: world.appendingPathComponent("region"))
    }
}
