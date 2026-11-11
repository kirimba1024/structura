import Assets
import Foundation
import Meshing
import Minecraft
import WorldModel
import XCTest

final class TerrainLightingLookupTests: XCTestCase {
    func testHaloMatchesTheOriginalSamplerAcrossSectionsAndChunkBorders() {
        for kind in LightLookupFixture.Kind.allCases {
            let fixture = LightLookupFixture(kind: kind)
            for section in -6...21 {
                XCTAssertEqual(
                    TerrainLighting.halo(column: fixture.column, neighbors: fixture.neighbors, section: section),
                    fixture.reference(section), "\(kind), section \(section)")
            }
        }
    }

    func testMissingNeighborLightStaysUnknownAndSavedZeroStaysKnown() {
        let fixture = LightLookupFixture(kind: .dense)
        let actual = TerrainLighting.halo(column: fixture.column, neighbors: [:], section: 0)
        XCTAssertEqual(actual[0], 0)
        XCTAssertNotEqual(actual[1 + SectionHalo.side + SectionHalo.layer] & 256, 0)
        var dark = fixture.column
        dark.light = [0: SavedLightSection(sky: nil, block: nil)]
        let savedZero = TerrainLighting.halo(column: dark, neighbors: [:], section: 0)
        XCTAssertEqual(savedZero[1 + SectionHalo.side + SectionHalo.layer], 256)
        dark.light = [:]
        for y in [-97, 352] { XCTAssertEqual(dark.savedLight(x: 7, y: y, z: 11), 0) }
        dark.lightIssues = ["Missing light section"]
        for y in [-97, 352] { XCTAssertNil(dark.savedLight(x: 7, y: y, z: 11)) }
    }

    func testPointSamplesPreserveMissingLightAndNearestUpperSectionRules() {
        for kind in LightLookupFixture.Kind.allCases {
            let fixture = LightLookupFixture(kind: kind)
            for column in [fixture.column] + Array(fixture.neighbors.values) {
                for y in stride(from: -97, through: 352, by: 7) {
                    for coordinate in [SIMD2(-1, -1), SIMD2(0, 0), SIMD2(7, 11), SIMD2(15, 15), SIMD2(16, 16)] {
                        XCTAssertEqual(
                            column.savedLight(x: coordinate.x, y: y, z: coordinate.y),
                            LightLookupFixture.sample(column, x: coordinate.x, y: y, z: coordinate.y))
                    }
                }
            }
        }
    }
    func testMeasureHaloAndCompleteColumnPreparation() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["STRUCTURA_LIGHT_BENCHMARK_OUTPUT"] else { throw XCTSkip("Explicit CPU measurement") }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        var measurements: [[String: Any]] = []
        for kind in [LightLookupFixture.Kind.dense, .sparse, .incomplete] {
            let fixture = LightLookupFixture(kind: kind)
            var samples: [Double] = []
            var pointSamples: [Double] = []
            var checksum: UInt64 = 0
            for _ in 0..<3 {
                let started = ProcessInfo.processInfo.systemUptime
                for _ in 0..<8 {
                    for section in -4...19 {
                        let halo = TerrainLighting.halo(column: fixture.column, neighbors: fixture.neighbors, section: section)
                        checksum &+= UInt64(halo[0]) + UInt64(halo[137]) + UInt64(halo[halo.count - 1])
                    }
                }
                samples.append((ProcessInfo.processInfo.systemUptime - started) * 1000 / 8)
            }
            for _ in 0..<3 {
                let started = ProcessInfo.processInfo.systemUptime
                for index in 0..<65_536 {
                    checksum &+= UInt64(fixture.column.savedLight(x: index & 15, y: -64 + index % 384, z: index >> 4 & 15) ?? 0)
                }
                pointSamples.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
            }
            let started = ProcessInfo.processInfo.systemUptime
            let packet = TerrainMesher.build(fixture.column, neighbors: fixture.neighbors, materials: materials, merge: false)
            let meshMilliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
            let bytes =
                packet.opaque.withUnsafeBytes { Data($0) } + packet.translucent.withUnsafeBytes { Data($0) } + packet.overlays.withUnsafeBytes { Data($0) }
            let digest = bytes.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
            measurements.append([
                "kind": kind.rawValue, "halo_24_sections_ms": samples, "point_65536_samples_ms": pointSamples, "halo_checksum": checksum,
                "column_mesh_ms": meshMilliseconds, "packet_digest": String(digest),
                "quads": packet.opaque.count + packet.translucent.count + packet.overlays.count,
            ])
        }
        let report: [String: Any] = ["variant": environment["STRUCTURA_LIGHT_BENCHMARK_VARIANT"] ?? "unspecified", "samples": measurements]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output))
    }
}

