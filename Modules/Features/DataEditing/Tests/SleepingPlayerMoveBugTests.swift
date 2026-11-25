import DataEditing
import Document
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class SleepingPlayerMoveBugTests: XCTestCase {
    func testAwakePlayerMoveSavesRequestedPosition() async throws {
        try await scenario(sleeping: false, vehicle: false)
    }

    func testSleepingPlayerMoveDoesNotSaveTheOldBedAsAnActiveAttachment() async throws {
        for nested in [false, true] {
            for dimension in ["minecraft:overworld", "minecraft:the_nether"] {
                try await scenario(sleeping: true, vehicle: false, nested: nested, dimension: dimension)
            }
        }
    }

    func testVehicleMoveRefusalKeepsTheOriginalDraftAndFile() async throws {
        for nested in [false, true] {
            for legacy in [false, true] { try await scenario(sleeping: false, vehicle: true, nested: nested, legacyVehicle: legacy) }
        }
    }

    func testUnknownSleepFieldsRefuseWithoutChangingTheDraftHistoryOrFile() async throws {
        for nested in [false, true] {
            for extra in [
                NBTCompound(["SleepingX": .int(8)]), NBTCompound(["SleepingX": .int(8), "SleepingY": .string("unknown"), "SleepingZ": .int(-10)]),
                NBTCompound(["SleepTimer": .string("unknown")]),
            ] {
                let fixture = try PlayerSaveScenario(nested: nested, rich: true)
                defer { fixture.remove() }
                guard case .compound(var fields) = fixture.player.player else { return XCTFail("Missing profile") }
                fields.merge(extra) { _, new in new }
                let profile = try PlayerStorage.save(fixture.player, .compound(fields))
                let original = try Data(contentsOf: fixture.file)
                let players = PlayerSession()
                players.world = profile.world
                await players.loadIfNeeded()
                let chosen = await players.choose(profile.id)
                XCTAssertTrue(chosen)
                let text = players.text
                let history = players.historyState
                do {
                    _ = try await players.applySupport(.move(.init(position: SIMD3(24.25, 80.5, 15.75), dimension: "minecraft:overworld")), for: profile.id)
                    XCTFail("Accepted unfamiliar sleep fields")
                } catch { XCTAssertTrue(error.localizedDescription.contains("unfamiliar")) }
                XCTAssertEqual(players.text, text)
                XCTAssertEqual(players.historyState, history)
                XCTAssertFalse(players.hasUnsavedChanges)
                XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            }
        }
    }

    private func scenario(
        sleeping: Bool, vehicle: Bool, nested: Bool = false, dimension: String = "minecraft:overworld", legacyVehicle: Bool = false
    ) async throws {
        let fixture = try PlayerSaveScenario(nested: nested, rich: true)
        defer { fixture.remove() }
        guard case .compound(var fields) = fixture.player.player else { return XCTFail("Player fixture must be a compound") }
        fields["Pos"] = .list(type: 6, [.double(8.5), .double(70.6875), .double(-9.5)])
        fields["Motion"] = .list(type: 6, [.double(0), .double(-1), .double(0)])
        fields["FallDistance"] = .float(5)
        if sleeping {
            fields["SleepingX"] = .int(8)
            fields["SleepingY"] = .int(70)
            fields["SleepingZ"] = .int(-10)
            fields["SleepTimer"] = .short(100)
        }
        if vehicle { fields[legacyVehicle ? "Riding" : "RootVehicle"] = .compound([:]) }
        let player = try PlayerStorage.save(fixture.player, .compound(fields))
        let initialBytes = try Data(contentsOf: fixture.file)
        let players = PlayerSession()
        players.world = player.world
        await players.loadIfNeeded()
        let chosen = await players.choose(player.id)
        XCTAssertTrue(chosen, players.status)
        let initialText = players.text
        let initialHistory = players.historyState
        let label =
            (sleeping ? "sleeping" : "awake") + (nested ? "-embedded" : "-standalone") + (dimension == "minecraft:the_nether" ? "-nether" : "-overworld")
        if sleeping { try emit(fixture.file, name: label + "-baseline") }
        let destination = PlayerDestination(position: SIMD3(24.25, 80.5, 15.75), dimension: dimension)
        do {
            _ = try await players.applySupport(.move(destination), for: player.id)
        } catch {
            guard vehicle else { throw error }
            XCTAssertEqual(players.text, initialText)
            XCTAssertEqual(try Data(contentsOf: fixture.file), initialBytes)
            return
        }
        XCTAssertFalse(vehicle, "Move must not accept an attached vehicle")
        XCTAssertEqual(try Data(contentsOf: fixture.file), initialBytes)
        XCTAssertTrue(players.hasUnsavedChanges)
        let movedHistory = players.historyState
        let saved = await players.save()
        XCTAssertTrue(saved, players.status)
        XCTAssertFalse(players.hasUnsavedChanges)
        let reopened = try XCTUnwrap(PlayerStorage.list(player.world).first { $0.id == player.id })
        XCTAssertEqual(reopened.position, destination.position)
        XCTAssertEqual(reopened.dimension, destination.dimension)
        for key in ["Inventory", "EnderItems", "Health", "Foreign", "Rotation", "SpawnX", "SpawnY", "SpawnZ", "SpawnDimension", "LastDeathLocation"] {
            XCTAssertEqual(reopened.player[key], player.player[key])
        }
        let retainedBed = ["SleepingX", "SleepingY", "SleepingZ"].allSatisfy { reopened.player[$0] != nil }
        XCTAssertFalse(retainedBed, "Successful Move saved the old active sleeping attachment; native login wakes the player at that bed")
        for key in ["SleepingX", "SleepingY", "SleepingZ"] { XCTAssertNil(reopened.player[key]) }
        if sleeping { XCTAssertEqual(reopened.player["SleepTimer"], .short(0)) }
        try emit(fixture.file, name: label + "-moved")
        if sleeping {
            players.restoreHistory(initialHistory)
            XCTAssertTrue(players.hasUnsavedChanges)
            let undone = await players.save()
            XCTAssertTrue(undone, players.status)
            let restored = try XCTUnwrap(PlayerStorage.list(player.world).first { $0.id == player.id })
            XCTAssertEqual(restored.player, player.player)
            try emit(fixture.file, name: label + "-undo")
            players.restoreHistory(movedHistory)
            XCTAssertTrue(players.hasUnsavedChanges)
            let redone = await players.save()
            XCTAssertTrue(redone, players.status)
            let repeated = try XCTUnwrap(PlayerStorage.list(player.world).first { $0.id == player.id })
            XCTAssertEqual(repeated.player, reopened.player)
            try emit(fixture.file, name: label + "-redo")
        }
    }

    private func emit(_ file: URL, name: String) throws {
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_SLEEP_PROBE"] {
            try Inflater.decode(Data(contentsOf: file)).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".nbt"))
        }
    }
}
