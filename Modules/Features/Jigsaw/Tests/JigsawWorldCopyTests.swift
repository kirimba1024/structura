import Darwin
import Formats
import Foundation
import Jigsaw
import WorldModel
import XCTest

final class JigsawWorldCopyTests: XCTestCase {
    func testCopyKeepsTheLockThroughEverySnapshotAndReleasesItOnSuccess() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        let lock = source.appendingPathComponent("session.lock")
        let destination = root.appendingPathComponent("copy")
        try FileManager.default.linkItem(at: source.appendingPathComponent("foreign.dat"), to: source.appendingPathComponent("foreign-alias.dat"))
        let before = try JigsawWorldCopy.inventory(source)
        var checks = 0
        var duringCopy = false
        let manifest = try JigsawWorldCopy.copy(source, to: destination) {
            checks += 1
            if checks > 1 { XCTAssertTrue(try self.lockedByAnotherProcess(lock)) }
            if FileManager.default.fileExists(atPath: destination.path) { duringCopy = true }
        }
        XCTAssertTrue(duringCopy)
        XCTAssertEqual(manifest, before)
        XCTAssertEqual(try JigsawWorldCopy.inventory(source), before)
        XCTAssertEqual(try JigsawWorldCopy.inventory(destination), before.filter { $0.key != "session.lock" })
        XCTAssertFalse(try lockedByAnotherProcess(lock))
    }

    func testCancellationAndReadFailureReleaseTheLockAfterCopyStarts() throws {
        for cancelled in [false, true] {
            let root = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("source")
            let lock = source.appendingPathComponent("session.lock")
            let destination = root.appendingPathComponent("copy")
            let before = try JigsawWorldCopy.inventory(source)
            var interrupted = false
            XCTAssertThrowsError(
                try JigsawWorldCopy.copy(source, to: destination) {
                    if FileManager.default.fileExists(atPath: destination.path) {
                        interrupted = true
                        XCTAssertTrue(try self.lockedByAnotherProcess(lock))
                        if cancelled { throw CancellationError() }
                        throw WorldError.invalid("Fixture read failure")
                    }
                }
            ) { XCTAssertEqual($0 is CancellationError, cancelled) }
            XCTAssertTrue(interrupted)
            XCTAssertFalse(try lockedByAnotherProcess(lock))
            XCTAssertEqual(try JigsawWorldCopy.inventory(source), before)
        }
    }

    func testLockReplacementAndAliasesRefuseBeforeCopying() throws {
        for alias in [false, true] {
            let root = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("source")
            let lock = source.appendingPathComponent("session.lock")
            let destination = root.appendingPathComponent("copy")
            if alias { try FileManager.default.linkItem(at: lock, to: source.appendingPathComponent("lock-alias")) }
            var checks = 0
            XCTAssertThrowsError(
                try JigsawWorldCopy.copy(source, to: destination) {
                    checks += 1
                    if !alias && checks == 2 {
                        try FileManager.default.removeItem(at: lock)
                        try Data([4, 5, 6]).write(to: lock)
                    }
                })
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertFalse(try lockedByAnotherProcess(lock))
        }
    }

    func testInvalidLockTypesRefuseAndPrecancelledCopyDoesNotOpenTheSource() throws {
        for kind in ["directory", "fifo", "link", "broken-link"] {
            let root = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("source")
            let lock = source.appendingPathComponent("session.lock")
            let destination = root.appendingPathComponent("copy")
            try FileManager.default.removeItem(at: lock)
            switch kind {
            case "directory": try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
            case "fifo": XCTAssertEqual(mkfifo(lock.path, 0o600), 0)
            default:
                try FileManager.default.createSymbolicLink(
                    at: lock, withDestinationURL: source.appendingPathComponent(kind == "link" ? "foreign.dat" : "missing"))
            }
            let started = ProcessInfo.processInfo.systemUptime
            XCTAssertThrowsError(try JigsawWorldCopy.copy(source, to: destination))
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try JigsawWorldCopy.copy(missing, to: missing.appendingPathComponent("copy"), check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testWorldHeldByAnotherProcessIsNotCopied() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        let ready = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "python3", "-c",
            "import fcntl, sys, time; f=open(sys.argv[1], 'r+b'); fcntl.lockf(f, fcntl.LOCK_EX | fcntl.LOCK_NB); print('x', flush=True); time.sleep(5)",
            source.appendingPathComponent("session.lock").path,
        ]
        process.standardOutput = ready
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            try? ready.fileHandleForReading.close()
        }
        XCTAssertEqual(try ready.fileHandleForReading.read(upToCount: 1), Data("x".utf8))
        let destination = root.appendingPathComponent("copy")
        XCTAssertThrowsError(try JigsawWorldCopy.copy(source, to: destination)) { XCTAssertTrue($0.localizedDescription.contains("Close this world")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let level = NBT.compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Lock fixture")])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: source.appendingPathComponent("level.dat"))
        try Data([1, 2, 3]).write(to: source.appendingPathComponent("session.lock"))
        try Data([9, 8, 7]).write(to: source.appendingPathComponent("foreign.dat"))
        return root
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
            throw WorldError.invalid("Unable to probe the fixture session lock")
        }
        return process.terminationStatus == 73
    }
}
