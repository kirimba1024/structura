import Analysis
import Assets
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class EntityPreviewTests: XCTestCase {
    private static let materials = Result { () throws -> MaterialLibrary in
        return try TestResources.java1211Materials()
    }

    private func entity(_ id: String, _ uuid: Int32, at x: Double, passengers: [NBT] = []) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + id), "UUID": .ints([0, 0, 0, uuid]),
            "Pos": .list(type: 6, [.double(x), .double(2), .double(4.5)]),
        ]
        if !passengers.isEmpty { fields["Passengers"] = .list(type: 10, passengers) }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)]), dataVersion: 3955).first)
    }

    func testMovePreviewReplacesOnlySourceMeshAndCancelRestoresIt() async throws {
        let materials = try Self.materials.get()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let sheep = try entity("sheep", 1, at: 4.5)
        let neighbor = try entity("sheep", 2, at: 6.5)
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [sheep, neighbor])
        let moved = try EntityTree.translated([sheep.data], by: SIMD3(4, 0, 0))
        let patch = EntityPatch(before: [sheep.data], after: moved, scoped: false, selected: true)
        let bounds = BlockSelection(BlockPosition(x: 4, y: 2, z: 4), BlockPosition(x: 8, y: 2, z: 4))
        let edit = RegionEdit(selection: bounds, patchingEntities: patch)
        let preview = try await PreviewGeometryFixture.build([edit], columns: [address: column], materials: materials)
        let sourceKey = try EntityTree.digest(EntityTree.renderNode(sheep.data))
        XCTAssertEqual(preview.replacedEntities, try Set([sourceKey, EntityTree.digest(EntityTree.renderNode(moved[0]))]))
        XCTAssertEqual(column.entities, [sheep, neighbor])
        let empty = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
        XCTAssertEqual(packet.entityRanges.count, 2)
        let cached = try TerrainPacketCodec.decode(
            XCTUnwrap(TerrainPacketCodec.encode(packet)), address: address, layerCount: materials.textures.count, modelCount: materials.models?.quads.count ?? 0
        )
        XCTAssertEqual(cached.entityRanges, packet.entityRanges)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain([address], revision: 1)
        _ = await reference.retain([address], revision: 1)
        _ = try await renderer.install([cached], documentRevision: 0)
        var expected = packet
        expected.objects = Array(packet.objects[packet.entityRanges[1].quads])
        expected.entityRanges = []
        _ = try await reference.install([expected], documentRevision: 0)
        let baseline = try await pixels(renderer, device: device, bounds: bounds)
        let prepared = try await renderer.preparePreview(preview)
        let referencePreview = try await reference.preparePreview(preview)
        let replaced = try await pixels(renderer, device: device, bounds: bounds, preview: prepared)
        let expectedPixels = try await pixels(reference, device: device, bounds: bounds, preview: referencePreview)
        XCTAssertEqual(replaced, expectedPixels)
        XCTAssertNotEqual(replaced, baseline)
        _ = try await renderer.install([cached], documentRevision: 1)
        let installed = try await pixels(renderer, device: device, bounds: bounds, preview: prepared)
        XCTAssertEqual(replaced, installed)
        let stale = try await pixels(renderer, device: device, bounds: bounds, preview: prepared)
        XCTAssertEqual(replaced, stale)
        let cancelled = try await pixels(renderer, device: device, bounds: bounds)
        XCTAssertEqual(baseline, cancelled)
        await renderer.finish()
        await reference.finish()
    }

    func testPassengerRemovalKeepsVehicleAndOtherPassengerMeshes() async throws {
        let materials = try Self.materials.get()
        let first = try entity("sheep", 1, at: 4.5)
        let second = try entity("cow", 2, at: 4.5)
        let boat = try entity("boat", 3, at: 4.5, passengers: [first.data, second.data])
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0,
            entities: try WorldEntity.read(.list(type: 10, [boat.data])))
        let bounds = BlockSelection(BlockPosition(x: 4, y: 2, z: 4), BlockPosition(x: 4, y: 2, z: 4))
        let edit = RegionEdit(selection: bounds, patchingEntities: EntityPatch(before: [first.data], after: [], scoped: false, selected: true))
        let preview = try await PreviewGeometryFixture.build([edit], columns: [column.address: column], materials: materials)
        let passengerKey = try EntityTree.renderKey(column.entities[1])
        XCTAssertNotEqual(passengerKey, try EntityTree.digest(first.data))
        XCTAssertEqual(preview.replacedEntities, [passengerKey])
        XCTAssertEqual(preview.changedCells, 1)
        XCTAssertTrue(preview.vertices.allSatisfy { $0.texture.w == 1 })
        let invalid = EntityMeshRange(key: Data(repeating: 0, count: 32), quads: 4..<8)
        var packet = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        packet.entityRanges = [invalid]
        XCTAssertThrowsError(
            try TerrainPacketCodec.decode(XCTUnwrap(TerrainPacketCodec.encode(packet)), address: column.address, layerCount: materials.textures.count))
    }

    func testCommittedMoveKeepsOneModelUntilBothColumnsAreInstalled() async throws {
        let materials = try Self.materials.get()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let source = try entity("sheep", 1, at: 4.5)
        let moved = try XCTUnwrap(WorldEntity.read(.list(type: 10, EntityTree.translated([source.data], by: SIMD3(16, 0, 0)))).first)
        let plan = EntityTransformPlan(before: source, after: moved, label: "Move sheep")
        let preview = try EntityPreview.build(before: plan.before, after: plan.after, materials: materials)
        let addresses: Set<ColumnAddress> = [.init(x: 0, z: 0), .init(x: 1, z: 0)]
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let mesher = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials)
        func packet(_ address: ColumnAddress, _ entities: [WorldEntity]) throws -> TerrainPacket {
            let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
            return try mesher.attach(
                to: TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: []),
                column: column)
        }
        _ = await renderer.retain(addresses, revision: 1)
        _ = try await renderer.install([packet(.init(x: 0, z: 0), [source]), packet(.init(x: 1, z: 0), [])], documentRevision: 0)
        let original = try await pixels(renderer, device: device, bounds: plan.selection, showsBounds: false, eye: SIMD3(12, 10, -12))
        let prepared = try await renderer.preparePreview(preview.geometry)
        let render = try XCTUnwrap(prepared)
        let shown = try await pixels(renderer, device: device, bounds: plan.selection, showsBounds: false, eye: SIMD3(12, 10, -12), preview: render)
        XCTAssertFalse(shown == original)
        await renderer.commitPreview(render, revision: 1, addresses: addresses)
        let committed = try await pixels(renderer, device: device, bounds: plan.selection, showsBounds: false, eye: SIMD3(12, 10, -12))
        XCTAssertTrue(committed == shown)
        _ = try await renderer.install([packet(.init(x: 1, z: 0), [moved])], documentRevision: 1)
        let partial = try await pixels(renderer, device: device, bounds: plan.selection, showsBounds: false, eye: SIMD3(12, 10, -12))
        XCTAssertEqual(partial, committed)
        _ = try await renderer.install([packet(.init(x: 0, z: 0), [])], documentRevision: 1)
        let installed = try await pixels(renderer, device: device, bounds: plan.selection, showsBounds: false, eye: SIMD3(12, 10, -12))
        let expected = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await expected.retain(addresses, revision: 1)
        _ = try await expected.install([packet(.init(x: 0, z: 0), []), packet(.init(x: 1, z: 0), [moved])], documentRevision: 1)
        let reference = try await pixels(expected, device: device, bounds: plan.selection, showsBounds: false, eye: SIMD3(12, 10, -12))
        XCTAssertTrue(installed == reference)
        await expected.finish()
        await renderer.finish()
    }

    func testEntityPreviewMatchesTheGeneralPreviewAndMeasuresPreparation() async throws {
        let materials = try Self.materials.get()
        let source = try entity("sheep", 1, at: 4.5)
        var oldSeconds = 0.0
        var newSeconds = 0.0
        for distance in [1, 8, 32, 128] {
            let moved = try XCTUnwrap(WorldEntity.read(.list(type: 10, EntityTree.translated([source.data], by: SIMD3(Double(distance), 0, 0)))).first)
            let plan = EntityTransformPlan(before: source, after: moved, label: "Move sheep")
            let columns = Dictionary(
                uniqueKeysWithValues: plan.selection.columns.map { address in
                    (
                        address,
                        ChunkColumn(
                            address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0,
                            entities: address == (try? EntityTree.block(source.data).column) ? [source] : [])
                    )
                })
            let expected = try await PreviewGeometryFixture.build(plan.edits(), columns: columns, materials: materials).destinationOnly()
            let actual = try EntityPreview.build(before: plan.before, after: plan.after, materials: materials)
            XCTAssertEqual(actual.geometry.vertices.count, expected.vertices.count)
            for (a, b) in zip(actual.geometry.vertices, expected.vertices) {
                XCTAssertLessThan(
                    simd_length(
                        SIMD3(a.position.x, a.position.y, a.position.z) + SIMD3<Float>(actual.geometry.origin.vector)
                            - SIMD3(b.position.x, b.position.y, b.position.z) - SIMD3<Float>(expected.origin.vector)), 0.0001)
                XCTAssertEqual(a.texture, b.texture)
                XCTAssertEqual(a.color, b.color)
            }
            for _ in 0..<10 {
                let start = ProcessInfo.processInfo.systemUptime
                _ = try await PreviewGeometryFixture.build(plan.edits(), columns: columns, materials: materials).destinationOnly()
                _ = try EntityShape.build(moved, materials: materials)
                let middle = ProcessInfo.processInfo.systemUptime
                _ = try EntityPreview.build(before: plan.before, after: plan.after, materials: materials)
                let end = ProcessInfo.processInfo.systemUptime
                oldSeconds += middle - start
                newSeconds += end - middle
            }
        }
        print("ENTITY_PREVIEW 40 moves: general \(oldSeconds*1000) ms, entity \(newSeconds*1000) ms, ratio \(oldSeconds/newSeconds)")
        #if DEBUG
            let configuration = "debug"
        #else
            let configuration = "release"
        #endif
        let result: [String: Any] = [
            "configuration": configuration, "moves": 40, "general_path": "document-preparation", "general_ms": oldSeconds * 1000,
            "entity_ms": newSeconds * 1000, "ratio": oldSeconds / newSeconds,
        ]
        try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]).write(
            to: URL(fileURLWithPath: "/tmp/structura-entity-preview-\(configuration).json"))
    }

    func testEntityPreviewSuppressesBothTreesWhenMovingPassengers() throws {
        let materials = try Self.materials.get()
        let passenger = try entity("sheep", 1, at: 4.5)
        let boat = try entity("boat", 2, at: 4.5, passengers: [passenger.data])
        let moved = try XCTUnwrap(WorldEntity.read(.list(type: 10, EntityTree.translated([boat.data], by: SIMD3(16, 0, 0)))).first)
        let preview = try EntityPreview.build(before: boat, after: moved, materials: materials)
        let before = try EntityTree.renderEntities([boat.data])
        let after = try EntityTree.renderEntities([moved.data])
        XCTAssertEqual(preview.geometry.replacedEntities, try Set((before + after).map(EntityTree.renderKey)))
        XCTAssertEqual(preview.geometry.replacedEntities.count, 4)
        XCTAssertNotNil(preview.shape)
    }

    func testRemovalPreviewSuppressesOriginalPlantAndCancelRestoresIt() async throws {
        let materials = try Self.materials.get()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let palette = [BlockState.air, BlockState(name: "minecraft:short_grass", properties: [:])]
        let point = BlockPosition(x: 6, y: 2, z: 4)
        let address = point.column
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: palette, indices: indices)], sourceBytes: 0, fingerprint: 0)
        let bounds = BlockSelection(point, point)
        let edit = RegionEdit(selection: bounds, state: .air)
        let geometry = try await PreviewGeometryFixture.build([edit], columns: [address: column], materials: materials)
        XCTAssertEqual(geometry.replacedBlocks, [point])
        XCTAssertTrue(geometry.vertices.allSatisfy { $0.texture.w == 1 })
        let packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain([address], revision: 1)
        _ = try await renderer.install([packet], documentRevision: 0)
        let before = try await pixels(renderer, device: device, bounds: bounds)
        let prepared = try await renderer.preparePreview(geometry)
        let referencePreview = try await reference.preparePreview(geometry)
        let preview = try await pixels(renderer, device: device, bounds: bounds, preview: prepared)
        let expected = try await pixels(reference, device: device, bounds: bounds, preview: referencePreview)
        XCTAssertEqual(preview, expected)
        XCTAssertNotEqual(preview, before)
        let cancelled = try await pixels(renderer, device: device, bounds: bounds)
        XCTAssertEqual(cancelled, before)
        await renderer.finish()
        await reference.finish()
    }

    func testPreviewCellMaskHandlesCollisionsNegativePositionsAndSparseGroups() throws {
        let origin = BlockPosition(x: -30_000_000, y: -64, z: 30_000_000)
        let points = (0..<1000).map { i in origin + SIMD3(i % 17, i / 17 % 19, -i / 323) }
        let mask = try PreviewCellMask(points + points, origin: origin)
        XCTAssertLessThanOrEqual(mask.slots.count, points.count * 4)
        for point in points { XCTAssertTrue(mask.contains(point)) }
        XCTAssertFalse(mask.contains(origin + SIMD3(100, 100, 100)))
        XCTAssertFalse(try PreviewCellMask([], origin: origin).contains(origin))
    }

    func testChickenHeadAttachmentsRotateTogetherAroundTheSamePivot() throws {
        let models = try XCTUnwrap(Self.materials.get().objects)
        let model = try XCTUnwrap(models.creatures["chicken"])
        let root = try XCTUnwrap(models.parts[model.layer])
        XCTAssertNil(root.children["beak"])
        XCTAssertNil(root.children["red_thing"])
        let head = try XCTUnwrap(root.children["head"])
        XCTAssertNotNil(head.children["beak"])
        XCTAssertNotNil(head.children["red_thing"])
        let flat = NBT.compound(["id": .string("minecraft:chicken"), "Rotation": .list(type: 5, [.float(0), .float(0)])])
        let tilted = NBT.compound(["id": .string("minecraft:chicken"), "Rotation": .list(type: 5, [.float(0), .float(45)])])
        let original = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: flat))
        let turned = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: tilted))
        for name in ["beak", "red_thing"] {
            let before = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: flat))
            let after = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: tilted))
            let localBefore = simd_inverse(original) * before
            let localAfter = simd_inverse(turned) * after
            for axis in 0..<4 { XCTAssertLessThan(simd_length(localBefore[axis] - localAfter[axis]), 0.00001) }
        }
    }

    func testChickenKeepsBothFeetVisibleFromFourDirectionsWithItsHeadTilted() async throws {
        let materials = try Self.materials.get()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 240, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        for pitch in [0, 45] {
            let node = NBT.compound([
                "id": .string("minecraft:chicken"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                "Rotation": .list(type: 5, [.float(0), .float(Float(pitch))]),
            ])
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            let model = try SelectionModel.build(mesh, materials: materials)
            let feet = mesh.faces.indices.filter { mesh.faces[$0].points.allSatisfy { $0.y < 0.32 && $0.z >= 0.374 && $0.z <= 0.564 } }
            let left = Set(feet.filter { mesh.faces[$0].points.allSatisfy { $0.x <= 0.501 } && mesh.faces[$0].points.contains { $0.x < 0.499 } })
            let right = Set(feet.filter { mesh.faces[$0].points.allSatisfy { $0.x >= 0.499 } && mesh.faces[$0].points.contains { $0.x > 0.501 } })
            XCTAssertEqual(left.count, 5)
            XCTAssertEqual(right.count, 5)
            XCTAssertTrue(left.isDisjoint(with: right))
            func render(_ value: SurfaceMesh, direction: SIMD3<Float>) async throws -> [UInt8] {
                let ready = try await renderer.prepareModel(SelectionModel.build(value, materials: materials))
                let frame = ModelFrame(
                    texture: texture, eye: model.center + simd_normalize(direction) * model.radius * 3.5,
                    center: model.center, aspect: 4 / 3, animatedTextures: false)
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
                }
                var pixels = [UInt8](repeating: 0, count: 320 * 240 * 4)
                texture.getBytes(&pixels, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 240), mipmapLevel: 0)
                return pixels
            }
            for (index, direction) in [SIMD3<Float>(0.8, 0.4, 1), SIMD3(-0.8, 0.4, 1), SIMD3(0.8, 0.4, -1), SIMD3(-0.8, 0.4, -1)].enumerated() {
                let original = try await render(mesh, direction: direction)
                let reordered = try await render(SurfaceMesh(faces: Array(mesh.faces.reversed()), limitations: mesh.limitations), direction: direction)
                XCTAssertEqual(original, reordered)
                for foot in [left, right] {
                    let without = SurfaceMesh(faces: mesh.faces.indices.filter { !foot.contains($0) }.map { mesh.faces[$0] }, limitations: mesh.limitations)
                    let removed = try await render(without, direction: direction)
                    let changed = stride(from: 0, to: original.count, by: 4).filter { Array(original[$0..<$0 + 4]) != Array(removed[$0..<$0 + 4]) }.count
                    XCTAssertGreaterThan(changed, 20, "pitch=\(pitch), direction=\(index)")
                }
                if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    var rgba = original
                    for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) }
                    try ExportImages.png(rgba, width: 320, height: 240).write(
                        to: URL(fileURLWithPath: directory).appendingPathComponent("chicken-\(pitch)-\(index).png"))
                }
            }
        }
        await renderer.finish()
    }

    func testRaisedGroundSuppressesOriginalFacesInsideAMergedQuad() async throws {
        let materials = try Self.materials.get()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let address = ColumnAddress(x: 0, z: 0)
        let point = BlockPosition(x: 6, y: 2, z: 4)
        let grass = BlockState(name: "minecraft:grass_block", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        for x in 5...7 { indices[BlockPosition(x: x, y: 2, z: 4).index] = 1 }
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air, grass], indices: indices)], sourceBytes: 0, fingerprint: 0)
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 2, 1), palette: [.air, dirt, grass], indices: [1, 2], objects: [])
        let edit = RegionEdit(selection: clipboard.selection(at: point), pasting: clipboard)
        let proposal = EditProposal.edit(edit, label: "Raise terrain", brush: true)
        XCTAssertFalse(proposal.showsRemovals)
        let geometry = try await PreviewGeometryFixture.build([edit], columns: [address: column], materials: materials).destinationOnly()
        XCTAssertTrue(geometry.vertices.allSatisfy { $0.texture.w != 1 })
        var faces: [TerrainQuad] = []
        var kept: [TerrainQuad] = []
        for x in 5...7 {
            for face in 0..<6 {
                let quad = TerrainQuad(
                    position: UInt32(x) | UInt32(2050) << 8 | UInt32(4) << 24,
                    surface: UInt32(materials.material(grass).faces[face]) | UInt32(face) << 16, tint: 0xffff_ffff, shape: 0)
                faces.append(quad)
                if x != 6 { kept.append(quad) }
            }
        }
        let merged = QuadMerge.merge(faces)
        XCTAssertTrue(merged.contains { $0.shape & 0x8000_0000 != 0 })
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        for (target, quads) in [(renderer, merged), (reference, kept)] {
            _ = await target.retain([address], revision: 1)
            _ = try await target.install(
                [TerrainPacket(address: address, opaque: quads, translucent: [], minimumY: 2, maximumY: 4, sourceFingerprint: 0, approximateStates: [])],
                documentRevision: 0)
        }
        let prepared = try await renderer.preparePreview(geometry)
        let actual = try await pixels(renderer, device: device, bounds: edit.selection, preview: prepared)
        let expected = try await pixels(reference, device: device, bounds: edit.selection, preview: prepared)
        XCTAssertEqual(actual, expected)
        await renderer.finish()
        await reference.finish()
    }

    func testDroppedItemSixSidesIgnoreWorldRotationAndPreserveTheStackAppearance() throws {
        let materials = try Self.materials.get()
        func sheet(_ id: String, yaw: Float) throws -> ProjectionSheet {
            let root = NBT.compound([
                "id": .string("minecraft:item"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                "Rotation": .list(type: 5, [.float(yaw), .float(38)]), "Item": .compound(["id": .string(id), "count": .int(3)]),
            ])
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [root])
            return try EntityProjections.render(value, origin: .zero, materials: materials)
        }
        let egg = try sheet("minecraft:egg", yaw: 31)
        let turned = try sheet("minecraft:egg", yaw: 152)
        let diamond = try sheet("minecraft:diamond", yaw: 31)
        XCTAssertEqual(egg.views.map(\.pixels), turned.views.map(\.pixels))
        XCTAssertNotEqual(egg.views.map(\.pixels), diamond.views.map(\.pixels))
        let top = try XCTUnwrap(egg.views.first)
        var occupied: [SIMD2<Int>] = []
        for y in 0..<top.geometry.height * top.pixelsPerBlock {
            for x in 0..<top.geometry.width * top.pixelsPerBlock where top.pixels[(x + y * top.geometry.width * top.pixelsPerBlock) * 4 + 3] != 0 {
                occupied.append(SIMD2(x, y))
            }
        }
        let width = try XCTUnwrap(occupied.map(\.x).max()) - XCTUnwrap(occupied.map(\.x).min())
        let height = try XCTUnwrap(occupied.map(\.y).max()) - XCTUnwrap(occupied.map(\.y).min())
        XCTAssertLessThan(height, width / 4)
    }

    func testRemovedBlockPreviewRebuildsExposedNeighborsAndMatchesTheAcceptedMesh() async throws {
        let materials = try Self.materials.get()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let address = ColumnAddress(x: 0, z: 0)
        let point = BlockPosition(x: 6, y: 3, z: 3)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        for y in 1...3 { for z in 3...5 { for x in 5...7 { indices[BlockPosition(x: x, y: y, z: z).index] = 1 } } }
        let before = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air, stone], indices: indices)], sourceBytes: 0, fingerprint: 0)
        indices[point.index] = 0
        let after = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air, stone], indices: indices)], sourceBytes: 0, fingerprint: 0)
        let edit = RegionEdit(selection: BlockSelection(point, point), state: .air)
        let geometry = try await PreviewGeometryFixture.build([edit], columns: [address: before], materials: materials).destinationOnly()
        XCTAssertTrue(geometry.vertices.contains { $0.texture.w == 2 })
        XCTAssertTrue(geometry.replacedBlocks.contains(point + SIMD3(0, -1, 0)))
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        for (target, column) in [(renderer, before), (reference, after)] {
            _ = await target.retain([address], revision: 1)
            _ = try await target.install([TerrainMesher.build(column, neighbors: [:], materials: materials)], documentRevision: 0)
        }
        let prepared = try await renderer.preparePreview(geometry)
        let actual = try await pixels(renderer, device: device, bounds: edit.selection, showsBounds: false, preview: prepared)
        let expected = try await pixels(reference, device: device, bounds: edit.selection, showsBounds: false)
        let difference = zip(actual, expected).filter { abs(Int($0) - Int($1)) > 3 }.count
        XCTAssertLessThan(difference, actual.count / 100)
        await renderer.finish()
        await reference.finish()
    }

    private func pixels(
        _ renderer: MetalRenderer, device: any MTLDevice, bounds: BlockSelection, showsBounds: Bool = true, eye: SIMD3<Double> = SIMD3(6, 5, -3),
        preview: RenderPreview? = nil
    ) async throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 256, height: 160, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let forward = simd_normalize(SIMD3<Float>(Float(eye.x), 2.7, 4.5) - SIMD3<Float>(eye))
        let camera = CameraSnapshot(position: eye, forward: forward, aspect: 1.6, inputAt: nil)
        let frame = DrawableFrame(
            texture: texture, camera: camera, selection: SelectionOverlay(selection: bounds, preview: true, erase: false, showsBounds: showsBounds),
            preview: preview)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        var result = [UInt8](repeating: 0, count: 256 * 160 * 4)
        texture.getBytes(&result, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 160), mipmapLevel: 0)
        return result
    }
}
