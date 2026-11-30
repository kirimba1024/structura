import Document
import Inspection
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class SearchAlgorithmTests: XCTestCase {
    private func match(_ id: Int, x: Double) -> ObjectMatch {
        ObjectMatch(id: id, isCreature: false, identity: "minecraft:stone", block: .init(x: Int(x), y: 0, z: 0), position: SIMD3(x, 0, 0))
    }

    private func referenceAppend(_ result: inout ObjectSearchResult, _ part: ObjectSearchResult, center: SIMD3<Double>?) {
        result.matches += part.matches.map {
            ObjectMatch(
                id: result.total + $0.id, isCreature: $0.isCreature, identity: $0.identity, block: $0.block, position: $0.position,
                label: $0.label, entity: $0.entity, item: $0.item, playerID: $0.playerID, dimension: $0.dimension)
        }
        result.total += part.total
        result.searchedColumns += part.searchedColumns
        result.unavailableColumns += part.unavailableColumns
        result.unfinishedColumns += part.unfinishedColumns
        if !part.matches.isEmpty {
            if let center { result.matches.sort { ObjectSearch.nearer($0, $1, center: center) } }
            result.matches = Array(result.matches.prefix(ObjectSearch.limit))
        }
    }

    func testAccumulationMatchesFullSortWithTiesUnsortedInputsAndChangingCenters() {
        var actual = ObjectSearchResult()
        var expected = ObjectSearchResult()
        for batch in 0..<6 {
            let rows = (0..<4096).map { match($0, x: Double(($0 * 37 + batch * 101) % 20001 - 10000)) }
            var part = ObjectSearchResult(matches: rows, total: 5000, searchedColumns: 1, unavailableColumns: batch % 2)
            part.unfinishedColumns = batch % 3
            let center = SIMD3<Double>(batch < 4 ? 0 : 4000, 0, 0)
            actual.append(part, center: center)
            referenceAppend(&expected, part, center: center)
            XCTAssertEqual(actual.matches, expected.matches)
            XCTAssertEqual(actual.total, expected.total)
            XCTAssertEqual(actual.searchedColumns, expected.searchedColumns)
            XCTAssertEqual(actual.unavailableColumns, expected.unavailableColumns)
            XCTAssertEqual(actual.unfinishedColumns, expected.unfinishedColumns)
        }
        actual.matches.reverse()
        expected.matches.reverse()
        let part = ObjectSearchResult(matches: [match(0, x: 5)], total: 1)
        actual.append(part, center: .zero)
        referenceAppend(&expected, part, center: .zero)
        XCTAssertEqual(actual.matches, expected.matches)
    }

    func testAccumulationWithoutCenterPreservesEncounterOrderAndCountsTruncatedRows() {
        var actual = ObjectSearchResult()
        var expected = ObjectSearchResult()
        for batch in 0..<4 {
            let part = ObjectSearchResult(matches: (0..<4096).map { match($0, x: Double(batch * 4096 + $0)) }, total: 5000)
            actual.append(part, center: nil)
            referenceAppend(&expected, part, center: nil)
        }
        XCTAssertEqual(actual.matches, expected.matches)
        XCTAssertEqual(actual.total, 20000)
        XCTAssertEqual(Set(actual.matches.map(\.id)).count, ObjectSearch.limit)
    }

    func testPlayerInventoryRespectsSelectionAndExactCells() throws {
        let fixture = try PlayerSaveScenario(nested: false)
        defer { fixture.remove() }
        let point = BlockPosition(x: 8, y: 70, z: -10)
        let region = BlockSelection(point, point)
        XCTAssertEqual(try InventorySearch.search([], text: "diamond", region: region, cells: [point], players: [fixture.player]).total, 1)
        XCTAssertEqual(try InventorySearch.search([], text: "diamond", region: region, cells: [], players: [fixture.player]).total, 0)
        XCTAssertEqual(try InventorySearch.search([], text: "diamond", region: .init(.zero, .zero), players: [fixture.player]).total, 0)
    }

    func testMissingPlayerPositionKeepsInventoryResultWithoutInventingAnOrigin() throws {
        let fixture = try PlayerSaveScenario(nested: false)
        defer { fixture.remove() }
        let player = fixture.player.replacing(.compound(["Inventory": fixture.player.player["Inventory"]!]))
        let result = try InventorySearch.search([], text: "stone", players: [player])
        XCTAssertEqual(result.total, 1)
        let match = try XCTUnwrap(result.matches.first)
        XCTAssertNil(match.position)
        XCTAssertNil(match.block)
        XCTAssertEqual(try InventorySearch.search([], text: "stone", region: .init(.zero, .zero), players: [player]).total, 0)
    }

    func testCountOnlyNegativeAndOversizedLimitsRemainBoundedAcrossCategories() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let page = SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))
        let item = NBT.compound(["id": .string("minecraft:stone"), "count": .int(1)])
        let object = BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [item])]))
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0, blockEntities: [object])
        for center: SIMD3<Double>? in [nil, .zero] {
            for limit in [-1, 0, 1, Int.max] {
                let result = try ObjectSearch.search([column], text: "stone", kinds: [.blocks, .inventory], limit: limit, center: center)
                XCTAssertEqual(result.total, 4097)
                XCTAssertEqual(result.matches.count, max(0, min(4097, limit)))
            }
        }
    }

    @MainActor func testSavedPlayerInventoryDoesNotCrossTheSelectedDimension() async throws {
        let fixture = try PlayerSaveScenario(nested: false)
        defer { fixture.remove() }
        let document = WorldDocument(world: fixture.world) { _ in nil }
        let search = ObjectSearchSession(document: document)
        search.kind = .inventory
        search.text = "diamond"
        search.includesPlayers = true
        search.inSelection = true
        let point = BlockPosition(x: 8, y: 70, z: -10)
        let region = BlockSelection(point, point)
        for (dimension, expected) in [("minecraft:the_nether", 0), ("minecraft:overworld", 1)] {
            search.find(selection: region, cells: [point], center: .zero, playersWorld: fixture.world, dimension: dimension)
            await search.waitUntilIdle()
            XCTAssertEqual(search.result?.total, expected, search.status)
            if expected > 0 { XCTAssertEqual(search.chosen?.dimension, dimension) }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
    }

    func testMeasureBoundedAccumulation() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["STRUCTURA_SEARCH_MEASUREMENTS_OUTPUT"] else { throw XCTSkip("Enable optional search measurements") }
        let seed = ObjectSearchResult(matches: (0..<ObjectSearch.limit).map { match($0, x: Double($0)) }, total: ObjectSearch.limit)
        let parts = (0..<512).map { batch in
            ObjectSearchResult(matches: (0..<16).map { match($0, x: Double(20000 + batch * 16 + $0)) }, total: 16, searchedColumns: 1)
        }
        var samples: [[String: Any]] = []
        for _ in 0..<3 {
            var result = ObjectSearchResult()
            result.append(seed, center: .zero)
            let began = ProcessInfo.processInfo.systemUptime
            var longest = 0.0
            for part in parts {
                let start = ProcessInfo.processInfo.systemUptime
                result.append(part, center: .zero)
                longest = max(longest, (ProcessInfo.processInfo.systemUptime - start) * 1000)
            }
            let elapsed = (ProcessInfo.processInfo.systemUptime - began) * 1000
            XCTAssertEqual(result.matches, seed.matches)
            XCTAssertEqual(result.total, ObjectSearch.limit + 512 * 16)
            XCTAssertEqual(result.searchedColumns, 512)
            samples.append(["milliseconds": elapsed, "longest_append_ms": longest])
        }
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let report: [String: Any] = [
            "scenario": "10000 nearest rows followed by 512 farther chunks with 16 matches each",
            "scope": "CPU result accumulation only; no I/O, GUI, GPU or presentation", "pid": ProcessInfo.processInfo.processIdentifier,
            "configuration": configuration, "samples": samples,
        ]
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("search-\(ProcessInfo.processInfo.processIdentifier).json"))
    }
}
