import Assets
import CryptoKit
import Formats
import Foundation
import Meshing
import RenderStyle
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

final class VisiblePreviewFacesTests: XCTestCase {
    func testAnEraseStrokeKeepsNativeStoneUVWhenItsOriginChanges() throws {
        let materials = try TestResources.java1211Materials()
        let stone = try BlockCatalog.resolve("minecraft:stone")
        let slab = try BlockCatalog.resolve("minecraft:oak_slab[type=bottom,waterlogged=false]")
        let target = BlockPosition(x: -1, y: 15, z: 7)
        let earlier = target + SIMD3(-5, 0, 0)
        let support = target + SIMD3(0, -1, 0)
        let before = MeshColumnsFixture.columns([target: stone, earlier: slab, support: stone], around: target)
        let source = try XCTUnwrap(before[target.column])
        let terrain = TerrainMesher.build(source, neighbors: before, materials: materials, cells: [target])
        let native = try terrain.opaque.flatMap { quad in
            let face = try SurfaceMesh.unpack(
                quad, offset: SIMD3(Float(target.column.x * 16), 0, Float(target.column.z * 16)), models: materials.models?.quads ?? [])
            return [0, 1, 2, 0, 2, 3].map { index in (SIMD3<Double>(face.points[index]), face.uv[index], face.texture) }
        }
        XCTAssertFalse(native.isEmpty)
        for lower in [target, earlier] {
            let remaining = lower == target ? [earlier: slab, support: stone] : [support: stone]
            let after = MeshColumnsFixture.replacingBlocks(remaining, in: before)
            let groups = try EditPreview.groups([RegionEdit(selection: BlockSelection(lower, target), state: .air)])
            let preview = try EditPreview.geometry(groups, before: before, after: after, materials: materials)
            let vertices = preview.vertices.indices.compactMap { index -> (SIMD3<Double>, SIMD2<Float>, Int)? in
                let vertex = preview.vertices[index]
                let point = preview.position(at: index)
                guard RenderPreviewMode(UInt32(vertex.texture.w)) == RenderPreviewRemoved, point.x >= Double(target.x) else { return nil }
                return (point, SIMD2(vertex.texture.x, vertex.texture.y), Int(vertex.texture.z))
            }
            XCTAssertEqual(vertices.count, native.count)
            for (actual, expected) in zip(vertices, native) {
                XCTAssertEqual(actual.0, expected.0)
                XCTAssertEqual(actual.1, expected.1)
                XCTAssertEqual(actual.2, expected.2)
            }
        }
    }

    func testEraseKeepsItsDefaultRedFacesWhileHiddenRemovalsKeepTheSameCells() throws {
        let before = value(size: SIMD3(repeating: 1), indices: [1])
        let after = value(size: before.size, indices: [0])
        let origin = BlockPosition(x: -17, y: 15, z: -1)
        let normal = try PreviewGeometry.build(before: before, after: after, origin: origin, materials: materials)
        let explicit = try PreviewGeometry.build(before: before, after: after, origin: origin, materials: materials, showsRemovals: true)
        let hidden = try PreviewGeometry.build(before: before, after: after, origin: origin, materials: materials, showsRemovals: false)
        XCTAssertEqual(normal.vertices.count, 36)
        XCTAssertEqual(faces(normal), faces(explicit))
        XCTAssertTrue(hidden.vertices.isEmpty)
        XCTAssertEqual(hidden.changedCells, normal.changedCells)
        XCTAssertEqual(hidden.replacedBlocks, normal.replacedBlocks)
        XCTAssertEqual(hidden.replacedEntities, normal.replacedEntities)
    }

