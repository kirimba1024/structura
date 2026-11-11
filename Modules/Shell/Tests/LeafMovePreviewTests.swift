import Analysis
import Assets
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

@MainActor final class LeafMovePreviewTests: XCTestCase {
    func testSingleBlockMovePreviewMatchesAppliedTerrainBesideDiagonalLeaves() async throws {
        try await verifyMove(
            neighbors: [String](repeating: "birch_leaves[distance=3,persistent=false,waterlogged=false]", count: 5),
            centers: [.init(x: 8, y: 8, z: 8), .init(x: -1, y: 15, z: -1)], materials: ["birch_log", "grass_block"], label: "leaves")
    }

    func testMovePreviewKeepsOtherCutoutModelsAndPartialFacesStable() async throws {
        try await verifyMove(
            neighbors: [
                "short_grass", "dandelion", "grass_block", "oak_stairs[facing=east,half=bottom,shape=straight,waterlogged=false]",
                "oak_slab[type=bottom,waterlogged=false]",
            ],
            centers: [.init(x: -1, y: 15, z: -1)], materials: ["birch_log"], label: "models")
    }

    func testMatchingMaterialAcrossPreviewModesKeepsTheSameSurface() async throws {
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        try await verifyMove(
            neighbors: [String](repeating: "stone", count: 5), centers: [.init(x: -1, y: 15, z: -1)],
            materials: ["stone"], label: "matching", library: materials)
    }

