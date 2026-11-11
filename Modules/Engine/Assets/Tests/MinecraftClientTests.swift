import Assets
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class MinecraftClientTests: XCTestCase {
    private func versions(_ names: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-versions-\(UUID().uuidString)")
        for version in names {
            let jar = MinecraftClient.jar(version, in: root)
            try FileManager.default.createDirectory(at: jar.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0x50, 0x4b]).write(to: jar)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("1.21.20"), withIntermediateDirectories: true)
        return root
    }

    func testAutomaticClientPrefersExactModelsThenNewestSupportedBlockResources() throws {
        let installed = ["26.3", "26.3-pre-1", "1.12.1", "1.21.4", "1.21.11", "fabric-loader-0.19.5-1.21.1"]
        let sameLine = try versions(installed)
        let exact = try versions(installed + ["1.21.1"])
        let newer = try versions(["26.10", "26.4", "26.4-snapshot-1"])
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("structura-versions-\(UUID().uuidString)")
        defer { for root in [sameLine, exact, newer] { try? FileManager.default.removeItem(at: root) } }
        XCTAssertEqual(MinecraftClient.automatic(in: sameLine).map(MinecraftClient.version), "26.3")
        XCTAssertEqual(MinecraftClient.automatic(in: exact).map(MinecraftClient.version), "1.21.1")
        XCTAssertNil(MinecraftClient.automatic(in: newer))
        XCTAssertNil(MinecraftClient.automatic(in: empty))
    }

    func testInstalledModernClientsLoadTheirOwnBlockModelsAndNameTheirLimitations() throws {
        let versions = MinecraftClient.resourceVersions.filter { $0 != MinecraftClient.preferredVersion }
        var checked = 0
        for version in versions {
            let jar = MinecraftClient.jar(version)
            guard FileManager.default.fileExists(atPath: jar.path) else { continue }
            let materials = try MaterialLibrary.load(from: jar)
            XCTAssertEqual(materials.objects?.version, version)
            XCTAssertTrue(materials.objects?.creatures.isEmpty == true)
            XCTAssertGreaterThan(materials.models?.rules.count ?? 0, 1000)
            XCTAssertTrue(materials.resourceIssues.contains { $0.contains(version) && $0.contains("1.21.1") })
            XCTAssertNotNil(materials.guide?.entry("stone"))
            if version == "1.21.4" {
                let flower = BlockState(name: "minecraft:open_eyeblossom", properties: [:])
                XCTAssertNotNil(materials.models?.groups(for: flower))
                XCTAssertNotNil(materials.guide?.entry(flower.name))
            }
            if version == "26.2" || version == "26.3" {
                for state in [
                    BlockState(name: "minecraft:red_bed", properties: ["facing": "north", "part": "foot"]),
                    BlockState(name: "minecraft:oak_sign", properties: ["rotation": "3"]),
                    BlockState(name: "minecraft:oak_hanging_sign", properties: ["rotation": "3", "attached": "false"]),
                ] {
                    let model = try XCTUnwrap(materials.models?.groups(for: state)?.first?.choices.first?.model, state.identifier)
                    XCTAssertFalse(model.faces.isEmpty, state.identifier)
                    XCTAssertFalse(model.missing, state.identifier)
                }
            }
            if version == "26.3" {
                for state in [
                    BlockState(name: "minecraft:poplar_log", properties: ["axis": "x"]),
                    BlockState(name: "minecraft:white_wool_stairs", properties: ["facing": "north", "half": "top", "shape": "outer_left"]),
                ] {
                    XCTAssertNotNil(materials.models?.groups(for: state), state.identifier)
                    XCTAssertNotNil(materials.guide?.entry(state.name), state.identifier)
                }
            }
            checked += 1
        }
        guard checked > 0 else { throw XCTSkip("Install another supported Minecraft release for resource compatibility checks") }
    }

    func testSnapshotsAndUnknownReleasesAreExplicitlyRefused() throws {
        for version in ["1.20.3", "1.21.12", "1.21.4-pre1", "26.3-pre-1", "26.4", "26.4-snapshot-1"] {
            let archive = try TestResources.archive([("version.json", Data("{\"id\":\"\(version)\"}".utf8))])
            XCTAssertThrowsError(try MinecraftClient.resourceVersion(archive))
        }
    }
}
