import CryptoKit
import Formats
import Foundation
import JigsawCore
import TestSupport
import WorldModel
import XCTest

final class JigsawAssemblyTests: XCTestCase {
    func testPreparedFilePreservesTheWholeLayoutAndItsOriginalSources() throws {
        let project = try JigsawExample.preparedProject(id: "demo:main")
        let assembly = try XCTUnwrap(project.assembly)
        try assembly.verified(in: project)
        XCTAssertEqual(assembly.instances.count, 5)
        XCTAssertEqual(assembly.connections.count, 4)
        XCTAssertTrue(assembly.connections.allSatisfy { assembly.joined($0, in: project) })
        let data = try JigsawProjectFiles.encode(project)
        let reopened = try JSONDecoder().decode(JigsawProject.self, from: data).verified()
        XCTAssertEqual(reopened, project)
        XCTAssertTrue(try XCTUnwrap(reopened.assembly).isCurrent(in: reopened))
        XCTAssertNil(try JSONDecoder().decode(JigsawProject.self, from: JigsawProjectFiles.encode(JigsawExample.project())).assembly)
    }

    func testWholeZIPOpensWithoutChoosingAnInternalJSONAndRejectsTraversal() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try JigsawExample.preparedProject(id: "demo:main")
        let resources = try original.resources()
        let file = directory.appendingPathComponent("Village.zip")
        let bytes = try TestResources.archive(resources.map { ("Village/" + $0.key, $0.value) }).data
        try bytes.write(to: file)
        let opened = try JigsawPackImport.contents(file)
        XCTAssertEqual(opened.sha256, Data(SHA256.hash(data: bytes)))
        XCTAssertEqual(opened.structures, ["demo:main"])
        let project = try JigsawPackImport.pack(resources: opened.resources, structure: opened.structures[0])
        XCTAssertEqual(project.assembly, original.assembly)
        XCTAssertEqual(project.parts.map(\.template), original.parts.map(\.template))
        var multiple = resources
        multiple["data/demo/worldgen/structure/second.json"] = resources["data/demo/worldgen/structure/main.json"]
        let second = try JigsawPackImport.pack(resources: multiple, structure: "demo:second")
        XCTAssertNil(second.assembly)
        let preserved = try XCTUnwrap(second.resources()["structura-assembly.json"])
        XCTAssertEqual(try JSONDecoder().decode([String: JigsawAssembly].self, from: preserved)["demo:main"], original.assembly)
        try TestResources.archive([("pack.mcmeta", resources["pack.mcmeta"]!), ("../escape", Data([1]))]).data.write(to: file)
        XCTAssertThrowsError(try JigsawPackImport.contents(file))
    }

    func testDirectoryFingerprintIncludesResourceNamesAndUnrecognizedContents() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try JigsawProjectFiles.export(JigsawExample.project(id: "demo:main"), to: directory)
        let original = try JigsawPackImport.contents(directory)
        XCTAssertEqual(try JigsawPackImport.contents(directory).sha256, original.sha256)
        let note = directory.appendingPathComponent("foreign.txt")
        try Data("one".utf8).write(to: note)
        let added = try JigsawPackImport.contents(directory)
        XCTAssertNotEqual(added.sha256, original.sha256)
        try Data("two".utf8).write(to: note)
        let changed = try JigsawPackImport.contents(directory)
        XCTAssertNotEqual(changed.sha256, added.sha256)
        try FileManager.default.moveItem(at: note, to: directory.appendingPathComponent("renamed.txt"))
        let renamed = try JigsawPackImport.contents(directory)
        XCTAssertNotEqual(renamed.sha256, changed.sha256)
        XCTAssertEqual(renamed.structures, original.structures)
    }

    func testPickingDistinguishesRepeatedRotatedInstancesInWorldSpace() throws {
        var project = try JigsawExample.preparedProject(id: "demo:main")
        project.assembly?.instances.append(.init(id: "repeat", part: "demo:hall", position: BlockPosition(x: -20, y: 0, z: -10), turns: 1))
        let assembly = try XCTUnwrap(project.assembly)
        try assembly.verified(in: project)
        XCTAssertEqual(assembly.pick(origin: SIMD3(-23, 20, -7), direction: SIMD3(0, -1, 0), in: project), "repeat")
        XCTAssertEqual(assembly.pick(origin: SIMD3(3, 20, 10), direction: SIMD3(0, -1, 0), in: project), "hall")
        XCTAssertNil(assembly.pick(origin: SIMD3(100, 20, 100), direction: SIMD3(0, -1, 0), in: project))
    }

    func testTouchingSidewaysDoesNotBecomeAConfirmedConnection() throws {
        var project = try JigsawExample.preparedProject(id: "demo:main")
        let link = try XCTUnwrap(project.assembly?.connections.first)
        let hall = try XCTUnwrap(project.assembly?.instances.firstIndex { $0.id == "hall" })
        project.assembly?.instances[hall].position = BlockPosition(x: 1, y: 0, z: 6)
        let assembly = try XCTUnwrap(project.assembly)
        XCTAssertTrue(assembly.joined(link))
        XCTAssertFalse(assembly.joined(link, in: project))
    }

    func testUnavailableSourcesInvalidJointsAndOversizedLayoutsFailBeforeOpening() throws {
        let original = try JigsawExample.preparedProject(id: "demo:main")
        var project = original
        project.assembly?.instances[0].part = "missing:part"
        XCTAssertThrowsError(try JigsawProjectFiles.encode(project))
        project = original
        project.assembly?.instances[0].turns = 9
        XCTAssertThrowsError(try JigsawProjectFiles.encode(project))
        project = original
        project.assembly?.instances[0].position = BlockPosition(x: 4096, y: 0, z: 0)
        XCTAssertThrowsError(try JigsawProjectFiles.encode(project))
        project = original
        project.assembly?.connections[0].fromPoint = BlockPosition(x: 129, y: 1, z: 1)
        XCTAssertThrowsError(try JigsawProjectFiles.encode(project))
        XCTAssertEqual(original.assembly?.instances.first?.position, .zero)
    }
}