    func testVisibleCutoutWaterAndPartialFacesKeepFinalContextAtNegativeChunkAndSectionSeams() throws {
        let materials = try TestResources.java1211Materials()
        let origin = BlockPosition(x: -1, y: 15, z: -1)
        let neighbor = origin + SIMD3(1, 1, 1)
        let destination = origin + SIMD3(1, 0, 0)
        let leaf = try BlockCatalog.resolve("minecraft:birch_leaves")
        let stone = try BlockCatalog.resolve("minecraft:stone")
        let before = MeshColumnsFixture.columns([origin: leaf, neighbor: stone], around: origin) { _ in 0x3b }
        let groups = try EditPreview.groups([RegionEdit(selection: BlockSelection(origin, destination), state: .air)])
        for name in ["water[level=0]", "birch_leaves", "oak_slab[type=bottom,waterlogged=false]"] {
            let next = try BlockCatalog.resolve("minecraft:" + name)
            let after = MeshColumnsFixture.replacingBlocks([destination: next, neighbor: stone], in: before)
            let full = try EditPreview.geometry(groups, before: before, after: after, materials: materials).destinationOnly()
            let visible = try EditPreview.geometry(groups, before: before, after: after, materials: materials, showsRemovals: false).destinationOnly()
            XCTAssertFalse(visible.vertices.isEmpty, name)
            XCTAssertEqual(faces(visible), faces(full), name)
            XCTAssertEqual(visible.changedCells, full.changedCells, name)
            XCTAssertEqual(visible.replacedBlocks, full.replacedBlocks, name)
            XCTAssertEqual(visible.replacedEntities, full.replacedEntities, name)
        }
    }

    func testSuppressingOldBlockFacesPreservesPassengerLightAndEntityMasks() throws {
        let materials = try TestResources.java1211Materials()
        let owner = ColumnAddress(x: -1, z: -1)
        let fixture = try EntityLightFixture(owner: owner, ownerLight: 0, neighborLight: 11)
        let point = BlockPosition(x: fixture.target.x * 16 + 1, y: 0, z: fixture.target.z * 16 + 1)
        let before = MeshColumnsFixture.replacingBlocks([point: .init(name: "minecraft:stone", properties: [:])], in: fixture.columns)
        var after = MeshColumnsFixture.replacingBlocks([:], in: before)
        let zero = SavedLightSection(sky: Data(count: 2048), block: Data(count: 2048))
        after[fixture.target]?.light = Dictionary(uniqueKeysWithValues: (-1...1).map { ($0, zero) })
        let groups = try EditPreview.groups([RegionEdit(selection: BlockSelection(point, point), state: .air)])
        let full = try EditPreview.geometry(groups, before: before, after: after, materials: materials).destinationOnly()
        let visible = try EditPreview.geometry(groups, before: before, after: after, materials: materials, showsRemovals: false).destinationOnly()
        XCTAssertFalse(visible.vertices.isEmpty)
        XCTAssertFalse(visible.replacedEntities.isEmpty)
        XCTAssertEqual(faces(visible), faces(full))
        XCTAssertEqual(visible.replacedEntities, full.replacedEntities)
        XCTAssertEqual(visible.replacedBlocks, full.replacedBlocks)
        XCTAssertEqual(visible.changedCells, full.changedCells)
        XCTAssertEqual(after[owner]?.entities, before[owner]?.entities)
    }

    func testTheExistingFaceLimitAcceptsItsExactBoundaryAndRejectsOneMoreVisibleFace() throws {
        let vertex = PreviewVertex(position: .zero, texture: .zero, color: .init(repeating: 1))
        let exact = PreviewGeometry(vertices: Array(repeating: vertex, count: PreviewGeometry.vertexLimit), origin: .zero, changedCells: 1)
        var builder = PreviewGeometry.Builder(origin: .zero)
        try builder.append(exact)
        XCTAssertEqual(try builder.geometry().vertices.count, PreviewGeometry.vertexLimit)
        XCTAssertThrowsError(try builder.append(PreviewGeometry(vertices: Array(repeating: vertex, count: 6), origin: .zero, changedCells: 1))) {
            XCTAssertTrue($0.localizedDescription.contains("131,072 faces"))
        }
    }

