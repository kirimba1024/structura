import Foundation
import JigsawCore
import WorldModel
import XCTest

final class JigsawExportProfileTests: XCTestCase {
    func testNewAndReopenedProjectsIncludeRequiredExpansionSetting() throws {
        for project in [try minimalProject(), try JigsawExample.project(id: "demo:main")] {
            let reopened = try JSONDecoder().decode(JigsawProject.self, from: JigsawProjectFiles.encode(project))
            for value in [project, reopened] {
                XCTAssertEqual(try definition(value)["use_expansion_hack"], .bool(false))
                XCTAssertNil(value.generation.structureExtras["use_expansion_hack"])
            }
        }
    }

    func testImportedExpansionSettingAndForeignFieldsSurviveExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for expansion in [false, true] {
            var project = try minimalProject()
            project.generation.structureExtras["use_expansion_hack"] = .bool(expansion)
            project.generation.structureExtras["mod:setting"] = .number(Decimal(string: "9007199254740993")!)
            let pack = root.appendingPathComponent(String(expansion))
            _ = try JigsawProjectFiles.export(project, to: pack)
            let source = pack.appendingPathComponent("data/demo/worldgen/structure/main.json")
            let before = try Data(contentsOf: source)
            let imported = try JigsawPackImport.pack(pack, structure: "demo:main")
            let fields = try definition(imported)
            XCTAssertEqual(fields["use_expansion_hack"], .bool(expansion))
            XCTAssertEqual(fields["mod:setting"], project.generation.structureExtras["mod:setting"])
            XCTAssertEqual(try Data(contentsOf: source), before)
        }
    }

    func testInvalidExpansionSettingBlocksExportWithoutReplacingIt() throws {
        for value in [JigsawJSON.null, .string("false"), .integer(0)] {
            var project = try minimalProject()
            project.generation.structureExtras["use_expansion_hack"] = value
            XCTAssertTrue(project.findings().contains { $0.severity == "error" && $0.message.contains("use_expansion_hack") })
            XCTAssertThrowsError(try project.resources())
            XCTAssertEqual(project.generation.structureExtras["use_expansion_hack"], value)
        }
    }

    func testMinecraft1211DistanceBoundariesForEveryTerrainAdaptation() throws {
        var project = try minimalProject()
        for (adaptation, maximum) in [("none", 128), ("beard_thin", 116), ("beard_box", 116), ("bury", 116), ("encapsulate", 116)] {
            project.generation.terrainAdaptation = adaptation
            XCTAssertEqual(project.generation.maximumDistanceRange, 1...maximum)
            for distance in [1, 116, maximum] {
                project.generation.maximumDistance = distance
                XCTAssertFalse(project.findings().contains { $0.severity == "error" }, adaptation + " \(distance)")
                XCTAssertEqual(try definition(project)["max_distance_from_center"], .integer(distance))
            }
            for distance in [Int.min, 0, maximum + 1, 129, Int.max] {
                project.generation.maximumDistance = distance
                XCTAssertTrue(project.findings().contains { $0.severity == "error" && $0.message.contains("Maximum distance") }, adaptation + " \(distance)")
                XCTAssertThrowsError(try project.resources(), adaptation + " \(distance)")
            }
        }
    }

    func testImportedExcessDistanceRemainsVisibleUntilCorrected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var project = try minimalProject()
        project.generation.terrainAdaptation = "none"
        project.generation.maximumDistance = 128
        let pack = root.appendingPathComponent("source")
        _ = try JigsawProjectFiles.export(project, to: pack)
        let source = pack.appendingPathComponent("data/demo/worldgen/structure/main.json")
        var fields = try XCTUnwrap(JSONDecoder().decode(JigsawJSON.self, from: Data(contentsOf: source)).fields)
        fields["terrain_adaptation"] = .string("beard_thin")
        let bytes = try JigsawJSON.object(fields).data()
        try bytes.write(to: source)
        var imported = try JigsawPackImport.pack(pack, structure: "demo:main")
        XCTAssertEqual(imported.generation.maximumDistance, 128)
        XCTAssertTrue(imported.findings().contains { $0.severity == "error" && $0.message.contains("116") })
        let output = root.appendingPathComponent("output")
        XCTAssertThrowsError(try JigsawProjectFiles.export(imported, to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        imported.generation.maximumDistance = 116
        _ = try JigsawProjectFiles.export(imported, to: output)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    private func minimalProject() throws -> JigsawProject {
        var project = JigsawProject(id: "demo:main")
        let block = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        try project.put(JigsawPart(id: "demo:part", clipboard: block))
        project.pools = [JigsawPool(id: "demo:start", elements: [JigsawPoolElement(template: "demo:part")])]
        project.generation.startPool = "demo:start"
        return project
    }

    private func definition(_ project: JigsawProject) throws -> [String: JigsawJSON] {
        let data = try XCTUnwrap(project.resources()["data/demo/worldgen/structure/main.json"])
        return try XCTUnwrap(JSONDecoder().decode(JigsawJSON.self, from: data).fields)
    }
}
