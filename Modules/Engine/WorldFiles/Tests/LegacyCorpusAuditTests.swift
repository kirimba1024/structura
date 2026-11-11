import Assets
import CryptoKit
import Formats
import Foundation
import Meshing
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class LegacyCorpusAuditTests: XCTestCase {
    func testRecordedCollectionThroughSwiftTranslationAndSpongeRoundTrip() throws {
        guard let destination = ProcessInfo.processInfo.environment["STRUCTURA_LEGACY_CORPUS_REPORT"] else {
            throw XCTSkip("Explicit read-only audit of the recorded 2884-file collection")
        }
        let displayDestination = ProcessInfo.processInfo.environment["STRUCTURA_LEGACY_DISPLAY_REPORT"]
        let materials = try displayDestination.map { _ in try TestResources.java1211Materials() }
        let tree = "07da22520e3c27e10ea2df23bee765b40cf2dcd8:sources/schematics-structpro"
        var repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<4 { repository.deleteLastPathComponent() }
        let listing = Process()
        let listed = Pipe()
        listing.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        listing.arguments = ["ls-tree", "-r", "-l", "-z", tree]
        listing.currentDirectoryURL = repository
        listing.standardOutput = listed
        try listing.run()
        let metadata = listed.fileHandleForReading.readDataToEndOfFile()
        listing.waitUntilExit()
        XCTAssertEqual(listing.terminationStatus, 0)
        guard listing.terminationStatus == 0, metadata.count <= 1 << 20 else {
            throw WorldError.invalid("The recorded corpus index is unavailable or oversized")
        }
        let inputs = try metadata.split(separator: 0).compactMap { record -> Input? in
            guard let tab = record.firstIndex(of: 9), let path = String(data: Data(record[record.index(after: tab)...]), encoding: .utf8) else {
                throw WorldError.invalid("Invalid Git corpus entry")
            }
            guard path.hasSuffix(".schematic") else { return nil }
            let fields = String(decoding: record[..<tab], as: UTF8.self).split(whereSeparator: \.isWhitespace)
            guard fields.count == 4, fields[1] == "blob", let size = Int(fields[3]), size > 0, size <= 64 << 20 else {
                throw WorldError.invalid("Invalid or oversized Git corpus blob")
            }
            return Input(path: path, object: String(fields[2]), bytes: size)
        }
        XCTAssertEqual(inputs.count, 2884)
        XCTAssertEqual(inputs.reduce(0) { $0 + $1.bytes }, 49_961_458)
        let process = Process()
        let requests = Pipe()
        let responses = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["cat-file", "--batch"]
        process.currentDirectoryURL = repository
        process.standardInput = requests
        process.standardOutput = responses
        try process.run()
        defer {
            try? requests.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            try? responses.fileHandleForReading.close()
        }
        let started = ProcessInfo.processInfo.systemUptime
        var digest = SHA256()
        var issues: [String] = []
        var entries: [Entry] = []
        var totals: [String: Int] = [:]
        var displays: [DisplayEntry] = []
        var renderChecks: [String: RenderCheck] = [:]
        for input in inputs {
            try requests.fileHandleForWriting.write(contentsOf: Data((input.object + "\n").utf8))
            let header = try line(responses.fileHandleForReading)
            guard header == input.object + " blob \(input.bytes)" else { throw WorldError.invalid("Git returned a different corpus blob") }
            let data = try read(input.bytes, from: responses.fileHandleForReading)
            guard try read(1, from: responses.fileHandleForReading) == Data([10]) else { throw WorldError.invalid("Git returned an invalid blob boundary") }
            digest.update(data: Data((input.path + "\u{0}\(input.bytes)\u{0}").utf8))
            digest.update(data: data)
            let result = autoreleasepool { inspect(data, path: input.path) }
            if let materials, !result.unresolved.isEmpty {
                let states = try result.unresolved.keys.sorted().map { identifier in
                    let check: RenderCheck
                    if let cached = renderChecks[identifier] {
                        check = cached
                    } else {
                        check = try renderCheck(BlockState(identifier: identifier), materials: materials)
                        renderChecks[identifier] = check
                    }
                    return DisplayBlock(numeric: identifier, cells: result.unresolved[identifier]!, preview: check.preview, faces: check.faces)
                }
                displays.append(DisplayEntry(path: input.path, blocks: states))
            }
            let references = result.messages.map { message -> Int in
                if let index = issues.firstIndex(of: message) { return index }
                issues.append(message)
                return issues.count - 1
            }
            totals[result.status, default: 0] += 1
            entries.append(
                Entry(
                    path: input.path, status: result.status, issues: references, dimensions: result.dimensions,
                    objects: result.objects, entities: result.entities))
            if entries.count % 250 == 0 || entries.count == inputs.count {
                try? FileHandle.standardError.write(contentsOf: Data("LEGACY_PROGRESS \(entries.count)/\(inputs.count) \(totals)\n".utf8))
            }
        }
        try requests.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let report = Report(
            tree: tree, inputSHA256: digest.finalize().map { String(format: "%02x", $0) }.joined(),
            seconds: ProcessInfo.processInfo.systemUptime - started, gitPID: process.processIdentifier, totals: totals, issues: issues, entries: entries)
        let bytes = try JSONEncoder().encode(report)
        guard bytes.count <= 512 << 10 else { throw WorldError.invalid("The compact corpus report exceeds 512 KiB") }
        try bytes.write(to: URL(fileURLWithPath: destination), options: .atomic)
        if let displayDestination {
            let data = try JSONEncoder().encode(displays)
            guard data.count <= 512 << 10 else { throw WorldError.invalid("The legacy display report exceeds 512 KiB") }
            try data.write(to: URL(fileURLWithPath: displayDestination), options: .atomic)
        }
        print(
            "LEGACY_CORPUS files=\(entries.count) compressed_bytes=49961458 report_bytes=\(bytes.count) totals=\(totals) git_pid=\(process.processIdentifier)")
        XCTAssertEqual(totals["roundtrip-mismatch", default: 0], 0)
        XCTAssertEqual(totals["opened-with-diagnostics", default: 0], 2884)
    }

    private func inspect(_ bytes: Data, path: String) -> Inspection {
        do {
            let source = try StructureSource(file: URL(fileURLWithPath: "/recorded-corpus").appendingPathComponent(path), data: bytes)
            let value = source.clipboard
            let warnings = source.openingIssues.map(\.message)
            let numeric = value.palette.indices.filter { value.palette[$0].name == LegacyBlockContext.unresolvedName }
            var unresolved: [String: Int] = [:]
            if !numeric.isEmpty {
                var counts = [Int](repeating: 0, count: value.palette.count)
                for index in value.indices { counts[Int(index)] += 1 }
                for index in numeric { unresolved[value.palette[index].identifier] = counts[index] }
            }
            let encoded = try StructureFormat.encodedRoot(StructureFormat.root(value, spongeVersion: 3), extension: "schem")
            let reopened = try StructureFormat.load(encoded, text: false)
            let after = try StructureFormat.read(reopened.root, blocks: reopened.blocks)
            let same =
                value.dataVersion == after.dataVersion && value.size == after.size && value.indices.count == after.indices.count
                && value.objects == after.objects && (value.entities ?? []) == (after.entities ?? [])
                && LegacySchematic.sameBlocks(value, after)
            return Inspection(
                status: same ? "opened-with-diagnostics" : "roundtrip-mismatch",
                messages: warnings + (same ? [] : ["Sponge round-trip changed blocks or typed object data"]),
                dimensions: [value.size.x, value.size.y, value.size.z], objects: value.objects.count, entities: value.entities?.count ?? 0,
                unresolved: unresolved)
        } catch {
            let message = error.localizedDescription
            let domain = message.lowercased()
            let category =
                domain.contains("item")
                ? "item-rejected"
                : domain.contains("entity") || domain.contains("entities") || domain.contains("painting") ? "object-rejected" : "block-or-format-rejected"
            return Inspection(status: category, messages: [message], dimensions: [], objects: 0, entities: 0, unresolved: [:])
        }
    }

    private func renderCheck(_ state: BlockState, materials: MaterialLibrary) throws -> RenderCheck {
        guard let preview = LegacyBlockContext.displayState(state) else { return RenderCheck(preview: nil, faces: 0) }
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: [])
        let mesh = try SurfaceMesh.build(value, materials: materials)
        XCTAssertNil(RenderBlock(state: state, materials: materials).fallback, state.identifier)
        XCTAssertFalse(mesh.faces.isEmpty, state.identifier)
        XCTAssertTrue(mesh.faces.allSatisfy { $0.texture == -1 || $0.texture > 0 && $0.texture < materials.textures.count }, state.identifier)
        if preview.name.contains("skeleton") { XCTAssertNotNil(materials.objects?.atlas.tiles["entity/skeleton/skeleton"]) }
        return RenderCheck(preview: preview.identifier, faces: mesh.faces.count)
    }

    private struct RenderCheck {
        let preview: String?
        let faces: Int
    }
    private struct DisplayEntry: Encodable {
        let path: String
        let blocks: [DisplayBlock]
    }
    private struct DisplayBlock: Encodable {
        let numeric: String
        let cells: Int
        let preview: String?
        let faces: Int
    }

    private func read(_ count: Int, from handle: FileHandle) throws -> Data {
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            guard let next = try handle.read(upToCount: count - result.count), !next.isEmpty else { throw WorldError.invalid("Git corpus stream ended early") }
            result.append(next)
        }
        return result
    }

    private func line(_ handle: FileHandle) throws -> String {
        var data = Data()
        while data.count < 256 {
            let next = try read(1, from: handle)
            if next[0] == 10 { return String(decoding: data, as: UTF8.self) }
            data.append(next)
        }
        throw WorldError.invalid("The Git corpus header exceeds its limit")
    }

    private struct Input {
        let path: String
        let object: String
        let bytes: Int
    }
    private struct Inspection {
        let status: String
        let messages: [String]
        let dimensions: [Int]
        let objects: Int
        let entities: Int
        let unresolved: [String: Int]
    }
    private struct Entry: Encodable {
        let path: String
        let status: String
        let issues: [Int]
        let dimensions: [Int]
        let objects: Int
        let entities: Int
        func encode(to encoder: Encoder) throws {
            var values = encoder.unkeyedContainer()
            try values.encode(path)
            try values.encode(status)
            try values.encode(issues)
            try values.encode(dimensions)
            try values.encode(objects)
            try values.encode(entities)
        }
    }
    private struct Report: Encodable {
        let tree: String
        let inputSHA256: String
        let seconds: Double
        let gitPID: Int32
        let totals: [String: Int]
        let issues: [String]
        let entries: [Entry]
        let columns = ["path", "status", "issueIndexes", "dimensions", "blockEntities", "entities"]
        let scope =
            "Read-only Swift translation of each recorded legacy input and typed Sponge round-trip. Known conversion diagnostics are retained. This does not prove native placement, neighbor-dependent legacy states or Minecraft ticks. No extracted collection or converted files are retained."
    }
}
