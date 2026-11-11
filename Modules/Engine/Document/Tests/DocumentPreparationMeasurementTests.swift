import Darwin
import Formats
import Foundation
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Document

final class DocumentPreparationMeasurementTests: XCTestCase {
    func testMeasureHistoryAndEntityPreparation() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["STRUCTURA_DOCUMENT_PREPARATION"] == "1", "Explicit bounded document measurement")
        if let scenario = environment["STRUCTURA_DOCUMENT_SCENARIO"] {
            let legacy = environment["STRUCTURA_DOCUMENT_LEGACY"] == "1"
            let result: [String: Any]
            if scenario == "history" {
                result = try await history(legacy: legacy)
            } else {
                result = try await entities(legacy: legacy)
            }
            try write(result, prefix: "STRUCTURA_DOCUMENT_RESULT ")
            return
        }
        for scenario in ["history", "entities"] {
            for legacy in [true, false] {
                let process = Process()
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xctest")
                process.arguments = [
                    "-XCTest", "DocumentTests.DocumentPreparationMeasurementTests/testMeasureHistoryAndEntityPreparation",
                    Bundle(for: Self.self).bundleURL.path,
                ]
                process.environment = Dictionary(
                    uniqueKeysWithValues: [
                        "HOME", "PATH", "TMPDIR", "USER", "LOGNAME", "LANG", "DEVELOPER_DIR", "SDKROOT", "DYLD_FRAMEWORK_PATH", "DYLD_LIBRARY_PATH",
                    ].compactMap { key in environment[key].map { (key, $0) } })
                process.environment?["STRUCTURA_DOCUMENT_PREPARATION"] = "1"
                process.environment?["STRUCTURA_DOCUMENT_SCENARIO"] = scenario
                process.environment?["STRUCTURA_DOCUMENT_LEGACY"] = legacy ? "1" : "0"
                process.standardOutput = output
                process.standardError = output
                try process.run()
                let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0, log)
                let prefix = "STRUCTURA_DOCUMENT_RESULT "
                let line = try XCTUnwrap(log.split(separator: "\n").first { $0.hasPrefix(prefix) }, log)
                var result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.dropFirst(prefix.count).utf8)) as? [String: Any])
                result["scenario"] = scenario
                result["legacy_reference"] = legacy
                result["pid"] = process.processIdentifier
                try write(result, prefix: "STRUCTURA_DOCUMENT_SAMPLE ")
            }
        }
    }

    private func history(legacy: Bool) async throws -> [String: Any] {
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/history-measurement")) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let before = try memory()
        var geometryChecks = 0
        var presentationMilliseconds = 0.0
        var lastMilliseconds = 0.0
        var last = DocumentHistory()
        let started = ContinuousClock.now
        for index in 0..<1000 {
            let point = BlockPosition(x: index & 15, y: index >> 8, z: index >> 4 & 15)
            _ = try await document.fill(BlockSelection(point, point), with: stone, id: UUID())
            let time = ContinuousClock.now
            if legacy {
                let commands = await document.archive.commands
                let entries = commands.enumerated().map { offset, command in
                    let blocks =
                        command.entities == nil && !command.pages.isEmpty
                        && command.pages.allSatisfy { change in
                            if let prior = change.before {
                                guard change.after.page != prior.page else { return false }
                                geometryChecks += 1
                                return change.after.page.differences(from: prior.page) != nil
                            }
                            return change.after.changedCells != nil
                        }
                    return HistoryEntry(
                        index: offset + 1, label: command.label, changedBlocks: command.changedBlocks, commandID: command.identifier, countsBlocks: blocks)
                }
                last = DocumentHistory(entries: entries, cursor: commands.count, savedCursor: 0)
            } else {
                last = await document.presentation().history
            }
            lastMilliseconds = milliseconds(time)
            presentationMilliseconds += lastMilliseconds
            XCTAssertEqual(last.entries.count, index + 1)
            XCTAssertTrue(last.entries.last?.countsBlocks == true)
        }
        let editAndPresentationMilliseconds = milliseconds(started)
        let after = try memory()
        let accepted = await document.history()
        XCTAssertEqual(last.entries, accepted.entries)
        _ = try await document.undo(id: UUID())
        let undone = await document.history()
        XCTAssertEqual(undone.cursor, 999)
        _ = try await document.redo(id: UUID())
        let redone = await document.history()
        XCTAssertEqual(redone.entries, accepted.entries)
        let revision = await document.revision
        _ = try await document.clearHistory(revision: revision, id: UUID())
        let cleared = await document.history()
        XCTAssertTrue(cleared.entries.isEmpty)
        withExtendedLifetime(last) {}
        return [
            "edits": 1000, "presentation_total_ms": presentationMilliseconds, "last_presentation_ms": lastMilliseconds,
            "edits_and_presentation_ms": editAndPresentationMilliseconds, "reference_geometry_checks": geometryChecks,
            "reference_cell_comparisons": geometryChecks * 4096, "entries": accepted.entries.count,
            "memory_before": before, "memory_after": after,
        ]
    }

    private func entities(legacy: Bool) async throws -> [String: Any] {
        let indices = [UInt16](repeating: 0, count: 4096)
        let sections = Dictionary(uniqueKeysWithValues: (0..<16).map { ($0, SectionPage(y: $0, palette: [.air], indices: indices)) })
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in 0..<8 {
            for x in 0..<8 {
                let address = ColumnAddress(x: x, z: z)
                let root: NBT = .compound([
                    "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, Int32(z * 8 + x + 1)]),
                    "Pos": .list(type: 6, [.double(Double(x * 16) + 0.5), .double(1), .double(Double(z * 16) + 0.5)]),
                    "Foreign": .list(type: 12, []),
                ])
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0,
                    entities: try WorldEntity.read(.list(type: 10, [root])))
            }
        }
        let sources = columns
        let reads = Mutex(0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-measurement")) { address in
            reads.withLock { $0 += 1 }
            return sources[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let request = SelectionRequest(selection: BlockSelection(.zero, .init(x: 127, y: 255, z: 127)))
        let before = try memory()
        let started = ContinuousClock.now
        let values: [NBT]
        var clipboard: BlockClipboard?
        if legacy {
            let captured = try await document.readSelection(request)
            clipboard = captured.value
            values = captured.value.entities ?? []
        } else {
            values = try await document.readEntities(request).entities
        }
        let elapsed = milliseconds(started)
        let after = try memory()
        XCTAssertEqual(values.count, 64)
        XCTAssertTrue(values.allSatisfy { $0["Foreign"] == .list(type: 12, []) })
        let denseBytes = (clipboard?.indices.count ?? 0) * MemoryLayout<UInt32>.stride
        XCTAssertEqual(denseBytes, legacy ? 16 << 20 : 0)
        withExtendedLifetime((values, clipboard, sources)) {}
        return [
            "columns": 64, "cells": 4_194_304, "entities": values.count, "source_reads": reads.withLock { $0 },
            "dense_index_bytes": denseBytes, "ready_ms": elapsed, "memory_before": before, "memory_after": after,
        ]
    }

    private func milliseconds(_ start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: .now)
        return Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    private func memory() throws -> [String: Int64] {
        var value = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &value), 0)
        return ["peak_rss_bytes": Int64(value.ru_maxrss)]
    }

    private func write(_ result: [String: Any], prefix: String) throws {
        var data = Data(("\n" + prefix).utf8)
        data.append(try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]))
        data.append(10)
        try FileHandle.standardOutput.write(contentsOf: data)
    }
}
