import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class PlayerBackupTests: XCTestCase {
    func testMalformedOrUnconfirmedBackupIdentityNeverFallsBackToTheLocalPlayer() throws {
        let scenario = try PlayerSaveScenario(nested: true, rich: true)
        defer { scenario.remove() }
        guard case .compound(var data) = scenario.player.player else { return XCTFail("Player compound") }
        data["UUID"] = .ints([0, 0, 0, 123])
        let target = scenario.player.replacing(.compound(data))
        let folder = scenario.world.appendingPathComponent("backup")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("level.dat")
        let cases: [[String: NBT]] = [
            [:], ["UUID": .ints([1, 2, 3])], ["UUID": .string("not-a-uuid")],
            ["UUIDMost": .long(0)], ["UUIDLeast": .long(123)],
            ["UUIDMost": .string("0"), "UUIDLeast": .long(123)],
            ["UUID": .ints([0, 0, 0, 123]), "UUIDMost": .long(0), "UUIDLeast": .long(456)],
            ["UUID": .ints([1, 2, 3]), "UUIDMost": .long(0), "UUIDLeast": .long(123)],
        ]
        for identity in cases {
            var player = data
            player["UUID"] = nil
            player["UUIDMost"] = nil
            player["UUIDLeast"] = nil
            player.merge(identity) { _, new in new }
            let root = try NBTPath(components: [.key("Data"), .key("Player")]).replacing(in: scenario.player.root, with: .compound(player))
            try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: file)
            XCTAssertThrowsError(try PlayerBackup.read(file, for: target)) { XCTAssertTrue($0.localizedDescription.contains("UUID")) }
        }
        for identity: [String: NBT] in [["UUID": .ints([0, 0, 0, 123])], ["UUIDMost": .long(0), "UUIDLeast": .long(123)]] {
            var player = data
            player["UUID"] = nil
            player.merge(identity) { _, new in new }
            let root = try NBTPath(components: [.key("Data"), .key("Player")]).replacing(in: scenario.player.root, with: .compound(player))
            try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: file)
            XCTAssertEqual(try PlayerBackup.read(file, for: target), .compound(player))
        }
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testMalformedStandaloneUUIDCannotHideBehindTheExpectedFilename() throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        guard case .compound(var data) = scenario.player.player else { return XCTFail("Player compound") }
        data["UUID"] = .string("not-a-uuid")
        let file = scenario.file.deletingLastPathComponent().appendingPathComponent(scenario.file.lastPathComponent + "_old")
        try Deflater.encode(NBTWriter.encode(.compound(data)), gzip: true).write(to: file)
        XCTAssertThrowsError(try PlayerBackup.read(file, for: scenario.player))
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testProfileLevelWorldFolderAndZipBackupsAreReadWithoutWritingThem() throws {
        for nested in [false, true] {
            let scenario = try PlayerSaveScenario(nested: nested, rich: true)
            defer { scenario.remove() }
            let file = scenario.file.appendingPathExtension("backup")
            let backup = file.deletingLastPathComponent().appendingPathComponent(scenario.file.lastPathComponent + "_old")
            try scenario.original.write(to: backup)
            XCTAssertEqual(try PlayerBackup.read(scenario.file, for: scenario.player), scenario.player.player)
            XCTAssertEqual(try PlayerBackup.read(backup, for: scenario.player), scenario.player.player)
            XCTAssertEqual(try PlayerBackup.read(scenario.world, for: scenario.player), scenario.player.player)
            let relative = nested ? "level.dat" : "playerdata/\(scenario.player.id).dat"
            var files = [("World/" + relative, scenario.original)]
            if !nested { files.append(("World/level.dat", try Data(contentsOf: scenario.world.appendingPathComponent("level.dat")))) }
            let zip = scenario.world.appendingPathComponent("backup.zip")
            let bytes = try TestResources.archive(files).data
            try bytes.write(to: zip)
            XCTAssertEqual(try PlayerBackup.read(zip, for: scenario.player), scenario.player.player)
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
            XCTAssertEqual(try Data(contentsOf: backup), scenario.original)
            XCTAssertEqual(try Data(contentsOf: zip), bytes)
        }
    }

    func testDifferentVersionsIdentitiesAndDamagedBackupsLeaveTheSourceUntouched() throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let backup = scenario.world.appendingPathComponent("playerdata/\(scenario.player.id).dat_old")
        for root in [
            try NBTPath(components: [.key("DataVersion")]).replacing(in: scenario.player.root, with: .int(3837)),
            try SNBT.decode("{DataVersion:3955,UUID:[I;1,2,3,4],Inventory:[]}"),
        ] {
            try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: backup)
            XCTAssertThrowsError(try PlayerBackup.read(backup, for: scenario.player))
        }
        try Data([1, 2, 3]).write(to: backup)
        XCTAssertThrowsError(try PlayerBackup.read(backup, for: scenario.player))
        XCTAssertThrowsError(try PlayerBackup.read(scenario.file, for: scenario.player, check: { throw CancellationError() }))
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }
}
