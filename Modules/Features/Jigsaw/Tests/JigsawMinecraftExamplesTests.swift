import Formats
import Foundation
import Jigsaw
import JigsawCore
import TestSupport
import WorldModel
import XCTest

@MainActor final class JigsawMinecraftExamplesTests: XCTestCase {
    func testBrowsingAndCancellingDoNotReplaceTheViewedPack() async throws {
        let fixture = try MinecraftWorkspaceFixture()
        defer { fixture.remove() }
        let workspace = fixture.workspace
        try await workspace.openExample().value
        let before = try fixture.snapshot()
        let identifier = workspace.identifier
        workspace.browsingMinecraftExamples = true
        workspace.loadMinecraftExamples(fixture.client)
        await workspace.waitForMinecraftExamples()
        XCTAssertEqual(workspace.minecraftExamples.map(\.title), ["Sample"])
        XCTAssertFalse(workspace.minecraftExamplesLoading)
        XCTAssertTrue(workspace.minecraftExamplesError.isEmpty)
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertEqual(workspace.identifier, identifier)
        workspace.stopBrowsingMinecraftExamples()
        XCTAssertFalse(workspace.browsingMinecraftExamples)
        workspace.browsingMinecraftExamples = true
        workspace.loadMinecraftExamples(fixture.client)
        workspace.stopBrowsingMinecraftExamples()
        await workspace.waitForMinecraftExamples()
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertFalse(workspace.minecraftExamplesLoading)
        workspace.loadMinecraftExamples(nil)
        XCTAssertFalse(workspace.minecraftExamplesError.isEmpty)
        XCTAssertEqual(try fixture.snapshot(), before)
    }

    func testFailedAndRejectedLateCopiesKeepTheOldProjectThenAcceptedCopySelectsTheStart() async throws {
        let fixture = try MinecraftWorkspaceFixture()
        defer { fixture.remove() }
        let workspace = fixture.workspace
        try await workspace.openExample().value
        let before = try fixture.snapshot()
        let identifier = workspace.identifier
        workspace.importMinecraftExample("minecraft:sample", client: fixture.client, accept: { false })
        await workspace.waitUntilIdle()
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertEqual(workspace.identifier, identifier)
        XCTAssertTrue(workspace.error.isEmpty)
        workspace.importMinecraftExample("minecraft:missing", client: fixture.client)
        await workspace.waitUntilIdle()
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertFalse(workspace.error.isEmpty)
        workspace.browsingMinecraftExamples = true
        workspace.importMinecraftExample("minecraft:sample", client: fixture.client)
        await workspace.waitUntilIdle()
        XCTAssertNotEqual(workspace.identifier, identifier)
        XCTAssertEqual(workspace.project?.title, "Sample")
        XCTAssertEqual(workspace.project?.parts.count, 5)
        XCTAssertNil(workspace.selectedInstance)
        XCTAssertNil(workspace.file)
        XCTAssertFalse(workspace.browsingMinecraftExamples)
        XCTAssertEqual(try Data(contentsOf: fixture.client), fixture.source)
    }

    func testARejectedSourceGetsAnExplanationAndCanBeRetriedAfterItChanges() async throws {
        let fixture = try MinecraftWorkspaceFixture()
        defer { fixture.remove() }
        let workspace = fixture.workspace
        try await workspace.openExample().value
        let before = try fixture.snapshot()
        workspace.browsingMinecraftExamples = true
        workspace.loadMinecraftExamples(fixture.client)
        await workspace.waitForMinecraftExamples()
        XCTAssertTrue(workspace.minecraftExampleFailures.isEmpty)
        let corrupt = Data([1, 2, 3])
        try corrupt.write(to: fixture.client)
        workspace.importMinecraftExample("minecraft:sample", client: fixture.client)
        await workspace.waitUntilIdle()
        XCTAssertEqual(workspace.minecraftExampleFailures.count, 1)
        XCTAssertFalse(try XCTUnwrap(workspace.minecraftExampleFailures["minecraft:sample"]).isEmpty)
        XCTAssertEqual(try fixture.snapshot(), before)
        XCTAssertEqual(try Data(contentsOf: fixture.client), corrupt)
        try fixture.source.write(to: fixture.client)
        workspace.loadMinecraftExamples(fixture.client)
        await workspace.waitForMinecraftExamples()
        XCTAssertTrue(workspace.minecraftExampleFailures.isEmpty)
        XCTAssertTrue(workspace.error.isEmpty)
        XCTAssertEqual(workspace.minecraftExamples.count, 1)
        XCTAssertEqual(try fixture.snapshot(), before)
    }
}

@MainActor private final class MinecraftWorkspaceFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let client: URL
    let source: Data
    let workspace = JigsawWorkspace()

    init() throws {
        client = root.appendingPathComponent("client.jar")
        let example = try JigsawExample.project(id: "minecraft:sample")
        var files = try example.resources()
        files["version.json"] = Data(#"{"id":"1.21.1","world_version":3955,"pack_version":{"data":48}}"#.utf8)
        files["data/minecraft/tags/worldgen/biome/is_overworld.json"] = Data(#"{"values":["minecraft:plains"]}"#.utf8)
        source = try TestResources.archive(files.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }).data
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try source.write(to: client)
    }

    func snapshot() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(workspace.project)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
