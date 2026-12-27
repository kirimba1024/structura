import Assets
import Document
import Editing
import Foundation
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@MainActor final class CursorFollowFixture {
    let editing: EditingSession
    let renderer: MetalRenderer
    let allocations = PlacementBodyProbe()
    let reads = BrushPathPreviewCounter()

    init(gate: BrushPathReadGate? = nil, unavailable: Set<ColumnAddress> = [], immediate: Bool = false, farFloor: Int = 4) throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let allocations = allocations
        let reads = reads
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(
            device: device, materials: materials, openedAt: 0,
            geometryAllocator: { data in
                allocations.allocate(data.count)
                return device.makeBuffer(bytes: data.baseAddress!, length: data.count, options: .storageModeShared)
            })
        self.renderer = renderer
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-follow/" + UUID().uuidString)) { address in
            reads.record()
            if address.x >= 8, let gate { await gate.wait() }
            guard !unavailable.contains(address) else { return nil }
            let floor = address.x >= 8 ? farFloor : 0
            var indices = [UInt16](repeating: 0, count: 4096)
            for z in 0..<16 { for x in 0..<16 { indices[floor * 256 + z * 16 + x] = 1 } }
            let column = ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices)], sourceBytes: 0,
                fingerprint: 0)
            return DocumentSource(column: column, digest: Data([1]))
        }
        editing = EditingSession(
            document: document, showPreview: { try await renderer.prepareEditorPreview($0) },
            acceptPreview: { render, change, erasing in
                await renderer.commitPreview(render, revision: change.revision, addresses: change.affected, erasing: erasing)
            }
        ) { _ in }
        editing.exportMaterials = materials
        editing.setApplyImmediately(immediate)
        editing.retainClipboard(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(43, 22, 28), palette: [.air, .init(name: "minecraft:stone", properties: [:])],
                indices: (0..<43 * 22 * 28).map { $0 % 11 == 0 ? 0 : 1 }, objects: []))
        editing.paste(followCursor: true)
    }

    func warm() async {
        await editing.previewWork.wait()
        editing.trackPlacement(ray(2))
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
    }

    func ray(_ x: Int) -> BlockRay { BlockRay(origin: SIMD3(Double(x) + 0.5, 40, 0.5), direction: SIMD3(0, -1, 0)) }

    func finish() async {
        await editing.finish()
        await renderer.finish()
    }
}
