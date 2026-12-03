import Assets
import Diagnostics
import Foundation
import Meshing
import Metal
import QuartzCore
import RenderStyle
import Voxel
import WorldModel
import XCTest
import simd

@testable import Rendering

@MainActor final class SurfaceOrderRenderingTests: XCTestCase {
    func testMixedBlendPlanMatchesIndependentFaceSortingAcrossColumnsAndEqualDepths() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let buffer = try XCTUnwrap(device.makeBuffer(length: 4, options: .storageModeShared))
        let addresses = [ColumnAddress(x: -2, z: 1), .init(x: 0, z: -1), .init(x: 1, z: 2)]
        for sourceCount in [1, 3, 9] {
            let inputs = (0..<sourceCount).map { source -> BlendPlan.Input in
                var depths: [Float] = []
                var batches: [(column: ColumnAddress, range: Range<Int>)] = []
                for (column, address) in addresses.enumerated() {
                    let first = depths.count
                    let count = 257 + source * 3 + column
                    depths.append(contentsOf: (0..<count).map { Float(4096 - ($0 * sourceCount + source) / 5) })
                    batches.append((address, first..<depths.count))
                }
                let draw = BlendDraw(
                    buffer: buffer, count: depths.count, cpuMilliseconds: 0, depths: depths, batches: batches)
                return .init(draw: draw, rank: source % 3, owner: .init(x: source % 2, z: -source))
            }
            for parallel in [false, true] {
                let columns = BlendColumnOrder(eye: .init(-17, 12, 23), forward: .init(0.6, -0.2, -0.7), parallel: parallel)
                let expected = inputs.enumerated().flatMap { source, input in
                    input.draw.batches.flatMap { batch in batch.range.map { (source: source, index: $0, column: batch.column) } }
                }.sorted { a, b in
                    if a.column != b.column { return columns.precedes(a.column, b.column) }
                    let first = inputs[a.source]
                    let second = inputs[b.source]
                    if first.draw.depths[a.index] != second.draw.depths[b.index] { return first.draw.depths[a.index] > second.draw.depths[b.index] }
                    if first.rank != second.rank { return first.rank < second.rank }
                    if first.owner != second.owner { return first.owner < second.owner }
                    if a.source != b.source { return a.source < b.source }
                    return a.index < b.index
                }
                let actual = BlendPlan.ordered(inputs, columns: columns).flatMap { segment in
                    segment.range.map { SIMD2(segment.source, $0) }
                }
                XCTAssertEqual(actual, expected.map { SIMD2($0.source, $0.index) })
                XCTAssertTrue(BlendPlan.ordered([], columns: columns).isEmpty)
            }
        }
    }

    func testOffscreenFacesCannotReverseTransparentColumnOrder() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: library(), openedAt: 0)
        let target = try target(device)
        let near = packet(opaque: [], blend: [quad(texture: 1, z: 0), quad(texture: 0, z: 0, y: 200)], maximumY: 201)
        let far = TerrainPacket(
            address: .init(x: 0, z: 1), opaque: [], translucent: [quad(texture: 0, z: 0)], minimumY: 0, maximumY: 1,
            sourceFingerprint: 0, approximateStates: [])
        let terrain = try await renderer.prepareIsolation([near, far])
        for span: Float? in [nil, 2] {
            var scene = frame(target, terrain: terrain, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0.5), span: span)
            scene.isolation = .init(.init(x: -1, y: -1, z: -1), .init(x: 3, y: 201, z: 19))
            let image = await pixels(renderer, scene)
            let center = (target.width / 2 + target.height / 2 * target.width) * 4
            XCTAssertGreaterThan(Int(image[center]), Int(image[center + 2]) + 10)
        }
        await renderer.finish()
    }

    func testLegacyWaterBackfacesMatchPreviewWhileNativeBlendStillCulls() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = library()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try target(device)
        let empty = try await renderer.prepareIsolation([])
        for surface in [BlockSurface.legacyTranslucent, .translucent] {
            let q = quad(texture: 0, z: 0, surface: surface)
            let terrain = try await renderer.prepareIsolation([packet(opaque: [], blend: [q])])
            let face = try SurfaceMesh.unpack(q, offset: .zero, models: [])
            let selection = try SelectionModel.build(.init(faces: [face], limitations: []), materials: materials)
            let ready = try await renderer.preparePreview(.init(vertices: selection.translucent, origin: .zero, changedCells: 1))
            let preview = try XCTUnwrap(ready)
            for back in [false, true] {
                for reference in [false, true] {
                    var scene = frame(target, terrain: empty, eye: .init(0.5, 0.5, back ? 2 : -2), center: .init(0.5, 0.5, 0), span: 2)
                    scene.referenceTerrain = reference
                    scene.view.faceShading = true
                    let sky = await pixels(renderer, scene)
                    scene.isolatedTerrain = terrain
                    let world = await pixels(renderer, scene)
                    scene.isolatedTerrain = empty
                    scene.preview = preview
                    let review = await pixels(renderer, scene)
                    XCTAssertEqual(changed(world, review), 0, "\(surface) back=\(back) reference=\(reference)")
                    if back && surface == .translucent {
                        XCTAssertEqual(changed(world, sky), 0)
                    } else {
                        XCTAssertGreaterThan(changed(world, sky), 0)
                    }
                }
            }
        }
        await renderer.finish()
    }

    func testTransparentPreviewBetweenWorldFacesMatchesAppliedTerrain() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = library()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try target(device)
        let world = try await renderer.prepareIsolation([packet(opaque: [], blend: [quad(texture: 0, z: 2), quad(texture: 1, z: 0)])])
        let selection = try SelectionModel.build(.init(faces: [face(texture: 3, z: 1)], limitations: []), materials: materials)
        let preview = try await renderer.preparePreview(.init(vertices: selection.translucent, origin: .zero, changedCells: 1))
        var scene = frame(target, terrain: world, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0.5))
        scene.preview = preview
        let reviewed = await pixels(renderer, scene)
        scene.preview = nil
        scene.isolatedTerrain = try await renderer.prepareIsolation([
            packet(opaque: [], blend: [quad(texture: 0, z: 2), quad(texture: 3, z: 1), quad(texture: 1, z: 0)])
        ])
        let final = await pixels(renderer, scene)
        XCTAssertEqual(changed(reviewed, final), 0)
        await renderer.finish()
    }

    func testStationaryMixedTerrainMatchesFreshFramesAcrossSmallCameraMoves() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = library()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try target(device)
        let world = packet(opaque: [], blend: [quad(texture: 0, z: 0)])
        let terrain = try await renderer.prepareIsolation([world])
        let base = face(texture: 3, z: 0)
        let shifted = SurfaceFace(
            points: base.points.map { $0 + SIMD3(0.25, 0, 0) }, uv: Array(base.uv), texture: base.texture,
            color: base.color, material: base.material)
        let selection = try SelectionModel.build(.init(faces: [shifted], limitations: []), materials: materials)
        let geometry = PreviewGeometry(vertices: selection.translucent, origin: .zero, changedCells: 1)
        let preview = try await renderer.preparePreview(geometry)
        let referencePreview = try await reference.preparePreview(geometry)
        var distinct: [[UInt8]] = []
        for x in [0.5, 0.5, 0.5, 0.75, 0.75, 0.5] {
            var scene = frame(target, terrain: terrain, eye: .init(x, 0.5, -2), center: .init(0.625, 0.5, 0))
            scene.preview = preview
            let actual = await pixels(renderer, scene)
            scene.isolatedTerrain = try await reference.prepareIsolation([world])
            scene.preview = referencePreview
            let expected = await pixels(reference, scene)
            XCTAssertEqual(changed(actual, expected), 0)
            if distinct.isEmpty || distinct.last != actual { distinct.append(actual) }
        }
        XCTAssertGreaterThan(distinct.count, 1)
        await renderer.finish()
        await reference.finish()
    }

    func testTwoOverlappingBlendFacesMatchDirectEntryAfterCrossingTheirOrderBoundary() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: library(), openedAt: 0)
        let target = try target(device)
        let quads: [TerrainQuad] = [(UInt32(6), UInt32(7), UInt32(0)), (7, 8, 1)].map { x, z, layer in
            TerrainQuad(
                position: RenderPackPosition(x, 4, z),
                surface: layer | 4 << RenderTerrainFaceShift | BlockSurface.translucent.rawValue << RenderTerrainKindShift,
                tint: 0xffff_ffff, shape: RenderPackMergedShape(4, 1, 0))
        }
        let source = packet(opaque: [], blend: quads, minimumY: 4, maximumY: 5)
        let terrain = try await renderer.prepareIsolation([source])
        func scene(_ x: Double, terrain: IsolatedTerrain) -> DrawableFrame {
            var value = frame(target, terrain: terrain, eye: .init(x, 4.5, 4), center: .init(9.2, 4.5, 7.5))
            value.isolation = .init(.init(x: 0, y: 0, z: 0), .init(x: 15, y: 8, z: 15))
            return value
        }
        let first = await pixels(renderer, scene(11.75, terrain: terrain))
        let moved = await pixels(renderer, scene(12.25, terrain: terrain))
        let fresh = try await renderer.prepareIsolation([source])
        let direct = await pixels(renderer, scene(12.25, terrain: fresh))
        XCTAssertEqual(changed(moved, direct), 0)
        let i = (target.width / 2 + target.height / 2 * target.width) * 4
        XCTAssertGreaterThan(first[i + 2], first[i])
        XCTAssertGreaterThan(direct[i], direct[i + 2])
        await renderer.finish()
    }

    func testReplacementMaskExcludesCoveredTerrainFromTheSubmittedBlendWork() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = library()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try target(device)
        let terrain = try await renderer.prepareIsolation([packet(opaque: [], blend: [quad(texture: 1, z: 0)])])
        let selection = try SelectionModel.build(.init(faces: [face(texture: 0, z: 0)], limitations: []), materials: materials)
        let preview = try await renderer.preparePreview(
            .init(vertices: selection.translucent, origin: .zero, changedCells: 1, replacedBlocks: [.zero]))
        var scene = frame(target, terrain: terrain, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0.5))
        scene.preview = preview
        let reviewed = await pixels(renderer, scene)
        let profiles = await renderer.liveMetrics()
        XCTAssertEqual(profiles.first?.quads, 1)
        scene.preview = nil
        scene.isolatedTerrain = try await renderer.prepareIsolation([packet(opaque: [], blend: [quad(texture: 0, z: 0)])])
        let applied = await pixels(renderer, scene)
        XCTAssertEqual(changed(reviewed, applied), 0)
        await renderer.finish()
    }

    func testColumnPartitionOrderIsTransitiveAcrossNegativeAndPositiveCoordinates() {
        let addresses = (-2...2).flatMap { x in (-2...2).map { ColumnAddress(x: x, z: $0) } }
        for parallel in [false, true] {
            for eye in [SIMD3<Double>(-17, 20, -7), SIMD3(23, -10, 40)] {
                let order = BlendColumnOrder(eye: eye, forward: .init(0.7, -0.2, -0.6), parallel: parallel)
                let sorted = addresses.sorted(by: order.precedes)
                for i in sorted.indices {
                    XCTAssertFalse(order.precedes(sorted[i], sorted[i]))
                    for j in sorted.indices where j > i { XCTAssertTrue(order.precedes(sorted[i], sorted[j])) }
                }
                XCTAssertEqual(addresses.reversed().sorted(by: order.precedes), sorted)
            }
        }
    }

    func testObjectsCardsAndPreviewsSortDepthAndKeepCoincidentLayersWithoutRebuildingGeometry() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = library()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try target(device)
        for layered in [false, true] {
            var faces = [face(texture: 0, z: layered ? 0.5 : 1), face(texture: 1, z: layered ? 0.5 : 0)]
            if layered { faces[1].layer = 1 }
            var baseline: [[UInt8]] = []
            for inverse in [false, true] {
                let input = inverse ? Array(faces.reversed()) : faces
                let objects = input.map { f in
                    ObjectQuad(points: Array(f.points), uv: Array(f.uv), surface: f.material).textured(UInt16(f.texture)).layered(f.layer)
                }
                let packet = TerrainPacket(
                    address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [],
                    objects: objects)
                let terrain = try await renderer.prepareIsolation([packet])
                let selection = try SelectionModel.build(.init(faces: input, limitations: []), materials: materials)
                let model = try await renderer.prepareModel(selection)
                let preview = try await renderer.preparePreview(.init(vertices: selection.translucent, origin: .zero, changedCells: 1))
                let empty = try await renderer.prepareIsolation([])
                XCTAssertGreaterThan(model.byteCount, selection.translucent.count * MemoryLayout<PreviewVertex>.stride)
                var images: [[UInt8]] = []
                for (view, eye) in [SIMD3<Double>(0.5, 0.5, -2), SIMD3(0.5, 0.5, 3)].enumerated() {
                    let scene = frame(target, terrain: terrain, eye: eye, center: .init(0.5, 0.5, 0.5))
                    let world = await pixels(renderer, scene)
                    let card = await modelPixels(
                        renderer, .init(texture: target, eye: SIMD3<Float>(eye), center: .init(0.5, 0.5, 0.5), aspect: 4 / 3, animatedTextures: false),
                        model: model)
                    var review = frame(target, terrain: empty, eye: eye, center: .init(0.5, 0.5, 0.5))
                    review.preview = preview
                    let reviewed = await pixels(renderer, review)
                    XCTAssertEqual(changed(world, card), 0, "World/card layer\(layered), view\(view)")
                    XCTAssertEqual(changed(world, reviewed), 0, "World/preview layer\(layered), view\(view)")
                    let center = (target.width / 2 + target.height / 2 * target.width) * 4
                    let blue = layered || view == 0
                    XCTAssertGreaterThan(Int(world[center + (blue ? 0 : 2)]), Int(world[center + (blue ? 2 : 0)]) + 10)
                    images += [world, card, reviewed]
                }
                if inverse {
                    for index in images.indices { XCTAssertEqual(changed(baseline[index], images[index]), 0, "Reversed input\(index), layer\(layered)") }
                } else {
                    baseline = images
                }
            }
        }
        await renderer.finish()
    }

    func testOpaquePreviewWritesDepthBeforeExistingWorldBlendAndMatchesAppliedTerrain() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: library(), openedAt: 0)
        let target = try target(device)
        let blue = quad(texture: 1, z: 0)
        let green = quad(texture: 2, z: 1, surface: .opaque)
        let existing = try await renderer.prepareIsolation([packet(opaque: [], blend: [blue])])
        var destination = face(texture: 2, z: 1)
        destination.material = .init(alpha: .opaque, singleSided: true)
        let model = try SelectionModel.build(.init(faces: [destination], limitations: []), materials: library())
        let preview = try await renderer.preparePreview(.init(vertices: model.opaque, origin: .zero, changedCells: 1))
        var shown = frame(target, terrain: existing, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0.5))
        shown.preview = preview
        let reviewed = await pixels(renderer, shown)
        let applied = try await renderer.prepareIsolation([packet(opaque: [green], blend: [blue])])
        shown.preview = nil
        shown.isolatedTerrain = applied
        let final = await pixels(renderer, shown)
        XCTAssertEqual(changed(reviewed, final), 0)
        let center = (target.width / 2 + target.height / 2 * target.width) * 4
        XCTAssertGreaterThan(Int(reviewed[center]), Int(reviewed[center + 1]) + 80)
        await renderer.finish()
    }

    func testBlendPreviewBehindWorldBlendMatchesAppliedTerrain() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = library()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try target(device)
        let blue = quad(texture: 1, z: 0)
        let red = quad(texture: 0, z: 1)
        let existing = try await renderer.prepareIsolation([packet(opaque: [], blend: [blue])])
        let selection = try SelectionModel.build(.init(faces: [face(texture: 0, z: 1)], limitations: []), materials: materials)
        let preview = try await renderer.preparePreview(.init(vertices: selection.translucent, origin: .zero, changedCells: 1))
        var shown = frame(target, terrain: existing, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0.5))
        shown.preview = preview
        let reviewed = await pixels(renderer, shown)
        shown.preview = nil
        shown.isolatedTerrain = try await renderer.prepareIsolation([packet(opaque: [], blend: [blue, red])])
        let applied = await pixels(renderer, shown)
        XCTAssertEqual(changed(reviewed, applied), 0)
        let center = (target.width / 2 + target.height / 2 * target.width) * 4
        XCTAssertGreaterThan(Int(reviewed[center]), Int(reviewed[center + 2]) + 10)
        await renderer.finish()
    }

    func testLargeMergedFacesAtHighYKeepTheSamePerspectiveAndOrthographicOrdering() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: library(), openedAt: 0)
        let target = try target(device)
        var baseline: [[UInt8]] = []
        for y in [0, 5000] {
            let parts = [quad(texture: 0, z: 1, y: Int32(y), merged: true), quad(texture: 1, z: 0, y: Int32(y), merged: true)]
            var images: [[UInt8]] = []
            for span: Float? in [nil, 20] {
                for inverse in [false, true] {
                    let p = packet(opaque: [], blend: inverse ? Array(parts.reversed()) : parts, minimumY: y, maximumY: y + 16)
                    let terrain = try await renderer.prepareIsolation([p])
                    let camera = CameraSnapshot(
                        position: .init(8, Double(y) + 8, -20), forward: .init(0, 0, 1), aspect: 4 / 3, inputAt: nil, orthographicSpan: span)
                    var shown = frame(target, terrain: terrain, eye: camera.position, center: .init(8, Double(y) + 8, 0.5), span: span)
                    shown.isolation = .init(.init(x: -1, y: y - 1, z: -1), .init(x: 17, y: y + 17, z: 3))
                    let image = await pixels(renderer, shown)
                    if inverse { XCTAssertEqual(changed(images.last!, image), 0) }
                    images.append(image)
                    let center = (target.width / 2 + target.height / 2 * target.width) * 4
                    XCTAssertGreaterThan(Int(image[center]), Int(image[center + 2]) + 10)
                }
            }
            if y == 0 { baseline = images } else { for index in images.indices { XCTAssertEqual(changed(baseline[index], images[index]), 0, "HighY\(index)") } }
        }
        await renderer.finish()
    }

    func testTransparencyAllocationIsBudgetedAndTheOrderBuffersAreReusedAcrossFrameSlots() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = library()
        let quads = (0..<8192).map { index in
            TerrainQuad(
                position: RenderPackPosition(UInt32(index & 15), Int32(index >> 8) - 16, UInt32(index >> 4 & 15)),
                surface: UInt32(index & 1) | 4 << RenderTerrainFaceShift | BlockSurface.translucent.rawValue << RenderTerrainKindShift, tint: 0xffff_ffff,
                shape: 0)
        }
        let p = packet(opaque: [], blend: quads, minimumY: -16, maximumY: 16)
        let insufficient = try MetalRenderer(device: device, materials: materials, openedAt: 0, byteLimit: p.byteCount)
        do {
            _ = try await insufficient.prepareIsolation([p])
            XCTFail("Sorting allocations must fit the same rendering budget")
        } catch { XCTAssertTrue(error.localizedDescription.contains("memory")) }
        await insufficient.finish()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try target(device)
        let began = CACurrentMediaTime()
        let terrain = try await renderer.prepareIsolation([p])
        let bytes = terrain.byteCount
        XCTAssertGreaterThan(bytes, p.byteCount)
        var cpu: [Double] = []
        var gpu: [Double] = []
        var firstExact = Double(0)
        for index in 0..<6 {
            let draw = frame(target, terrain: terrain, eye: .init(8, 12, -24), center: .init(8, 0, 8))
            let result = await measuredPixels(renderer, draw)
            if index == 0 { firstExact = (CACurrentMediaTime() - began) * 1000 }
            gpu.append(result.gpu)
            cpu.append(await renderer.lastTransparencySortCPU)
        }
        let profiles = await renderer.liveMetrics()
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            var result: [String: Any] = [
                "quads": quads.count, "packet_bytes": p.byteCount, "resident_with_order_bytes": bytes, "sort_cpu_ms": cpu, "gpu_ms": gpu,
                "first_exact_after_packet_ms": firstExact,
                "geometry_rebuilt_per_frame": false, "world_slots": RenderingResources.frameSlots,
            ]
            if let encoding = profiles.compactMap(\.encodingCPUP95).max() { result["encoding_cpu_p95_ms"] = encoding }
            try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("surface-d-memory.json"))
        }
        await renderer.finish()
    }

    func testFrameSlotsKeepIndependentOrdersAndCameraSideReversesBlendOrder() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = library()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let red = face(texture: 0, z: 1)
        let selection = try SelectionModel.build(.init(faces: [red, face(texture: 1, z: 0)], limitations: []), materials: materials)
        let model = try await renderer.prepareModel(selection)
        let order = try XCTUnwrap(model.blendOrder)
        let target = try target(device)
        var camera = CameraFrame(right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: .init(0, 0, 1, 0), projection: .init(1, 1, 0.05, 0))
        let first = try XCTUnwrap(order.ordered(slot: 0, origin: .init(-0.5, -0.5, 4), camera: camera))
        let before = Array(UnsafeBufferPointer(start: first.buffer.contents().assumingMemoryBound(to: UInt32.self), count: first.count))
        camera.forward.z = -1
        let turned = try XCTUnwrap(order.ordered(slot: 1, origin: .init(-0.5, -0.5, 4), camera: camera))
        XCTAssertEqual(Array(UnsafeBufferPointer(start: turned.buffer.contents().assumingMemoryBound(to: UInt32.self), count: turned.count)), before)
        let second = try XCTUnwrap(order.ordered(slot: 1, origin: .init(-0.5, -0.5, -5), camera: camera))
        let after = Array(UnsafeBufferPointer(start: first.buffer.contents().assumingMemoryBound(to: UInt32.self), count: first.count))
        let other = Array(UnsafeBufferPointer(start: second.buffer.contents().assumingMemoryBound(to: UInt32.self), count: second.count))
        XCTAssertEqual(before, after)
        XCTAssertEqual(before, Array(other.reversed()))
        for (index, z) in [Float(-4), 5].enumerated() {
            let image = await modelPixels(
                renderer,
                .init(
                    texture: target, eye: .init(0.5, 0.5, z), center: .init(0.5, 0.5, 0.5), aspect: 4 / 3,
                    animatedTextures: false, time: 0), model: model)
            let center = (target.width / 2 + target.height / 2 * target.width) * 4
            XCTAssertGreaterThan(Int(image[center + (index == 0 ? 0 : 2)]), Int(image[center + (index == 0 ? 2 : 0)]) + 10)
        }
        await renderer.finish()
    }

    private func library() -> MaterialLibrary {
        let values: [(String, [UInt8])] = [
            ("red", [255, 0, 0, 128]), ("blue", [0, 0, 255, 128]), ("green", [0, 80, 0, 255]), ("green-glass", [0, 255, 0, 128]),
        ]
        return MaterialLibrary(textures: values.map { TexturePixels(name: $0.0, rgba: Array(repeating: $0.1, count: 256).flatMap { $0 }) }, layers: [:])
    }

    private func face(texture: Int, z: Float) -> SurfaceFace {
        SurfaceFace(
            points: [.init(1, 0, z), .init(0, 0, z), .init(0, 1, z), .init(1, 1, z)], uv: [.zero, .zero, .zero, .zero], texture: texture,
            color: .init(repeating: 1), material: .init(alpha: .blend, cutoff: 0))
    }

    private func quad(texture: UInt32, z: UInt32, y: Int32 = 0, surface: BlockSurface = .translucent, merged: Bool = false) -> TerrainQuad {
        TerrainQuad(
            position: RenderPackPosition(0, y, z), surface: texture | 4 << RenderTerrainFaceShift | surface.rawValue << RenderTerrainKindShift,
            tint: 0xffff_ffff, shape: merged ? RenderPackMergedShape(16, 16, 0) : 0)
    }

    private func packet(opaque: [TerrainQuad], blend: [TerrainQuad], minimumY: Int = 0, maximumY: Int = 2) -> TerrainPacket {
        .init(
            address: .init(x: 0, z: 0), opaque: opaque, translucent: blend, minimumY: minimumY, maximumY: maximumY, sourceFingerprint: 0, approximateStates: [])
    }

    private func target(_ device: any MTLDevice) throws -> any MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160, height: 120, mipmapped: false)
        d.storageMode = .shared
        d.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: d))
    }

    private func frame(_ target: any MTLTexture, terrain: IsolatedTerrain, eye: SIMD3<Double>, center: SIMD3<Double>, span: Float? = nil) -> DrawableFrame {
        var value = DrawableFrame(
            texture: target,
            camera: CameraSnapshot(position: eye, forward: SIMD3<Float>(simd_normalize(center - eye)), aspect: 4 / 3, inputAt: nil, orthographicSpan: span))
        value.isolation = .init(.init(x: -1, y: -1, z: -1), .init(x: 3, y: 3, z: 3))
        value.isolatedTerrain = terrain
        value.view.savedLighting = false
        value.view.distanceFog = false
        value.view.faceShading = false
        value.view.ambientOcclusion = false
        value.view.weatherMode = .clear
        value.view.clouds = false
        value.view.animatedTextures = false
        value.time = 0
        return value
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async -> [UInt8] {
        await measuredPixels(renderer, frame).pixels
    }

    private func measuredPixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async -> (pixels: [UInt8], gpu: Double) {
        let gpu = await withCheckedContinuation { (done: CheckedContinuation<Double, Never>) in
            Task {
                await renderer.draw(frame) { gpu, error in
                    XCTAssertNil(error)
                    done.resume(returning: gpu)
                }
            }
        }
        return (read(frame.texture), gpu)
    }

    private func modelPixels(_ renderer: MetalRenderer, _ frame: ModelFrame, model: RenderModel) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                let submitted = await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }) { done.resume() }
                XCTAssertTrue(submitted)
            }
        }
        return read(frame.texture)
    }

    private func read(_ texture: any MTLTexture) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&result, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return result
    }

    private func changed(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).filter { i in (0..<3).contains { abs(Int(a[i + $0]) - Int(b[i + $0])) > 8 } }.count
    }
}