    private func verifyMove(neighbors: [String], centers: [BlockPosition], materials names: [String], label: String, library: MaterialLibrary? = nil)
        async throws
    {
        let materials = try library ?? TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 240, height: 180, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var results: [[String: Any]] = []
        let output = try TestResources.repositoryURL("build/investigations/2026-10-28-leaf-move/captures")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for center in centers {
            for material in names {
                for distance in [0, 2] {
                    let initial = try columns(center: center, material: material, neighbors: neighbors)
                    let addresses = Set(initial.keys)
                    let source = center + SIMD3(-12, 0, 0)
                    let destination = center + SIMD3(0, -distance, 0)
                    let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-leaf-move/" + UUID().uuidString)) { address in
                        initial[address].map { DocumentSource(column: $0, digest: Data([1])) }
                    }
                    let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
                    _ = await renderer.retain(addresses, revision: 1)
                    _ = try await renderer.install(packets(initial, materials: materials), documentRevision: 0)
                    let original = await frames(renderer, target: target, center: center)
                    let editing = EditingSession(document: document, showPreview: { try await renderer.prepareEditorPreview($0) }) { _ in }
                    editing.exportMaterials = materials
                    editing.setApplyImmediately(false)
                    editing.choose(source, extending: false)
                    await editing.waitForSelection()
                    editing.blockTransform.move(destination, in: editing)
                    editing.blockTransform.finish(in: editing)
                    await editing.blockTransform.waitUntilIdle()
                    await editing.previewWork.wait()
                    let preview = try XCTUnwrap(renderer.resolvePreview(editing.presentedPreview?.render), editing.previewFailure ?? editing.previewDetail)
                    let shown = await frames(renderer, target: target, center: center, preview: preview)
                    editing.apply()
                    await editing.waitForAction()
                    await editing.previewWork.wait()
                    let revision = await document.revision
                    XCTAssertEqual(revision, 1)
                    var final: [ColumnAddress: ChunkColumn] = [:]
                    for address in addresses { final[address] = try await document.column(address) }
                    for (address, column) in initial {
                        for (section, page) in column.sections {
                            for index in 0..<4096 where page.palette[Int(page.indices[index])].name.hasSuffix("_leaves") {
                                XCTAssertEqual(
                                    final[address]?.sections[section]?.state(index & 15, index >> 8, index >> 4 & 15), page.palette[Int(page.indices[index])])
                            }
                        }
                    }
                    let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
                    _ = await reference.retain(addresses, revision: 1)
                    _ = try await reference.install(packets(final, materials: materials), documentRevision: revision)
                    let expected = await frames(reference, target: target, center: center)
                    await renderer.invalidate(addresses, documentRevision: revision)
                    await renderer.commitPreview(preview, revision: revision, addresses: addresses)
                    let accepted = await frames(renderer, target: target, center: center)
                    _ = try await renderer.install(packets(final, materials: materials).filter { $0.address == center.column }, documentRevision: revision)
                    let partial = await frames(renderer, target: target, center: center)
                    _ = try await renderer.install(packets(final, materials: materials), documentRevision: revision)
                    let installed = await frames(renderer, target: target, center: center)
                    let stale = try await renderer.install(packets(initial, materials: materials), documentRevision: 0)
                    XCTAssertNil(stale)
                    editing.undo()
                    await editing.waitForAction()
                    var undone: [ColumnAddress: ChunkColumn] = [:]
                    for address in addresses { undone[address] = try await document.column(address) }
                    _ = try await renderer.install(packets(undone, materials: materials), documentRevision: await document.revision)
                    let undo = await frames(renderer, target: target, center: center)
                    editing.redo()
                    await editing.waitForAction()
                    var redone: [ColumnAddress: ChunkColumn] = [:]
                    for address in addresses { redone[address] = try await document.column(address) }
                    _ = try await renderer.install(packets(redone, materials: materials), documentRevision: await document.revision)
                    let redo = await frames(renderer, target: target, center: center)
                    for view in shown.indices {
                        let strong = difference(shown[view], expected[view])
                        let acceptedStrong = difference(accepted[view], expected[view])
                        results.append([
                            "scenario": label, "material": material, "x": center.x, "y": center.y, "z": center.z, "distance": distance, "view": view,
                            "preview_to_final": strong, "accepted_to_final": acceptedStrong, "partial_to_final": difference(partial[view], expected[view]),
                            "installed_to_reference": difference(installed[view], expected[view]), "undo": difference(undo[view], original[view]),
                            "redo": difference(redo[view], expected[view]),
                        ])
                        for (name, pixels) in [("preview", shown[view]), ("final", expected[view])] where view == 0 {
                            var rgba = pixels
                            for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) }
                            try ExportImages.png(rgba, width: target.width, height: target.height).write(
                                to: output.appendingPathComponent("\(label)-\(material)-\(center.x)-\(distance)-\(name).png"))
                        }
                        XCTAssertEqual(strong, 0, "\(material) at \(center), distance \(distance), view \(view)")
                        XCTAssertEqual(acceptedStrong, 0)
                        XCTAssertEqual(difference(partial[view], expected[view]), 0)
                        XCTAssertEqual(difference(installed[view], expected[view]), 0)
                        XCTAssertEqual(difference(undo[view], original[view]), 0)
                        XCTAssertEqual(difference(redo[view], expected[view]), 0)
                    }
                    try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]).write(
                        to: output.appendingPathComponent(label + "-results.json"))
                    await editing.finish()
                    await renderer.finish()
                    await reference.finish()
                }
            }
        }
    }

    private func columns(center: BlockPosition, material: String, neighbors: [String]) throws -> [ColumnAddress: ChunkColumn] {
        let moved = try BlockCatalog.resolve("minecraft:" + material)
        let stone = try BlockCatalog.resolve("minecraft:stone")
        let palette: [BlockState] = [.air, moved, stone] + (try neighbors.map { try BlockCatalog.resolve("minecraft:" + $0) })
        var cells: [BlockPosition: UInt16] = [center + SIMD3(-12, 0, 0): 1]
        for (index, offset) in [SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(1, 1, 1), SIMD3(0, 1, 1), SIMD3(-1, 0, 1)].enumerated() {
            cells[center + offset] = UInt16(index + 3)
        }
        cells[center + SIMD3(1, 1, -1)] = 2
        var pages: [ColumnAddress: [Int: [UInt16]]] = [:]
        for (point, id) in cells { pages[point.column, default: [:]][point.section, default: [UInt16](repeating: 0, count: 4096)][point.index] = id }
        var columns: [ColumnAddress: ChunkColumn] = [:]
        let nearby = Set(cells.keys.flatMap { $0.column.neighbors }).union(cells.keys.map(\.column))
        for address in nearby {
            var decoded: [Int: SectionPage] = [:]
            for (y, indices) in pages[address] ?? [:] { decoded[y] = SectionPage(y: y, palette: palette, indices: indices) }
            columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: decoded, sourceBytes: 0, fingerprint: 1)
        }
        return columns
    }

    private func packets(_ columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) -> [TerrainPacket] {
        columns.keys.sorted().map { TerrainMesher.build(columns[$0]!, neighbors: columns, materials: materials) }
    }

    private func frames(_ renderer: MetalRenderer, target: any MTLTexture, center: BlockPosition, preview: RenderPreview? = nil) async -> [[UInt8]] {
        let focus = center.vector + SIMD3<Double>(0.5, 0.5, 0.5)
        var result: [[UInt8]] = []
        for direction in [SIMD3<Float>(0.8, 0.4, 1), SIMD3(0.85, 0.42, 1), SIMD3(-0.8, 0.4, -1)] {
            let eye = focus + SIMD3<Double>(simd_normalize(direction)) * 8
            let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 4 / 3, inputAt: nil)
            var frame = DrawableFrame(texture: target, camera: camera, preview: preview)
            frame.time = 0
            frame.view.animatedTextures = false
            frame.view.weatherMode = .clear
            frame.view.clouds = false
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await renderer.draw(frame) { _, error in
                        XCTAssertNil(error)
                        done.resume()
                    }
                }
            }
            var pixels = [UInt8](repeating: 0, count: target.width * target.height * 4)
            target.getBytes(&pixels, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
            result.append(pixels)
        }
        return result
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).reduce(0) { count, offset in
            count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }
}
