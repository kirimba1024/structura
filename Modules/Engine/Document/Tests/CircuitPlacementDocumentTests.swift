import Formats
import Voxel
import WorldModel
import XCTest

@testable import Document

final class CircuitPlacementDocumentTests: XCTestCase {
    private func document(
        _ states: [BlockPosition: BlockState], version: Int = 3955, missing: Set<ColumnAddress> = [],
        bounds: BlockSelection? = nil
    ) -> WorldDocument {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for (address, points) in Dictionary(grouping: states.keys, by: \.column) {
            var sections: [Int: SectionPage] = [:]
            for (y, entries) in Dictionary(grouping: points, by: \.section) {
                var palette = [BlockState.air]
                var indices = [UInt16](repeating: 0, count: 4096)
                for point in entries {
                    palette.append(states[point]!)
                    indices[point.index] = UInt16(palette.count - 1)
                }
                sections[y] = SectionPage(y: y, palette: palette, indices: indices)
            }
            columns[address] = ChunkColumn(address: address, dataVersion: version, sections: sections, sourceBytes: 0, fingerprint: 0)
        }
        let captured = columns
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory-circuits/" + UUID().uuidString), bounds: bounds) { address in
            guard !missing.contains(address) else { return nil }
            return DocumentSource(
                column: captured[address] ?? ChunkColumn(address: address, dataVersion: version, sections: [:], sourceBytes: 0, fingerprint: 0),
                digest: Data([1]))
        }
    }
    private func paint(_ identifier: String, at point: BlockPosition) throws -> [RegionEdit] {
        let choice = try SurfacePlacement.choice(identifier)
        let edit = RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(entries: [choice], seed: 0), cells: [point])
        return try EditProposal.edit(edit, brush: true).validatedEdits()
    }
    private func state(_ prepared: DocumentEditPreparation, at point: BlockPosition) throws -> BlockState {
        try XCTUnwrap(prepared.after[point.column]?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15))
    }
    func testRailCurveAndRaisedPoweredKindsAcrossSignedSeamsAreOneUndo() async throws {
        for version in [3700, 3837, 3955] {
            for x in [-1, 15] {
                let point = BlockPosition(x: x, y: -1, z: 15)
                let north = point + BlockDirection.north.vector
                let east = point + BlockDirection.east.vector
                let doc = document([north: try BlockCatalog.resolve("rail"), east: try BlockCatalog.resolve("rail[shape=east_west]")], version: version)
                let corner = try await doc.prepareEdit(paint("rail[waterlogged=true]", at: point), label: "Rail corner", context: [])
                XCTAssertEqual(try state(corner, at: point).properties["shape"], "north_east")
                XCTAssertEqual(try state(corner, at: point).properties["waterlogged"], "true")
                let clean = await doc.status()
                XCTAssertFalse(clean.isDirty)
                _ = try await doc.apply(corner.edit, id: UUID())
                _ = try await doc.undo(id: UUID())
                let restored = try await doc.column(point.column)
                XCTAssertTrue(restored?.sections[-1]?.state(x & 15, 15, 15).isAir ?? true)
                _ = try await doc.redo(id: UUID())
                let history = await doc.history()
                XCTAssertEqual(history.entries.count, 1)
                for name in ["powered_rail", "detector_rail", "activator_rail"] {
                    let upper = east + BlockDirection.up.vector
                    let raised = document([upper: try BlockCatalog.resolve("rail"), point: try BlockCatalog.resolve("water")], version: version)
                    let prepared = try await raised.prepareEdit(paint(name + "[powered=true]", at: point), label: "Raised rail", context: [])
                    let result = try state(prepared, at: point)
                    XCTAssertEqual(result.properties["shape"], "ascending_east")
                    XCTAssertEqual(result.properties["powered"], "true")
                    XCTAssertEqual(result.properties["waterlogged"], "true")
                }
            }
        }
    }
    func testNewRailUpdatesItsPartnerWithoutReconnectingTheSecondRing() async throws {
        let point = BlockPosition(x: 14, y: 0, z: 0)
        let first = point + SIMD3(1, 0, 0)
        let second = point + SIMD3(2, 0, 0)
        let original = try BlockCatalog.resolve("rail")
        let doc = document([first: original, second: original, second + BlockDirection.south.vector: original])
        let prepared = try await doc.prepareEdit(paint("rail", at: point), label: "Rail partners", context: [])
        XCTAssertEqual(try state(prepared, at: point).properties["shape"], "east_west")
        XCTAssertEqual(try state(prepared, at: first).properties["shape"], "east_west")
        XCTAssertEqual(try state(prepared, at: second), original)
        XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
        _ = try await doc.apply(prepared.edit, id: UUID())
        _ = try await doc.undo(id: UUID())
        let restored = try await doc.column(second.column)
        XCTAssertEqual(restored?.sections[0]?.state(0, 0, 0), original)
    }
    func testErasingACurveEndpointKeepsTheSurvivingRailAndItsWater() async throws {
        for version in [3700, 3837, 3955] {
            let point = BlockPosition(x: -1, y: -1, z: 3)
            let east = point + BlockDirection.east.vector
            let original = try BlockCatalog.resolve("rail[shape=north_east,waterlogged=true]")
            let doc = document(
                [
                    point: original, east: try BlockCatalog.resolve("rail[shape=east_west]"),
                    point + BlockDirection.north.vector: try BlockCatalog.resolve("rail"),
                ], version: version)
            let prepared = try await doc.prepareEdit(paint("air", at: east), label: "Erase rail endpoint", context: [])
            XCTAssertEqual(try state(prepared, at: point), original)
            XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
            _ = try await doc.apply(prepared.edit, id: UUID())
            _ = try await doc.undo(id: UUID())
            let restored = try await doc.column(point.column)
            XCTAssertEqual(restored?.sections[-1]?.state(15, 15, 3), original)
        }
    }
    func testAThirdRailAndNewSignalSourcePreserveTheJunctionUntilTheOldSourceChanges() async throws {
        let point = BlockPosition.zero
        let east = point + BlockDirection.east.vector
        let original = try BlockCatalog.resolve("rail[shape=south_west]")
        let doc = document([
            point: original, point + BlockDirection.south.vector: try BlockCatalog.resolve("rail"),
            point + BlockDirection.west.vector: try BlockCatalog.resolve("rail[shape=east_west]"),
        ])
        let prepared = try await doc.prepareEdit(paint("rail", at: east), label: "Third rail", context: [])
        XCTAssertEqual(try state(prepared, at: point), original)
        XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
        _ = try await doc.apply(prepared.edit, id: UUID())
        let north = point + BlockDirection.north.vector
        let switched = try await doc.prepareEdit(paint("lever[powered=false]", at: north), label: "Junction signal source", context: [])
        XCTAssertEqual(try state(switched, at: point), original)
        _ = try await doc.apply(switched.edit, id: UUID())
        let powered = try await doc.prepareEdit(paint("lever[powered=true]", at: north), label: "Powered junction", context: [])
        XCTAssertEqual(try state(powered, at: point), original)
        _ = try await doc.apply(powered.edit, id: UUID())
        let removed = try await doc.prepareEdit(paint("air", at: north), label: "Remove junction signal", context: [])
        XCTAssertEqual(try state(removed, at: point).properties["shape"], "south_east")
        _ = try await doc.apply(removed.edit, id: UUID())
        _ = try await doc.undo(id: UUID())
        let restored = try await doc.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(0, 0, 0), original)
        _ = try await doc.redo(id: UUID())
        let redone = try await doc.column(point.column)
        XCTAssertEqual(redone?.sections[0]?.state(0, 0, 0).properties["shape"], "south_east")
    }

    func testSignalChangesPreserveNonJunctionsAndPoweredRailShapesWithOneUndo() async throws {
        let point = BlockPosition(x: -1, y: -1, z: 15)
        let source = point + BlockDirection.up.vector
        let sides: [BlockDirection] = [.north, .south, .east, .west]
        for version in [3700, 3837, 3955] {
            for name in ["rail", "powered_rail", "detector_rail", "activator_rail"] {
                for count in [2, 3, 4] {
                    if name == "rail", count == 3 { continue }
                    let original = try BlockCatalog.resolve(
                        name == "rail" ? "rail[shape=north_east,waterlogged=true]" : name + "[shape=east_west,powered=true,waterlogged=true]")
                    var world = [point: original, source: try BlockCatalog.resolve("redstone_block")]
                    for side in sides.prefix(count) { world[point + side.vector] = try BlockCatalog.resolve("rail") }
                    let doc = document(world, version: version)
                    let prepared = try await doc.prepareEdit(paint("stone", at: source), label: "Replace rail signal", context: [])
                    XCTAssertEqual(try state(prepared, at: point), original, "\(version) \(name) with \(count) neighbours")
                    XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
                    _ = try await doc.apply(prepared.edit, id: UUID())
                    _ = try await doc.undo(id: UUID())
                    let restored = try await doc.column(point.column)
                    XCTAssertEqual(restored?.sections[-1]?.state(15, 15, 15), original)
                    _ = try await doc.redo(id: UUID())
                    let redone = try await doc.column(point.column)
                    XCTAssertEqual(redone?.sections[-1]?.state(15, 15, 15), original)
                    let history = await doc.history()
                    XCTAssertEqual(history.entries.count, 1)
                }
            }
        }
    }
    func testJunctionUsesSavedLeverAndConductorSignalWithoutChangingPower() async throws {
        let point = BlockPosition.zero
        for source in ["lever[powered=true]", "redstone_block", "redstone_wire[power=9,north=side,east=side,south=side,west=side]"] {
            for throughBlock in [false, true] {
                var world: [BlockPosition: BlockState] = [:]
                for side in [BlockDirection.north, .south, .east] { world[point + side.vector] = try BlockCatalog.resolve("rail") }
                let west = point + BlockDirection.west.vector
                if throughBlock { world[west] = try BlockCatalog.resolve("stone") }
                let identifier = throughBlock && source.hasPrefix("lever") ? "lever[powered=true,face=wall,facing=west]" : source
                world[west + SIMD3(throughBlock ? -1 : 0, 0, 0)] = try BlockCatalog.resolve(identifier)
                let doc = document(world)
                let prepared = try await doc.prepareEdit(paint("rail", at: point), label: "Powered junction", context: [])
                XCTAssertEqual(
                    try state(prepared, at: point).properties["shape"], throughBlock && source == "redstone_block" ? "south_east" : "north_east", source)
                let saved = try state(prepared, at: west + SIMD3(throughBlock ? -1 : 0, 0, 0))
                XCTAssertEqual(saved.properties["power"], world[west + SIMD3(throughBlock ? -1 : 0, 0, 0)]?.properties["power"])
                XCTAssertEqual(saved.properties["powered"], world[west + SIMD3(throughBlock ? -1 : 0, 0, 0)]?.properties["powered"])
            }
        }
    }
    func testWirePaintEraseUpDownAndPowerAcrossColumnAndSectionSeams() async throws {
        for version in [3700, 3837, 3955] {
            for x in [-1, 15] {
                let point = BlockPosition(x: x, y: -1, z: 15)
                let east = point + BlockDirection.east.vector
                let upper = east + BlockDirection.up.vector
                let existing = try BlockCatalog.resolve("redstone_wire[power=11]")
                let doc = document([east: try BlockCatalog.resolve("stone"), upper: existing], version: version)
                let prepared = try await doc.prepareEdit(paint("redstone_wire[power=5]", at: point), label: "Wire rise", context: [])
                XCTAssertEqual(try state(prepared, at: point).properties["east"], "up")
                XCTAssertEqual(try state(prepared, at: point).properties["west"], "side")
                XCTAssertEqual(try state(prepared, at: point).properties["north"], "none")
                XCTAssertEqual(try state(prepared, at: point).properties["power"], "5")
                XCTAssertEqual(try state(prepared, at: upper).properties["west"], "side")
                XCTAssertEqual(try state(prepared, at: upper).properties["power"], "11")
                XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
                _ = try await doc.apply(prepared.edit, id: UUID())
                let erase = try await doc.prepareEdit(paint("air", at: point), label: "Erase wire", context: [])
                let erased = try state(erase, at: upper)
                XCTAssertTrue(BlockDirection.horizontal.allSatisfy { erased.properties[$0.rawValue] == "side" })
                _ = try await doc.apply(erase.edit, id: UUID())
                _ = try await doc.undo(id: UUID())
                let restored = try await doc.column(upper.column)
                XCTAssertEqual(restored?.sections[upper.section]?.state(upper.x & 15, upper.y & 15, upper.z & 15).properties["west"], "side")
                _ = try await doc.undo(id: UUID())
                let original = try await doc.column(upper.column)
                XCTAssertEqual(original?.sections[upper.section]?.state(upper.x & 15, upper.y & 15, upper.z & 15), existing)
            }
        }
    }
    func testWireCapAndStairSupportUpdateTheSameStroke() async throws {
        let point = BlockPosition.zero
        let east = point + BlockDirection.east.vector
        let upper = east + BlockDirection.up.vector
        let wire = try BlockCatalog.resolve("redstone_wire[power=3,east=up,west=side]")
        let doc = document([point: wire, east: try BlockCatalog.resolve("stone"), upper: try BlockCatalog.resolve("redstone_wire")])
        let capped = try await doc.prepareEdit(paint("stone", at: point + BlockDirection.up.vector), label: "Wire cap", context: [])
        XCTAssertEqual(try state(capped, at: point).properties["east"], "side")
        XCTAssertEqual(try state(capped, at: point).properties["power"], "3")
        let stair = document([point: wire, east: try BlockCatalog.resolve("oak_stairs[half=top]"), upper: try BlockCatalog.resolve("redstone_wire")])
        let changed = try await stair.prepareEdit(paint("oak_stairs[half=bottom]", at: east), label: "Wire support", context: [])
        XCTAssertEqual(try state(changed, at: point).properties["east"], "side")
        let trapdoor = document([point: wire, upper: try BlockCatalog.resolve("redstone_wire[power=9]")])
        let climbed = try await trapdoor.prepareEdit(paint("oak_trapdoor[facing=east,open=true]", at: east), label: "Wire and trapdoor", context: [])
        XCTAssertEqual(try state(climbed, at: point).properties["east"], "up")
        XCTAssertEqual(try state(climbed, at: point).properties["north"], "none")
        XCTAssertEqual(try state(climbed, at: upper).properties["power"], "9")
    }
    func testExplicitRailWireAndExactOperationsKeepTheirStates() async throws {
        let point = BlockPosition.zero
        let unknown = point + BlockDirection.east.vector
        for identifier in ["rail[shape=north_east,waterlogged=true]", "redstone_wire[north=none,east=none,south=none,west=none,power=8]"] {
            let doc = document([unknown: .omitted])
            let prepared = try await doc.prepareEdit(paint(identifier, at: point), label: "Explicit circuit", context: [])
            XCTAssertEqual(try state(prepared, at: point), try BlockCatalog.resolve(identifier))
        }
        for identifier in ["rail", "redstone_wire"] {
            let value = try BlockCatalog.resolve(identifier)
            let doc = document([unknown: value])
            let prepared = try await doc.prepareEdit([RegionEdit(selection: BlockSelection(point, point), state: value)], label: "Exact Fill", context: [])
            XCTAssertEqual(try state(prepared, at: point), value)
            XCTAssertEqual(try state(prepared, at: unknown), value)
            XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
        }
        let isolated = document([:], bounds: BlockSelection(point, point))
        let cross = try await isolated.prepareEdit(paint("redstone_wire", at: point), label: "Isolated cross", context: [])
        let crossState = try state(cross, at: point)
        XCTAssertTrue(BlockDirection.horizontal.allSatisfy { crossState.properties[$0.rawValue] == "side" })
        XCTAssertEqual(cross.edit.command.columns, [point.column])
    }
    func testUnknownCircuitNeighboursAndSavedSignalRefuseAtomically() async throws {
        let point = BlockPosition(x: 15, y: 0, z: 0)
        for name in ["rail", "redstone_wire"] {
            for value in [BlockState.omitted, BlockState(name: "test:unknown", properties: [:])] {
                let doc = document([point + BlockDirection.east.vector: value])
                do {
                    _ = try await doc.prepareEdit(paint(name, at: point), label: "Unknown circuit")
                    XCTFail("Unknown circuit context became air")
                } catch {}
                let status = await doc.status()
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(status.canUndo)
            }
        }
        let missing = document([:], missing: [(point + BlockDirection.east.vector).column])
        do {
            _ = try await missing.prepareEdit(paint("rail", at: point), label: "Missing rail")
            XCTFail("An unavailable rail neighbour became air")
        } catch {}
        var world: [BlockPosition: BlockState] = [:]
        for side in [BlockDirection.north, .south, .east] { world[point + side.vector] = try BlockCatalog.resolve("rail") }
        world[point + BlockDirection.west.vector] = try BlockCatalog.resolve("comparator[powered=true]")
        let ambiguous = document(world)
        do {
            _ = try await ambiguous.prepareEdit(paint("rail", at: point), label: "Unknown junction power")
            XCTFail("Comparator output was guessed")
        } catch {}
        let status = await ambiguous.status()
        XCTAssertFalse(status.isDirty)
    }
}
