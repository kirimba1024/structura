import Document
import Formats
import Inspection
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SemanticSearchBoundariesTests: XCTestCase {
    func testCategoriesClearAnIncompatibleExactTarget() {
        let search = ObjectSearchSession(document: WorldDocument(world: URL(fileURLWithPath: "/unused")) { _ in nil })
        search.chooseTarget(.init(id: "minecraft:stone", kind: .block), kinds: [.blocks])
        search.kinds = [.players]
        XCTAssertNil(search.target)
        XCTAssertEqual(search.text, "")
        search.chooseTarget(.init(id: "minecraft:diamond", kind: .item), kinds: [.items, .inventory])
        search.kinds = [.inventory]
        XCTAssertNotNil(search.target)
    }

    func testDistanceNeverComparesDifferentDimensionsOrInventsAPosition() {
        let local = ObjectMatch(id: 1, isCreature: false, identity: "local", block: .zero, position: SIMD3(100, 0, 0))
        let foreign = ObjectMatch(id: 0, isCreature: false, identity: "foreign", block: .zero, position: .zero, dimension: "minecraft:the_nether")
        let unknown = ObjectMatch(id: 2, isCreature: false, identity: "unknown", block: nil, position: nil)
        var result = ObjectSearchResult(matches: [foreign], total: 1)
        result.append(.init(matches: [unknown, local], total: 2), center: .zero, dimension: "minecraft:overworld")
        XCTAssertEqual(result.matches.first?.identity, "local")
        XCTAssertNil(result.matches.first(where: { $0.identity == "unknown" })?.position)
    }

    func testPlayerWithoutPosCanBeFoundAndProfileChangesInvalidateResults() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        guard case .compound(var fields) = scenario.player.player else { return XCTFail() }
        fields["Pos"] = nil
        let noPosition = scenario.player.replacing(.compound(fields))
        let search = ObjectSearchSession(document: WorldDocument(world: scenario.world) { _ in nil })
        search.kinds = [.players]
        search.text = "Alex"
        let revision = Mutex<UInt64>(0)
        search.find(
            selection: nil, cells: nil, center: .zero, playersWorld: scenario.world, dimension: "minecraft:overworld",
            profiles: [noPosition.id: noPosition], profileRevision: { revision.withLock { $0 } })
        await search.waitUntilIdle()
        let match = try XCTUnwrap(search.result?.matches.first, search.status)
        XCTAssertEqual(match.playerID, noPosition.id)
        XCTAssertNil(match.position)
        XCTAssertNil(match.block)
        revision.withLock { $0 += 1 }
        let valid = await search.validate()
        XCTAssertFalse(valid)
        XCTAssertTrue(search.stale)
    }

    func testInventorySearchUsesTheWholeSelectionShape() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let selection = BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 4, y: 4, z: 4))
        var root = scenario.player.player
        root = try NBTPath("Pos").replacing(in: root, with: .list(type: 6, [.double(2), .double(2), .double(2)]))
        let player = scenario.player.replacing(root)
        let box = try InventorySearch.search([], text: "stone", region: selection, players: [player])
        let walls = try InventorySearch.search([], text: "stone", region: selection, players: [player], shape: .walls)
        XCTAssertEqual(box.total, 1)
        XCTAssertEqual(walls.total, 0)
    }

    func testInventoryNamesAreSearchableAlongsideTheirIDs() throws {
        let stack: NBT = .compound([
            "id": .string("minecraft:stone"), "count": .int(1),
            "components": .compound(["minecraft:custom_name": .string("\"Castle key\"")]),
        ])
        var found: [InventoryMatch] = []
        try InventorySearch.visit(.compound(["Items": .list(type: 10, [stack])]), text: "castle key") { found.append($0) }
        XCTAssertEqual(found.count, 1)
    }
}
