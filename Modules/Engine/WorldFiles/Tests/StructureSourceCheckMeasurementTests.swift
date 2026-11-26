import CryptoKit
import Darwin
import Document
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureSourceCheckMeasurementTests: XCTestCase {
    func testMeasureStoredSourceCheckAgainstFullReload() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STRUCTURA_SOURCE_CHECK_MEASURE"] == "1", "Explicit source-check measurement")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("source.nbt")
        let palette: [BlockState] = [.air, .init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:glass", properties: [:])]
        let indices: [UInt32] = (0..<32_768).map { index in UInt32((index / 17 + index % 7) % 3) }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3<Int>(repeating: 32), palette: palette, indices: indices, objects: [])
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let address = try XCTUnwrap(source.columns.keys.sorted().first)
        let expected = [address: try XCTUnwrap(backing.source(address)).digest]
        func reference() throws {
            let fresh = DocumentPersistence.structure(try source.reloaded())
            guard try fresh.source(address)?.digest == expected[address] else { throw WorldError.invalid("Source check differs") }
        }
        func measure(_ operation: () throws -> Void) throws -> [Double] {
            let start = ContinuousClock.now
            let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            try operation()
            let elapsed = start.duration(to: .now).components
            return [Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15, Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu) / 1e6]
        }
        try reference()
        try backing.checkSources(expected)
        var samples: [[String: Any]] = []
        for round in 0..<8 {
            var old: [Double] = []
            var new: [Double] = []
            if round.isMultiple(of: 2) {
                old = try measure(reference)
                new = try measure { try backing.checkSources(expected) }
            } else {
                new = try measure { try backing.checkSources(expected) }
                old = try measure(reference)
            }
            samples.append(["round": round, "reload_ms": old[0], "current_ms": new[0], "reload_cpu_ms": old[1], "current_cpu_ms": new[1]])
        }
        let bytes = try Data(contentsOf: file)
        let result: [String: Any] = [
            "configuration": "Debug", "size": "32x32x32", "columns": source.columns.count, "checked_columns": 1,
            "file_bytes": bytes.count, "fixture_sha256": SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "samples": samples,
        ]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        print("STRUCTURA_SOURCE_CHECK_MEASURE " + String(decoding: data, as: UTF8.self))
    }
}
