import WorldFiles
import WorldModel
import XCTest

final class WorldWriteNoticeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testAvailabilityProbeDoesNotReleaseAnExistingWriterOrCreateASessionFile() throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = world.appendingPathComponent("session.lock")
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.path))
        let lease = try SaveLease(document: world, isWorld: true)
        defer { lease.release() }
        let notice = WorldWriteNotice.read(try WorldDirectory(world), position: .zero, now: now)
        XCTAssertEqual(notice.saveNotice, "Another window is saving this document")
        XCTAssertThrowsError(try SaveLease(document: world, isWorld: true))
        lease.release()
        XCTAssertNil(WorldWriteNotice.read(try WorldDirectory(world), position: .zero, now: now).saveNotice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.path))
    }

    func testOldFilesAndAbsentOptionalRegionsDoNotInventAnActiveServer() throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let level = world.appendingPathComponent("level.dat")
        try date(level, now.addingTimeInterval(-WorldWriteNotice.interval - 1))
        let notice = WorldWriteNotice.read(try WorldDirectory(world), position: SIMD3(8, 80, 8), now: now)
        XCTAssertTrue(notice.files.isEmpty)
        XCTAssertTrue(notice.issues.isEmpty, notice.issues.map(\.description).joined(separator: "\n"))
        XCTAssertNil(notice.message)
        XCTAssertEqual(try Data(contentsOf: level), Data([1, 2, 3]))
    }

    func testRecentAndFutureTimestampsInformWithoutBlockingSaveAtTheFiveMinuteBoundary() throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let level = world.appendingPathComponent("level.dat")
        for offset in [-WorldWriteNotice.interval, 0, 3600] {
            try date(level, now.addingTimeInterval(offset))
            let notice = WorldWriteNotice.read(try WorldDirectory(world), position: SIMD3(8, 80, 8), now: now)
            XCTAssertEqual(notice.files, [level])
            XCTAssertTrue(notice.issues.isEmpty)
            XCTAssertNil(notice.saveNotice)
            let message = try XCTUnwrap(notice.message)
            XCTAssertTrue(message.contains("If this copy is open"))
            XCTAssertTrue(message.contains("before saving"))
            XCTAssertFalse(message.contains(level.path))
        }
    }

    func testNearbyTerrainEntitiesAndPOIAreCheckedWithoutScanningDistantRegions() throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        try date(world.appendingPathComponent("level.dat"), now.addingTimeInterval(-3600))
        var expected: Set<URL> = []
        for folder in ["region", "entities", "poi"] {
            for name in ["r.-2.0.mca", "r.-1.0.mca", "r.0.0.mca", "r.1.0.mca", "r.50.50.mca"] {
                let file = world.appendingPathComponent(folder + "/" + name)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([4, 5, 6]).write(to: file)
                try date(file, now)
                if ["r.-2.0.mca", "r.-1.0.mca", "r.0.0.mca"].contains(name) { expected.insert(file) }
            }
        }
        let notice = WorldWriteNotice.read(try WorldDirectory(world), position: SIMD3(-1, 80, 8), now: now)
        XCTAssertEqual(Set(notice.files), expected)
        XCTAssertTrue(notice.issues.isEmpty)
        XCTAssertEqual(notice.files, notice.files.sorted { $0.path < $1.path })
        for file in expected { XCTAssertEqual(try Data(contentsOf: file), Data([4, 5, 6])) }
    }

    func testSplitDimensionChecksItsOwnMetadataAndTheSharedOverworldMetadata() throws {
        let container = try fixture()
        defer { try? FileManager.default.removeItem(at: container) }
        let base = container.appendingPathComponent("Realm")
        let nether = container.appendingPathComponent("Realm_nether")
        for (root, folder) in [(base, "region"), (nether, "DIM-1/region")] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
            let file = root.appendingPathComponent("level.dat")
            try Data([7]).write(to: file)
            try date(file, now)
        }
        let notice = WorldWriteNotice.read(try WorldDirectory(nether), position: SIMD3(0, 80, 0), now: now)
        XCTAssertEqual(Set(notice.files), [base.appendingPathComponent("level.dat"), nether.appendingPathComponent("level.dat")])
        XCTAssertTrue(notice.issues.isEmpty)
    }

    private func fixture() throws -> URL {
        let world = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("structura-write-notice-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: world.appendingPathComponent("region"), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: world.appendingPathComponent("level.dat"))
        return world
    }

    private func date(_ file: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }
}
