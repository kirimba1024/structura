import CryptoKit
import Darwin
import Formats
import Foundation
import WorldModel
import XCTest

final class NBTValidationMeasurementTests: XCTestCase {
    func testValidationWithoutOutput() throws {
        guard let mode = ProcessInfo.processInfo.environment["STRUCTURA_NBT_VALIDATE_MEASURE"],
            let fixture = ProcessInfo.processInfo.environment["STRUCTURA_NBT_VALIDATE_FIXTURE"]
        else { throw XCTSkip("Set STRUCTURA_NBT_VALIDATE_MEASURE and STRUCTURA_NBT_VALIDATE_FIXTURE for explicit measurements") }
        guard ["binary", "validate"].contains(mode), ["bytes", "scalars"].contains(fixture) else { return XCTFail("Invalid measurement input") }
        let root: NBT
        let expected: Int
        if fixture == "bytes" {
            root = .compound(["Payload": .bytes(Data(repeating: 1, count: 8 << 20))])
            expected = (8 << 20) + 18
        } else {
            root = .compound(["Payload": .list(type: 3, [NBT](repeating: .int(-1), count: 262_144))])
            expected = 262_144 * 4 + 19
        }
        var before = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
        let start = DispatchTime.now().uptimeNanoseconds
        let output: Data
        if mode == "binary" {
            output = try NBTWriter.encode(root)
        } else {
            try NBTWriter.validate(root)
            output = Data()
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        var after = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
        if mode == "binary" { XCTAssertEqual(output.count, expected) }
        let cpu =
            Double(after.ru_utime.tv_sec - before.ru_utime.tv_sec + after.ru_stime.tv_sec - before.ru_stime.tv_sec)
            + Double(after.ru_utime.tv_usec - before.ru_utime.tv_usec + after.ru_stime.tv_usec - before.ru_stime.tv_usec) / 1e6
        let result: [String: Any] = [
            "mode": mode, "fixture": fixture, "wall_ms": elapsed, "cpu_ms": cpu * 1000,
            "peak_rss_bytes": after.ru_maxrss, "materialized_bytes": output.count, "expected_binary_bytes": expected,
            "output_sha256": SHA256.hash(data: output).map { String(format: "%02x", $0) }.joined(), "pid": ProcessInfo.processInfo.processIdentifier,
        ]
        print("NBT_VALIDATE_MEASUREMENT " + String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
    }
}
