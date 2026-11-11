import WorldFiles
import WorldModel
import XCTest

final class AnvilRegionTests: XCTestCase {
    func testRegionNamesKeepPositiveAndNegativeChunkBoundaries() {
        for (x, z, name) in [
            (0, 0, "r.0.0.mca"), (31, 31, "r.0.0.mca"), (32, 64, "r.1.2.mca"), (-1, -1, "r.-1.-1.mca"), (-32, -32, "r.-1.-1.mca"), (-33, 31, "r.-2.0.mca"),
        ] {
            XCTAssertEqual(AnvilReader.regionFileName(.init(x: x, z: z)), name)
        }
    }

    func testCatalogReadsOnlyLocationHeadersAndKeepsNegativeCoordinates() throws {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent("structura-region-catalog-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: world) }
        let directory = world.appendingPathComponent("region")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var header = Data(repeating: 0, count: 8192)
        for index in [0, 1023] {
            header[index * 4 + 2] = 2
            header[index * 4 + 3] = 1
        }
        let file = directory.appendingPathComponent("r.-2.3.mca")
        try header.write(to: file)
        for name in ["notes.mca", "r.999999999999999999999.0.mca", "r.60000.0.mca", "r.0.0.mcc"] {
            try Data().write(to: directory.appendingPathComponent(name))
        }
        let regions = try AnvilReader(world: world).regionFiles()
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions.first?.address, ColumnAddress(x: -2, z: 3))
        XCTAssertEqual(try regions.first?.columns(), [ColumnAddress(x: -64, z: 96), ColumnAddress(x: -33, z: 127)])
        XCTAssertEqual(try Data(contentsOf: file), header)
        XCTAssertThrowsError(try regions.first?.columns(check: { throw CancellationError() })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try AnvilReader(world: world).regionFiles(check: { throw CancellationError() })) { XCTAssertTrue($0 is CancellationError) }
        try Data(repeating: 0, count: 4096).write(to: file)
        XCTAssertThrowsError(try regions.first?.columns()) { XCTAssertTrue($0.localizedDescription.contains("Truncated region")) }
    }

    func testMissingRegionDirectoryIsAnEmptyWorld() throws {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertTrue(try AnvilReader(world: world).regionFiles().isEmpty)
    }
}
