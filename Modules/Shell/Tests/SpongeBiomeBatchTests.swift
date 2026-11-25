import Batch
import Formats
import Foundation
import WorldModel
import XCTest

final class SpongeBiomeBatchTests: XCTestCase {
    func testNativeTrimKeepsTheSurvivingCellsBiomeAndMetadataInBothSpongeVersions() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for cubic in [false, true] {
            for version in [2, 3] {
                let input = folder.appendingPathComponent("source-\(version)-\(cubic).schem")
                let output = folder.appendingPathComponent("trim-\(version)-\(cubic).schem")
                let root = try fixture(version: version, cubic: cubic)
                try StructureFormat.writeRoot(root, to: input)
                let original = try Data(contentsOf: input)
                let report = try await NativeBatch.run(BatchRequest(["trim", "--input", input.path, "--output", output.path]))
                let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String: Any])
                XCTAssertEqual(result["warnings"] as? [String], [])
                let saved = try StructureFormat.decode(Data(contentsOf: output), format: .schem)
                let body = saved["Schematic"] ?? saved
                let before = root["Schematic"] ?? root
                XCTAssertEqual(try StructureFormat.read(output).size, SIMD3(repeating: 1))
                XCTAssertEqual(try StructureFormat.read(output).state(.zero)?.name, "minecraft:stone")
                let expected: UInt8 = cubic ? (version == 3 ? 13 : 4) : 1
                if version == 3 {
                    XCTAssertEqual(body["Biomes"]?["Data"], .bytes(Data([expected])))
                    for key in ["Palette", "Foreign", "Empty"] { XCTAssertEqual(body["Biomes"]?[key], before["Biomes"]?[key]) }
                } else {
                    XCTAssertEqual(body["BiomeData"], .bytes(Data([expected])))
                    XCTAssertEqual(body["BiomePalette"], before["BiomePalette"])
                    XCTAssertEqual(body["BiomePaletteMax"], before["BiomePaletteMax"])
                }
                XCTAssertEqual(body["Offset"], before["Offset"])
                XCTAssertEqual(body["Foreign"], before["Foreign"])
                XCTAssertEqual(try Data(contentsOf: input), original)
            }
        }
    }

    func testNativeTrimRejectsMalformedBiomesBeforeCreatingOutput() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for version in [2, 3] {
            let input = folder.appendingPathComponent("source-\(version).schem")
            let output = folder.appendingPathComponent("trim-\(version).schem")
            try StructureFormat.writeRoot(fixture(version: version, malformed: true), to: input)
            let original = try Data(contentsOf: input)
            do {
                _ = try await NativeBatch.run(BatchRequest(["trim", "--input", input.path, "--output", output.path]))
                XCTFail("Invalid biomes were silently copied into a different frame")
            } catch { XCTAssertTrue(error.localizedDescription.contains("biome"), error.localizedDescription) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            XCTAssertEqual(try Data(contentsOf: input), original)
        }
    }

    private func fixture(version: Int, malformed: Bool = false, cubic: Bool = false) throws -> NBT {
        let size = cubic ? SIMD3<Int>(repeating: 3) : SIMD3(3, 1, 1)
        var indices = Array(repeating: UInt32(0), count: size.x * size.y * size.z)
        indices[indices.count / 2] = 1
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: [.air, try BlockCatalog.resolve("stone")], indices: indices, objects: [])
        let root = try StructureFormat.root(value, spongeVersion: version)
        guard case .compound(var body) = root["Schematic"] ?? root else { throw WorldError.invalid("Invalid fixture") }
        let count = size.x * size.z * (version == 3 ? size.y : 1)
        let palette: NBT = .compound(Dictionary(uniqueKeysWithValues: (0..<count).map { ("test:biome_\($0)", NBT.int(Int32($0))) }))
        let bytes = Data((0..<(malformed ? count - 1 : count)).map(UInt8.init))
        if version == 3 {
            body["Biomes"] = .compound(["Palette": palette, "Data": .bytes(bytes), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])])
        } else {
            body["BiomePalette"] = palette
            body["BiomePaletteMax"] = .int(Int32(count))
            body["BiomeData"] = .bytes(bytes)
        }
        body["Offset"] = .ints([23, -9, 17])
        body["Foreign"] = .short(321)
        if version == 3 { return .compound(["Schematic": .compound(body), "StructuraOrigin": .ints([-7, -3, 11])]) }
        body["StructuraOrigin"] = .ints([-7, -3, 11])
        return .compound(body)
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
