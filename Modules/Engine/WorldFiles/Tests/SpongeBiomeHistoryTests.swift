import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class SpongeBiomeHistoryTests: XCTestCase {
    func testExplicitAndAutomaticGrowthSaveUndoRedoKeepEveryBiomeOnEveryAxis() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for version in [2, 3] {
            for automatic in [false, true] {
                for axis in 0..<3 {
                    for direction in [-1, 1] {
                        let name = "\(version)-\(automatic)-\(axis)-\(direction)"
                        let file = folder.appendingPathComponent(name + ".schem")
                        let original = try fixture(version: version)
                        try StructureFormat.writeRoot(original, to: file)
                        let source = try StructureSource(file: file)
                        let document = document(source)
                        var low = source.bounds.lower
                        var high = source.bounds.upper
                        let delta = BlockPosition(x: axis == 0 ? 4 : 0, y: axis == 1 ? 2 : 0, z: axis == 2 ? 4 : 0)
                        if direction < 0 { low = low - delta } else { high = high + delta }
                        let extent = BlockSelection(low, high)
                        let point = direction < 0 ? low : high
                        if automatic {
                            _ = try await document.edit(
                                [RegionEdit(selection: BlockSelection(point, point), state: BlockCatalog.resolve("gold_block")).expandingStructure()],
                                label: "Place outside", id: UUID())
                        } else {
                            _ = try await document.growStructure(to: extent, id: UUID())
                        }
                        for phase in 0..<3 {
                            if phase == 1 { _ = try await document.undo(id: UUID()) }
                            if phase == 2 { _ = try await document.redo(id: UUID()) }
                            let expected = phase == 1 ? source.bounds : extent
                            _ = try await document.save()
                            let saved = try StructureSource(file: file)
                            XCTAssertEqual(saved.bounds, expected, name)
                            let body = saved.root["Schematic"] ?? saved.root
                            let before = original["Schematic"] ?? original
                            guard case .bytes(let data)? = version == 3 ? body["Biomes"]?["Data"] : body["BiomeData"] else {
                                return XCTFail("Missing saved biome stream")
                            }
                            let actual = try decode(data)
                            var wanted: [UInt32] = []
                            let vertical = version == 3 ? expected.lower.y...expected.upper.y : expected.lower.y...expected.lower.y
                            for y in vertical {
                                for z in expected.lower.z...expected.upper.z {
                                    for x in expected.lower.x...expected.upper.x {
                                        let oldX = min(max(x, source.bounds.lower.x), source.bounds.upper.x) - source.bounds.lower.x
                                        let oldY = min(max(y, source.bounds.lower.y), source.bounds.upper.y) - source.bounds.lower.y
                                        let oldZ = min(max(z, source.bounds.lower.z), source.bounds.upper.z) - source.bounds.lower.z
                                        wanted.append(biome(oldX, oldY, oldZ, version: version))
                                    }
                                }
                            }
                            XCTAssertEqual(actual, wanted, "\(name), phase \(phase)")
                            XCTAssertEqual(body["Offset"], before["Offset"])
                            XCTAssertEqual(body["Foreign"], before["Foreign"])
                            if version == 3 {
                                for key in ["Palette", "Foreign", "Empty"] { XCTAssertEqual(body["Biomes"]?[key], before["Biomes"]?[key]) }
                                XCTAssertEqual(body["Blocks"]?["Foreign"], before["Blocks"]?["Foreign"])
                                XCTAssertEqual(saved.root["ForeignWrapper"], original["ForeignWrapper"])
                            } else {
                                XCTAssertEqual(body["BiomePalette"], before["BiomePalette"])
                                XCTAssertEqual(body["BiomePaletteMax"], before["BiomePaletteMax"])
                            }
                            let shift = source.bounds.lower - saved.bounds.lower
                            for y in 0..<4 {
                                for z in 0..<8 {
                                    for x in 0..<8 {
                                        XCTAssertEqual(saved.clipboard.state(BlockPosition(x: x, y: y, z: z) + shift)?.name, "minecraft:stone", name)
                                    }
                                }
                            }
                            if automatic, phase != 1 { XCTAssertEqual(saved.clipboard.state(point - saved.bounds.lower)?.name, "minecraft:gold_block") }
                            let status = await document.status()
                            let history = await document.history()
                            XCTAssertFalse(status.isDirty)
                            XCTAssertEqual(history.entries.count, 1)
                            XCTAssertEqual(history.cursor, phase == 1 ? 0 : 1)
                        }
                    }
                }
            }
        }
    }

    func testBlockEditsKeepTheExactBiomePayloadAndMissingBiomesStayMissing() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for version in [2, 3] {
            for included in [false, true] {
                let file = folder.appendingPathComponent("\(version)-\(included).schem")
                let root = try fixture(version: version, biomes: included)
                try StructureFormat.writeRoot(root, to: file)
                let source = try StructureSource(file: file)
                let document = document(source)
                let point = source.bounds.lower
                if included {
                    _ = try await document.fill(BlockSelection(point, point), with: BlockCatalog.resolve("glass"), id: UUID())
                } else {
                    _ = try await document.growStructure(to: BlockSelection(point - BlockPosition(x: 1, y: 1, z: 1), source.bounds.upper), id: UUID())
                }
                _ = try await document.save()
                let saved = try StructureSource(file: file)
                let body = saved.root["Schematic"] ?? saved.root
                let before = root["Schematic"] ?? root
                for key in ["Biomes", "BiomeData", "BiomePalette", "BiomePaletteMax"] { XCTAssertEqual(body[key], before[key]) }
                if included { XCTAssertEqual(saved.clipboard.state(point - saved.bounds.lower)?.name, "minecraft:glass") }
            }
        }
    }

    func testMalformedBiomesRefuseBeforePublicationAndKeepDirtyHistoryAndRetry() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for version in [2, 3] {
            let file = folder.appendingPathComponent("invalid-\(version).schem")
            let root = try fixture(version: version, malformed: true)
            try StructureFormat.writeRoot(root, to: file)
            let original = try Data(contentsOf: file)
            let source = try StructureSource(file: file)
            let document = document(source)
            _ = try await document.growStructure(to: BlockSelection(source.bounds.lower - BlockPosition(x: 1, y: 0, z: 0), source.bounds.upper), id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                let before = try Data(contentsOf: file)
                if phase == 1 {
                    _ = try await document.save()
                    let restored = try StructureSource(file: file)
                    XCTAssertEqual(
                        (restored.root["Schematic"] ?? restored.root)[version == 3 ? "Biomes" : "BiomeData"],
                        (root["Schematic"] ?? root)[version == 3 ? "Biomes" : "BiomeData"])
                } else {
                    do {
                        _ = try await document.save()
                        XCTFail("Malformed biome data was published")
                    } catch { XCTAssertTrue(error.localizedDescription.contains("biome"), error.localizedDescription) }
                    XCTAssertEqual(try Data(contentsOf: file), before)
                    if phase == 0 { XCTAssertEqual(before, original) }
                }
                let status = await document.status()
                XCTAssertEqual(status.isDirty, phase != 1)
                XCTAssertEqual(status.canUndo, phase != 1)
                XCTAssertEqual(status.canRedo, phase == 1)
            }
        }
    }

    private func fixture(version: Int, biomes: Bool = true, malformed: Bool = false) throws -> NBT {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(8, 4, 8), palette: [try BlockCatalog.resolve("stone")], indices: Array(repeating: 0, count: 256), objects: [])
        let generated = try StructureFormat.root(value, spongeVersion: version)
        guard case .compound(var body) = generated["Schematic"] ?? generated else { throw WorldError.invalid("Invalid fixture") }
        body["Offset"] = .ints([23, -9, 17])
        body["Foreign"] = .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])])
        if case .compound(var blocks)? = body["Blocks"] {
            blocks["Foreign"] = .short(321)
            body["Blocks"] = .compound(blocks)
        }
        if biomes {
            let palette: NBT = .compound(["minecraft:desert": .int(0), "minecraft:forest": .int(128), "test:ridge": .int(16384)])
            var bytes = Data()
            for y in 0..<(version == 3 ? 4 : 1) {
                for z in 0..<8 {
                    for x in 0..<8 {
                        switch biome(x, y, z, version: version) {
                        case 0: bytes.append(0)
                        case 128: bytes.append(contentsOf: [128, 1])
                        default: bytes.append(contentsOf: [128, 128, 1])
                        }
                    }
                }
            }
            if malformed { bytes.removeLast() }
            if version == 3 {
                body["Biomes"] = .compound(["Palette": palette, "Data": .bytes(bytes), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])])
            } else {
                body["BiomePalette"] = palette
                body["BiomePaletteMax"] = .int(16385)
                body["BiomeData"] = .bytes(bytes)
            }
        }
        if version == 3 {
            return .compound(["Schematic": .compound(body), "StructuraOrigin": .ints([-7, -3, 11]), "ForeignWrapper": .short(42)])
        }
        body["StructuraOrigin"] = .ints([-7, -3, 11])
        return .compound(body)
    }

    private func biome(_ x: Int, _ y: Int, _ z: Int, version: Int) -> UInt32 {
        if x < 4 { return version == 3 && y >= 2 ? 16384 : 0 }
        return z < 4 ? 128 : 16384
    }

    private func decode(_ bytes: Data) throws -> [UInt32] {
        var result: [UInt32] = []
        var number: UInt32 = 0
        var multiplier: UInt32 = 1
        for byte in bytes {
            number += UInt32(byte % 128) * multiplier
            if byte < 128 {
                result.append(number)
                number = 0
                multiplier = 1
            } else {
                guard multiplier < 1 << 28 else { throw WorldError.invalid("Invalid test biome stream") }
                multiplier *= 128
            }
        }
        guard multiplier == 1 else { throw WorldError.invalid("Truncated test biome stream") }
        return result
    }

    private func document(_ source: StructureSource) -> WorldDocument {
        let reader = SpongeHistoryReader(source)
        return WorldDocument(
            world: source.file, bounds: source.bounds, persistence: DocumentPersistence.structure(source),
            sourcesChanged: { backing, _ in await reader.update(backing) }
        ) { try await reader.read($0) }
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private actor SpongeHistoryReader {
    private var source: StructureSource
    init(_ source: StructureSource) { self.source = source }
    func read(_ address: ColumnAddress) throws -> DocumentSource? {
        source.columns[address] == nil ? nil : try DocumentPersistence.structure(source).source(address)
    }
    func update(_ backing: any DocumentBacking) {
        if case .structure(let source)? = backing as? DocumentPersistence { self.source = source }
    }
}
