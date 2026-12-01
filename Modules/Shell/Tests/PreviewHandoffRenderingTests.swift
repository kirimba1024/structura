import Assets
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class PreviewHandoffRenderingTests: XCTestCase {
    func testAcceptedBodyWaitsForItsFirstTerrainMeshAndRejectsAnOlderInstallation() async throws {
        let point = BlockPosition(x: 16, y: 0, z: 0)
        let fixture = try await HandoffRenderFixture(focus: point.vector + SIMD3(repeating: 0.5))
        _ = await fixture.renderer.retain([.init(x: 0, z: 0), point.column], revision: 2)
        let empty = await fixture.pixels()
        let preview = fixture.body.placed(at: point)
        let shown = await fixture.pixels(preview: preview)
        await fixture.renderer.invalidate([point.column], documentRevision: 1)
        await fixture.renderer.commitPreview(preview, revision: 1, addresses: [point.column])
        let overlapping = await fixture.pixels(preview: preview, acceptedRevision: 1)
        XCTAssertEqual(fixture.difference(shown, overlapping), 0)

        let next = fixture.body.placed(at: point + SIMD3(3, 0, 0))
        let marked = await fixture.pixels(preview: next)
        let unmarked = await fixture.pixels(preview: next, pending: false)
        XCTAssertGreaterThan(fixture.difference(marked, unmarked), 8)

        let accepted = await fixture.pixels()
        XCTAssertGreaterThan(fixture.difference(empty, accepted), 8)
        XCTAssertEqual(fixture.difference(shown, accepted), 0)
        let pending = await fixture.renderer.pendingPreviewBounds
        XCTAssertEqual(pending, [BlockSelection(point, point)])

        let stale = try await fixture.renderer.install([fixture.packet([], address: point.column)], documentRevision: 0)
        XCTAssertNil(stale)
        let waiting = await fixture.pixels()
        XCTAssertEqual(fixture.difference(accepted, waiting), 0)

        _ = try await fixture.renderer.install([fixture.packet([point], address: point.column)], documentRevision: 1)
        let installed = await fixture.pixels()
        XCTAssertEqual(fixture.difference(accepted, installed), 0)
        let ready = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(ready.isEmpty)
        await fixture.renderer.finish()
    }

    func testMovingHoverCannotReplaceTheAcceptedBodyBeforeTerrainInstallation() async throws {
        let fixture = try await HandoffRenderFixture(focus: SIMD3(3, 0, 0))
        let accepted = BlockPosition.zero
        let body = fixture.body.placed(at: accepted)
        await fixture.renderer.commitPreview(body, revision: 1, addresses: [accepted.column])
        let waiting = await fixture.pixels()
        for x in [4, 6] {
            let point = BlockPosition(x: x, y: 0, z: 0)
            let next = await fixture.pixels(
                preview: fixture.body.placed(at: point), stamps: [BlockSelection(point, point)], kind: .hover, translation: SIMD3(0, 1, 0))
            XCTAssertEqual(fixture.difference(next, waiting), 0)
        }
        _ = try await fixture.renderer.install([fixture.packet([accepted])], documentRevision: 1)
        let installed = await fixture.pixels()
        XCTAssertEqual(fixture.difference(installed, waiting), 0)
        let late = await fixture.pixels(preview: body, acceptedRevision: 1, translation: SIMD3(0, 1, 0))
        XCTAssertEqual(fixture.difference(late, installed), 0)

        let point = BlockPosition(x: 6, y: 0, z: 0)
        let visible = await fixture.pixels(preview: fixture.body.placed(at: point), stamps: [BlockSelection(point, point)], kind: .hover)
        let sameEdit = await fixture.pixels(preview: fixture.body.placed(at: point), stamps: [BlockSelection(point, point)])
        XCTAssertGreaterThan(fixture.difference(visible, installed), 20)
        XCTAssertEqual(fixture.difference(visible, sameEdit), 0)
        await fixture.renderer.finish()
    }

    func testAcceptedBodyWaitsForAnUninstalledColumnAfterOtherColumnsAreReady() async throws {
        let point = BlockPosition(x: 16, y: 0, z: 0)
        let fixture = try await HandoffRenderFixture(focus: point.vector + SIMD3(repeating: 0.5))
        let source = ColumnAddress(x: 0, z: 0)
        _ = await fixture.renderer.retain([source, point.column], revision: 2)
        let empty = await fixture.pixels()
        let preview = fixture.body.placed(at: point)
        await fixture.renderer.invalidate([source, point.column], documentRevision: 1)
        await fixture.renderer.commitPreview(preview, revision: 1, addresses: [source, point.column])
        let accepted = await fixture.pixels()
        XCTAssertGreaterThan(fixture.difference(empty, accepted), 8)

        _ = try await fixture.renderer.install([fixture.packet([])], documentRevision: 1)
        let partial = await fixture.pixels()
        XCTAssertEqual(fixture.difference(accepted, partial), 0)
        let pending = await fixture.renderer.pendingPreviewBounds
        XCTAssertEqual(pending, [BlockSelection(point, point)])

        _ = try await fixture.renderer.install([fixture.packet([point], address: point.column)], documentRevision: 1)
        let installed = await fixture.pixels()
        XCTAssertEqual(fixture.difference(accepted, installed), 0)
        let ready = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(ready.isEmpty)
        await fixture.renderer.finish()
    }

    func testLeavingAnUninstalledColumnReleasesItsAcceptedBody() async throws {
        let point = BlockPosition(x: 16, y: 0, z: 0)
        let fixture = try await HandoffRenderFixture(focus: point.vector + SIMD3(repeating: 0.5))
        let source = ColumnAddress(x: 0, z: 0)
        _ = await fixture.renderer.retain([source, point.column], revision: 2)
        let empty = await fixture.pixels()
        await fixture.renderer.commitPreview(fixture.body.placed(at: point), revision: 1, addresses: [point.column])
        let accepted = await fixture.pixels()
        XCTAssertGreaterThan(fixture.difference(empty, accepted), 8)

        _ = await fixture.renderer.retain([source], revision: 3)
        let released = await fixture.pixels()
        XCTAssertEqual(fixture.difference(empty, released), 0)
        let pending = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(pending.isEmpty)
        _ = await fixture.renderer.retain([source, point.column], revision: 4)
        let returned = await fixture.pixels()
        XCTAssertEqual(fixture.difference(empty, returned), 0)
        await fixture.renderer.finish()
    }

    func testAcceptedEraseKeepsARedMarkerWhileAnotherCursorPreviewIsVisible() async throws {
        let fixture = try await HandoffRenderFixture(showsAcceptedChangeBounds: false)
        let hover = fixture.body.placed(at: .init(x: 8, y: 0, z: 0))
        let base = await fixture.pixels(preview: hover)
        for prepared in [false, true] {
            let revision: UInt64 = prepared ? 2 : 1
            if prepared {
                await fixture.renderer.commitPreview(fixture.body.placed(at: .zero), revision: revision, addresses: [.init(x: 0, z: 0)], erasing: true)
            } else {
                await fixture.renderer.commitPreviewBounds([BlockSelection(.zero, .zero)], revision: revision, addresses: [.init(x: 0, z: 0)], erasing: true)
            }
            let marked = await fixture.pixels(preview: hover)
            var red = 0
            var cyan = 0
            for offset in stride(from: 0, to: marked.count, by: 4) {
                guard (0..<3).contains(where: { abs(Int(marked[offset + $0]) - Int(base[offset + $0])) > 8 }) else { continue }
                let b = Int(marked[offset])
                let g = Int(marked[offset + 1])
                let r = Int(marked[offset + 2])
                if r > g + 20 && r > b + 20 { red += 1 }
                if g > r + 20 && b > r + 20 { cyan += 1 }
            }
            XCTAssertGreaterThan(red, 8)
            XCTAssertEqual(cyan, 0)
            _ = try await fixture.renderer.install([fixture.packet([])], documentRevision: revision)
            let ready = await fixture.pixels(preview: hover)
            XCTAssertEqual(fixture.difference(base, ready), 0)
        }
        await fixture.renderer.finish()
    }

    func testIsolateShowsAcceptedBlocksWithoutAccumulatingCyanBounds() async throws {
        let fixture = try await HandoffRenderFixture(showsAcceptedChangeBounds: false)
        let a = BlockPosition.zero
        let b = BlockPosition(x: 2, y: 0, z: 0)
        let c = BlockPosition(x: 4, y: 0, z: 0)
        let d = BlockPosition(x: 6, y: 0, z: 0)
        _ = try await fixture.renderer.install([fixture.packet([a])], documentRevision: 1)
        let original = await fixture.pixels()
        await fixture.renderer.commitPreviewBounds([BlockSelection(a, b)], revision: 2, addresses: [b.column])
        await fixture.renderer.commitPreviewBounds([BlockSelection(b, c)], revision: 3, addresses: [c.column])
        let waiting = await fixture.pixels()
        XCTAssertEqual(fixture.difference(original, waiting), 0)

        _ = try await fixture.renderer.install([fixture.packet([a, b, c])], documentRevision: 3)
        let terrain = await fixture.pixels()
        XCTAssertGreaterThan(fixture.difference(original, terrain), 8)
        let preview = fixture.body.placed(at: d)
        let shown = await fixture.pixels(preview: preview)
        await fixture.renderer.commitPreview(preview, revision: 4, addresses: [d.column])
        let accepted = await fixture.pixels()
        XCTAssertGreaterThan(fixture.difference(terrain, accepted), 8)
        XCTAssertEqual(fixture.difference(shown, accepted), 0)

        let next = fixture.body.placed(at: .init(x: 8, y: 0, z: 0))
        let nextWithPending = await fixture.pixels(preview: next)
        let nextAlone = await fixture.pixels(preview: next, pending: false)
        XCTAssertEqual(fixture.difference(nextWithPending, nextAlone), 0)

        _ = try await fixture.renderer.install([fixture.packet([a, b, c, d])], documentRevision: 4)
        let installed = await fixture.pixels()
        XCTAssertEqual(fixture.difference(accepted, installed), 0)
        await fixture.renderer.finish()
    }

    func testIsolateRetiresColdEraseFeedbackWhenItsOwnMeshArrives() async throws {
        let fixture = try await HandoffRenderFixture(showsAcceptedChangeBounds: false, usesIsolatedTerrain: true)
        let renderer = fixture.renderer
        let cell = BlockPosition(x: 4, y: 0, z: 0)
        let removal = BlockSelection(cell, cell)
        let eye = fixture.focus + SIMD3(8, 9.5, 17.5)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(fixture.focus - eye)), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: fixture.target, camera: camera)
        frame.isolation = removal
        frame.isolatedTerrain = try await renderer.prepareIsolation([fixture.packet([cell])])
        frame.isolatedTerrainRevision = 0
        frame.time = 0
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        try await SceneCapture.draw(frame, using: renderer)
        let before = SceneCapture.pixels(frame.texture)
        await renderer.commitPreviewBounds([removal], revision: 1, addresses: [cell.column], erasing: true)
        try await SceneCapture.draw(frame, using: renderer)
        let pending = await renderer.pendingPreviewBounds
        XCTAssertEqual(pending, [removal])
        XCTAssertGreaterThan(fixture.difference(before, SceneCapture.pixels(frame.texture)), 0)

        frame.isolatedTerrain = try await renderer.prepareIsolation([fixture.packet([])])
        frame.isolatedTerrainRevision = 1
        try await SceneCapture.draw(frame, using: renderer)
        let ready = await renderer.pendingPreviewBounds
        XCTAssertTrue(ready.isEmpty)
        let installed = SceneCapture.pixels(frame.texture)
        frame.showsPendingEdits = false
        try await SceneCapture.draw(frame, using: renderer)
        XCTAssertEqual(fixture.difference(installed, SceneCapture.pixels(frame.texture)), 0)
        await renderer.finish()
    }

    func testAcceptedBoundsWithoutAPreparedPreviewRemainUntilTheirRevisionIsInstalled() async throws {
        let fixture = try await HandoffRenderFixture()
        let a = BlockSelection(.zero, .init(x: 2, y: 2, z: 2))
        let b = BlockSelection(.init(x: 6, y: 0, z: 0), .init(x: 8, y: 2, z: 2))
        let empty = await fixture.pixels()
        await fixture.renderer.commitPreviewBounds([a], revision: 1, addresses: [a.lower.column])
        await fixture.renderer.commitPreviewBounds([b], revision: 2, addresses: [b.lower.column])
        let pending = await fixture.renderer.pendingPreviewBounds
        XCTAssertEqual(pending, [a, b])
        let marked = await fixture.pixels()
        XCTAssertGreaterThan(fixture.difference(empty, marked), 20)
        _ = try await fixture.renderer.install([fixture.packet([])], documentRevision: 1)
        let partial = await fixture.renderer.pendingPreviewBounds
        XCTAssertEqual(partial, [b])
        _ = try await fixture.renderer.install([fixture.packet([])], documentRevision: 2)
        let ready = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(ready.isEmpty)
        await fixture.renderer.commitPreviewBounds([a], revision: 1, addresses: [a.lower.column])
        let late = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(late.isEmpty)
        await fixture.renderer.finish()
    }

    func testEarlierCopiesStayVisibleAsBoundsWhileTheNextCopyIsActive() async throws {
        let fixture = try await HandoffRenderFixture()
        let a = BlockPosition.zero
        let b = BlockPosition(x: 4, y: 0, z: 0)
        let c = BlockPosition(x: 8, y: 0, z: 0)
        await fixture.renderer.commitPreview(fixture.body.placed(at: a), revision: 1, addresses: [a.column])
        await fixture.renderer.commitPreview(fixture.body.placed(at: b), revision: 2, addresses: [b.column])
        let pending = await fixture.renderer.pendingPreviewBounds
        XCTAssertEqual(pending, [BlockSelection(a, a), BlockSelection(b, b)])
        let current = fixture.body.placed(at: c)
        let withBounds = await fixture.pixels(preview: current)
        let withoutBounds = await fixture.pixels(preview: current, pending: false)
        XCTAssertGreaterThan(fixture.difference(withBounds, withoutBounds), 20)
        _ = try await fixture.renderer.install([fixture.packet([a, b])], documentRevision: 1)
        let partial = await fixture.renderer.pendingPreviewBounds
        XCTAssertEqual(partial, [BlockSelection(b, b)])
        _ = try await fixture.renderer.install([fixture.packet([a, b])], documentRevision: 2)
        let complete = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(complete.isEmpty)
        let installed = await fixture.pixels(preview: current)
        let reference = await fixture.pixels(preview: current, pending: false)
        XCTAssertEqual(fixture.difference(installed, reference), 0)
        await fixture.renderer.commitPreview(fixture.body.placed(at: a), revision: 1, addresses: [a.column])
        let afterLate = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(afterLate.isEmpty)
        await fixture.renderer.finish()
    }

    func testAcceptedEntityPreviewNeverFlashesABlockBoundsMarker() async throws {
        let fixture = try await HandoffRenderFixture()
        let empty = await fixture.pixels()
        let geometry = PreviewGeometry(vertices: [], origin: .init(x: 1, y: 1, z: 1), changedCells: 0, replacedEntities: [Data([1])])
        let prepared = try await fixture.renderer.preparePreview(geometry)
        let preview = try XCTUnwrap(prepared)
        XCTAssertTrue(preview.bounds.isEmpty)
        await fixture.renderer.commitPreview(preview, revision: 1, addresses: [.init(x: 0, z: 0)])
        let pending = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(pending.isEmpty)
        let accepted = await fixture.pixels()
        XCTAssertEqual(fixture.difference(empty, accepted), 0)
        await fixture.renderer.finish()
    }

    func testStrokeBoundsAreVisibleBeforeThereIsAnyDetailedPreview() async throws {
        let fixture = try await HandoffRenderFixture()
        let first = BlockSelection(.zero, .init(x: 2, y: 2, z: 2))
        let second = BlockSelection(.init(x: 6, y: 0, z: 0), .init(x: 8, y: 2, z: 2))
        let empty = await fixture.pixels()
        let coarse = await fixture.pixels(stamps: [first, second])
        XCTAssertGreaterThan(fixture.difference(empty, coarse), 20)
        let pending = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(pending.isEmpty)
        await fixture.renderer.finish()
    }

    func testChangingRetentionAndFinishingReleaseAllAcceptedBounds() async throws {
        let fixture = try await HandoffRenderFixture()
        await fixture.renderer.commitPreview(fixture.body.placed(at: .zero), revision: 1, addresses: [.init(x: 0, z: 0)])
        _ = await fixture.renderer.retain([], revision: 2)
        let released = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(released.isEmpty)
        _ = await fixture.renderer.retain([.init(x: 0, z: 0)], revision: 3)
        _ = try await fixture.renderer.install([fixture.packet([])], documentRevision: 1)
        await fixture.renderer.commitPreview(fixture.body.placed(at: .zero), revision: 2, addresses: [.init(x: 0, z: 0)])
        await fixture.renderer.finish()
        await fixture.renderer.commitPreview(fixture.body.placed(at: .zero), revision: 3, addresses: [.init(x: 0, z: 0)])
        let stopped = await fixture.renderer.pendingPreviewBounds
        XCTAssertTrue(stopped.isEmpty)
    }
}

