import Assets
import CryptoKit
import Darwin
import Formats
import Foundation
import Meshing
import RenderStyle
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

final class BlockDescriptionReuseTests: XCTestCase {
    func testSharedDescriptionsKeepIndependentPalettesBiomesLightAndWarningsThroughEviction() throws {
        let materials = try TestResources.java1211Materials()
        let fixture = try BlockDescriptionFixture(side: 3)
        for knownLight in [true, false] {
            let columns = try fixture.columns(fixture.before, knownLight: knownLight)
            for limit in [2, 4096] {
                let blocks = RenderBlockCache(materials: materials, limit: limit)
                for address in columns.keys.sorted() {
                    let column = try XCTUnwrap(columns[address])
                    let direct = TerrainMesher.build(column, neighbors: columns, materials: materials)
                    let shared = TerrainMesher.build(column, neighbors: columns, materials: materials, blocks: blocks)
                    XCTAssertEqual(packetWords(shared), packetWords(direct))
                    XCTAssertEqual(shared.approximateStates, direct.approximateStates)
                    XCTAssertEqual(shared.issues, direct.issues)
                    XCTAssertEqual(shared.missingSavedLight, direct.missingSavedLight)
                    XCTAssertEqual(shared.minimumY, direct.minimumY)
                    XCTAssertEqual(shared.maximumY, direct.maximumY)
                    XCTAssertFalse(shared.opaque.isEmpty)
                    XCTAssertFalse(shared.translucent.isEmpty)
                }
            }
        }
    }

    func testSingleAndMultiColumnSurfaceMatchIndependentUncachedTerrainIncludingBiome() throws {
        let materials = try TestResources.java1211Materials()
        for side in [1, 3] {
            let value = try BlockDescriptionFixture(side: side).before
            var columns = try ClipboardColumns.build(value, at: .zero)
            for address in columns.keys {
                columns[address]?.biomes = [0: BiomePage(palette: ["minecraft:swamp"], indices: [UInt16](repeating: 0, count: 64))]
            }
            var faces: [SurfaceFace] = []
            var limitations = Set<String>()
            for address in columns.keys.sorted() {
                let packet = TerrainMesher.build(try XCTUnwrap(columns[address]), neighbors: columns, materials: materials)
                limitations.formUnion(packet.approximateStates.union(packet.issues))
                let offset = SIMD3<Float>(Float(address.x * 16), 0, Float(address.z * 16))
                for quad in packet.opaque + packet.translucent {
                    faces.append(try SurfaceMesh.unpack(quad, offset: offset, models: materials.models?.quads ?? []))
                }
                for quad in packet.overlays {
                    var face = try SurfaceMesh.unpack(quad, offset: offset, models: materials.models?.quads ?? [])
                    face.overlay = true
                    faces.append(face)
                }
            }
            let actual = try SurfaceMesh.build(value, materials: materials, biome: "minecraft:swamp")
            XCTAssertEqual(surfaceDigest(actual.faces), surfaceDigest(faces))
            XCTAssertEqual(actual.limitations, limitations.sorted())
            XCTAssertTrue(actual.animationFaces.isEmpty)
        }
    }

    func testMultiColumnSurfaceAndBothPreviewPassesStillCancelAndEnforceTheFaceBudget() throws {
        enum Stop: Error { case requested }
        let materials = try TestResources.java1211Materials()
        let fixture = try BlockDescriptionFixture(side: 3)
        XCTAssertThrowsError(try SurfaceMesh.build(fixture.before, materials: materials, maximumFaces: 1))
        let calls = Mutex(0)
        let check: @Sendable () throws -> Void = {
            if calls.withLock({
                $0 += 1
                return $0
            }) == 40 {
                throw Stop.requested
            }
        }
        XCTAssertThrowsError(try SurfaceMesh.build(fixture.before, materials: materials, check: check)) { XCTAssertTrue($0 is Stop) }
        let columns = try fixture.columns(fixture.after, knownLight: true)
        calls.withLock { $0 = 0 }
        XCTAssertThrowsError(
            try PreviewBlocks.build(changed: fixture.changed, columns: columns, origin: .zero, materials: materials, check: check)
        ) { XCTAssertTrue($0 is Stop) }
        for repairing in [true, false] {
            let geometry = try PreviewBlocks.build(
                changed: fixture.changed, columns: columns, origin: .zero, materials: materials, repairNeighbors: repairing, check: {})
            XCTAssertFalse(geometry.vertices.isEmpty)
            XCTAssertTrue(Set(fixture.changed).isSubset(of: Set(geometry.replacedBlocks)))
        }
    }

