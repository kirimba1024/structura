import Formats
import Foundation
import JigsawCore
import WorldModel
import XCTest

final class JigsawCoreTests: XCTestCase {
    func testFiveRoomExampleExportsVisibleGeometryAndReopens() throws {
        let project = try JigsawExample.project()
        XCTAssertEqual(project.parts.count, 5)
        XCTAssertEqual(project.pools.count, 2)
        XCTAssertEqual(project.parts.reduce(0) { $0 + $1.connectors.count }, 9)
        XCTAssertTrue(project.findings().isEmpty)
        for part in project.parts {
            let loaded = try StructureFormat.load(part.template, format: .nbt)
            let source = try StructureFormat.read(loaded.root, blocks: loaded.blocks)
            XCTAssertEqual(source.size, SIMD3(7, 5, 7))
            XCTAssertGreaterThan(source.indices.filter { !source.palette[Int($0)].isAir }.count, 120)
        }
        let supplied = ProcessInfo.processInfo.environment["STRUCTURA_JIGSAW_EXAMPLE"].map { URL(fileURLWithPath: $0) }
        let output = supplied ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { if supplied == nil { try? FileManager.default.removeItem(at: output) } }
        _ = try JigsawProjectFiles.export(project, to: output)
        let file = output.appendingPathComponent("Example.structurajigsaw")
        _ = try JigsawProjectFiles.save(project, to: file, expected: nil)
        XCTAssertEqual(try JigsawProjectFiles.read(file).0, project)
    }
    func testIDsCannotEscapeExportAndNormalizeNames() throws {
        XCTAssertEqual(try JigsawID.canonical("village/house", namespace: "demo"), "demo:village/house")
        for value in ["../outside", "demo:a/../b", "demo:/absolute", "demo:a//b", "Upper:lower", "demo:", "a:b:c"] {
            XCTAssertThrowsError(try JigsawID.canonical(value), value)
        }
        for path in ["../world/level.dat", "/tmp/world", "data/a/../../x", "a\\b", "a//b"] {
            XCTAssertThrowsError(try JigsawProjectFiles.validateRelativePath(path), path)
        }
    }

    func testConnectorEditPreservesForeignTypedNBTAndMatchesFacing() throws {
        let original = NBT.compound(["mod:foreign": .long(9_007_199_254_740_993), "typed": .list(type: 1, [.byte(2)])])
        let connector = JigsawConnector(
            point: .zero, orientation: "north_up", name: "demo:a", target: "demo:b", pool: "demo:houses", finalState: "minecraft:stone")
        let block = try connector.block(preserving: original)
        XCTAssertEqual(block.objects[0].data["mod:foreign"], original["mod:foreign"])
        XCTAssertEqual(block.objects[0].data["typed"], original["typed"])
        XCTAssertEqual(block.objects[0].data["selection_priority"], .int(0))
        XCTAssertTrue(connector.matches(JigsawConnector(point: .zero, orientation: "south_up", name: "demo:b")))
        XCTAssertFalse(connector.matches(JigsawConnector(point: .zero, orientation: "north_up", name: "demo:b")))
        XCTAssertFalse(connector.matches(JigsawConnector(point: .zero, orientation: "south_up", name: "demo:wrong")))
    }

    func testThreePartPackHasNativeTemplatesPoolsAndNaturalPlacement() throws {
        let project = try sample()
        XCTAssertTrue(project.findings().filter { $0.severity == "error" }.isEmpty)
        let files = try project.resources()
        XCTAssertNotNil(files["data/demo/structure/room.nbt"])
        XCTAssertNotNil(files["data/demo/worldgen/template_pool/main.json"])
        let settings = try JSONSerialization.jsonObject(with: XCTUnwrap(files["data/demo/worldgen/structure/main.json"])) as! [String: Any]
        XCTAssertEqual(settings["type"] as? String, "minecraft:jigsaw")
        XCTAssertEqual(settings["start_pool"] as? String, "demo:main")
        XCTAssertEqual(settings["biomes"] as? String, "#minecraft:is_overworld")
        let set = try JSONSerialization.jsonObject(with: XCTUnwrap(files["data/demo/worldgen/structure_set/main.json"])) as! [String: Any]
        XCTAssertEqual((set["placement"] as? [String: Any])?["spacing"] as? Int, 32)
        let metadata = try JSONSerialization.jsonObject(with: XCTUnwrap(files["pack.mcmeta"])) as! [String: Any]
        XCTAssertEqual((metadata["pack"] as? [String: Any])?["pack_format"] as? Int, 48)
    }

    func testMissingReferencesBlockExportButRecursivePoolIsAllowed() throws {
        var project = try sample()
        project.pools[0].fallback = "demo:main"
        XCTAssertTrue(project.findings().filter { $0.severity == "error" }.isEmpty)
        project.pools[0].elements[0].template = "demo:missing"
        XCTAssertThrowsError(try project.resources())
        XCTAssertTrue(project.findings().contains { $0.message.contains("Missing template") })
        project = try sample()
        project.generation.separation = project.generation.spacing
        XCTAssertThrowsError(try project.resources())
    }

    func testProjectRoundTripRetainsOriginalBytesAndRejectsStaleSave() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("test.structurajigsaw")
        var project = try sample()
        project.extras["mod:unknown"] = .number(Decimal(string: "9007199254740993")!)
        let fingerprint = try JigsawProjectFiles.save(project, to: path, expected: nil)
        let read = try JigsawProjectFiles.read(path)
        XCTAssertEqual(project, read.0)
        XCTAssertEqual(fingerprint, read.1)
        XCTAssertThrowsError(try JigsawProjectFiles.save(project, to: path, expected: nil))
        project.description = "Changed"
        _ = try JigsawProjectFiles.save(project, to: path, expected: fingerprint)
        XCTAssertThrowsError(try JigsawProjectFiles.save(project, to: path, expected: fingerprint))
    }

    func testExportRefusesExistingWorldSymlinkAndPreservesPreviousOutput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let world = root.appendingPathComponent("world")
        try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
        try Data([1]).write(to: world.appendingPathComponent("level.dat"))
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: world)
        let project = try sample()
        XCTAssertThrowsError(try JigsawProjectFiles.export(project, to: link.appendingPathComponent("pack")))
        let output = root.appendingPathComponent("output")
        let files = try JigsawProjectFiles.export(project, to: output)
        let before = try Data(contentsOf: output.appendingPathComponent(files[0]))
        XCTAssertThrowsError(try JigsawProjectFiles.export(project, to: output))
        XCTAssertEqual(before, try Data(contentsOf: output.appendingPathComponent(files[0])))
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent("level.dat")), Data([1]))
    }

    func testCancelledExportPublishesNothing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try JigsawProjectFiles.export(sample(), to: root) { throw CancellationError() })
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    private func sample() throws -> JigsawProject {
        var project = JigsawProject(id: "demo:main")
        for name in ["start", "room", "end"] {
            let connector = JigsawConnector(point: .zero, name: "demo:door", target: "demo:door", pool: name == "end" ? "minecraft:empty" : "demo:main")
            let value = try connector.block(preserving: .compound(["mod:field": .long(9_007_199_254_740_993)]))
            try project.put(JigsawPart(id: "demo:" + name, clipboard: value))
        }
        project.pools = [
            JigsawPool(id: "demo:main", elements: project.parts.map { JigsawPoolElement(template: $0.id) }),
            JigsawPool(id: "demo:ends", elements: [JigsawPoolElement(template: "demo:end")]),
        ]
        project.generation.startPool = "demo:main"
        return project
    }
}
