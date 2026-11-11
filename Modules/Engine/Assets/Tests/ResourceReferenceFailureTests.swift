import Assets
import Formats
import TestSupport
import WorldModel
import XCTest

final class ResourceReferenceFailureTests: XCTestCase {
    func testBrokenNamesKeepBlockMetadataAndReachMaterialIssues() throws {
        let archive = try TestResources.archive([
            ("assets/example/blockstates/plant.json", Data("{}".utf8)),
            ("assets/example/lang/en_us.json", Data("{".utf8)),
            ("data/minecraft/tags/block/flowers.json", Data(#"{"values":["example:plant"]}"#.utf8)),
        ])
        let guide = try ResourceGuide.load(archive)
        let entry = try XCTUnwrap(guide.entry("example:plant"))
        XCTAssertEqual(entry.name, "Plant")
        XCTAssertEqual(entry.tags(for: "block"), ["minecraft:flowers"])
        XCTAssertTrue(BlockTraits(.init(name: entry.id, properties: [:]), guide: guide).foliage)
        XCTAssertEqual(guide.issues.count, 1)
        XCTAssertTrue(guide.issues[0].contains("en_us.json"))
        let materials = MaterialLibrary(textures: [], layers: [:], guide: guide)
        XCTAssertEqual(materials.resourceIssues, guide.issues)
        XCTAssertFalse(materials.fingerprint.isEmpty)
    }

    func testBrokenLanguageLayerKeepsValidNamesBelowAndAboveIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "assets/example/lang/en_us.json"
        let archives = [
            try TestResources.archive([
                ("assets/example/blockstates/tile.json", Data("{}".utf8)),
                ("assets/example/blockstates/other.json", Data("{}".utf8)),
                (path, Data(#"{"block.example.tile":"Base Tile","block.example.other":"Other"}"#.utf8)),
                ("assets/minecraft/lang/en_us.json", Data(#"{"block.example.tile":"Other namespace base"}"#.utf8)),
            ]),
            try TestResources.archive([(path, Data("{".utf8))]),
            try TestResources.archive([(path, Data(#"{"block.example.tile":"Top Tile"}"#.utf8))]),
        ]
        let files = (0..<archives.count).map { root.appendingPathComponent("\($0).zip") }
        for (file, archive) in zip(files, archives) { try archive.data.write(to: file) }
        let guide = try ResourceGuide.load(ZipArchive(url: files[0], packs: Array(files.dropFirst())))
        XCTAssertEqual(guide.entry("example:tile")?.name, "Top Tile")
        XCTAssertEqual(guide.entry("example:other")?.name, "Other")
        XCTAssertEqual(guide.issues.count, 1)
    }

    func testBrokenComputationalTagsStillRefuseAnUnknownClassification() throws {
        let archive = try TestResources.archive([
            ("assets/example/blockstates/plant.json", Data("{}".utf8)),
            ("data/minecraft/tags/block/flowers.json", Data("{".utf8)),
        ])
        XCTAssertThrowsError(try ResourceGuide.load(archive))
    }
}