private struct LightLookupFixture {
    enum Kind: String, CaseIterable { case dense, sparse, incomplete, absent }
    let column: ChunkColumn
    let neighbors: [ColumnAddress: ChunkColumn]

    init(kind: Kind) {
        let address = ColumnAddress(x: -3, z: -2)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var indices = [UInt16](repeating: 0, count: ChunkLayout.cells)
        for y in stride(from: 0, to: 16, by: 4) {
            for z in stride(from: 0, to: 16, by: 4) {
                for x in stride(from: 0, to: 16, by: 4) {
                    indices[x + z * 16 + y * 256] = 1
                }
            }
        }
        let pages = Dictionary(uniqueKeysWithValues: (-4...19).map { ($0, SectionPage(y: $0, palette: [.air, stone], indices: indices)) })
        for z in -1...1 {
            for x in -1...1 {
                let target = address.offset(x, z)
                let seed = (x + 1) * 3 + z + 1
                var light: [Int: SavedLightSection] = [:]
                for section in -4...19 where kind == .dense || section.isMultiple(of: 4) {
                    let sky = Data((0..<2048).map { UInt8(truncatingIfNeeded: $0 * 13 + section * 17 + seed * 19) })
                    let block = Data((0..<2048).map { UInt8(truncatingIfNeeded: $0 * 7 + section * 29 + seed * 11) })
                    light[section] = SavedLightSection(sky: seed.isMultiple(of: 3) ? nil : sky, block: seed.isMultiple(of: 4) ? nil : block)
                }
                columns[target] = ChunkColumn(
                    address: target, dataVersion: 3955, sections: pages, sourceBytes: 1, fingerprint: 0,
                    light: kind == .absent ? nil : light, lightIssues: kind == .incomplete ? ["Missing light section"] : nil)
            }
        }
        column = columns.removeValue(forKey: address)!
        neighbors = columns
    }

    func reference(_ section: Int) -> [UInt16] {
        guard column.light != nil || neighbors.values.contains(where: { $0.light != nil }) else { return [] }
        var values = [UInt16](repeating: 0, count: SectionHalo.cells)
        for y in -1...16 {
            for z in -1...16 {
                for x in -1...16 {
                    let address = column.address.offset(x < 0 ? -1 : x > 15 ? 1 : 0, z < 0 ? -1 : z > 15 ? 1 : 0)
                    let source = address == column.address ? column : neighbors[address]
                    if let source, let light = Self.sample(source, x: x, y: section * 16 + y, z: z) {
                        values[x + 1 + (z + 1) * 18 + (y + 1) * 324] = UInt16(light) | 256
                    }
                }
            }
        }
        return values
    }

    static func sample(_ column: ChunkColumn, x: Int, y: Int, z: Int) -> UInt8? {
        guard let light = column.light else { return nil }
        let section = floorDiv(y, 16)
        let index = (x & 15) + (z & 15) * 16
        if let value = light[section] { return value.sample(index + (y & 15) * 256) }
        guard column.lightIssues?.isEmpty != false else { return nil }
        if let above = light.keys.filter({ $0 > section }).min(), let value = light[above] { return value.sample(index) & 0xf0 }
        return light.values.contains(where: { $0.sky != nil }) ? 0xf0 : 0
    }
}
