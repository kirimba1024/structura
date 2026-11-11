import Formats
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class MalformedWorldDataTests: XCTestCase {
    func testRegionFailuresRemainRetryableWithoutCachingMissingColumnsOrAnIncompleteCatalog() async throws {
        for brokenLink in [true, false] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let original = try Data(contentsOf: file)
            if brokenLink {
                try FileManager.default.removeItem(at: file)
                try FileManager.default.createSymbolicLink(at: file, withDestinationURL: fixture.world.appendingPathComponent("missing"))
            } else {
                try Data(repeating: 7, count: 4096).write(to: file)
            }
            let store = WorldStore(world: fixture.world)
            for _ in 0..<2 {
                do {
                    _ = try await store.documentSource(SaveWorldFixture.first)
                    XCTFail("Unreadable region became missing terrain")
                } catch { XCTAssertTrue(error.localizedDescription.contains("r.0.0.mca")) }
                do {
                    _ = try await store.mapCatalog()
                    XCTFail("Unreadable region became a completed catalog")
                } catch { XCTAssertTrue(error.localizedDescription.contains("r.0.0.mca")) }
                let healthy = try await store.read(SaveWorldFixture.second)
                XCTAssertEqual(healthy?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
            }
            try FileManager.default.removeItem(at: file)
            try original.write(to: file)
            let repaired = try await store.documentSource(SaveWorldFixture.first)
            XCTAssertEqual(repaired?.column.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
            let catalog = try await store.mapCatalog()
            XCTAssertEqual(Set(catalog.keys), [SaveWorldFixture.first, SaveWorldFixture.second, SaveWorldFixture.neighbor])
            XCTAssertEqual(try Data(contentsOf: file), original)
        }
    }

    private enum Fault: CaseIterable {
        case nonFinitePosition, missingEntityID, tooManyEntities, deepPassengers, duplicateBlockEntity, foreignBlockEntity, fractionalBlockEntity
        case mismatchedEntityChunk, unknownCompression, truncatedChunk, incompleteStatus

        var message: String {
            switch self {
            case .nonFinitePosition: "Invalid entity position"
            case .missingEntityID, .tooManyEntities, .deepPassengers: "Invalid entity data"
            case .duplicateBlockEntity: "Duplicate block entity position"
            case .foreignBlockEntity, .fractionalBlockEntity: "Invalid block entity position"
            case .mismatchedEntityChunk: "Entity chunk address"
            case .unknownCompression: "Chunk compression 99 is not supported"
            case .truncatedChunk: "Invalid chunk length"
            case .incompleteStatus: WorldError.notGenerated.localizedDescription
            }
        }
    }

    func testMalformedRecordsStayVisibleWhileHealthyBlocksAndNeighborsRemainReadableAndFilesUntouched() async throws {
        for fault in Fault.allCases {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            try corrupt(fixture, with: fault)
            let paths = ["region/r.0.0.mca", "entities/r.0.0.mca", "poi/r.0.0.mca"]
            let before = try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }
            let store = WorldStore(world: fixture.world)
            for _ in 0..<2 {
                if [.unknownCompression, .truncatedChunk, .incompleteStatus].contains(fault) {
                    do {
                        _ = try await store.documentSource(SaveWorldFixture.first)
                        XCTFail("Corrupt \(fault) became readable or empty")
                    } catch { XCTAssertTrue(error.localizedDescription.contains(fault.message), "\(fault): \(error.localizedDescription)") }
                } else {
                    let source = try await store.documentSource(SaveWorldFixture.first)
                    let column = try XCTUnwrap(source?.column)
                    XCTAssertEqual(column.sections[0]?.state(1, 1, 1).name, "minecraft:stone", "\(fault)")
                    if fault == .tooManyEntities {
                        XCTAssertEqual(column.entities.count, 20_000)
                        XCTAssertNil(column.quarantined)
                    } else {
                        let records = try XCTUnwrap(column.quarantined)
                        XCTAssertFalse(records.isEmpty)
                        XCTAssertTrue(records.contains { $0.reason.contains(fault.message) }, "\(fault)")
                        XCTAssertTrue(records.allSatisfy { !$0.payload.isEmpty })
                        if fault == .nonFinitePosition || fault == .mismatchedEntityChunk { XCTAssertTrue(records.allSatisfy { $0.position == nil }) }
                        if fault == .duplicateBlockEntity {
                            XCTAssertEqual(records.count, 2)
                            XCTAssertTrue(column.blockEntities.isEmpty)
                        }
                    }
                }
                let neighbor = try await store.read(SaveWorldFixture.neighbor)
                XCTAssertEqual(neighbor?.sections[0]?.state(1, 1, 1).name, "minecraft:stone", "\(fault)")
                XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.neighbor))), fixture.neighborPayload)
            }
            for (path, bytes) in zip(paths, before) { XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent(path)), bytes, "\(fault)") }
        }
    }

    private func corrupt(_ fixture: SaveWorldFixture, with fault: Fault) throws {
        let address = SaveWorldFixture.first
        var terrain = try SaveWorldFixture.fields(fixture.root())
        var entities = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
        let item: NBT = .compound(["id": .string("minecraft:item"), "Pos": .list(type: 6, [.double(1), .double(2), .double(3)])])
        var entity = try SaveWorldFixture.fields(item)
        switch fault {
        case .nonFinitePosition:
            entity["Pos"] = .list(type: 6, [.double(.nan), .double(2), .double(3)])
            entities["Entities"] = .list(type: 10, [.compound(entity)])
        case .missingEntityID:
            entity["id"] = nil
            entities["Entities"] = .list(type: 10, [.compound(entity)])
        case .tooManyEntities: entities["Entities"] = .list(type: 10, Array(repeating: item, count: 20_000))
        case .deepPassengers:
            var node = item
            for _ in 0..<32 {
                var parent = entity
                parent["Passengers"] = .list(type: 10, [node])
                node = .compound(parent)
            }
            entities["Entities"] = .list(type: 10, [node])
        case .mismatchedEntityChunk: entities["Position"] = .ints([1, 0])
        case .duplicateBlockEntity:
            let node = try XCTUnwrap(terrain["block_entities"]?.items.first)
            terrain["block_entities"] = .list(type: 10, [node, node])
        case .foreignBlockEntity, .fractionalBlockEntity:
            var node = try SaveWorldFixture.fields(XCTUnwrap(terrain["block_entities"]?.items.first))
            node["x"] = fault == .foreignBlockEntity ? .int(17) : .double(1.5)
            terrain["block_entities"] = .list(type: 10, [.compound(node)])
        case .incompleteStatus: terrain["Status"] = .string("minecraft:carvers")
        case .unknownCompression, .truncatedChunk:
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            var bytes = try Data(contentsOf: file)
            let offset = (Int(bytes[0]) << 16 | Int(bytes[1]) << 8 | Int(bytes[2])) * 4096
            if fault == .unknownCompression { bytes[offset + 4] = 99 } else { bytes.replaceSubrange(offset..<offset + 4, with: [0, 0, 16, 0]) }
            try bytes.write(to: file)
            return
        }
        try AnvilWriter.write([address: NBTWriter.encode(.compound(terrain))], to: fixture.world.appendingPathComponent("region"))
        try AnvilWriter.write([address: NBTWriter.encode(.compound(entities))], to: fixture.world.appendingPathComponent("entities"))
    }
}
