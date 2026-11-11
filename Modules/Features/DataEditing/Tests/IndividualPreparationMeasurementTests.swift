import Concurrency
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Synchronization
import WorldModel
import XCTest

@MainActor final class IndividualPreparationMeasurementTests: XCTestCase {
    func testMeasureIndividualPreparation() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["STRUCTURA_INDIVIDUAL_PREPARATION"] == "1", "Explicit individual preparation measurement")
        if let file = environment["STRUCTURA_INDIVIDUAL_INPUT"] {
            try await measure(
                URL(fileURLWithPath: file), warm: environment["STRUCTURA_INDIVIDUAL_WARM"] == "1", changed: environment["STRUCTURA_INDIVIDUAL_CHANGED"] == "1")
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-Individual-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for size in [0, 64 << 10, 1 << 20] {
            let template = try IndividualTemplate.create(kind: .item, identifier: "minecraft:diamond", dataVersion: 3955)
            guard case .compound(var fields) = try SNBT.decode(template.text) else { return XCTFail("Item root") }
            var foreign = NBTCompound()
            for index in 0..<(size / 1024) { foreign["value-\(index)"] = .string(String(repeating: "x", count: 1024)) }
            fields["Foreign"] = .compound(foreign)
            fields["ForeignEmpty"] = .list(type: 12, [])
            fields["ForeignLong"] = .long(9_007_199_254_740_993)
            let root = NBT.compound(fields)
            let file = folder.appendingPathComponent("\(size).nbt")
            try NBTWriter.encode(root).write(to: file)
            try SNBT.encode(root).write(to: file.appendingPathExtension("snbt"), atomically: true, encoding: .utf8)
            for warm in [false, true] {
                for changed in [false, true] {
                    let process = Process()
                    let output = Pipe()
                    process.executableURL = URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xctest")
                    process.arguments = [
                        "-XCTest", "DataEditingTests.IndividualPreparationMeasurementTests/testMeasureIndividualPreparation",
                        Bundle(for: Self.self).bundleURL.path,
                    ]
                    process.environment = Dictionary(
                        uniqueKeysWithValues: [
                            "HOME", "PATH", "TMPDIR", "USER", "LOGNAME", "LANG", "DEVELOPER_DIR", "SDKROOT", "DYLD_FRAMEWORK_PATH", "DYLD_LIBRARY_PATH",
                        ].compactMap { key in environment[key].map { (key, $0) } })
                    process.environment?["STRUCTURA_INDIVIDUAL_PREPARATION"] = "1"
                    process.environment?["STRUCTURA_INDIVIDUAL_INPUT"] = file.path
                    process.environment?["STRUCTURA_INDIVIDUAL_WARM"] = warm ? "1" : "0"
                    process.environment?["STRUCTURA_INDIVIDUAL_CHANGED"] = changed ? "1" : "0"
                    process.standardOutput = output
                    process.standardError = output
                    try process.run()
                    let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    process.waitUntilExit()
                    XCTAssertEqual(process.terminationStatus, 0, log)
                    let prefix = "STRUCTURA_INDIVIDUAL_RESULT "
                    let line = try XCTUnwrap(log.split(separator: "\n").first { $0.hasPrefix(prefix) }, log)
                    var result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.dropFirst(prefix.count).utf8)) as? [String: Any])
                    result["pid"] = process.processIdentifier
                    result["payload_bytes"] = size
                    try write(result, prefix: "STRUCTURA_INDIVIDUAL_SAMPLE ")
                }
            }
        }
    }

    private func measure(_ file: URL, warm: Bool, changed: Bool) async throws {
        var reader = NBTReader(try Data(contentsOf: file))
        let baseline = try reader.read()
        let text = try String(contentsOf: file.appendingPathExtension("snbt"), encoding: .utf8)
        var template = IndividualTemplate(kind: .item, state: .air, text: text, dataVersion: 3955, baseline: baseline)
        let decodes = Mutex(0)
        let roots = NBTRootSession { text, check in
            decodes.withLock { $0 += 1 }
            return try SNBT.decode(text, check: check)
        }
        if warm { _ = try await roots.read(text, worker: .inventory) }
        let loadedDecodes = decodes.withLock { $0 }
        var input = IndividualCountInput(1)
        if changed { input.edit(64) }
        let before = try XCTUnwrap(ProcessMemory.read()).fields
        let started = ContinuousClock.now
        var clips = 0
        var encodes = 0
        for _ in 0..<2 {
            let root = try await roots.read(template.text, worker: .inventory)
            let updated = try input.preparing(template, root: root) {
                encodes += 1
                return try SNBT.encode($0)
            }
            input.accept(try XCTUnwrap(IndividualCountInput.amount(in: updated.root)))
            let clipboard = try updated.value.clipboard(root: updated.root)
            XCTAssertEqual(ItemStackSchema.countTag(in: clipboard.entities?.first?["Item"])?.integer, changed ? 64 : 1)
            if !updated.value.text.utf8.elementsEqual(template.text.utf8) {
                roots.remember(try XCTUnwrap(updated.root), text: updated.value.text, replacing: template.text)
            }
            template = updated.value
            clips += 1
        }
        let elapsed = started.duration(to: .now)
        let after = try XCTUnwrap(ProcessMemory.read()).fields
        let decoded = decodes.withLock { $0 } - loadedDecodes
        XCTAssertEqual(decoded, warm ? 0 : 1)
        XCTAssertEqual(encodes, changed ? 1 : 0)
        withExtendedLifetime((template, roots, baseline)) {}
        try write(
            [
                "warm_root": warm, "quantity_changed": changed, "text_utf8_bytes": text.utf8.count,
                "milliseconds": Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15,
                "memory_before": before, "memory_after": after, "clipboard_calls": clips,
                "decode_calls": decoded, "encode_calls": encodes,
            ], prefix: "STRUCTURA_INDIVIDUAL_RESULT ")
    }

    private func write(_ result: [String: Any], prefix: String) throws {
        var line = Data(("\n" + prefix).utf8)
        line.append(try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]))
        line.append(10)
        try FileHandle.standardOutput.write(contentsOf: line)
    }
}
