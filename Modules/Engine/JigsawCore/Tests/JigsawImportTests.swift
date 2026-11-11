import Formats
import Foundation
import JigsawCore
import WorldModel
import XCTest

final class JigsawImportTests: XCTestCase {
    func testImportedPackPreservesNBTAndUnknownJSONThroughAnotherExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var project = try JigsawExample.project(id: "demo:main")
        let long = JigsawJSON.number(Decimal(string: "9007199254740993")!)
        project.generation.structureExtras["mod:setting"] = .object(["nested": long])
        project.generation.placementExtras["mod:setting"] = long
        project.pools[0].extras["mod:setting"] = long
        project.pools[0].elements[0].extras["mod:setting"] = long
        project.pools[0].elements[0].entryExtras = ["mod:outer": long]
        project.pools[0].elements[0].processorInline = .object(["processors": .array([]), "mod:setting": long])
        project.processors["demo:weathered"] = .object(["processors": .array([]), "mod:setting": long])
        project.extraResources["data/demo/tags/worldgen/biome/sites.json"] = try JigsawJSON.object([
            "replace": .bool(false), "values": .array([.string("minecraft:plains")]),
        ]).data()
        project.generation.biomeTag = "demo:sites"
        project.packMetadata = [
            "pack": .object(["pack_format": .integer(48), "description": .string(project.description), "mod:setting": long]), "mod:root": long,
        ]
        let pack = directory.appendingPathComponent("pack")
        _ = try JigsawProjectFiles.export(project, to: pack)
        let source = pack.appendingPathComponent("data/demo/worldgen/structure/main.json")
        let before = try project.resources()
        let imported = try JigsawPackImport.structure(source)
        let after = try imported.resources()
        XCTAssertEqual(Set(before.keys), Set(after.keys))
        for (path, data) in before {
            if path.hasSuffix(".json") || path == "pack.mcmeta" {
                XCTAssertEqual(
                    try JSONDecoder().decode(JigsawJSON.self, from: data), try JSONDecoder().decode(JigsawJSON.self, from: XCTUnwrap(after[path])), path)
            } else {
                XCTAssertEqual(data, after[path], path)
            }
        }
    }

    func testOpaquePoolElementsRemainOpaqueAndAssemblyOnlyPackStaysAssemblyOnly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var project = try JigsawExample.project(id: "demo:main")
        let raw = JigsawJSON.object([
            "weight": .integer(3), "element": .object(["element_type": .string("example:custom"), "feature": .string("example:feature")]),
        ])
        var element = JigsawPoolElement(template: nil)
        element.opaque = raw
        project.pools[1].elements.append(element)
        project.generation.naturalPlacement = false
        _ = try JigsawProjectFiles.export(project, to: directory)
        let imported = try JigsawPackImport.pack(directory, structure: "demo:main")
        XCTAssertEqual(imported.pools.first { $0.id == "demo:rooms" }?.elements.last?.opaque, raw)
        XCTAssertTrue(imported.findings().contains { $0.severity == "warning" && $0.message.contains("preserved") })
        XCTAssertNil(try imported.resources()["data/demo/worldgen/structure_set/main.json"])
    }

    func testImportRejectsSymlinksAndUnsupportedHeightWithoutChangingSources() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = try JigsawExample.project(id: "demo:main")
        _ = try JigsawProjectFiles.export(project, to: directory)
        let structure = directory.appendingPathComponent("data/demo/worldgen/structure/main.json")
        var definition = try JSONDecoder().decode(JigsawJSON.self, from: Data(contentsOf: structure)).fields!
        definition["start_height"] = .object([
            "type": .string("minecraft:uniform"), "min_inclusive": .object(["absolute": .integer(-30)]), "max_inclusive": .object(["absolute": .integer(0)]),
        ])
        let bytes = try JigsawJSON.object(definition).data()
        try bytes.write(to: structure)
        XCTAssertThrowsError(try JigsawPackImport.structure(structure))
        XCTAssertEqual(try Data(contentsOf: structure), bytes)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("foreign"), withDestinationURL: structure)
        XCTAssertThrowsError(try JigsawPackImport.pack(directory, structure: "demo:main"))
    }

    func testCorruptConnectorMetadataCannotBypassExportChecks() throws {
        var block = try JigsawConnector(point: .zero).block()
        var fields = block.objects[0].data
        if case .compound(var values) = fields {
            values["pool"] = .int(4)
            fields = .compound(values)
        }
        block = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: block.palette, indices: block.indices,
            objects: [BlockEntity(position: .zero, data: fields)])
        var project = JigsawProject(id: "demo:main")
        try project.put(JigsawPart(id: "demo:part", clipboard: block))
        project.pools = [JigsawPool(id: "demo:start", elements: [JigsawPoolElement(template: "demo:part")])]
        project.generation.startPool = "demo:start"
        var encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as! [String: Any]
        var parts = encoded["parts"] as! [[String: Any]]
        parts[0]["findings"] = []
        encoded["parts"] = parts
        let forged = try JSONDecoder().decode(JigsawProject.self, from: JSONSerialization.data(withJSONObject: encoded))
        XCTAssertFalse(forged.parts[0].findings.isEmpty)
        XCTAssertEqual(forged.parts[0].findings, project.parts[0].findings)
        XCTAssertThrowsError(try forged.resources())
    }

    func testConnectorLimitCountsMalformedConnectorsToo() throws {
        let size = SIMD3(11, 10, 10)
        let count = size.x * size.y * size.z
        let objects = (0..<count).map { i in
            BlockEntity(
                position: BlockPosition(x: i % size.x, y: i / (size.x * size.z), z: i / size.x % size.z),
                data: .compound(["id": .string("minecraft:jigsaw"), "pool": .int(1)]))
        }
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [BlockState(name: "minecraft:jigsaw", properties: ["orientation": "north_up"])],
            indices: [UInt32](repeating: 0, count: count), objects: objects)
        XCTAssertThrowsError(try JigsawPart(id: "demo:oversized", clipboard: value)) { error in
            XCTAssertTrue(error.localizedDescription.contains("1024"))
        }
    }

    func testConnectionLookupRotatesChildrenAndTraversesFallbacksOnce() throws {
        var project = try JigsawExample.project(id: "demo:main")
        let connector = JigsawConnector(point: .zero, orientation: "south_up", name: "demo:door", target: "demo:door", pool: "demo:rooms")
        project.pools[1].fallback = project.pools[1].id
        let matches = try project.connections(for: connector)
        XCTAssertTrue(matches.contains { $0.part == "demo:hall" && $0.quarterTurns.contains(0) })
        XCTAssertTrue(matches.contains { $0.part == "demo:corner" && $0.quarterTurns.contains(3) })
        XCTAssertEqual(Set(matches.map(\.id)).count, matches.count)
        XCTAssertEqual(connector.rotatedY(4), connector)
        XCTAssertEqual(connector.rotatedY(-1).orientation, "east_up")
    }
}
