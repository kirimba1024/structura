import Foundation
import Minecraft
import WorldModel
import XCTest

@testable import AtlasCore

final class AtlasOverviewTests: XCTestCase {
    private let source = String(repeating: "a", count: 64)
    private func tile(_ columns: [(ColumnAddress, SIMD4<Float>)]) throws -> AtlasTile {
        let first = try XCTUnwrap(columns.first?.0)
        let key = try AtlasTileKey(x: floorDiv(first.x, 64), z: floorDiv(first.z, 64), level: 2, side: 256)
        var accumulator = AtlasTileAccumulator(key: key)
        for (address, color) in columns {
            var surface = AtlasSurface()
            surface.colors = .init(repeating: color, count: 256)
            surface.heights = .init(repeating: 70, count: 256)
            try accumulator.add(surface, at: address)
        }
        return accumulator.finish(sourceKey: source, columns: columns.count)
    }

    func testPartialColorsRemainVisibleWithoutClaimingUnsampledRegionsOrDilutingTheirAlpha() throws {
        let builder = try AtlasOverviewBuilder(bounds: [-1024, -1024, 1023, 1023], columns: 16_384, sourceKey: source)
        let overview = try builder.replace(tile([(.init(x: -1, z: -1), .init(1, 0, 0, 1))]))
        XCTAssertEqual(overview.knownSourceCells, 256)
        XCTAssertLessThanOrEqual(overview.width, 16)
        XCTAssertLessThanOrEqual(overview.height, 16)
        let visible = stride(from: 3, to: overview.rgba.count, by: 4).filter { overview.rgba[$0] > 0 }
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(overview.rgba[try XCTUnwrap(visible.first)], 255)
        let x = (-16 - overview.origin[0]) / overview.step
        let z = (-16 - overview.origin[1]) / overview.step
        XCTAssertEqual(overview.rgba[(x + z * overview.width) * 4], 255)
        XCTAssertEqual(overview.rgba[3], 0)
        XCTAssertEqual(try JSONDecoder().decode(AtlasOverview.self, from: JSONEncoder().encode(overview)), overview)
        try overview.validate()
    }

    func testReplacementUsesOnlyTheLatestRealSamplesAndRefinesWithinTheSameBoundedGrid() throws {
        let builder = try AtlasOverviewBuilder(bounds: [0, 0, 1023, 1023], columns: 100, sourceKey: source)
        let red: (ColumnAddress, SIMD4<Float>) = (.init(x: 0, z: 0), .init(1, 0, 0, 1))
        let blue: (ColumnAddress, SIMD4<Float>) = (.init(x: 1, z: 0), .init(0, 0, 1, 1))
        let first = try builder.replace(tile([red]))
        let replacement = try tile([red, blue])
        let mixed = try builder.replace(replacement)
        XCTAssertEqual(mixed.knownSourceCells, 512)
        XCTAssertEqual(mixed, try builder.replace(replacement))
        XCTAssertGreaterThan(mixed.rgba[0], 180)
        XCTAssertGreaterThan(mixed.rgba[2], 180)
        let fresh = try AtlasOverviewBuilder(bounds: [0, 0, 1023, 1023], columns: 100, sourceKey: source)
        XCTAssertEqual(mixed, try fresh.replace(replacement))
        let many = try tile((0..<32).map { (.init(x: $0, z: 0), SIMD4<Float>(0, 1, 0, 1)) })
        let detailed = try builder.replace(many)
        XCTAssertGreaterThan(detailed.width, first.width)
        XCTAssertLessThanOrEqual(detailed.rgba.count, 128 * 128 * 4)
        XCTAssertEqual(detailed.knownSourceCells, 32 * 256)
        let foreign = try AtlasOverviewBuilder(bounds: [0, 0, 1023, 1023], columns: 100, sourceKey: String(repeating: "b", count: 64))
        XCTAssertThrowsError(try foreign.replace(many))
    }

    func testAlignedOverviewCanCoverValidTerrainAtBothWorldEdges() throws {
        for x in [WorldLimits.horizontal.lowerBound, WorldLimits.horizontal.upperBound - 32_768] {
            let bounds = [x, 0, x + 32_767, 15]
            let builder = try AtlasOverviewBuilder(bounds: bounds, columns: 1, sourceKey: source)
            let column = ColumnAddress(x: floorDiv(x, 16), z: 0)
            let overview = try builder.replace(tile([(column, .init(1, 0, 0, 1))]))
            try overview.validate()
            XCTAssertEqual(overview.knownSourceCells, 256)
            XCTAssertEqual(stride(from: 3, to: overview.rgba.count, by: 4).filter { overview.rgba[$0] > 0 }.count, 1)
            XCTAssertLessThanOrEqual(overview.origin[0], x)
            XCTAssertGreaterThan(overview.origin[0] + overview.width * overview.step, x + 32_767)
        }
    }

    func testEarlyOverviewSamplesOccupiedCellsAndYieldsToDetailedColors() throws {
        let builder = try AtlasOverviewBuilder(bounds: [0, 0, 1023, 1023], columns: 4096, sourceKey: source)
        let center = ColumnAddress(x: 3, z: 3)
        let east = ColumnAddress(x: 35, z: 3)
        let south = ColumnAddress(x: 3, z: 35)
        let southeast = ColumnAddress(x: 35, z: 35)
        let missing = ColumnAddress(x: 11, z: 3)
        var addresses: [ColumnAddress] = []
        let seed = try XCTUnwrap(
            builder.seed(from: [.init(x: 0, z: 0), center, east, south, southeast, missing]) { column in
                addresses.append(column)
                guard column != missing else { return nil }
                var surface = AtlasSurface()
                surface.colors = .init(repeating: SIMD4(1, 0, 0, 1), count: 256)
                return surface
            })
        XCTAssertEqual(Set(addresses), [center, east, south, southeast, missing])
        XCTAssertEqual(seed.step, 128)
        XCTAssertEqual(seed.width, 8)
        XCTAssertEqual(seed.height, 8)
        XCTAssertEqual(seed.knownSourceCells, 4 * 256)
        XCTAssertEqual(seed.rgba[7], 0)
        XCTAssertEqual(seed.rgba[(4 + 4 * seed.width) * 4], 255)
        let fine = try builder.replace(tile([(.init(x: 0, z: 0), .init(0, 0, 1, 1))]))
        XCTAssertEqual(fine.knownSourceCells, seed.knownSourceCells)
        XCTAssertEqual(Array(fine.rgba.prefix(4)), [0, 0, 255, 255])
        XCTAssertEqual(fine.rgba[(4 + 4 * fine.width) * 4], 255)
        XCTAssertEqual(fine.rgba[7], 0)
    }
}