    func testMeasureCompletePreviewGeometryAndSurfaceWithInstalledMaterials() throws {
        guard let variant = ProcessInfo.processInfo.environment["STRUCTURA_BLOCK_REUSE_MEASURE"] else { return }
        let materials = try TestResources.java1211Materials()
        for side in [1, 5] {
            let fixture = try BlockDescriptionFixture(side: side)
            let before = try fixture.columns(fixture.before, knownLight: true)
            let after = try fixture.columns(fixture.after, knownLight: true)
            let groups = try EditPreview.groups([RegionEdit(selection: fixture.before.selection(at: .zero), state: .air)])
            var previewTimes: [Double] = []
            var surfaceTimes: [Double] = []
            var previewCPU: [Double] = []
            var surfaceCPU: [Double] = []
            var previewHash = ""
            var surfaceHash = ""
            var previewFaces = 0
            var surfaceFaces = 0
            for iteration in 0..<4 {
                var usage = rusage()
                getrusage(RUSAGE_SELF, &usage)
                let beginCPU = cpu(usage)
                let begin = ProcessInfo.processInfo.systemUptime
                let preview = try EditPreview.geometry(groups, before: before, after: after, materials: materials)
                let elapsed = (ProcessInfo.processInfo.systemUptime - begin) * 1000
                getrusage(RUSAGE_SELF, &usage)
                let elapsedCPU = cpu(usage) - beginCPU
                if iteration > 0 {
                    previewTimes.append(elapsed)
                    previewCPU.append(elapsedCPU)
                }
                let nextPreviewHash = previewDigest(preview)
                if iteration > 0 { XCTAssertEqual(nextPreviewHash, previewHash) }
                previewHash = nextPreviewHash
                previewFaces = preview.vertices.count / 6
                getrusage(RUSAGE_SELF, &usage)
                let surfaceBeginCPU = cpu(usage)
                let surfaceBegin = ProcessInfo.processInfo.systemUptime
                let surface = try SurfaceMesh.build(fixture.before, materials: materials)
                let surfaceElapsed = (ProcessInfo.processInfo.systemUptime - surfaceBegin) * 1000
                getrusage(RUSAGE_SELF, &usage)
                if iteration > 0 {
                    surfaceTimes.append(surfaceElapsed)
                    surfaceCPU.append(cpu(usage) - surfaceBeginCPU)
                }
                let nextSurfaceHash = surfaceDigest(surface.faces)
                if iteration > 0 { XCTAssertEqual(nextSurfaceHash, surfaceHash) }
                surfaceHash = nextSurfaceHash
                surfaceFaces = surface.faces.count
            }
            let result: [String: Any] = [
                "variant": variant, "columns": side * side, "palette_states": fixture.before.palette.count,
                "preview_ms": previewTimes, "preview_cpu_ms": previewCPU, "surface_ms": surfaceTimes, "surface_cpu_ms": surfaceCPU,
                "preview_sha256": previewHash, "surface_sha256": surfaceHash,
                "preview_faces": previewFaces, "surface_faces": surfaceFaces, "pid": ProcessInfo.processInfo.processIdentifier,
            ]
            print("BLOCK_REUSE_MEASUREMENT " + String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
        }
    }

    private func packetWords(_ packet: TerrainPacket) -> [[[UInt32]]] {
        [packet.opaque, packet.translucent, packet.overlays].map { $0.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] } }
    }

    private func surfaceDigest(_ faces: [SurfaceFace]) -> String {
        digest(
            faces.map { face in
                var words: [UInt64] = [UInt64(bitPattern: Int64(face.texture)), UInt64(face.material.flags), face.overlay ? 1 : 0]
                for corner in 0..<4 {
                    for axis in 0..<3 { words.append(UInt64(face.points[corner][axis].bitPattern)) }
                    for axis in 0..<2 { words.append(UInt64(face.uv[corner][axis].bitPattern)) }
                    for axis in 0..<4 { words.append(UInt64(face.color(at: corner)[axis].bitPattern)) }
                }
                return words.withUnsafeBytes { Data($0) }
            })
    }

    private func previewDigest(_ geometry: PreviewGeometry) -> String {
        digest(
            stride(from: 0, to: geometry.vertices.count, by: 6).map { start in
                var words: [UInt64] = []
                for index in start..<start + 6 {
                    let point = geometry.position(at: index)
                    let vertex = geometry.vertices[index]
                    words += [point.x.bitPattern, point.y.bitPattern, point.z.bitPattern, UInt64(vertex.position.w.bitPattern)]
                    for axis in 0..<4 {
                        words.append(UInt64(vertex.texture[axis].bitPattern))
                        words.append(UInt64(vertex.color[axis].bitPattern))
                    }
                }
                return words.withUnsafeBytes { Data($0) }
            })
    }

    private func digest(_ faces: [Data]) -> String {
        let sorted = faces.map { Data(SHA256.hash(data: $0)) }.sorted { $0.lexicographicallyPrecedes($1) }
        return SHA256.hash(data: sorted.reduce(into: Data()) { $0.append($1) }).map { String(format: "%02x", $0) }.joined()
    }

    private func cpu(_ usage: rusage) -> Double {
        Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000 + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
    }
}

