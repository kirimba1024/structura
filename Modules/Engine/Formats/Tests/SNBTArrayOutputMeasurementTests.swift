import CryptoKit
import Darwin
import Formats
import Foundation
import WorldModel
import XCTest

final class SNBTArrayOutputMeasurementTests: XCTestCase {
    func testFixedRootByteArrayEncoding() throws {
        guard let variant = ProcessInfo.processInfo.environment["STRUCTURA_SNBT_ARRAY_MEASURE"] else {
            throw XCTSkip("Set STRUCTURA_SNBT_ARRAY_MEASURE for an explicit isolated measurement")
        }
        let count = Int(ProcessInfo.processInfo.environment["STRUCTURA_SNBT_ARRAY_COUNT"] ?? "262144") ?? -1
        guard ["legacy", "chunked"].contains(variant), [0, 262_144].contains(count) else { return XCTFail("Invalid measurement input") }
        let bytes = Data(repeating: 1, count: count)
        let root = NBT.compound(["Bytes": .bytes(bytes)])
        var before = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
        let start = DispatchTime.now().uptimeNanoseconds
        let text: String
        if variant == "legacy" {
            _ = try NBTWriter.encode(root)
            text = "{\n  \"Bytes\": [B;" + bytes.map { "\(Int8(bitPattern: $0))b" }.joined(separator: ",") + "]\n}"
        } else {
            text = try SNBT.encode(root)
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        var after = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
        let cpu =
            Double(after.ru_utime.tv_sec - before.ru_utime.tv_sec + after.ru_stime.tv_sec - before.ru_stime.tv_sec)
            + Double(after.ru_utime.tv_usec - before.ru_utime.tv_usec + after.ru_stime.tv_usec - before.ru_stime.tv_usec) / 1e6
        XCTAssertEqual(text.utf8.count, count == 0 ? 19 : 786_450)
        let result: [String: Any] = [
            "variant": variant, "input_bytes": count, "output_utf8_bytes": text.utf8.count, "encode_ms": seconds * 1000,
            "cpu_ms": cpu * 1000, "peak_rss_bytes": after.ru_maxrss, "pid": ProcessInfo.processInfo.processIdentifier,
            "output_sha256": SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined(),
        ]
        print("SNBT_ARRAY_MEASUREMENT " + String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
    }
}
