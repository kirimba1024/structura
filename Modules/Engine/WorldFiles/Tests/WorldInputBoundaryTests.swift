import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldInputBoundaryTests: XCTestCase {
    func testExternalChunkPayloadKeepsItsBytesAndRejectsOversizeBeforeDecoding() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let external = world.appendingPathComponent("region/c.0.0.mcc")
        let reader = AnvilReader(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        let original = try AnvilReader.payload(XCTUnwrap(reader.source(address)))
        var header = Data(repeating: 0, count: 12288)
        header.replaceSubrange(0..<4, with: [0, 0, 2, 1])
        header.replaceSubrange(8192..<8197, with: [0, 0, 0, 1, 0x83])
        try header.write(to: region)
        try original.write(to: external)
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(address))), original)
        try sparse(external, size: (64 << 20) + 1)
        XCTAssertThrowsError(try reader.source(address)) {
            XCTAssertTrue($0.localizedDescription.contains("External chunk exceeds read limit"))
        }
        XCTAssertEqual(try external.resourceValues(forKeys: [.fileSizeKey]).fileSize, (64 << 20) + 1)
        XCTAssertEqual(try Data(contentsOf: region), header)
        try FileManager.default.removeItem(at: external)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: false)
        XCTAssertThrowsError(try reader.source(address)) {
            XCTAssertTrue($0.localizedDescription.contains("Not a regular file"))
        }
        XCTAssertEqual(try Data(contentsOf: region), header)
    }

    func testOptionalPackFilesCanBeAbsentButInvalidActiveInputsCannotFallBack() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pack = world.appendingPathComponent("datapacks/height")
        let file = pack.appendingPathComponent("data/minecraft/dimension_type/overworld.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let level: NBT = .compound([
            "Data": .compound([
                "DataVersion": .int(3955),
                "DataPacks": .compound(["Enabled": .list(type: 8, [.string("vanilla"), .string("file/height")])]),
            ])
        ])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let directory = try WorldDirectory(world)
        XCTAssertEqual(try WorldHeight.read(directory, level: level), .overworld)
        let valid = Data("{\"min_y\":-128,\"height\":768}".utf8)
        try valid.write(to: file)
        XCTAssertEqual(try WorldHeight.read(directory, level: level), WorldHeight(minimum: -128, height: 768))
        let metadata = pack.appendingPathComponent("pack.mcmeta")
        try FileManager.default.createSymbolicLink(at: metadata, withDestinationURL: pack.appendingPathComponent("missing.json"))
        XCTAssertThrowsError(try WorldHeight.read(directory, level: level)) {
            XCTAssertTrue($0.localizedDescription.contains("file/height"))
            XCTAssertTrue($0.localizedDescription.contains("target is unavailable"))
        }
        try FileManager.default.removeItem(at: metadata)
        try sparse(file, size: (1 << 20) + 1)
        XCTAssertThrowsError(try WorldHeight.read(directory, level: level)) {
            XCTAssertTrue($0.localizedDescription.contains("file/height"))
            XCTAssertTrue($0.localizedDescription.contains("exceeds 1 MiB"))
        }
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertThrowsError(try WorldHeight.read(directory, level: level)) {
            XCTAssertTrue($0.localizedDescription.contains("Not a regular file"))
        }
    }

    func testOversizedLegacyRecordRefusesRecoveryWithoutCreatingOutput() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let record = world.appendingPathComponent("record.json")
        let output = world.appendingPathComponent("recovered.nbt")
        try sparse(record, size: (128 << 20) + 1)
        XCTAssertThrowsError(try LegacyDraftImport.recover(world, to: output)) {
            XCTAssertTrue($0.localizedDescription.contains("Legacy record exceeds 128 MiB"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try record.resourceValues(forKeys: [.fileSizeKey]).fileSize, (128 << 20) + 1)
    }

    private func sparse(_ file: URL, size: UInt64) throws {
        try Data().write(to: file)
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try writer.truncate(atOffset: size)
    }
}