    func testHiddenRemovalsStillValidateInputsAndCancelDuringComparison() throws {
        enum Stop: Error { case requested }
        let before = value(size: SIMD3(repeating: 32), indices: [UInt32](repeating: 1, count: 32 * 32 * 32))
        let after = value(size: before.size, indices: [UInt32](repeating: 0, count: before.indices.count))
        let mismatch = value(size: SIMD3(repeating: 1), indices: [0])
        XCTAssertThrowsError(try PreviewGeometry.build(before: before, after: mismatch, origin: .zero, materials: materials, showsRemovals: false))
        let visits = Mutex(0)
        XCTAssertThrowsError(
            try PreviewGeometry.build(before: before, after: after, origin: .zero, materials: materials, showsRemovals: false) {
                if visits.withLock({
                    $0 += 1
                    return $0 == 3
                }) {
                    throw Stop.requested
                }
            }
        ) { XCTAssertTrue($0 is Stop) }
        XCTAssertEqual(visits.withLock { $0 }, 3)
    }

    func testCheckerboardMoveFitsItsVisibleBudgetAndMatchesAnIndependentPaste() throws {
        let clipboard = value(
            size: SIMD3(repeating: 32),
            indices: (0..<32 * 32 * 32).map { (($0 % 32) + ($0 / 32 % 32) + ($0 / 1024)).isMultiple(of: 2) ? 1 : 0 })
        let destination = BlockPosition(x: 64, y: 0, z: 0)
        let source = try ClipboardColumns.build(clipboard)
        let target = try ClipboardColumns.build(clipboard, at: destination)
        let empty = Dictionary(
            uniqueKeysWithValues: Set(source.keys).union(target.keys).map {
                ($0, ChunkColumn(address: $0, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0))
            })
        let before = empty.merging(source) { _, source in source }
        let after = empty.merging(target) { _, target in target }
        let groups = try EditPreview.groups([
            RegionEdit(selection: clipboard.selection(at: .zero), state: .air),
            RegionEdit(selection: clipboard.selection(at: destination), state: .air),
        ])
        XCTAssertThrowsError(try EditPreview.geometry(groups, before: before, after: after, materials: materials)) {
            XCTAssertTrue($0.localizedDescription.contains("131,072 faces"))
        }
        let move = try EditPreview.geometry(groups, before: before, after: after, materials: materials, showsRemovals: false).destinationOnly()
        let paste = try EditPreview.geometry(
            EditPreview.groups([RegionEdit(selection: clipboard.selection(at: destination), state: .air)]),
            before: empty, after: after, materials: materials, showsRemovals: false
        ).destinationOnly()
        XCTAssertEqual(move.vertices.count / 6, 98_304)
        XCTAssertEqual(move.changedCells, 32_768)
        XCTAssertEqual(move.replacedBlocks.count, 32_768)
        let actual = faces(move)
        XCTAssertEqual(actual, faces(paste))
        let digest = SHA256.hash(data: actual.reduce(into: Data()) { $0.append($1) }).map { String(format: "%02x", $0) }.joined()
        print("VISIBLE_PREVIEW_BUDGET faces=98304 changed_cells=32768 masked_cells=32768 world_faces_sha256=" + digest)
    }

    private var materials: MaterialLibrary {
        MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
    }

    private func value(size: SIMD3<Int>, indices: [UInt32]) -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices, objects: [])
    }

    private func faces(_ geometry: PreviewGeometry) -> [Data] {
        stride(from: 0, to: geometry.vertices.count, by: 6).map { start in
            var words: [UInt64] = []
            words.reserveCapacity(72)
            for index in start..<start + 6 {
                let point = geometry.position(at: index)
                let vertex = geometry.vertices[index]
                words.append(contentsOf: [point.x.bitPattern, point.y.bitPattern, point.z.bitPattern, UInt64(vertex.position.w.bitPattern)])
                for component in 0..<4 { words.append(UInt64(vertex.texture[component].bitPattern)) }
                for component in 0..<4 { words.append(UInt64(vertex.color[component].bitPattern)) }
            }
            return Data(SHA256.hash(data: words.withUnsafeBytes { Data($0) }))
        }.sorted { $0.lexicographicallyPrecedes($1) }
    }
}
