import Formats
import Foundation
import JigsawCore
import WorldModel
import XCTest

final class JigsawAnchorAndNameTests: XCTestCase {
    func testEveryDirectStartTemplateNeedsTheAnchorRegardlessOfWeight() throws {
        let good = try part("good", name: "demo:entry")
        let bad = try part("bad", name: "demo:other")
        let unrelated = try part("unrelated", name: nil)
        var project = try makeProject([good, bad, unrelated], anchor: "demo:entry")
        project.pools[0].elements = [
            JigsawPoolElement(template: good.id, weight: 150), JigsawPoolElement(template: bad.id), JigsawPoolElement(template: bad.id, weight: 2),
        ]
        let failures = anchorErrors(project)
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(failures.first?.part, bad.id)
        XCTAssertTrue(failures.first?.message.contains("demo:entry") == true)
        XCTAssertThrowsError(try project.resources())
        project.generation.startJigsawName = ""
        XCTAssertTrue(anchorErrors(project).isEmpty)
        XCTAssertNoThrow(try project.resources())
    }

    func testFallbackAndOtherPoolsCannotRescueAMissingStartAnchor() throws {
        let missing = try part("missing", name: nil)
        let matching = try part("matching", name: "demo:entry")
        var project = try makeProject([missing, matching], anchor: "demo:entry")
        project.pools[0].elements = [JigsawPoolElement(template: missing.id)]
        project.pools[0].fallback = "demo:fallback"
        project.pools.append(JigsawPool(id: "demo:fallback", fallback: "demo:start", elements: [JigsawPoolElement(template: matching.id)]))
        XCTAssertEqual(anchorErrors(project).map(\.part), [missing.id])
        XCTAssertThrowsError(try project.resources())
        project.pools[0].elements = [JigsawPoolElement(template: matching.id)]
        XCTAssertTrue(anchorErrors(project).isEmpty)
        XCTAssertNoThrow(try project.resources())
    }

    func testStartAnchorUsesResourceIDsEvenWhenSavedConnectorNamesUseShortSpelling() throws {
        for saved in ["door", "minecraft:door"] {
            let value = try part("start", name: saved)
            for anchor in ["door", "minecraft:door"] {
                var project = try makeProject([value], anchor: anchor)
                project.pools[0].elements[0].legacy = true
                XCTAssertTrue(anchorErrors(project).isEmpty, saved + " / " + anchor)
                let bytes = try XCTUnwrap(project.resources()["data/demo/worldgen/structure/main.json"])
                let fields = try XCTUnwrap(JSONDecoder().decode(JigsawJSON.self, from: bytes).fields)
                XCTAssertEqual(fields["start_jigsaw_name"], .string("minecraft:door"))
                XCTAssertEqual(project.parts[0].template, value.template)
                project.generation.startJigsawName = "demo:door"
                XCTAssertEqual(anchorErrors(project).count, 1)
            }
        }
    }

    func testEmptyAndOpaqueStartElementsKeepTheirExplicitRuntimeMeaning() throws {
        var project = try makeProject([part("start", name: "demo:entry")], anchor: "demo:entry")
        project.pools[0].elements.append(JigsawPoolElement(template: nil))
        let opaque = JigsawJSON.object([
            "weight": .integer(1), "element": .object(["element_type": .string("mod:custom"), "location": .string("demo:unresolved")]),
        ])
        var imported = JigsawPoolElement(template: "demo:unresolved")
        imported.opaque = opaque
        project.pools[0].elements.append(imported)
        XCTAssertTrue(anchorErrors(project).isEmpty)
        let warnings = project.findings().filter { $0.location == "Start anchor" && $0.severity == "warning" }
        XCTAssertTrue(warnings.contains { $0.message.contains("empty") && $0.message.contains("skips generation") })
        XCTAssertTrue(warnings.contains { $0.message.contains("cannot be statically checked") })
        let bytes = try XCTUnwrap(project.resources()["data/demo/worldgen/template_pool/start.json"])
        let fields = try XCTUnwrap(JSONDecoder().decode(JigsawJSON.self, from: bytes).fields)
        XCTAssertEqual(fields["elements"]?.items?.last, opaque)
    }

    func testImportedPoolAliasesKeepTheStartAnchorExplicitlyUnverified() throws {
        let missing = try part("missing", name: nil)
        let matching = try part("matching", name: "demo:entry")
        var project = try makeProject([missing, matching], anchor: "demo:entry")
        project.pools[0].elements = [JigsawPoolElement(template: missing.id)]
        project.pools.append(JigsawPool(id: "demo:redirected", elements: [JigsawPoolElement(template: matching.id)]))
        let aliases = JigsawJSON.array([
            .object([
                "type": .string("minecraft:direct"), "alias": .string("demo:start"), "target": .string("demo:redirected"),
            ])
        ])
        project.generation.structureExtras["pool_aliases"] = aliases
        XCTAssertTrue(anchorErrors(project).isEmpty)
        XCTAssertTrue(project.findings().contains { $0.location == "Start anchor" && $0.severity == "warning" && $0.message.contains("runtime") })
        let data = try XCTUnwrap(project.resources()["data/demo/worldgen/structure/main.json"])
        let fields = try XCTUnwrap(JSONDecoder().decode(JigsawJSON.self, from: data).fields)
        XCTAssertEqual(fields["pool_aliases"], aliases)
        project.generation.structureExtras["pool_aliases"] = .array([])
        XCTAssertEqual(anchorErrors(project).map(\.part), [missing.id])
    }

