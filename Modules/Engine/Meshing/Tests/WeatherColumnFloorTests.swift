import Assets
import Formats
import Meshing
import TestSupport
import WorldModel
import XCTest

final class WeatherColumnFloorTests: XCTestCase {
    func testKnownEmptyColumnsKeepNativeFloorsWithoutTheSavedHeightmap() throws {
        let materials = try TestResources.java1211Materials()
        for floor in [-2048, -128, -64, 0, 64] {
            var column = column(floor: floor, section: 10)
            let fallback = WeatherColumns.build(column, materials: materials)
            XCTAssertEqual(fallback.count, 256)
            XCTAssertTrue(fallback.allSatisfy { $0.height == Float(floor) && $0.valid })
            column.motionBlocking = Array(repeating: floor, count: 256)
            XCTAssertEqual(WeatherColumns.build(column, materials: materials), fallback)
        }
    }

    func testOnlyTheChangedRoofMovesAndUnknownCellsDoNotBecomeEmptySky() throws {
        let materials = try TestResources.java1211Materials()
        let empty = WeatherColumns.build(column(floor: -64), materials: materials)
        var source = column(floor: -64)
        let point = BlockPosition(x: 2, y: 2, z: 2)
        var indices = Array(source.sections[0]!.indices)
        indices[point.index] = 1
        source = replacing(source, page: SectionPage(y: 0, palette: [.air, try BlockCatalog.resolve("stone")], indices: indices))
        let covered = WeatherColumns.build(source, materials: materials)
        XCTAssertEqual(covered.count, 256)
        XCTAssertEqual(covered.filter { $0.cell != 34 }, empty.filter { $0.cell != 34 })
        XCTAssertEqual(covered.first { $0.cell == 34 }?.height, 3)
        source = replacing(source, page: SectionPage(y: 0, palette: [.air, .omitted], indices: indices))
        let unknown = WeatherColumns.build(source, materials: materials)
        XCTAssertEqual(unknown.count, 255)
        XCTAssertFalse(unknown.contains { $0.cell == 34 })
        XCTAssertEqual(unknown, empty.filter { $0.cell != 34 })
    }

    func testDryOrMissingBiomesKeepWeatherDisabledAndLegacyBoundsRemainAvailable() throws {
        let materials = try TestResources.java1211Materials()
        var source = column(floor: -64)
        source.biomes = [0: BiomePage(palette: ["minecraft:desert"], indices: Array(repeating: 0, count: 64))]
        XCTAssertTrue(WeatherColumns.build(source, materials: materials).isEmpty)
        source.biomes = nil
        XCTAssertTrue(WeatherColumns.build(source, materials: materials).isEmpty)
        source.biomes = [:]
        XCTAssertTrue(WeatherColumns.build(source, materials: materials).isEmpty)
        var legacy = column(floor: -64, section: -2)
        legacy.minimumY = nil
        let weather = WeatherColumns.build(legacy, materials: materials)
        XCTAssertEqual(weather.count, 256)
        XCTAssertTrue(weather.allSatisfy { $0.height == -32 })
        XCTAssertThrowsError(try WeatherColumns.build(legacy, materials: materials, check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func column(floor: Int, section: Int = 0) -> ChunkColumn {
        ChunkColumn(
            address: .init(x: -1, z: 1), dataVersion: 3955,
            sections: [section: SectionPage(y: section, palette: [.air], indices: Array(repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0,
            biomes: [section: BiomePage(palette: ["minecraft:plains"], indices: Array(repeating: 0, count: 64))], minimumY: floor)
    }

    private func replacing(_ column: ChunkColumn, page: SectionPage) -> ChunkColumn {
        ChunkColumn(
            address: column.address, dataVersion: column.dataVersion, sections: [page.y: page], sourceBytes: 0, fingerprint: 0,
            biomes: column.biomes, minimumY: column.minimumY)
    }
}
