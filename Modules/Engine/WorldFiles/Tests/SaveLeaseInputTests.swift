import Darwin
import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class SaveLeaseInputTests: XCTestCase {
    func testBrokenSessionLinkRefusesLeaseAndAvailabilityProbeUntilRepaired() throws {
        let world = try world()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = world.appendingPathComponent("session.lock")
        let target = world.appendingPathComponent("game-lock")
        try FileManager.default.createSymbolicLink(at: session, withDestinationURL: target)
        for _ in 0..<2 {
            XCTAssertThrowsError(try SaveLease(document: world, isWorld: true)) { XCTAssertTrue($0.localizedDescription.contains("session.lock")) }
            let notice = WorldWriteNotice.read(try WorldDirectory(world), position: .zero)
            XCTAssertTrue(try XCTUnwrap(notice.saveNotice).contains("session.lock"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: session.path), target.path)
        let bytes = Data([1, 2, 3])
        try bytes.write(to: target)
        let lease = try SaveLease(document: world, isWorld: true)
        defer { lease.release() }
        XCTAssertTrue(try lockedByAnotherProcess(target))
        lease.release()
        XCTAssertNil(WorldWriteNotice.read(try WorldDirectory(world), position: .zero).saveNotice)
        XCTAssertEqual(try Data(contentsOf: target), bytes)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: session.path), target.path)
    }

    func testNonregularSessionPathsRefuseWithoutHoldingTheDocumentLease() throws {
        for directory in [true, false] {
            let world = try world()
            defer { try? FileManager.default.removeItem(at: world) }
            let session = world.appendingPathComponent("session.lock")
            if directory {
                try FileManager.default.createDirectory(at: session, withIntermediateDirectories: false)
            } else {
                XCTAssertEqual(mkfifo(session.path, 0o600), 0)
            }
            XCTAssertThrowsError(try SaveLease(document: world, isWorld: true)) { XCTAssertTrue($0.localizedDescription.contains("session.lock")) }
            try FileManager.default.removeItem(at: session)
            try Data().write(to: session)
            let lease = try SaveLease(document: world, isWorld: true)
            lease.release()
            XCTAssertEqual(try Data(contentsOf: session), Data())
        }
    }

    func testReadOnlySessionRefusesLeaseUntilWriteAccessReturns() throws {
        if geteuid() == 0 { throw XCTSkip("Root bypasses the fixture's file permissions") }
        let world = try world()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = world.appendingPathComponent("session.lock")
        let bytes = Data([4, 5, 6])
        try bytes.write(to: session)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: session.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: session.path) }
        XCTAssertThrowsError(try SaveLease(document: world, isWorld: true)) { XCTAssertTrue($0.localizedDescription.contains("session.lock")) }
        XCTAssertEqual(try Data(contentsOf: session), bytes)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: session.path)
        let lease = try SaveLease(document: world, isWorld: true)
        lease.release()
        XCTAssertEqual(try Data(contentsOf: session), bytes)
    }

    func testProbesAliasesAndRepeatedReleaseCannotUnlockTheCurrentWriter() throws {
        let world = try world()
        let alias = world.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: alias)
            try? FileManager.default.removeItem(at: world)
        }
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: world)
        let session = world.appendingPathComponent("session.lock")
        let bytes = Data([7, 8, 9])
        try bytes.write(to: session)
        let first = try SaveLease(document: world, isWorld: true)
        defer { first.release() }
        XCTAssertThrowsError(try SaveLease(document: alias, isWorld: true))
        XCTAssertNotNil(WorldWriteNotice.read(try WorldDirectory(world), position: .zero).saveNotice)
        XCTAssertTrue(try lockedByAnotherProcess(session))
        first.release()
        let second = try SaveLease(document: alias, isWorld: true)
        defer { second.release() }
        first.release()
        XCTAssertTrue(try lockedByAnotherProcess(session))
        second.release()
        XCTAssertFalse(try lockedByAnotherProcess(session))
        var last: SaveLease? = try SaveLease(document: world, isWorld: true)
        weak let retained = last
        XCTAssertTrue(try lockedByAnotherProcess(session))
        last = nil
        XCTAssertNil(retained)
        XCTAssertFalse(try lockedByAnotherProcess(session))
        XCTAssertEqual(try Data(contentsOf: session), bytes)
    }

    func testBrokenSessionKeepsDirtyEditsAndWorldBytesUntilSaveCanBeRetried() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let paths = ["region/r.0.0.mca", "region/r.1.0.mca", "entities/r.0.0.mca", "poi/r.0.0.mca"]
        let before = try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }
        let document = fixture.document()
        _ = try await document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        let session = fixture.world.appendingPathComponent("session.lock")
        let missing = fixture.world.appendingPathComponent("missing")
        try FileManager.default.createSymbolicLink(at: session, withDestinationURL: missing)
        do {
            _ = try await document.save()
            XCTFail("A broken session lock allowed a world save")
        } catch { XCTAssertTrue(error.localizedDescription.contains("session.lock")) }
        let failed = await document.status()
        XCTAssertTrue(failed.isDirty)
        XCTAssertTrue(failed.canUndo)
        for (path, bytes) in zip(paths, before) { XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent(path)), bytes) }
        XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: session.path), missing.path)
        try FileManager.default.removeItem(at: session)
        let lockBytes = Data([1, 2, 3])
        try lockBytes.write(to: session)
        _ = try await document.save()
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        XCTAssertTrue(saved.canUndo)
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent(paths[1])), before[1])
        XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
        XCTAssertEqual(try Data(contentsOf: session), lockBytes)
        XCTAssertFalse(try lockedByAnotherProcess(session))
    }

    func testOpenDimensionSaveKeepsItsRootSessionLockWhenLevelDatIsMissing() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try fixture.prepareForOpening()
        let manager = FileManager.default
        let dimension = fixture.world.appendingPathComponent("DIM-1", isDirectory: true)
        try manager.createDirectory(at: dimension, withIntermediateDirectories: false)
        for name in ["region", "entities", "poi"] {
            try manager.moveItem(at: fixture.world.appendingPathComponent(name), to: dimension.appendingPathComponent(name))
        }
        let opened = try DocumentOpening(dimension, region: nil, paletteIndex: 0)
        XCTAssertEqual(opened.dimensionID, "minecraft:the_nether")
        let backing = opened.persistence
        let document = WorldDocument(world: opened.world, persistence: backing) { try backing.source($0) }
        let point = SaveWorldFixture.point
        _ = try await document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())

        let region = dimension.appendingPathComponent("region/r.0.0.mca")
        let before = try Data(contentsOf: region)
        let lock = fixture.world.appendingPathComponent("session.lock")
        let missing = fixture.world.appendingPathComponent("missing-game-lock")
        try manager.createSymbolicLink(at: lock, withDestinationURL: missing)
        let level = fixture.world.appendingPathComponent("level.dat")
        try manager.moveItem(at: level, to: fixture.world.appendingPathComponent("temporary-level.dat"))
        XCTAssertThrowsError(try WorldDirectory(opened.world))
        do {
            _ = try await document.save()
            XCTFail("Save bypassed the root session.lock of the opened dimension")
        } catch { XCTAssertTrue(error.localizedDescription.contains("session.lock"), error.localizedDescription) }
        let pending = await document.status()
        XCTAssertTrue(pending.isDirty)
        XCTAssertTrue(pending.canUndo)
        XCTAssertEqual(try Data(contentsOf: region), before)
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: lock.path), missing.path)

        try manager.removeItem(at: lock)
        let lockBytes = Data([1, 2, 3])
        try lockBytes.write(to: lock)
        _ = try await document.save()
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        XCTAssertTrue(saved.canUndo)
        let reopened = try AnvilReader(world: dimension).read(SaveWorldFixture.first)
        XCTAssertEqual(reopened?.sections[0]?.state(point.x, point.y, point.z), SaveWorldFixture.glass)
        XCTAssertEqual(try Data(contentsOf: lock), lockBytes)
        XCTAssertFalse(manager.fileExists(atPath: dimension.appendingPathComponent("session.lock").path))
    }

    private func world() throws -> URL {
        let world = try makeTestWorld()
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        return world
    }

    private func lockedByAnotherProcess(_ file: URL) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "python3", "-c",
            """
            import errno, fcntl, sys
            with open(sys.argv[1], 'r+b') as file:
                try:
                    fcntl.lockf(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except OSError as error:
                    if error.errno not in (errno.EACCES, errno.EAGAIN):
                        raise
                    sys.exit(73)
            """, file.path,
        ]
        try process.run()
        process.waitUntilExit()
        guard process.terminationReason == .exit, [0, 73].contains(process.terminationStatus) else {
            throw WorldError.invalid("Unable to probe the fixture's session lock")
        }
        return process.terminationStatus == 73
    }
}
