import Formats
import Jigsaw
import JigsawCore
import Synchronization
import WorldModel
import XCTest

final class JigsawPreparedConnectionsTests: XCTestCase {
    func testPreparedConnectionsKeepConfirmedAndUnconfirmedJointsAcrossAllWorldRotations() throws {
        let original = try project()
        for turns in 0..<4 {
            var value = original
            let frame = JigsawAssembly.Instance(part: "unused", position: .init(x: -17, y: 8, z: 13), turns: turns)
            let instances = try XCTUnwrap(value.assembly).instances
            value.assembly?.instances = instances.map {
                .init(id: $0.id, part: $0.part, position: frame.world($0.position), turns: ($0.turns + turns) % 4)
            }
            let scene = try JigsawScene.prepare(value)
            try assertConnections(scene, match: value)
            XCTAssertEqual(scene.connections.filter(\.joined).count, 4)
            let unconfirmed = try XCTUnwrap(scene.connections.last)
            XCTAssertTrue(try XCTUnwrap(value.assembly).joined(unconfirmed.link))
            XCTAssertFalse(unconfirmed.joined)
        }
    }

    func testRenderedAndChangedHistoricalScenesKeepConnectionsWithTheirOwnGeometry() throws {
        var value = try project()
        let original = try JigsawScene.prepare(value)
        let assembly = try XCTUnwrap(value.assembly)
        let template = try StructureFormat.encodedRoot(StructureFormat.root(original.blocks, spongeVersion: nil), format: .nbt)
        value.assembly?.rendered = .init(
            template: template, instances: assembly.instances,
            sourceDimensions: Dictionary(uniqueKeysWithValues: value.parts.map { ($0.id, $0.dimensions) }),
            sourceFingerprints: assembly.sourceFingerprints)
        let rendered = try JigsawScene.prepare(value)
        XCTAssertEqual(rendered.connections, original.connections)
        XCTAssertEqual(rendered.blocks.indices, original.blocks.indices)
        let hall = try XCTUnwrap(value.assembly?.instances.firstIndex { $0.id == "hall" })
        let position = try XCTUnwrap(value.assembly?.instances[hall].position)
        value.assembly?.instances[hall].position = position + .init(x: 20, y: 0, z: 0)
        let changed = try JigsawScene.prepare(value)
        try assertConnections(changed, match: value)
        XCTAssertEqual(changed.connections.filter(\.joined).count, 2)
        XCTAssertNotEqual(changed.connections, original.connections)
        XCTAssertEqual(original.connections.filter(\.joined).count, 4)
        XCTAssertNotEqual(changed.blocks.size, original.blocks.size)
    }

    func testCancellationDuringConnectionPreparationDoesNotReturnAPartialScene() throws {
        let value = try project()
        var withoutConnections = value
        withoutConnections.assembly?.connections = []
        let checks = Mutex(0)
        _ = try JigsawScene.prepare(withoutConnections) { checks.withLock { $0 += 1 } }
        let stop = checks.withLock { $0 + 3 }
        checks.withLock { $0 = 0 }
        XCTAssertThrowsError(
            try JigsawScene.prepare(value) {
                let count = checks.withLock {
                    $0 += 1
                    return $0
                }
                if count == stop { throw CancellationError() }
            }
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks.withLock { $0 }, stop)
    }

    func testMaximumInstanceLayoutPreparesEveryConnectionIncludingRowBreaks() throws {
        var value = try JigsawExample.project(id: "large:main")
        let hall = try XCTUnwrap(value.parts.first { $0.id == "large:hall" })
        value.parts = [hall]
        let instances = (0..<1024).map {
            JigsawAssembly.Instance(id: "room-\($0)", part: hall.id, position: .init(x: ($0 / 32) * 7, y: 0, z: ($0 % 32) * 7))
        }
        let links = (1..<1024).map {
            JigsawAssembly.Connection(
                id: "joint-\($0)", from: instances[$0 - 1].id, fromPoint: .init(x: 3, y: 1, z: 6),
                to: instances[$0].id, toPoint: .init(x: 3, y: 1, z: 0))
        }
        value.assembly = JigsawAssembly(instances: instances, connections: links, sourceFingerprints: [hall.id: hall.fingerprint])
        let scene = try JigsawScene.prepare(value)
        XCTAssertEqual(scene.connections.map(\.id), links.map(\.id))
        XCTAssertEqual(scene.connections.filter(\.joined).count, 992)
        XCTAssertEqual(scene.connections.filter { !$0.joined }.count, 31)
        try assertConnections(scene, match: value)
    }

    private func project() throws -> JigsawProject {
        var value = try JigsawExample.preparedProject(id: "test:main")
        value.assembly?.connections.append(
            .init(id: "unconfirmed", from: "start", fromPoint: .init(x: 0, y: 0, z: 6), to: "hall", toPoint: .zero))
        return value
    }

    private func assertConnections(_ scene: JigsawScene, match project: JigsawProject, file: StaticString = #filePath, line: UInt = #line) throws {
        let assembly = try XCTUnwrap(project.assembly, file: file, line: line)
        XCTAssertEqual(scene.connections.map(\.link), assembly.connections, file: file, line: line)
        for (prepared, link) in zip(scene.connections, assembly.connections) {
            let (start, end) = try XCTUnwrap(assembly.endpoints(link), file: file, line: line)
            XCTAssertEqual(prepared.start, start, file: file, line: line)
            XCTAssertEqual(prepared.end, end, file: file, line: line)
            XCTAssertEqual(prepared.joined, assembly.joined(link, in: project), file: file, line: line)
        }
    }
}
