import Foundation
import JigsawCore
import XCTest

final class JigsawNamesTests: XCTestCase {
    func testOrdinaryNamesProduceValidInternalIdentifiersAndKeepTheirSpelling() throws {
        for name in ["My castle", "Мой замок 🏰", "Château de l’été", "子供の城", "🏰"] {
            let project = try JigsawNames.project("  " + name + "  ")
            XCTAssertEqual(project.title, name)
            XCTAssertEqual(try JigsawID.canonical(project.id), project.id)
            XCTAssertFalse(project.id.hasPrefix("minecraft:"))
            let encoded = try JigsawProjectFiles.encode(project)
            XCTAssertEqual(try JSONDecoder().decode(JigsawProject.self, from: encoded).title, name)
        }
        for name in ["", "   ", "line\nbreak", String(repeating: "x", count: 81)] { XCTAssertThrowsError(try JigsawNames.project(name)) }
    }

    func testDuplicateStructureNamesReceiveDifferentIDsWithoutOverwritingTemplates() throws {
        var project = try JigsawNames.project("Castle")
        let example = try JigsawExample.project(id: "demo:main")
        let template = try XCTUnwrap(example.parts.first).template
        for expected in ["castle:west_hall", "castle:west_hall_2", "castle:west_hall_3"] {
            let id = try JigsawNames.partID("West hall", in: project)
            XCTAssertEqual(id, expected)
            try project.put(JigsawPart(id: id, template: template))
        }
        XCTAssertEqual(project.parts.count, 3)
        XCTAssertTrue(project.parts.allSatisfy { $0.template == template })
    }

    func testProjectAndMainPartKeepSeparateNamesWhenTheirResourceIDsMatch() throws {
        var project = try JigsawNames.project("Castle")
        let template = try XCTUnwrap(JigsawExample.project(id: "demo:main").parts.first).template
        let id = try JigsawNames.partID("Main", in: project)
        XCTAssertEqual(id, project.id)
        try project.put(JigsawPart(id: id, template: template))
        var names = project.names ?? [:]
        names[id] = "Main building"
        project.names = names
        XCTAssertEqual(project.title, "Castle")
        XCTAssertEqual(project.name(for: id), "Main building")
        let reopened = try JSONDecoder().decode(JigsawProject.self, from: JigsawProjectFiles.encode(project))
        XCTAssertEqual(reopened.title, "Castle")
        XCTAssertEqual(reopened.name(for: id), "Main building")
        project.pools = [JigsawPool(id: id, elements: [JigsawPoolElement(template: id)])]
        let graph = try JigsawGraph(project)
        let part = try XCTUnwrap(graph.nodes.first { $0.kind == .part && $0.resource == id })
        let pool = try XCTUnwrap(graph.nodes.first { $0.kind == .pool && $0.resource == id })
        XCTAssertEqual(project.name(for: part), "Main building")
        XCTAssertEqual(project.name(for: pool), "Main")
    }

    func testDisplayNamesRoundTripAndLeaveMinecraftResourcesAndOlderProjectsCompatible() throws {
        let original = try JigsawExample.project(id: "castle:main")
        var named = original
        let part = try XCTUnwrap(named.parts.first)
        named.displayName = "My castle"
        named.names = [part.id: "Entrance hall"]
        XCTAssertEqual(named.name(for: part.id), "Entrance hall")
        XCTAssertEqual(try named.resources(), try original.resources())
        let encoded = try JigsawProjectFiles.encode(named)
        let reopened = try JSONDecoder().decode(JigsawProject.self, from: encoded).verified()
        XCTAssertEqual(reopened.title, "My castle")
        XCTAssertEqual(reopened.name(for: part.id), "Entrance hall")
        let old = try JSONDecoder().decode(JigsawProject.self, from: JigsawProjectFiles.encode(original))
        XCTAssertNil(old.names)
        XCTAssertNil(old.displayName)
        XCTAssertEqual(old.id, original.id)
        XCTAssertEqual(old.title, "Castle")
        XCTAssertEqual(old.name(for: "castle:west_hall"), "West Hall")
    }
}
