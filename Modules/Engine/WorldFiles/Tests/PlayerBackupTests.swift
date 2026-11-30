import Formats
import TestSupport
import WorldModel
import XCTest

@testable import WorldFiles

final class PlayerBackupTests: XCTestCase {
    func testFolderFindsTheVerifiedPlayerAcrossBothStorageLayouts() throws {
        for nested in [false, true] {
            let scenario = try PlayerSaveScenario(nested: nested)
            defer { scenario.remove() }
            guard case .compound(var data) = scenario.player.player else { return XCTFail() }
            data["UUID"] = .ints([0, 0, 0, 123])
            let target = scenario.player.replacing(.compound(data))
            let folder = scenario.world.appendingPathComponent("backup")
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("playerdata"), withIntermediateDirectories: true)
            let input: NBT
            let name: String
            if nested {
                data["DataVersion"] = .int(3955)
                input = .compound(data)
                name = "playerdata/00000000-0000-0000-0000-00000000007b.dat"
                try Deflater.encode(NBTWriter.encode(.compound(["Data": .compound(["DataVersion": .int(3955)])])), gzip: true)
                    .write(to: folder.appendingPathComponent("level.dat"))
            } else {
                input = .compound(["Data": .compound(["DataVersion": .int(3955), "Player": .compound(data)])])
                name = "level.dat"
            }
            try Deflater.encode(NBTWriter.encode(input), gzip: true).write(to: folder.appendingPathComponent(name))
            let restored = try PlayerBackup.read(folder, for: target)
            XCTAssertEqual(restored["Inventory"], target.player["Inventory"])
            XCTAssertEqual(restored["UUID"], target.player["UUID"])
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        }
    }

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
            let relative = nested ? "level.dat" : "playerdata/\(scenario.player.id).dat"
            var files = [("World/" + relative, scenario.original)]
            if !nested { files.append(("World/level.dat", try Data(contentsOf: scenario.world.appendingPathComponent("level.dat")))) }
            let zip = scenario.world.appendingPathComponent("backup.zip")
            let bytes = try TestResources.archive(files).data
            try bytes.write(to: zip)
            for input in [scenario.world, zip] {
                var decodeCount = 0
                let restored = try PlayerBackup.read(
                    input, for: scenario.player,
                    decodeRoot: { bytes in
                        decodeCount += 1
                        return try PlayerBackup.decodeRoot(bytes)
                    })
                XCTAssertEqual(restored, scenario.player.player)
                XCTAssertEqual(decodeCount, files.count, input.lastPathComponent)
            }
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
            XCTAssertEqual(try Data(contentsOf: backup), scenario.original)
            XCTAssertEqual(try Data(contentsOf: zip), bytes)
        }
    }

    func testWorldBackupsRejectMismatchesAndRequireAnExactFileForDifferentMatches() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let target = scenario.player
        let id = try XCTUnwrap(UUID(uuidString: target.id))
        guard case .compound(var local) = scenario.updated else { return XCTFail("Player compound") }
        local["UUID"] = .ints(EntityIdentity(uuid: id).words)
        let folder = scenario.world.appendingPathComponent("backup")
        let playerFolder = folder.appendingPathComponent("players/data")
        try FileManager.default.createDirectory(at: playerFolder, withIntermediateDirectories: true)
        let level = folder.appendingPathComponent("level.dat")
        let zip = scenario.world.appendingPathComponent("backup.zip")

        func levelData(player: NBT, version: Int32) throws -> Data {
            let root = NBT.compound(["Data": .compound(["DataVersion": .int(version), "Player": player])])
            return try Deflater.encode(NBTWriter.encode(root), gzip: true)
        }

        var wrongPlayer = local
        wrongPlayer["UUID"] = .ints([0, 0, 0, 1])
        for (bytes, reason) in [
            (try levelData(player: .compound(local), version: 3837), "same player DataVersion"),
            (try levelData(player: .compound(wrongPlayer), version: 3955), "no verified profile"),
        ] {
            try bytes.write(to: level)
            try TestResources.archive([("World/level.dat", bytes)]).data.write(to: zip)
            for input in [folder, zip] {
                XCTAssertThrowsError(try PlayerBackup.read(input, for: target)) { XCTAssertTrue($0.localizedDescription.contains(reason)) }
            }
        }

        let matchingLevel = try levelData(player: .compound(local), version: 3955)
        try matchingLevel.write(to: level)
        let profile = playerFolder.appendingPathComponent(target.id + ".dat")
        try scenario.original.write(to: profile)
        try TestResources.archive([("World/level.dat", matchingLevel), ("World/players/data/" + profile.lastPathComponent, scenario.original)]).data.write(
            to: zip)
        for input in [folder, zip] {
            XCTAssertThrowsError(try PlayerBackup.read(input, for: target)) {
                XCTAssertTrue($0.localizedDescription.contains("Choose the exact .dat file"))
            }
        }
        XCTAssertEqual(try PlayerBackup.read(level, for: target), .compound(local))
        XCTAssertEqual(try PlayerBackup.read(profile, for: target), target.player)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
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
