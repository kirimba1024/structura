import CryptoKit
import Formats
import Foundation
import JigsawCore
import TestSupport
import WorldModel
import XCTest

final class MinecraftJigsawExampleTests: XCTestCase {
    func testCatalogNamesVersionAndUnsupportedHeightAreExplicit() throws {
        let archive = try archive()
        let entries = try JigsawMinecraftExamples.catalog(archive)
        XCTAssertEqual(entries.map(\.title), ["Plains village", "Trial chambers"])
        XCTAssertNil(entries[0].unavailableReason)
        XCTAssertTrue(try XCTUnwrap(entries[1].unavailableReason).contains("variable start height"))
        XCTAssertThrowsError(try JigsawMinecraftExamples.project(entries[1].id, archive: archive, name: "Trial copy"))
        for replacement in [
            Data(#"{"id":"26.3","world_version":3955,"pack_version":{"data":48}}"#.utf8),
            Data(#"{"id":"1.21.1","world_version":3953,"pack_version":{"data":48}}"#.utf8),
            Data(#"{"id":"1.21.1","world_version":3955,"pack_version":{"data":47}}"#.utf8),
        ] {
            XCTAssertThrowsError(try JigsawMinecraftExamples.catalog(self.archive(replacing: ["version.json": replacement])))
        }
    }

    func testCopyClosesCyclesRemapsOnlyOwnedReferencesAndKeepsTypedUnknownData() throws {
        let archive = try archive()
        let bytes = archive.data
        let copy = try JigsawMinecraftExamples.project("minecraft:village_plains", archive: archive, name: "My village")
        XCTAssertEqual(copy.id, "my_village:main")
        XCTAssertEqual(copy.title, "My village")
        XCTAssertEqual(copy.parts.count, 1)
        XCTAssertEqual(copy.pools.count, 1)
        XCTAssertEqual(Set(copy.processors.keys), ["my_village:rules"])
        XCTAssertEqual(copy.generation.startPool, "my_village:rooms")
        XCTAssertEqual(copy.pools[0].fallback, "my_village:rooms")
        XCTAssertEqual(copy.pools[0].elements[0].template, "my_village:room")
        XCTAssertEqual(copy.pools[0].elements[0].processors, "my_village:rules")
        let nested = try XCTUnwrap(copy.pools[0].elements[1].opaque?.fields?["element"]?.fields?["elements"]?.items)
        XCTAssertEqual(nested[0].fields?["location"], .string("my_village:room"))
        XCTAssertEqual(nested[0].fields?["processors"], .string("my_village:rules"))
        XCTAssertEqual(nested[1].fields?["feature"], .string("minecraft:tree"))
        XCTAssertEqual(nested[1].fields?["location"], .string("minecraft:room"))
        let original = try root(template())
        var expected = try XCTUnwrap(original["blocks"]?.items)
        if case .compound(var block) = expected[0], case .compound(var nbt)? = block["nbt"] {
            nbt["pool"] = .string("my_village:rooms")
            block["nbt"] = .compound(nbt)
            expected[0] = .compound(block)
        }
        var expectedRoot = try fields(original)
        expectedRoot["blocks"] = .list(type: 10, expected)
        XCTAssertEqual(try root(copy.parts[0].template), .compound(expectedRoot))
        XCTAssertEqual(copy.parts[0].connectors[0].name, "minecraft:door")
        XCTAssertEqual(copy.parts[0].connectors[0].target, "minecraft:door")
        XCTAssertEqual(copy.generation.naturalPlacement, false)
        XCTAssertEqual(copy.generation.spacing, 34)
        XCTAssertEqual(copy.generation.placementExtras["exclusion_zone"]?.fields?["other_set"], .string("minecraft:villages"))
        XCTAssertEqual(copy.extras["minecraft_source_structure_set"]?.fields?["structures"]?.items?.count, 2)
        XCTAssertNil(copy.generation.structureSetExtras?["structures"])
        XCTAssertFalse(copy.findings().contains { $0.severity == "error" })
        XCTAssertEqual(archive.data, bytes)
        let resources = try copy.resources()
        XCTAssertFalse(resources.keys.contains { $0.hasPrefix("data/minecraft/") })
        XCTAssertFalse(resources.keys.contains { $0.contains("structure_set/") })
        let named = try JigsawMinecraftExamples.project("minecraft:village_plains", archive: archive, name: "Minecraft")
        XCTAssertEqual(named.id, "minecraft_copy:main")
    }

    func testMissingDependenciesBadTypesForeignNamesAndCancellationNeverProduceAPartialCopy() throws {
        let cases: [[String: Data?]] = [
            ["data/minecraft/worldgen/template_pool/rooms.json": nil], ["data/minecraft/structure/room.nbt": nil],
            ["data/minecraft/worldgen/processor_list/rules.json": nil], ["data/minecraft/worldgen/placed_feature/tree.json": nil],
            ["data/minecraft/tags/worldgen/biome/has_structure/village_plains.json": nil],
            ["data/minecraft/structure/room.nbt": Data([1, 2, 3])],
            ["data/minecraft/worldgen/processor_list/rules.json": Data(#"{"processors":7}"#.utf8)],
        ]
        for replacement in cases {
            let archive = try archive(replacing: replacement)
            let before = archive.data
            XCTAssertThrowsError(try JigsawMinecraftExamples.project("minecraft:village_plains", archive: archive, name: "My village"))
            XCTAssertEqual(archive.data, before)
        }
        XCTAssertThrowsError(try JigsawMinecraftExamples.project("other:village_plains", archive: archive(), name: "Copy"))
        XCTAssertThrowsError(
            try JigsawMinecraftExamples.project("minecraft:village_plains", archive: archive(), name: "Copy", check: { throw CancellationError() }))
        XCTAssertThrowsError(try JigsawMinecraftExamples.catalog(archive(), check: { throw CancellationError() }))
    }

    func testDependencyBudgetsAndCopiedNameCollisionsAreRejected() throws {
        var tooMany: [String: Data?] = [:]
        for index in 0...256 {
            let id = index == 0 ? "rooms" : "pool_\(index)"
            let fallback = index == 256 ? "minecraft:empty" : "minecraft:pool_\(index + 1)"
            tooMany["data/minecraft/worldgen/template_pool/\(id).json"] = Data("{\"fallback\":\"\(fallback)\",\"elements\":[]}".utf8)
        }
        XCTAssertThrowsError(try JigsawMinecraftExamples.project("minecraft:village_plains", archive: archive(replacing: tooMany), name: "Copy")) { error in
            XCTAssertTrue(error.localizedDescription.contains("256 pools"))
        }
        let collision: [String: Data?] = [
            "data/minecraft/worldgen/template_pool/rooms.json": Data(
                #"{"fallback":"other:rooms","elements":[{"weight":1,"element":{"element_type":"minecraft:single_pool_element","location":"minecraft:room","projection":"rigid","processors":"minecraft:rules"}}]}"#
                    .utf8),
            "data/other/worldgen/template_pool/rooms.json": Data(#"{"fallback":"minecraft:empty","elements":[]}"#.utf8),
        ]
        XCTAssertThrowsError(try JigsawMinecraftExamples.project("minecraft:village_plains", archive: archive(replacing: collision), name: "Copy")) { error in
            XCTAssertTrue(error.localizedDescription.lowercased().contains("colli"), error.localizedDescription)
        }
    }

    func testSaveReopenAndBothExportsKeepTheCopiedSourceData() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = try JigsawMinecraftExamples.project("minecraft:village_plains", archive: archive(), name: "My village")
        let file = folder.appendingPathComponent("Village.structurajigsaw")
        _ = try JigsawProjectFiles.save(copy, to: file, expected: nil)
        let reopened = try JigsawProjectFiles.read(file).0
        XCTAssertEqual(reopened, copy)
        for mod in [false, true] {
            let output = folder.appendingPathComponent(mod ? "mod" : "pack")
            let names = try JigsawProjectFiles.export(reopened, to: output, modResources: mod)
            let prefix = mod ? "src/main/resources/" : ""
            let bytes = try Data(contentsOf: output.appendingPathComponent(prefix + "data/my_village/structure/room.nbt"))
            XCTAssertEqual(try root(bytes), try root(copy.parts[0].template))
            XCTAssertTrue(names.contains(prefix + "data/my_village/worldgen/template_pool/rooms.json"))
            XCTAssertFalse(names.contains { $0.contains("structure_set/") })
        }
    }

    func testInstalledMinecraftCandidatesMakeClosedCopiesOrReportMissingSourceData() throws {
        let client = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        guard FileManager.default.fileExists(atPath: client.path) else { throw XCTSkip("Requires installed Minecraft 1.21.1; no download") }
        let archive = try ZipArchive(url: client)
        let digest = SHA256.hash(data: archive.data)
        let entries = try JigsawMinecraftExamples.catalog(archive)
        XCTAssertEqual(entries.count, 10)
        XCTAssertEqual(entries.filter { $0.unavailableReason == nil }.count, 9)
        var failures: [String: String] = [:]
        for entry in entries where entry.unavailableReason == nil {
            do {
                let copy = try JigsawMinecraftExamples.project(entry.id, archive: archive, name: entry.title + " copy")
                XCTAssertGreaterThan(copy.parts.count, 0, entry.id)
                XCTAssertLessThanOrEqual(copy.parts.count, 256)
                XCTAssertFalse(copy.findings().contains { $0.severity == "error" }, entry.id)
                XCTAssertFalse(try copy.resources().keys.contains { $0.hasPrefix("data/minecraft/") }, entry.id)
                XCTAssertTrue(copy.parts.contains { $0.id == copy.extras["minecraft_start_part"]?.text })
            } catch { failures[entry.id] = error.localizedDescription }
        }
        XCTAssertEqual(Set(failures.keys), ["minecraft:ancient_city"], failures.description)
        XCTAssertTrue(try XCTUnwrap(failures["minecraft:ancient_city"]).contains("Intact Horizontal Wall Stairs 5"))
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: client)), digest)
    }

    private func archive(replacing changes: [String: Data?] = [:]) throws -> ZipArchive {
        let structure =
            ##"{"type":"minecraft:jigsaw","start_pool":"minecraft:rooms","size":6,"max_distance_from_center":80,"start_height":{"absolute":0},"biomes":"#minecraft:has_structure/village_plains","project_start_to_heightmap":"WORLD_SURFACE_WG","mod:long":9007199254740993}"##
        let pool =
            #"{"fallback":"minecraft:rooms","elements":[{"weight":1,"element":{"element_type":"minecraft:single_pool_element","location":"minecraft:room","projection":"rigid","processors":"minecraft:rules","mod:long":9007199254740993}},{"weight":2,"element":{"element_type":"minecraft:list_pool_element","projection":"rigid","elements":[{"element_type":"minecraft:single_pool_element","location":"minecraft:room","projection":"rigid","processors":"minecraft:rules"},{"element_type":"minecraft:feature_pool_element","feature":"minecraft:tree","projection":"rigid","location":"minecraft:room"}]}}]}"#
        var files: [String: Data] = [
            "version.json": Data(#"{"id":"1.21.1","world_version":3955,"pack_version":{"data":48}}"#.utf8),
            "data/minecraft/worldgen/structure/village_plains.json": Data(structure.utf8),
            "data/minecraft/worldgen/structure/trial_chambers.json": Data(
                structure.replacingOccurrences(of: #"{"absolute":0}"#, with: #"{"type":"minecraft:uniform"}"#).utf8),
            "data/minecraft/worldgen/template_pool/rooms.json": Data(pool.utf8),
            "data/minecraft/worldgen/processor_list/rules.json": Data(#"{"processors":[],"mod:long":9007199254740993}"#.utf8),
            "data/minecraft/worldgen/placed_feature/tree.json": Data(#"{"feature":"minecraft:oak","placement":[]}"#.utf8),
            "data/minecraft/tags/worldgen/biome/has_structure/village_plains.json": Data(#"{"values":["minecraft:plains"]}"#.utf8),
            "data/minecraft/worldgen/structure_set/villages.json": Data(
                #"{"placement":{"type":"minecraft:random_spread","spacing":34,"separation":8,"salt":123,"exclusion_zone":{"other_set":"minecraft:villages","chunk_count":10}},"structures":[{"structure":"minecraft:village_plains","weight":3},{"structure":"minecraft:village_desert","weight":1}],"mod:long":9007199254740993}"#
                    .utf8),
            "data/minecraft/structure/room.nbt": try template(), "data/minecraft/structure/unreachable.nbt": Data([7]),
        ]
        for (name, value) in changes { files[name] = value }
        return try TestResources.archive(files.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }

    private func template() throws -> Data {
        let block = try JigsawConnector(point: .zero, name: "minecraft:door", target: "minecraft:door", pool: "minecraft:rooms").block()
        var root = try fields(StructureFormat.root(block, spongeVersion: nil))
        root["Foreign"] = .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []), "Pool": .string("minecraft:rooms")])
        root["size"] = .list(type: 3, [.int(2), .int(1), .int(1)])
        root["palette"] = .list(type: 10, try XCTUnwrap(root["palette"]?.items) + [.compound(["Name": .string("minecraft:chest")])])
        root["blocks"] = .list(
            type: 10,
            try XCTUnwrap(root["blocks"]?.items) + [
                .compound([
                    "pos": .list(type: 3, [.int(1), .int(0), .int(0)]), "state": .int(1),
                    "nbt": .compound(["id": .string("minecraft:chest"), "pool": .string("minecraft:rooms"), "Exact": .long(9_007_199_254_740_993)]),
                ])
            ])
        return try StructureFormat.encodedRoot(.compound(root), extension: "nbt")
    }

    private func root(_ data: Data) throws -> NBT { try StructureFormat.decode(data, text: false) }

    private func fields(_ value: NBT) throws -> NBTCompound {
        guard case .compound(let fields) = value else { throw WorldError.invalid("Expected a compound fixture") }
        return fields
    }
}
