import Assets
import Formats
import TestSupport
import XCTest

final class VillagerHatTests: XCTestCase {
    func testMetadataOnlyPackChangesHatRulesAndFingerprintWithoutChangingPixels() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pack = root.appendingPathComponent("hat.zip")
        try TestResources.archive([("assets/minecraft/textures/entity/villager/profession/farmer.png.mcmeta", Data(#"{"villager":{"hat":"partial"}}"#.utf8))])
            .data.write(to: pack)
        let before = try ObjectModels.load(ZipArchive(url: jar))
        let after = try ObjectModels.load(ZipArchive(url: jar, packs: [pack]))
        XCTAssertEqual(before.villagerHats["entity/villager/type/desert"], .full)
        XCTAssertEqual(before.villagerHats["entity/villager/profession/farmer"], .full)
        XCTAssertEqual(after.villagerHats["entity/villager/profession/farmer"], .partial)
        XCTAssertEqual(before.atlas.pixels, after.atlas.pixels)
        XCTAssertNotEqual(before.fingerprint, after.fingerprint)
        XCTAssertTrue(after.iconIssues.isEmpty, after.iconIssues.joined(separator: "\n"))
    }

    func testMalformedMetadataIsReportedAndOrphanedMetadataCannotHideAHead() throws {
        let prefix = "assets/minecraft/textures/entity/villager/"
        let archive = try TestResources.archive([
            (prefix + "type/taiga.png", Data([1])),
            (prefix + "type/taiga.png.mcmeta", Data(#"{"villager":{"hat":"unknown"}}"#.utf8)),
            (prefix + "profession/farmer.png.mcmeta", Data(#"{"villager":{"hat":"full"}}"#.utf8)),
        ])
        let result = VillagerHat.load(archive)
        XCTAssertTrue(result.hats.isEmpty)
        XCTAssertEqual(result.issues.count, 1)
        XCTAssertTrue(result.issues[0].contains("type/taiga.png.mcmeta"))
    }
}