    func testConnectorNamesUseLiteralStringsThroughEveryHorizontalRotation() {
        let pairs: [(String, String, Bool)] = [
            ("door", "door", true), ("door", "minecraft:door", false), ("minecraft:door", "door", false),
            ("minecraft:door", "minecraft:door", true), ("demo:door", "minecraft:door", false), ("demo:door", "demo:door", true),
        ]
        for (target, name, exact) in pairs {
            let parent = JigsawConnector(point: .zero, orientation: "north_up", target: target)
            let child = JigsawConnector(point: .zero, orientation: "south_up", name: name)
            for rotation in 0..<4 {
                XCTAssertEqual(parent.matches(child.rotatedY(rotation)), exact && rotation == 0, target + " / " + name + " / \(rotation)")
            }
        }
    }

    func testWritingAnotherConnectorFieldPreservesLiteralNamesAndForeignTypedData() throws {
        let original = NBT.compound([
            "id": .string("minecraft:jigsaw"), "name": .string("entrance"), "target": .string("door"), "pool": .string("children"),
            "mod:wide": .long(9_007_199_254_740_993), "mod:empty": .list(type: 1, []),
        ])
        let state = BlockState(name: "minecraft:jigsaw", properties: ["orientation": "north_up"])
        var connector = try JigsawConnector(point: .zero, state: state, data: original)
        connector.selectionPriority = 7
        let block = try connector.block(preserving: original)
        let data = block.objects[0].data
        XCTAssertEqual(data["name"], .string("entrance"))
        XCTAssertEqual(data["target"], .string("door"))
        XCTAssertEqual(data["pool"], .string("minecraft:children"))
        XCTAssertEqual(data["selection_priority"], .int(7))
        XCTAssertEqual(data["mod:wide"], original["mod:wide"])
        XCTAssertEqual(data["mod:empty"], original["mod:empty"])
        let restored = try JigsawConnector(point: .zero, state: block.palette[0], data: data)
        XCTAssertTrue(restored.matches(JigsawConnector(point: .zero, orientation: "south_up", name: "door")))
        XCTAssertFalse(restored.matches(JigsawConnector(point: .zero, orientation: "south_up", name: "minecraft:door")))
    }

    func testImportedAliasMismatchIsVisibleAndNeverAdvertisedAsAConnection() throws {
        let parent = try part("parent", name: "demo:entry", target: "door", pool: "demo:children", orientation: "north_up")
        let child = try part("child", name: "minecraft:door", pool: "empty")
        var project = try makeProject([parent, child])
        project.pools[0].elements = [JigsawPoolElement(template: parent.id)]
        project.pools.append(JigsawPool(id: "demo:children", elements: [JigsawPoolElement(template: child.id)]))
        let connector = try XCTUnwrap(parent.connectors.first)
        XCTAssertTrue(try project.connections(for: connector).isEmpty)
        XCTAssertFalse(project.findings().contains { $0.severity == "error" })
        XCTAssertTrue(project.findings().contains { $0.part == parent.id && $0.severity == "warning" && $0.message.contains("literally") })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try JigsawProjectFiles.export(project, to: directory)
        let imported = try JigsawPackImport.pack(directory, structure: "demo:main")
        XCTAssertTrue(try imported.connections(for: connector).isEmpty)
        XCTAssertTrue(imported.findings().contains { $0.part == parent.id && $0.message.contains("literally") })
        for part in project.parts {
            XCTAssertEqual(imported.parts.first { $0.id == part.id }?.template, part.template)
            let path = try JigsawID.resourcePath(part.id, directory: "structure", extension: "nbt")
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(path)), part.template)
        }
    }

    func testExactSavedNamesStillConnectThroughFallbackCycles() throws {
        let parent = try part("parent", name: "demo:entry", target: "door", pool: "demo:children", orientation: "north_up")
        let wrong = try part("wrong", name: "minecraft:door")
        let matching = try part("matching", name: "door", orientation: "north_up")
        var project = try makeProject([parent, wrong, matching])
        project.pools[0].elements = [JigsawPoolElement(template: parent.id)]
        project.pools.append(JigsawPool(id: "demo:children", fallback: "demo:fallback", elements: [JigsawPoolElement(template: wrong.id)]))
        project.pools.append(JigsawPool(id: "demo:fallback", fallback: "demo:children", elements: [JigsawPoolElement(template: matching.id)]))
        let matches = try project.connections(for: XCTUnwrap(parent.connectors.first))
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.part, matching.id)
        XCTAssertEqual(matches.first?.quarterTurns, [2])
    }

    private func anchorErrors(_ project: JigsawProject) -> [JigsawFinding] {
        project.findings().filter { $0.location == "Start anchor" && $0.severity == "error" }
    }

    private func makeProject(_ parts: [JigsawPart], anchor: String = "") throws -> JigsawProject {
        var project = JigsawProject(id: "demo:main")
        for part in parts { try project.put(part) }
        project.pools = [JigsawPool(id: "demo:start", elements: parts.map { JigsawPoolElement(template: $0.id) })]
        project.generation.startPool = "demo:start"
        project.generation.startJigsawName = anchor
        return project
    }

    private func part(
        _ identifier: String, name: String?, target: String = "minecraft:empty", pool: String = "minecraft:empty", orientation: String = "south_up"
    ) throws -> JigsawPart {
        let state = name == nil ? BlockState.air : BlockState(name: "minecraft:jigsaw", properties: ["orientation": orientation])
        let objects =
            name.map { value in
                [
                    BlockEntity(
                        position: .zero,
                        data: .compound([
                            "id": .string("minecraft:jigsaw"), "name": .string(value), "target": .string(target), "pool": .string(pool),
                            "joint": .string("aligned"), "final_state": .string("minecraft:air"),
                            "selection_priority": .int(0), "placement_priority": .int(0), "mod:wide": .long(9_007_199_254_740_993),
                        ]))
                ]
            } ?? []
        let block = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: objects)
        return try JigsawPart(id: "demo:" + identifier, clipboard: block)
    }
}
