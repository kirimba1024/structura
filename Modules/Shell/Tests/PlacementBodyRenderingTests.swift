import Assets
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class PlacementBodyRenderingTests: XCTestCase {
    func testSourceOnlyMaskIsPreparedWithoutGeometryOrDestinationCells() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        var geometry = PreviewGeometry(vertices: [], origin: .zero, changedCells: 0)
        geometry.sourceMask = PreviewGeometry.SourceMask(origin: .init(x: -17, y: 0, z: 3), blocks: [.init(x: -17, y: 0, z: 3)])
        let uploaded = try await renderer.preparePreview(geometry)
        XCTAssertNotNil(uploaded)
        XCTAssertNil(uploaded?.geometry)
        XCTAssertEqual(uploaded?.sourceMaskOrigin, geometry.sourceMask?.origin)
        await renderer.finish()
    }

    func testMovingMaskAndFixedSourceMatchTheReferenceAcrossWorldCoordinates() async throws {
        let cases: [(BlockPosition, BlockPosition)] = [
            (.zero, .init(x: 4, y: 0, z: 0)),
            (.init(x: -17, y: -16, z: -17), .init(x: -12, y: -16, z: -17)),
            (.init(x: -29_999_983, y: 0, z: 0), .init(x: 29_999_979, y: 0, z: 0)),
        ]
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160, height: 120, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        for (source, destination) in cases {
            let all: Set<BlockPosition> = [source, destination, source + SIMD3(0, 2, 3), destination + SIMD3(0, 2, 3)]
            let addresses = Set(all.flatMap { $0.column.neighbors }).union(all.map(\.column))
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            _ = await renderer.retain(addresses, revision: 1)
            _ = await reference.retain(addresses, revision: 1)
            _ = try await renderer.install(packets(all, addresses: addresses, materials: materials), documentRevision: 0)
            var geometry = PreviewGeometry(vertices: [], origin: .zero, changedCells: 1, replacedBlocks: [.zero])
            geometry.sourceMask = PreviewGeometry.SourceMask(origin: source, blocks: [source])
            let uploaded = try await renderer.preparePreview(geometry)
            let ready = try XCTUnwrap(uploaded)
            let body = RenderPlacementBody(ready, size: SIMD3(repeating: 1))
            for (index, position) in [destination, destination + SIMD3(1, 0, 0)].enumerated() {
                let placed = body.placed(at: position)
                XCTAssertTrue(placed.mask.buffer === ready.mask.buffer)
                XCTAssertEqual(placed.sourceMaskOrigin, source)
                let remaining = all.subtracting([source, position])
                _ = try await reference.install(packets(remaining, addresses: addresses, materials: materials), documentRevision: UInt64(index + 1))
                for center in [source, destination] {
                    let actual = await pixels(renderer, target: target, center: center, preview: placed)
                    let expected = await pixels(reference, target: target, center: center)
                    XCTAssertEqual(difference(actual, expected), 0, "\(source) → \(position), camera at \(center)")
                    if index == 0 {
                        let original = await pixels(renderer, target: target, center: center)
                        XCTAssertGreaterThan(difference(actual, original), 20)
                    }
                }
            }
            await renderer.finish()
            await reference.finish()
        }
    }

    private func packets(_ points: Set<BlockPosition>, addresses: Set<ColumnAddress>, materials: MaterialLibrary) -> [TerrainPacket] {
        let palette = [BlockState.air, BlockState(name: "minecraft:stone", properties: [:])]
        var pages: [ColumnAddress: [Int: [UInt16]]] = [:]
        for point in points { pages[point.column, default: [:]][point.section, default: [UInt16](repeating: 0, count: 4096)][point.index] = 1 }
        let columns = Dictionary(
            uniqueKeysWithValues: addresses.map { address in
                let sections = Dictionary(
                    uniqueKeysWithValues: (pages[address] ?? [:]).map { y, indices in (y, SectionPage(y: y, palette: palette, indices: indices)) })
                return (address, ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0))
            })
        return addresses.sorted().map { TerrainMesher.build(columns[$0]!, neighbors: columns, materials: materials) }
    }

    private func pixels(_ renderer: MetalRenderer, target: any MTLTexture, center: BlockPosition, preview: RenderPreview? = nil) async -> [UInt8] {
        let focus = center.vector + SIMD3(0.5, 0.5, 0.5)
        let eye = focus + SIMD3(5, 4, 7)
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
        var bytes = [UInt8](repeating: 0, count: target.width * target.height * 4)
        target.getBytes(&bytes, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        return bytes
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).reduce(0) { result, offset in
            result + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }
}
