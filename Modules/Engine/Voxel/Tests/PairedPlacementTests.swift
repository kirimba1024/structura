import Formats
import Voxel
import WorldModel
import XCTest

final class PairedPlacementTests: XCTestCase {
    private func paint(_ identifier: String, at point: BlockPosition) throws -> RegionEdit {
        RegionEdit(selection: BlockSelection(point, point), state: try BlockCatalog.resolve(identifier), cells: [point])
    }

    func testDoorHalvesAndBedPartsPreserveExplicitPropertiesAcrossSeams() throws {
        let point = BlockPosition(x: -1, y: 15, z: -1)
        let cases: [(String, SIMD3<Int>, String)] = [
            ("oak_door[facing=east,hinge=right,open=true,powered=true]", SIMD3(0, 1, 0), "oak_door[half=upper,facing=east,hinge=right,open=true,powered=true]"),
            ("waxed_oxidized_copper_door[half=upper,facing=west]", SIMD3(0, -1, 0), "waxed_oxidized_copper_door[half=lower,facing=west]"),
            ("red_bed[facing=north]", SIMD3(0, 0, -1), "red_bed[part=head,facing=north]"),
            ("blue_bed[facing=south]", SIMD3(0, 0, 1), "blue_bed[part=head,facing=south]"),
            ("white_bed[facing=east]", SIMD3(1, 0, 0), "white_bed[part=head,facing=east]"),
            ("black_bed[facing=west]", SIMD3(-1, 0, 0), "black_bed[part=head,facing=west]"),
            ("lime_bed[part=head,facing=east,occupied=true]", SIMD3(-1, 0, 0), "lime_bed[part=foot,facing=east,occupied=true]"),
        ]
        for (identifier, offset, expected) in cases {
            let original = try paint(identifier, at: point)
            let edit = try SurfacePlacement.addingPairs(to: original)
            let other = point + offset
            XCTAssertEqual(edit.cells, [point, other])
            XCTAssertEqual(edit.pairedPlacement, [point: other])
            XCTAssertEqual(edit.pattern?.state(at: point, in: edit.selection), original.state)
            XCTAssertEqual(edit.pattern?.state(at: other, in: edit.selection), try BlockCatalog.resolve(expected))
            XCTAssertEqual(original.cells, [point])
            let objects = try Set(edit.cells!.map(\.column)).flatMap { address in
                let source = ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0)
                return try BlockFill.changes(in: source,edit: edit).flatMap(\.addedObjects)
            }
            if identifier.contains("_bed") {
                XCTAssertEqual(Set(objects.map(\.position)), [point, other])
                for object in objects {
                    XCTAssertEqual(
                        object.data,
                        .compound([
                            "id": .string("minecraft:bed"), "x": .int(Int32(object.position.x)),
                            "y": .int(Int32(object.position.y)), "z": .int(Int32(object.position.z)),
                        ]))
                }
            } else {
                XCTAssertTrue(objects.isEmpty)
            }
        }
    }

    func testSparseMixtureKeepsTheOriginalGradientAfterAddingCompanions() throws {
        let bed = try BlockCatalog.resolve("red_bed[facing=west]")
        let stone = try BlockCatalog.resolve("stone")
        let points = [0, 2, 3].map { BlockPosition(x: $0, y: 5, z: 0) }
        let selection = BlockSelection(points[0], points[2])
        let pattern = BlockPattern(entries: [.init(state: bed, weight: 3), .init(state: stone, weight: 2)], seed: 7, gradient: .x)
        let original = RegionEdit(selection: selection, state: stone, pattern: pattern, cells: Set(points))
        let expanded = try SurfacePlacement.addingPairs(to: original)
        XCTAssertEqual(expanded.cells?.count, 5)
        XCTAssertEqual(expanded.selection.lower.x, -1)
        for point in points {
            XCTAssertEqual(expanded.pattern?.state(at: point, in: expanded.selection), pattern.state(at: point, in: selection))
        }
        XCTAssertEqual(expanded.pattern?.state(at: points[1], in: expanded.selection), bed)
    }

    func testAllTerrestrialDoublePlantsUseBothHalvesWithoutInferringOtherFamilies() throws {
        let point = BlockPosition(x: -1, y: 15, z: -1)
        let catalog = try BlockCatalog.shared.get()
        let plants = ["large_fern", "lilac", "peony", "pitcher_plant", "rose_bush", "sunflower", "tall_grass"]
        XCTAssertEqual(
            Set(catalog.blocks.filter { ["minecraft:double_plant", "minecraft:tall_flower"].contains($0.value.type ?? "") }.keys),
            Set(plants.map { "minecraft:" + $0 }))
        for name in plants {
            for half in ["lower", "upper"] {
                let original = try paint(name + "[half=" + half + "]", at: point)
                let edit = try SurfacePlacement.addingPairs(to: original)
                let other = point + SIMD3(0, half == "lower" ? 1 : -1, 0)
                XCTAssertEqual(edit.cells, [point, other])
                XCTAssertEqual(edit.pairedPlacement, [point: other])
                XCTAssertEqual(edit.pattern?.state(at: point, in: edit.selection), original.state)
                XCTAssertEqual(
                    edit.pattern?.state(at: other, in: edit.selection),
                    try BlockCatalog.resolve(name + "[half=" + (half == "lower" ? "upper" : "lower") + "]"))
                let source = ChunkColumn(address: point.column,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0)
                XCTAssertTrue(try BlockFill.changes(in: source,edit: edit).flatMap(\.addedObjects).isEmpty)
                for version in [3700, 3837, 3955] {
                    let empty = ChunkColumn(address: point.column, dataVersion: version, sections: [:], sourceBytes: 0, fingerprint: 0)
                    XCTAssertEqual(try BlockFill.changes(in: empty, edit: edit).reduce(0) { $0 + $1.changedCells.count }, 2)
                    XCTAssertEqual(try BlockFill.changes(in: empty, edit: original).first?.changedCells, [point.index])
                }
            }
        }
        for identifier in ["pitcher_crop[age=0]", "pitcher_crop[age=4]", "small_dripleaf", "tall_seagrass", "oak_stairs"] {
            let original = try paint(identifier, at: point)
            XCTAssertEqual(try SurfacePlacement.addingPairs(to: original).cells, [point])
        }
    }

    func testContinuousPairedStrokesCoverCompanionsInEitherDirection() throws {
        let point = BlockPosition(x: -1, y: 15, z: -1)
        for (identifier,offset) in [
            ("oak_door",SIMD3(0,1,0)), ("sunflower",SIMD3(0,1,0)),
            ("oak_door[half=upper]",SIMD3(0,-1,0)),
            ("red_bed[facing=east]",SIMD3(1,0,0)), ("red_bed[facing=west]",SIMD3(-1,0,0)),
            ("red_bed[facing=north]",SIMD3(0,0,-1)), ("red_bed[facing=south]",SIMD3(0,0,1)),
            ("red_bed[part=head,facing=east]",SIMD3(-1,0,0))
        ] {
            for count in [2,3,4] {
                let points = (0..<count).map { point+offset &* $0 }
                var input = try paint(identifier,at: point)
                input.selection = BlockSelection(points.first!,points.last!)
                input.cells = Set(points)
                let edit = try SurfacePlacement.addingPairs(to: input)
                let covered = Set((0..<(count+count%2)).map { point+offset &* $0 })
                XCTAssertEqual(edit.cells,covered,identifier)
                XCTAssertEqual(edit.pairedPlacement.count,(count+1)/2,identifier)
                for (anchor,other) in edit.pairedPlacement {
                    XCTAssertEqual(other,anchor+offset)
                    XCTAssertEqual(edit.pattern?.state(at: anchor,in: edit.selection),input.state)
                }
                input.cells = Set(points.reversed())
                let reversed = try SurfacePlacement.addingPairs(to: input)
                XCTAssertEqual(reversed.pairedPlacement,edit.pairedPlacement)
                XCTAssertEqual(reversed.cells,edit.cells)
            }
        }
    }

    func testIncompatibleCompanionExcludedAreaAndCancellationRejectTheWholeExpansion() throws {
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let other = BlockPosition(x: 1, y: 2, z: 1)
        let original = try paint("oak_door", at: point)
        XCTAssertThrowsError(try SurfacePlacement.addingPairs(to: original, allowed: { $0 != other }))
        var overlapping = original
        overlapping.selection = BlockSelection(point, other)
        overlapping.cells = [point, other]
        overlapping.pattern = BlockPattern(entries: [.init(state: original.state,weight: 1)],seed: 0)
        overlapping.pattern?.overrides = [other: .init(state: try BlockCatalog.resolve("stone"),weight: 1)]
        XCTAssertThrowsError(try SurfacePlacement.addingPairs(to: overlapping))
        overlapping.pattern?.overrides = [other: .init(state: try BlockCatalog.resolve("oak_door[facing=east]"),weight: 1)]
        XCTAssertThrowsError(try SurfacePlacement.addingPairs(to: overlapping))
        XCTAssertThrowsError(try SurfacePlacement.addingPairs(to: original, check: { throw CancellationError() }))
        let edge = try paint("oak_door", at: BlockPosition(x: 0, y: 2047, z: 0))
        XCTAssertThrowsError(try SurfacePlacement.addingPairs(to: edge))
        XCTAssertEqual(original.cells, [point])
        let untouched = try paint("dandelion", at: point)
        XCTAssertEqual(try SurfacePlacement.addingPairs(to: untouched).cells, [point])
    }

    func testOccupiedFilteredQuarantinedAndUnknownSchemaCellsRefusePlacement() throws {
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let other = BlockPosition(x: 1, y: 2, z: 1)
        let edit = try SurfacePlacement.addingPairs(to: paint("oak_door", at: point))
        let empty = ChunkColumn(address: point.column, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        XCTAssertEqual(try BlockFill.changes(in: empty, edit: edit).first?.changedCells, [point.index, other.index])
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[other.index] = 1
        let occupied = ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, try BlockCatalog.resolve("stone")], indices: indices)], sourceBytes: 0, fingerprint: 0)
        XCTAssertThrowsError(try BlockFill.changes(in: occupied, edit: edit))
        var filtered = edit
        filtered.predicate = .height(1...1)
        XCTAssertThrowsError(try BlockFill.changes(in: empty, edit: filtered))
        for position in [nil, point.vector, other.vector] {
            var quarantined = empty
            quarantined.quarantined = [
                QuarantinedRecord(
                    column: point.column, folder: "region", path: ["block_entities"],
                    index: 0, payload: Data([1]), reason: "Unknown", position: position)
            ]
            XCTAssertThrowsError(try BlockFill.changes(in: quarantined, edit: edit))
        }
        let unknown = ChunkColumn(address: point.column, dataVersion: 3465, sections: [:], sourceBytes: 0, fingerprint: 0)
        XCTAssertThrowsError(try BlockFill.changes(in: unknown, edit: edit))
        var withData = empty
        withData.blockEntities = [BlockEntity(position: point, data: .compound(["id": .string("test:unknown"), "keep": .long(7)]))]
        XCTAssertThrowsError(try BlockFill.changes(in: withData, edit: edit))
        var missing = edit
        missing.cells = [point]
        XCTAssertThrowsError(try BlockFill.changes(in: empty, edit: missing))
    }
}
