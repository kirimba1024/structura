import Darwin
import Foundation
import Synchronization
import XCTest

@testable import Jigsaw

final class JigsawConsoleBackpressureTests: XCTestCase {
    func testFullInputPipeStillAllowsTimeoutCancellationAndReaping() throws {
        for cancel in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let program = directory.appendingPathComponent("blocked-console")
            let source = """
                #!/usr/bin/env python3
                import time
                print('Starting minecraft server version 1.21.1', flush=True)
                print('Done (0.0s)!', flush=True)
                while True:
                    time.sleep(0.05)
                """
            try Data(source.utf8).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
            let cancelled = Mutex(false)
            let console = try JigsawConsole(
                java: program, jar: directory.appendingPathComponent("unused.jar"), directory: directory, heap: 256, timeout: 2,
                check: { if cancelled.withLock({ $0 }) { throw CancellationError() } }, progress: { _ in })
            try console.start()
            let pid = console.process.processIdentifier
            if cancel { DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { cancelled.withLock { $0 = true } } }
            let started = ProcessInfo.processInfo.systemUptime
            do {
                for _ in 0..<8192 { try console.send(String(repeating: "x", count: 8192)) }
                XCTFail("The blocked child accepted an unlimited console")
            } catch {
                if cancel { XCTAssertTrue(error is CancellationError) } else { XCTAssertTrue(error.localizedDescription.contains("timed out")) }
            }
            console.stop()
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 5)
            XCTAssertFalse(console.process.isRunning)
            XCTAssertEqual(kill(pid, 0), -1)
            XCTAssertEqual(errno, ESRCH)
        }
    }
}
