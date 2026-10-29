import Formats
import Foundation
import JigsawCore
import WorldModel
import XCTest

final class JigsawGraphTests: XCTestCase {
    func testFiveRoomGraphPreservesDirectedConnectorsWeightsAndEmptyEndings() throws {
        let project = try JigsawExample.project(id: "demo:main")
        let graph = try JigsawGraph(project)
        XCTAssertEqual(graph.nodes.filter { $0.kind == .part }.count, 5)
        XCTAssertEqual(graph.nodes.filter { $0.kind == .pool }.count, 2)
        XCTAssertEqual(graph.nodes.filter { $0.kind == .ending }.count, 1)
        XCTAssertEqual(graph.edges.filter { $0.point != nil }.count, 9)
        XCTAssertEqual(graph.edges.filter { $0.element != nil }.count, 5)
        let ids = Set(graph.nodes.map(\.id))
        XCTAssertTrue(graph.edges.allSatisfy { ids.contains($0.from) && ids.contains($0.to) })
        let start = try XCTUnwrap(graph.edges.first { $0.part == "demo:start" && $0.point != nil })
        XCTAssertEqual(start.from, "part:demo:start")
        XCTAssertEqual(start.to, "pool:demo:rooms")
        XCTAssertEqual(start.label, "demo:door")
        XCTAssertEqual(start.point, .init(x: 3, y: 1, z: 6))
        XCTAssertTrue(graph.edges.contains { $0.label == "3 ×" && $0.part == "demo:hall" })
        XCTAssertTrue(graph.findings.isEmpty)
        XCTAssertEqual(try JigsawGraph(project).edges.map(\.id), graph.edges.map(\.id))
        XCTAssertEqual(try JigsawGraph(project).nodes.map(\.center), graph.nodes.map(\.center))
    }

    func testMissingDependenciesAndLiteralTargetsRemainVisibleAndActionable() throws {
        var project = try JigsawExample.project(id: "demo:main")
        project.pools.removeAll { $0.id == "demo:rooms" }
        project.pools[0].fallback = "external:absent_pool"
        project.pools[0].elements.append(JigsawPoolElement(template: "external:absent_part", weight: 4))
        let snapshot = project
        let graph = try JigsawGraph(project)
        XCTAssertTrue(graph.nodes.contains { $0.kind == .missingPool && $0.resource == "demo:rooms" })
        XCTAssertTrue(graph.nodes.contains { $0.kind == .missingPart && $0.resource == "external:absent_part" })
        XCTAssertTrue(graph.nodes.contains { $0.kind == .missingPool && $0.resource == "external:absent_pool" })
        let connector = try XCTUnwrap(graph.edges.first { $0.part == "demo:start" && $0.point != nil })
        XCTAssertTrue(connector.warning)
        XCTAssertTrue(graph.findings.contains { $0.part == connector.part && $0.point == connector.point })
        XCTAssertEqual(project, snapshot)
    }

    func testPoolAndPartWithTheSameResourceIDHaveDifferentNodes() throws {
        let graph = try JigsawGraph(JigsawExample.project(id: "demo:main"))
        XCTAssertTrue(graph.nodes.contains { $0.id == "part:demo:start" })
        XCTAssertTrue(graph.nodes.contains { $0.id == "pool:demo:start" })
        XCTAssertEqual(Set(graph.nodes.map(\.id)).count, graph.nodes.count)
        XCTAssertEqual(Set(graph.edges.map(\.id)).count, graph.edges.count)
    }

    func testDisplayBudgetReportsMissingResourcesWithoutLosingChecks() throws {
        var project = JigsawProject(id: "demo:main")
        project.pools = (0..<256).map { index in
            JigsawPool(id: "demo:pool_\(index)", elements: (0..<4).map { JigsawPoolElement(template: "missing:part_\(index)_\($0)") })
        }
        project.generation.startPool = "demo:pool_0"
        let graph = try JigsawGraph(project)
        XCTAssertEqual(graph.nodes.count, 1024)
        XCTAssertEqual(graph.omittedDependencies, 256)
        XCTAssertEqual(graph.edges.count, 1024)
        XCTAssertEqual(graph.findings, project.findings())
    }

    func testGraphPreparationHonoursCancellation() throws {
        let project = try JigsawExample.project(id: "demo:main")
        var calls = 0
        XCTAssertThrowsError(
            try JigsawGraph(project) {
                calls += 1
                if calls == 7 { throw CancellationError() }
            }
        ) { XCTAssertTrue($0 is CancellationError) }
    }

    func testHundredPartsThousandConnectorsUseMetadataWithoutDecodingTemplates() throws {
        let connector = JigsawConnector(point: .zero, name: "demo:door", target: "demo:door", pool: "demo:rooms")
        let block = try connector.block()
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(10, 1, 1), palette: block.palette, indices: Array(repeating: 0, count: 10),
            objects: (0..<10).map { block.objects[0].moved(to: .init(x: $0, y: 0, z: 0)) })
        let template = try JigsawPart(id: "demo:source", clipboard: clipboard).template
        var project = JigsawProject(id: "demo:main")
        for i in 0..<100 { try project.put(JigsawPart(id: "demo:part_\(i)", template: template)) }
        project.pools = [JigsawPool(id: "demo:rooms", elements: project.parts.map { JigsawPoolElement(template: $0.id) })]
        project.generation.startPool = "demo:rooms"
        let start = ProcessInfo.processInfo.systemUptime
        let graph = try JigsawGraph(project)
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        XCTAssertEqual(graph.nodes.count, 101)
        XCTAssertEqual(graph.edges.count, 1100)
        XCTAssertEqual(graph.omittedDependencies, 0)
        XCTAssertTrue(graph.findings.isEmpty)
        XCTAssertTrue(graph.radius.isFinite)
        print("Jigsaw graph descriptive sample: 100 parts / 1000 connectors / \(elapsed) ms; metadata only, no live-input claim")
    }
}
