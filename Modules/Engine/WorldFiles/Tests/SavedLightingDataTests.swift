import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class SavedLightingDataTests: XCTestCase {
    private let address = ColumnAddress(x: -1, z: 2)
    private func worldFixture() throws -> URL {
        let world = try makeTestWorld()
        try Deflater.encode(NBTWriter.encode(.compound(["Data": .compound(["DataVersion": .int(3955)])])), gzip: true).write(
            to: world.appendingPathComponent("level.dat"))
        return world
    }

    private func root(light: NBT = .bytes(Data(repeating: 0x72, count: 2048)), valid: NBT? = .byte(1)) -> NBT {
        var fields: [String: NBT] = [
            "DataVersion": .int(3955), "xPos": .int(-1), "zPos": .int(2),
            "sections": .list(
                type: 10,
                [
                    .compound(["Y": .byte(-1), "SkyLight": light, "BlockLight": .bytes(Data(repeating: 0xe3, count: 2048))]),
                    .compound([
                        "Y": .byte(0), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])]),
                        "SkyLight": .bytes(Data(repeating: 0, count: 2048)), "BlockLight": .bytes(Data(repeating: 0, count: 2048)),
                    ]),
                ]),
        ]
        fields["isLightOn"] = valid
        return .compound(fields)
    }

    func testSavedNibblesAndLightOnlySectionsSurviveReadingNegativeCoordinates() throws {
        let column = try AnvilReader.column(root(), address: address, sourceBytes: 100, fingerprint: 1)
        XCTAssertNil(column.sections[-1])
        XCTAssertEqual(column.savedLight(x: -16, y: -16, z: 32), 0x23)
        XCTAssertEqual(column.savedLight(x: -15, y: -16, z: 32), 0x7e)
        XCTAssertEqual(column.savedLight(x: -1, y: -1, z: 47), 0x7e)
        XCTAssertEqual(column.savedLight(x: -1, y: 0, z: 47), 0)
        XCTAssertEqual(column.savedLight(x: 0, y: 32, z: 0), 0xf0)
        XCTAssertGreaterThan(column.byteCount, column.sections.values.reduce(100) { $0 + $1.byteCount } + 4096)
        let decoded = try JSONDecoder().decode(ChunkColumn.self, from: JSONEncoder().encode(column))
        XCTAssertEqual(decoded.light, column.light)
    }

    func testInvalidOrStaleLightNeverBecomesAValidDarkSection() throws {
        for value in [NBT.bytes(Data(repeating: 0, count: 3)), .ints([1, 2]), .string("broken")] {
            let column = try AnvilReader.column(root(light: value), address: address, sourceBytes: 100, fingerprint: 1)
            XCTAssertNil(column.savedLight(x: 0, y: -1, z: 0))
            XCTAssertEqual(column.savedLight(x: 0, y: 0, z: 0), 0)
            XCTAssertFalse(column.lightIssues?.isEmpty ?? true)
        }
        let stale = try AnvilReader.column(root(valid: .byte(0)), address: address, sourceBytes: 100, fingerprint: 1)
        XCTAssertNil(stale.light)
        let unready = try AnvilReader.column(root(valid: nil), address: address, sourceBytes: 100, fingerprint: 1)
        XCTAssertNil(unready.light)
        XCTAssertNil(unready.savedLight(x: 0, y: -1, z: 0))
    }

    func testAbsentAirSectionsInheritTheBottomSkyLayerAboveWithoutChangingDarkBlockSections() throws {
        let air = NBT.compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])])])
        let stone = NBT.compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])])
        let root = NBT.compound([
            "DataVersion": .int(3955), "xPos": .int(-1), "zPos": .int(2), "isLightOn": .byte(1),
            "sections": .list(
                type: 10,
                [
                    .compound(["Y": .byte(0), "block_states": stone]),
                    .compound(["Y": .byte(1), "block_states": air]),
                    .compound(["Y": .byte(4), "SkyLight": .bytes(Data(repeating: 0x72, count: 2048))]),
                ]),
        ])
        let column = try AnvilReader.column(root, address: address, sourceBytes: 0, fingerprint: 0)
        XCTAssertEqual(column.savedLight(x: 0, y: 15, z: 0), 0)
        XCTAssertEqual(column.savedLight(x: 0, y: 16, z: 0), 0x20)
        XCTAssertEqual(column.savedLight(x: 1, y: 63, z: 0), 0x70)
        XCTAssertEqual(column.savedLight(x: 1, y: 80, z: 0), 0xf0)
        XCTAssertNil(column.light?[1])
        var dark = column
        dark.light = [0: SavedLightSection(sky: nil, block: nil), 4: SavedLightSection(sky: Data(repeating: 0, count: 2048), block: nil)]
        XCTAssertEqual(dark.savedLight(x: 1, y: 63, z: 0), 0)
        dark.lightIssues = ["Malformed sky section"]
        XCTAssertNil(dark.savedLight(x: 1, y: 63, z: 0))
    }

    func testSavedMotionBlockingHeightmapHandlesDenseAndPaddedWords() throws {
        for dense in [false, true] {
            let heights = (0..<256).map { $0 % 160 + 1 }
            var words = [UInt64](repeating: 0, count: dense ? 36 : 37)
            for (index, height) in heights.enumerated() {
                let word = dense ? index * 9 / 64 : index / 7
                let shift = dense ? index * 9 % 64 : index % 7 * 9
                let value = UInt64(height + 64)
                words[word] |= value << shift
                if dense && shift + 9 > 64 { words[word + 1] |= value >> (64 - shift) }
            }
            guard case .compound(var fields) = root() else { return XCTFail("Expected compound") }
            fields["DataVersion"] = .int(dense ? 2230 : 3955)
            fields["yPos"] = .int(-4)
            fields["Heightmaps"] = .compound(["MOTION_BLOCKING": .longs(words)])
            let column = try AnvilReader.column(.compound(fields), address: address, sourceBytes: 0, fingerprint: 0)
            XCTAssertEqual(column.motionBlocking, heights)
        }
    }

    func testEditsAndUndoKeepOriginalSavedLightInTheEditor() throws {
        let column = try AnvilReader.column(root(), address: address, sourceBytes: 100, fingerprint: 1)
        var view = DocumentView()
        XCTAssertEqual(view.column(column).light, column.light)
        let original = try XCTUnwrap(column.sections[0])
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        let changed = SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:]), .air], indices: indices)
        view.pages[address.offset(1, 0)] = [0: PagePatch(page: changed, removedObjects: [], changedCells: changed.differences(from: original))]
        XCTAssertEqual(view.column(column).light, column.light)
        view.pages.removeAll()
        XCTAssertEqual(view.column(column).light, column.light)
        view.entities[address] = []
        XCTAssertEqual(view.column(column).light, column.light)
        XCTAssertEqual(column.savedLight(x: 1, y: -1, z: 1), 0x7e)
    }

    func testExternalWeatherAndClockDataUseTheNewSaveLayoutWithoutWriting() throws {
        let world = try worldFixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let directory = try WorldDirectory(world)
        let data = world.appendingPathComponent("data/minecraft")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let clockFile = data.appendingPathComponent("world_clocks.dat")
        let weatherFile = data.appendingPathComponent("weather.dat")
        let clocks = NBT.compound(["data": .compound(["minecraft:overworld": .compound(["total_ticks": .long(3 * 24000 + 18000), "paused": .byte(1)])])])
        let weather = NBT.compound(["data": .compound(["raining": .byte(1), "thundering": .byte(1), "mod:keep": .long(12)])])
        let clockBytes = try Deflater.encode(NBTWriter.encode(clocks), gzip: true)
        let weatherBytes = try Deflater.encode(NBTWriter.encode(weather), gzip: true)
        try clockBytes.write(to: clockFile)
        try weatherBytes.write(to: weatherFile)
        let (environment, issues) = WorldEnvironmentReader.read(directory, data: .compound([:]))
        XCTAssertTrue(issues.isEmpty)
        XCTAssertEqual(environment.dayTime, 18000)
        XCTAssertEqual(environment.moonPhase, 3)
        XCTAssertEqual(environment.raining, true)
        XCTAssertEqual(environment.thundering, true)
        XCTAssertEqual(try Data(contentsOf: weatherFile), weatherBytes)
        XCTAssertEqual(try Data(contentsOf: clockFile), clockBytes)
        try Data([1, 2, 3]).write(to: weatherFile)
        let (unknown, failures) = WorldEnvironmentReader.read(directory, data: .compound(["raining": .byte(0)]))
        XCTAssertNil(unknown.raining)
        XCTAssertEqual(failures.count, 1)
    }

    func testLegacyWeatherPreservesMissingAndInvalidFlagsAndAllEightMoonPhases() throws {
        let world = try worldFixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let directory = try WorldDirectory(world)
        for phase in 0..<8 {
            let (environment, issues) = WorldEnvironmentReader.read(
                directory,
                data: .compound([
                    "DayTime": .long(Int64(phase * 24000 + 6000)), "raining": .byte(0), "thundering": .byte(0),
                ]))
            XCTAssertEqual(environment.moonPhase, phase)
            XCTAssertEqual(environment.dayTime, 6000)
            XCTAssertEqual(environment.raining, false)
            XCTAssertTrue(issues.isEmpty)
        }
        let (unknown, _) = WorldEnvironmentReader.read(directory, data: .compound([:]))
        XCTAssertNil(unknown.raining)
        XCTAssertNil(unknown.time)
        let (invalid, issues) = WorldEnvironmentReader.read(directory, data: .compound(["raining": .string("false")]))
        XCTAssertNil(invalid.raining)
        XCTAssertEqual(issues.count, 1)
    }
}
