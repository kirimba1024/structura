import Analysis
import Assets
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ObjectIconResourceTests: XCTestCase {
    private let prefix = "assets/journeymap/icon/entity/"

    func testOutlinedPNGAndNamespacesReplaceModelIcons() throws {
        let plain = try png([200, 60, 20, 255])
        let outline = try png([20, 60, 200, 255])
        let loaded = try ObjectIcons.load(
            TestResources.archive([
                (prefix + "minecraft/donkey.png", plain), (prefix + "minecraft/donkey_outline.png", outline),
                (prefix + "example/animals/test.png", plain),
            ]))
        let icons = loaded.icons
        XCTAssertTrue(loaded.issues.isEmpty)
        XCTAssertEqual(icons.count, 2)
        XCTAssertEqual(icons["minecraft:donkey"]?.pixels, [20, 60, 200, 255])
        XCTAssertEqual(icons["minecraft:donkey"]?.outlined, true)
        var models = try XCTUnwrap(TestResources.materials().objects)
        models.icons = icons
        for id in ["minecraft:donkey", "example:animals/test"] {
            let entity = try XCTUnwrap(
                WorldEntity.read(.list(type: 10, [.compound(["id": .string(id), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])])).first)
            XCTAssertEqual(EntityIcons.key(entity, models: models), "icon|" + id)
            let icon = try XCTUnwrap(EntityIcons.icon(entity, models: models))
            XCTAssertLessThanOrEqual(max(icon.width, icon.height), 26)
            XCTAssertTrue(stride(from: 3, to: icon.pixels.count, by: 4).contains { icon.pixels[$0] == 255 })
        }
    }

    func testUnrelatedFilesAndInvalidPathsAreIgnored() throws {
        let data = Data("unrelated content".utf8)
        let icons = try ObjectIcons.load(
            TestResources.archive([
                ("setup.command", data), (prefix + "minecraft/../donkey.png", data),
                (prefix + "minecraft//donkey.png", data), (prefix + "minecraft/donkey.png.exe", data),
                (prefix + "minecraft/DONKEY.png", data), (prefix + "minecraft/_outline.png", data),
            ]))
        XCTAssertTrue(icons.icons.isEmpty)
        XCTAssertTrue(icons.issues.isEmpty)
    }

    func testInvalidPNGDimensionsAndEmptyIconsKeepOtherIconsAndReportTheirPaths() throws {
        for data in [Data([1, 2, 3]), try png([0, 0, 0, 0]), try png([200, 100, 50, 255], width: 129)] {
            let loaded = try ObjectIcons.load(
                TestResources.archive([
                    (prefix + "minecraft/donkey.png", data), (prefix + "minecraft/pig.png", try png([200, 60, 20, 255])),
                ]))
            XCTAssertNil(loaded.icons["minecraft:donkey"])
            XCTAssertEqual(loaded.icons["minecraft:pig"]?.pixels, [200, 60, 20, 255])
            XCTAssertEqual(loaded.issues.count, 1)
            XCTAssertTrue(loaded.issues[0].contains(prefix + "minecraft/donkey.png"))
        }
    }

    func testArchiveByteCountAndDecodedMemoryAreBounded() throws {
        let path = prefix + "minecraft/donkey.png"
        let png = try png([200, 100, 50, 255])
        let valid = try TestResources.archive([(path, png)])
        XCTAssertEqual(try valid.read(path, limit: png.count), png)
        XCTAssertThrowsError(try valid.read(path, limit: png.count - 1))
        let oversized = try ObjectIcons.load(TestResources.archive([(path, Data(repeating: 0, count: (256 << 10) + 1))]))
        XCTAssertTrue(oversized.icons.isEmpty)
        XCTAssertEqual(oversized.issues.count, 1)
        XCTAssertTrue(oversized.issues[0].contains("256 KiB"))
        let tooMany = (0..<513).map { (prefix + "example/mob_\($0).png", png) }
        let bounded = try ObjectIcons.load(TestResources.archive(tooMany))
        XCTAssertEqual(bounded.icons.count, 512)
        XCTAssertEqual(bounded.issues.count, 1)
        XCTAssertTrue(bounded.issues[0].contains("512-icon limit"))
        let large = try self.png([200, 100, 50, 255], width: 128, height: 128)
        let memoryBounded = try ObjectIcons.load(TestResources.archive((0..<129).map { (prefix + "example/mob_\($0).png", large) }))
        XCTAssertEqual(memoryBounded.icons.count, 128)
        XCTAssertEqual(memoryBounded.icons.values.reduce(0) { $0 + $1.pixels.count }, 8 << 20)
        XCTAssertEqual(memoryBounded.issues.count, 1)
        XCTAssertTrue(memoryBounded.issues[0].contains("8 MiB"))
    }

    func testCancellationStillStopsIconLoading() throws {
        let archive = try TestResources.archive([(prefix + "minecraft/donkey.png", try png([200, 60, 20, 255]))])
        XCTAssertThrowsError(try ObjectIcons.load(archive) { _ in throw CancellationError() }) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testPackPriorityUpdatesIconsAndResourceFingerprint() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jar = try LaunchOptions([]).assetURL()
        let path = prefix + "minecraft/donkey.png"
        let first = directory.appendingPathComponent("first.zip")
        let second = directory.appendingPathComponent("second.zip")
        try TestResources.archive([(path, try png([200, 60, 20, 255]))]).data.write(to: first)
        try TestResources.archive([(path, try png([20, 60, 200, 255]))]).data.write(to: second)
        let a = try ObjectModels.load(ZipArchive(url: jar, packs: [first]))
        let b = try ObjectModels.load(ZipArchive(url: jar, packs: [first, second]))
        XCTAssertEqual(a.icons["minecraft:donkey"]?.pixels, [200, 60, 20, 255])
        XCTAssertEqual(b.icons["minecraft:donkey"]?.pixels, [20, 60, 200, 255])
        XCTAssertNotEqual(a.fingerprint, b.fingerprint)
    }

    private func png(_ pixel: [UInt8], width: Int = 1, height: Int = 1) throws -> Data {
        try ExportImages.png(Array(repeating: pixel, count: width * height).flatMap { $0 }, width: width, height: height)
    }

}