@MainActor final class HandoffUploadProbe {
    var next: PlacementBodyReadGate?
    var active: PlacementBodyReadGate?
    var clears = 0
    var requests = 0
    func show(_ geometry: PreviewGeometry?, renderer: MetalRenderer) async throws -> PreparedPreview? {
        guard let geometry else {
            clears += 1
            return nil
        }
        requests += 1
        let gate = next
        next = nil
        active = gate
        await gate?.wait()
        active = nil
        return try await renderer.prepareEditorPreview(geometry)
    }
}

@MainActor final class HandoffRenderFixture {
    let renderer: MetalRenderer
    let body: RenderPlacementBody
    let materials: MaterialLibrary
    let target: any MTLTexture
    let allocations = PlacementBodyProbe()
    let focus: SIMD3<Double>

    init(
        focus: SIMD3<Double> = SIMD3(4, 0.5, 0.5),
        materials supplied: MaterialLibrary? = nil,
        showsAcceptedChangeBounds: Bool = true,
        usesIsolatedTerrain: Bool = false,
        geometryAllocator: (@Sendable (UnsafeRawBufferPointer) -> (any MTLBuffer)?)? = nil
    ) async throws {
        self.focus = focus
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let allocations = allocations
        materials = supplied ?? MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(
            device: device, materials: materials, openedAt: 0, showsAcceptedChangeBounds: showsAcceptedChangeBounds, usesIsolatedTerrain: usesIsolatedTerrain,
            geometryAllocator: { data in
                allocations.allocate(data.count)
                if let geometryAllocator { return geometryAllocator(data) }
                return device.makeBuffer(bytes: data.baseAddress!, length: data.count, options: .storageModeShared)
            })
        self.renderer = renderer
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160, height: 120, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let ready = try await renderer.preparePreview(PreviewGeometry.placement(value, at: .zero, materials: materials))
        body = RenderPlacementBody(try XCTUnwrap(ready), size: value.size)
        _ = await renderer.retain([.init(x: 0, z: 0)], revision: 1)
        _ = try await renderer.install([packet([])], documentRevision: 0)
    }