private struct BlockDescriptionFixture {
    let before: BlockClipboard
    let after: BlockClipboard
    let changed: [BlockPosition]

    init(side: Int) throws {
        var palette = [BlockState.air, try BlockCatalog.resolve("minecraft:stone")]
        for facing in ["north", "south", "east", "west"] {
            for half in ["top", "bottom"] {
                for shape in ["straight", "inner_left", "inner_right", "outer_left", "outer_right"] {
                    palette.append(try BlockCatalog.resolve("minecraft:oak_stairs[facing=\(facing),half=\(half),shape=\(shape),waterlogged=false]"))
                }
            }
        }
        for name in ["grass_block", "birch_leaves", "water[level=0]", "lava[level=0]", "oak_slab[type=bottom,waterlogged=false]", "glass"] {
            palette.append(try BlockCatalog.resolve("minecraft:" + name))
        }
        palette.append(BlockState(name: "example:missing", properties: [:]))
        let size = SIMD3(side * 16, 16, side * 16)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        var next = indices
        var changed: [BlockPosition] = []
        for z in 0..<side {
            for x in 0..<side {
                for index in 1..<palette.count {
                    let point = BlockPosition(x: x * 16 + 4 + index % 8, y: 7 + index / 32, z: z * 16 + 4 + index / 8 % 4)
                    let offset = point.x + point.z * size.x + point.y * size.x * size.z
                    indices[offset] = UInt32(index)
                    next[offset] = index % 3 == 0 ? (index % 2 == 0 ? 0 : 1) : UInt32(index)
                    if indices[offset] != next[offset] { changed.append(point) }
                }
            }
        }
        before = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [])
        after = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: next, objects: [])
        self.changed = changed
    }

    func columns(_ value: BlockClipboard, knownLight: Bool) throws -> [ColumnAddress: ChunkColumn] {
        var columns = try ClipboardColumns.build(value, at: .zero)
        for (ordinal, address) in columns.keys.sorted().enumerated() {
            guard let column = columns[address], let page = column.sections[0] else { continue }
            let shift = ordinal % page.palette.count
            let palette = Array(page.palette[shift...]) + page.palette[..<shift]
            let indices = page.indices.map { UInt16((Int($0) + palette.count - shift) % palette.count) }
            let sample = UInt8(ordinal % 16) * 17
            let light = SavedLightSection(sky: Data(repeating: sample, count: 2048), block: Data(repeating: sample, count: 2048))
            columns[address] = ChunkColumn(
                address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: palette, indices: indices)], sourceBytes: 0, fingerprint: 0,
                biomes: [0: BiomePage(palette: [ordinal % 2 == 0 ? "minecraft:plains" : "minecraft:swamp"], indices: [UInt16](repeating: 0, count: 64))],
                light: knownLight ? [-1: light, 0: light, 1: light] : nil)
        }
        return columns
    }
}
