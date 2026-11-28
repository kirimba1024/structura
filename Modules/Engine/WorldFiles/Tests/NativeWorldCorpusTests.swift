import CryptoKit
import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class NativeWorldCorpusTests: XCTestCase {
    private struct Provenance: Decodable {
        let version: String
        let serverSha256: String
        let files: [String: String]
    }

    private let addresses = [ColumnAddress(x: 31, z: 0), .init(x: 32, z: 0), .init(x: 31, z: 1), .init(x: 32, z: 1)]
    private let files = ["level.dat", "region/r.0.0.mca", "region/r.1.0.mca", "entities/r.0.0.mca", "entities/r.1.0.mca", "provenance.json"]
    private let point = BlockPosition(x: 510, y: 64, z: 4)

    func testNativeCorpusKeepsAllTwelveNBTTypesAndPassengerOwnershipAcrossTheRegionBoundary() throws {
        let (root, original) = try input()
        let reader = AnvilReader(world: root)
        let found = try reader.regionFiles().flatMap { try $0.columns() }
        XCTAssertEqual(Set(found), Set(addresses))
        let columns = try columns(root)
        XCTAssertEqual(columns.count, 4)
        XCTAssertTrue(columns.allSatisfy { $0.dataVersion == 3955 && $0.isFullyGenerated && $0.quarantined == nil })
        try verifyObjects(columns)
        XCTAssertEqual(try bytes(root), original)
    }

    func testNativeCorpusSaveUndoAndReopenKeepTheContainersAndEntityFiles() async throws {
        let (root, original) = try input()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-native-fast-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.copyItem(at: root, to: directory)
        let backing = DocumentPersistence.world(directory)
        let document = WorldDocument(world: directory, persistence: backing) { try backing.source($0) }
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let selection = BlockSelection(point, point)
        let originalObjects = try columns(root).flatMap(\.blockEntities)
        _ = try await document.fill(selection, with: glass, id: UUID())
        for stage in 0..<3 {
            if stage == 1 { _ = try await document.undo(id: UUID()) }
            if stage == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let reopened = try columns(directory)
            let column = try XCTUnwrap(reopened.first { $0.address == point.column })
            XCTAssertEqual(column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15).name, stage == 1 ? "minecraft:stone" : glass.name)
            XCTAssertEqual(reopened.flatMap(\.blockEntities), originalObjects)
            try verifyObjects(reopened)
            for file in ["level.dat", "entities/r.0.0.mca", "entities/r.1.0.mca", "provenance.json"] {
                XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(file)), original[file], file)
            }
        }
        XCTAssertEqual(try bytes(root), original)
    }

    private func input() throws -> (URL, [String: Data]) {
        let root = try TestResources.repositoryURL("fixtures/vanilla-server/1.21.1-r3")
        let data = try bytes(root)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let provenance = try decoder.decode(Provenance.self, from: XCTUnwrap(data["provenance.json"]))
        XCTAssertEqual(provenance.version, "1.21.1")
        XCTAssertEqual(provenance.serverSha256, "e3bc55693e93cda0188f2e60aea28113fc647c5e85a15fa3d1b347349231b4bb")
        XCTAssertEqual(Set(provenance.files.keys), Set(files.filter { $0 != "provenance.json" }))
        for file in files where file != "provenance.json" {
            let digest = SHA256.hash(data: try XCTUnwrap(data[file])).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(digest, provenance.files[file], file)
        }
        return (root, data)
    }

    private func bytes(_ root: URL) throws -> [String: Data] {
        try Dictionary(uniqueKeysWithValues: files.map { ($0, try Data(contentsOf: root.appendingPathComponent($0))) })
    }

    private func columns(_ root: URL) throws -> [ChunkColumn] {
        let backing = DocumentPersistence.world(root)
        return try addresses.map { try XCTUnwrap(backing.source($0)?.column) }
    }

    private func verifyObjects(_ columns: [ChunkColumn]) throws {
        let objects = columns.flatMap(\.blockEntities)
        let chest = try XCTUnwrap(objects.first { $0.position == BlockPosition(x: 510, y: 64, z: 2) })
        let item = try XCTUnwrap(chest.data["Items"]?.items.first)
        XCTAssertEqual(item["id"], .string("minecraft:stone"))
        XCTAssertEqual(item["count"], .int(3))
        let expected: NBT = .compound([
            "byte": .byte(1), "short": .short(2), "int": .int(3), "long": .long(9_007_199_254_740_993), "float": .float(1.25), "double": .double(2.5),
            "bytes": .bytes(Data([1, 254])), "ints": .ints([3, -4]), "longs": .longs([5, UInt64(bitPattern: -6)]), "text": .string("kept"),
            "list": .list(type: 10, [.compound(["value": .short(1)])]), "empty": .compound([:]),
        ])
        XCTAssertEqual(item["components"]?["minecraft:custom_data"], expected)
        XCTAssertNotNil(objects.first { $0.position == BlockPosition(x: 511, y: 64, z: 2) && $0.data["id"]?.text == "minecraft:sign" })
        let entities = columns.flatMap(\.entities)
        XCTAssertEqual(entities.count, 3)
        XCTAssertEqual(Set(entities.map(\.id)), ["minecraft:pig", "minecraft:chicken", "minecraft:cow"])
        let parent = try XCTUnwrap(entities.first { $0.id == "minecraft:pig" })
        let child = try XCTUnwrap(entities.first { $0.id == "minecraft:chicken" })
        XCTAssertEqual(parent.data["Passengers"]?.items, [child.data])
        XCTAssertEqual(child.vehicle?.id, parent.id)
        XCTAssertEqual(child.containerColumn, try EntityTree.block(parent.data).column)
        XCTAssertEqual(Set(entities.compactMap { EntityIdentity($0.data) }).count, 3)
    }
}