    func packet(_ points: [BlockPosition], address: ColumnAddress = .init(x: 0, z: 0)) -> TerrainPacket {
        var indices = [UInt16](repeating: 0, count: 4096)
        for point in points { indices[point.index] = 1 }
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices)], sourceBytes: 0, fingerprint: 0
        )
        return TerrainMesher.build(column, neighbors: [column.address: column], materials: materials)
    }

    func pixels(
        preview: RenderPreview? = nil, pending: Bool = true, stamps: [BlockSelection] = [], kind: DrawableFrame.PreviewKind = .edit,
        acceptedRevision: UInt64? = nil, translation: SIMD3<Double> = .zero
    ) async -> [UInt8] {
        _ = await render(preview: preview, pending: pending, stamps: stamps, kind: kind, acceptedRevision: acceptedRevision, translation: translation)
        var bytes = [UInt8](repeating: 0, count: target.width * target.height * 4)
        target.getBytes(&bytes, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        return bytes
    }

    func render(
        preview: RenderPreview? = nil, pending: Bool = true, stamps: [BlockSelection] = [], kind: DrawableFrame.PreviewKind = .edit,
        acceptedRevision: UInt64? = nil, translation: SIMD3<Double> = .zero
    ) async -> (wall: Double, gpu: Double) {
        let eye = focus + SIMD3(8, 9.5, 17.5)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: target, camera: camera, preview: preview)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.weatherMode = .clear
        frame.view.clouds = false
        frame.showsPendingEdits = pending
        frame.stampBounds = stamps
        frame.previewKind = kind
        frame.previewAcceptedRevision = acceptedRevision
        frame.previewTranslation = translation
        let began = ProcessInfo.processInfo.systemUptime
        let gpu = await withCheckedContinuation { (done: CheckedContinuation<Double, Never>) in
            Task {
                await renderer.draw(frame) { gpu, error in
                    XCTAssertNil(error)
                    done.resume(returning: gpu)
                }
            }
        }
        return ((ProcessInfo.processInfo.systemUptime - began) * 1000, gpu)
    }

    func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).reduce(0) { result, offset in
            result + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }
}
