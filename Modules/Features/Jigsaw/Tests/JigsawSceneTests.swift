import CryptoKit
import Formats
import Foundation
import Jigsaw
import JigsawCore
import TestSupport
import WorldModel
import XCTest

@MainActor final class JigsawSceneTests: XCTestCase {
    func testForgedSourceDimensionsFailBeforeRotatedConnectorIndexingAndValidTurnsKeepBothCells() throws {
        let port = try JigsawConnector(point: .zero, finalState: "minecraft:gold_block").block()
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: port.palette + [.air], indices: [UInt32(port.palette.count), 0],
            objects: [.init(position: BlockPosition(x: 1, y: 0, z: 0), data: port.objects[0].data)])
        let part = try JigsawPart(id: "test:pair", clipboard: value)
        var project = JigsawProject(id: "test:main")
        try project.put(part)
        for turns in 0..<4 {
            var assembly = JigsawAssembly(
                instances: [.init(part: part.id, position: .zero, turns: turns)], sourceFingerprints: [part.id: part.fingerprint])
            assembly.sourceDimensions = [part.id: [1, 1, 1]]
            project.assembly = assembly
            XCTAssertThrowsError(try JigsawScene.prepare(project))
            assembly.sourceDimensions = [part.id: part.dimensions]
            project.assembly = assembly
            let scene = try JigsawScene.prepare(project)
            XCTAssertEqual(scene.blocks.indices.count, 2)
            XCTAssertEqual(scene.blocks.indices.map { scene.blocks.palette[Int($0)].name }.sorted(), ["minecraft:air", "minecraft:gold_block"])
        }
    }

    func testSavedGeometryKeepsItsHistoricalDimensionsAfterATemplateChanges() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [BlockState(name: "minecraft:gold_block", properties: [:])], indices: [0, 0], objects: [])
        let old = try JigsawPart(id: "test:pair", clipboard: value)
        var project = JigsawProject(id: "test:main")
        try project.put(old)
        var assembly = JigsawAssembly(instances: [.init(part: old.id, position: .zero)], sourceFingerprints: [old.id: old.fingerprint])
        assembly.sourceDimensions = [old.id: old.dimensions]
        assembly.rendered = .init(
            template: old.template, instances: assembly.instances, sourceDimensions: [old.id: old.dimensions], sourceFingerprints: assembly.sourceFingerprints)
        let new = try JigsawPart(
            id: old.id, clipboard: BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: []))
        try project.put(new)
        project.assembly = assembly
        let reopened = try JSONDecoder().decode(JigsawProject.self, from: JigsawProjectFiles.encode(project))
        let scene = try JigsawScene.prepare(reopened)
        XCTAssertEqual(scene.blocks.size, value.size)
        XCTAssertEqual(scene.blocks.indices.map { scene.blocks.palette[Int($0)].name }, ["minecraft:gold_block", "minecraft:gold_block"])
    }

    func testOpeningContradictoryDimensionsKeepsThePreviousAssembly() async throws {
        let workspace = JigsawWorkspace()
        try await workspace.openExample().value
        let previous = workspace.project
        let identity = workspace.identifier
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".structurajigsaw")
        defer { try? FileManager.default.removeItem(at: file) }
        for connectors in [false, true] {
            var project = try JigsawExample.preparedProject(id: "broken:main")
            if !connectors {
                let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [0, 0], objects: [])
                let part = try JigsawPart(id: "broken:pair", clipboard: value)
                project.parts = [part]
                project.assembly = JigsawAssembly(instances: [.init(part: part.id, position: .zero)], sourceFingerprints: [part.id: part.fingerprint])
            }
            project.assembly?.sourceDimensions = Dictionary(uniqueKeysWithValues: project.parts.map { ($0.id, [1, 1, 1]) })
            let bytes = try JSONEncoder().encode(project)
            try bytes.write(to: file)
            do {
                try await workspace.open(file).value
                XCTFail("Contradictory dimensions opened")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("dimensions"), error.localizedDescription)
            }
            XCTAssertEqual(workspace.project, previous)
            XCTAssertEqual(workspace.identifier, identity)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    func testOnePreparedAssemblyProducesAllFiveRoomsAndReplacesOnlyDisplayConnectors() throws {
        let project = try JigsawExample.preparedProject(id: "demo:main")
        let before = project.parts.map(\.template)
        let scene = try JigsawScene.prepare(project)
        XCTAssertEqual(scene.origin, .zero)
        XCTAssertEqual(scene.blocks.size, SIMD3(14, 5, 28))
        func state(_ x: Int, _ y: Int, _ z: Int) -> String {
            let index = scene.blocks.indices[x + z * scene.blocks.size.x + y * scene.blocks.size.x * scene.blocks.size.z]
            return index == BlockClipboard.omitted ? "omitted" : scene.blocks.palette[Int(index)].name
        }
        XCTAssertEqual(state(3, 0, 3), "minecraft:gold_block")
        XCTAssertEqual(state(3, 0, 10), "minecraft:polished_andesite")
        XCTAssertEqual(state(3, 0, 17), "minecraft:blue_terracotta")
        XCTAssertEqual(state(3, 0, 24), "minecraft:diamond_block")
        XCTAssertEqual(state(10, 0, 17), "minecraft:bricks")
        XCTAssertEqual(state(3, 1, 6), "minecraft:air")
        XCTAssertFalse(scene.blocks.objects.contains { $0.data["id"]?.text == "minecraft:jigsaw" })
        XCTAssertEqual(project.parts.map(\.template), before)
    }

    func testChoosingFromOnePackKeepsThePreviousProjectUntilSelection() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = try JigsawExample.preparedProject(id: "demo:main")
        var resources = try project.resources()
        resources["data/demo/worldgen/structure/second.json"] = resources["data/demo/worldgen/structure/main.json"]
        let bytes = try TestResources.archive(resources.map { ($0.key, $0.value) }).data
        try bytes.write(to: file)
        let workspace = JigsawWorkspace()
        try await workspace.openExample().value
        let previous = workspace.project
        let identity = workspace.identifier
        try await workspace.open(file).value
        XCTAssertEqual(workspace.importChoices, ["demo:main", "demo:second"])
        XCTAssertEqual(workspace.project, previous)
        XCTAssertEqual(workspace.identifier, identity)
        workspace.cancelImportChoice()
        XCTAssertEqual(workspace.project, previous)
        try await workspace.open(file).value
        try await workspace.chooseImportedStructure("demo:second").value
        XCTAssertEqual(workspace.project?.id, "demo:second")
        XCTAssertEqual(workspace.sourceSHA256, SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertNil(workspace.project?.assembly)
        XCTAssertTrue(workspace.importChoices.isEmpty)
        XCTAssertNotEqual(workspace.identifier, identity)
        resources.removeValue(forKey: "data/demo/worldgen/structure/second.json")
        let single = try TestResources.archive(resources.map { ($0.key, $0.value) }).data
        try single.write(to: file)
        try await workspace.open(file).value
        XCTAssertEqual(workspace.sourceSHA256, SHA256.hash(data: single).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(try Data(contentsOf: file), single)
    }

    func testSavedMinecraftPlacementsReadBothPositionEncodingsAndOnlyActualMatchingJoints() throws {
        let project = try JigsawExample.preparedProject(id: "demo:main")
        let instances = try XCTUnwrap(project.assembly).instances
        let names = ["NONE", "CLOCKWISE_90", "CLOCKWISE_180", "COUNTERCLOCKWISE_90"]
        let children = instances.enumerated().map { index, instance -> NBT in
            var fields = NBTCompound([
                "pool_element": .compound(["location": .string(instance.part)]), "rotation": .string(names[instance.turns]),
            ])
            if index == 0 {
                fields["pos"] = .ints([Int32(instance.position.x), Int32(instance.position.y), Int32(instance.position.z)])
            } else {
                fields["PosX"] = .int(Int32(instance.position.x))
                fields["PosY"] = .int(Int32(instance.position.y))
                fields["PosZ"] = .int(Int32(instance.position.z))
            }
            return .compound(fields)
        }
        let assembly = try JigsawRuntimeScene.layout(starts: [.compound(["Children": .list(type: 10, children)])], project: project, point: .zero, seed: 42)
        XCTAssertEqual(assembly.instances.map(\.position), instances.map(\.position))
        XCTAssertEqual(assembly.instances.map(\.turns), instances.map(\.turns))
        XCTAssertEqual(assembly.connections.count, 4)
        XCTAssertTrue(assembly.connections.allSatisfy { assembly.joined($0, in: project) })
        XCTAssertEqual(assembly.seed, 42)
        XCTAssertThrowsError(
            try JigsawRuntimeScene.layout(starts: [.compound(["Children": .list(type: 10, [.compound([:])])])], project: project, point: .zero, seed: 1))
    }
    func testOldCustomizedLayoutKeepsProcessedBlocksWhenOpenedForViewing() async throws {
        try await customizedLayout()
    }

    private func customizedLayout() async throws {
        let fixture = try customizedFile()
        defer { try? FileManager.default.removeItem(at: fixture.file) }
        let workspace = JigsawWorkspace()
        try await workspace.open(fixture.file).value
        let prepared = try await workspace.prepareScene()
        XCTAssertEqual(prepared.blocks.palette[Int(prepared.blocks.indices[fixture.marker])], fixture.state)
        XCTAssertEqual(workspace.project?.assembly, fixture.assembly)
        XCTAssertTrue(workspace.variationDetails.contains("Layout: Prepared layout"))
        XCTAssertTrue(workspace.variationDetails.contains("Original generation seed: 42"))
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.bytes)
    }

    private func customizedFile() throws -> CustomizedFile {
        var project = try JigsawExample.preparedProject(id: "legacy:main")
        let scene = try JigsawScene.prepare(project)
        var palette = scene.blocks.palette
        var indices = scene.blocks.indices
        let emerald = BlockState(name: "minecraft:emerald_block", properties: [:])
        palette.append(emerald)
        let marker = 3 + 24 * scene.blocks.size.x
        indices[marker] = UInt32(palette.count - 1)
        let processed = BlockClipboard(
            dataVersion: scene.blocks.dataVersion, size: scene.blocks.size, palette: palette, indices: indices,
            objects: scene.blocks.objects, entities: scene.blocks.entities)
        let data = try StructureFormat.encodedRoot(StructureFormat.root(processed, spongeVersion: nil), extension: "nbt")
        let original = try XCTUnwrap(project.assembly)
        project.assembly?.rendered = .init(
            template: data, instances: original.instances,
            sourceDimensions: Dictionary(uniqueKeysWithValues: project.parts.map { ($0.id, $0.dimensions) }), sourceFingerprints: original.sourceFingerprints)
        let index = try XCTUnwrap(project.assembly?.instances.firstIndex { $0.id == "hall" })
        let position = try XCTUnwrap(project.assembly?.instances[index].position)
        project.assembly?.instances[index].position = position + BlockPosition(x: 2, y: 0, z: 0)
        project.assembly?.customized = true
        project.assembly?.seed = 42
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".structurajigsaw")
        _ = try JigsawProjectFiles.save(project, to: file, expected: nil)
        let bytes = try Data(contentsOf: file)
        return CustomizedFile(file: file, bytes: bytes, assembly: try XCTUnwrap(project.assembly), marker: marker, state: emerald)
    }

}

private final class CustomizedFile {
    let file: URL
    let bytes: Data
    let assembly: JigsawAssembly
    let marker: Int
    let state: BlockState
    init(file: URL, bytes: Data, assembly: JigsawAssembly, marker: Int, state: BlockState) {
        self.file = file
        self.bytes = bytes
        self.assembly = assembly
        self.marker = marker
        self.state = state
    }
}
