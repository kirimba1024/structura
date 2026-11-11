import CryptoKit
import Diagnostics
import Formats
import Foundation
import JigsawCore
import XCTest

final class MinecraftJigsawPerformanceTests: XCTestCase {
    func testLocalCatalogCopyAndWriteCosts() throws {
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_JIGSAW_IMPORT_MEASUREMENTS"] else {
            throw XCTSkip("Explicit local Jigsaw import measurement")
        }
        let client = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let initial = try XCTUnwrap(ProcessMemory.read()).fields
        let digest = SHA256.hash(data: try Data(contentsOf: client))
        let started = ProcessInfo.processInfo.systemUptime
        let entries = try JigsawMinecraftExamples.catalog(client)
        let catalog = ProcessInfo.processInfo.systemUptime - started
        let afterCatalog = try XCTUnwrap(ProcessMemory.read()).fields
        var records: [JigsawJSON] = []
        for entry in entries {
            if let reason = entry.unavailableReason {
                records.append(.object(["id": .string(entry.id), "unavailable": .string(reason)]))
                continue
            }
            let record: JigsawJSON = autoreleasepool {
                let started = ProcessInfo.processInfo.systemUptime
                do {
                    let project = try JigsawMinecraftExamples.project(entry.id, client: client, name: entry.title + " copy")
                    let copy = ProcessInfo.processInfo.systemUptime - started
                    let memory = try XCTUnwrap(ProcessMemory.read()).fields
                    let folder = scratch.appendingPathComponent(entry.id.replacingOccurrences(of: ":", with: "_"))
                    let file = folder.appendingPathComponent("Example.structurajigsaw")
                    let writing = ProcessInfo.processInfo.systemUptime
                    _ = try JigsawProjectFiles.save(project, to: file, expected: nil)
                    let save = ProcessInfo.processInfo.systemUptime - writing
                    let reopening = ProcessInfo.processInfo.systemUptime
                    XCTAssertEqual(try JigsawProjectFiles.read(file).0, project)
                    let reopen = ProcessInfo.processInfo.systemUptime - reopening
                    let exporting = ProcessInfo.processInfo.systemUptime
                    let files = try JigsawProjectFiles.export(project, to: folder.appendingPathComponent("pack"))
                    let export = ProcessInfo.processInfo.systemUptime - exporting
                    XCTAssertFalse(files.contains { $0.hasPrefix("data/minecraft/") || $0.contains("structure_set/") })
                    return .object([
                        "id": .string(entry.id), "parts": .integer(project.parts.count), "pools": .integer(project.pools.count),
                        "compressed_template_bytes": .integer(project.parts.reduce(0) { $0 + $1.template.count }), "export_files": .integer(files.count),
                        "project_file_bytes": .integer(try Data(contentsOf: file).count), "copy_ms": .number(Decimal(copy * 1000)),
                        "save_ms": .number(Decimal(save * 1000)), "reopen_ms": .number(Decimal(reopen * 1000)), "export_ms": .number(Decimal(export * 1000)),
                        "memory_after_copy": memoryJSON(memory),
                    ])
                } catch {
                    return .object([
                        "id": .string(entry.id), "rejected": .string(error.localizedDescription),
                        "check_ms": .number(Decimal((ProcessInfo.processInfo.systemUptime - started) * 1000)),
                    ])
                }
            }
            records.append(record)
        }
        XCTAssertEqual(records.filter { $0.fields?["parts"] != nil }.count, 8)
        let result = JigsawJSON.object([
            "scope": .string(
                "One Release process; installed client, warm OS cache; catalog and each dependency copy include opening the JAR; writes use temporary copies. CPU preparation and process memory only, no live UI/frame/world claim."
            ),
            "client_sha256": .string(digest.map { String(format: "%02x", $0) }.joined()), "catalog_ms": .number(Decimal(catalog * 1000)),
            "memory_before": memoryJSON(initial), "memory_after_catalog": memoryJSON(afterCatalog),
            "memory_after_all_copies_released": memoryJSON(try XCTUnwrap(ProcessMemory.read()).fields),
            "examples": .array(records),
        ])
        let url = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try result.data().write(to: url)
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: client)), digest)
    }

    private func memoryJSON(_ fields: [String: UInt64]) -> JigsawJSON {
        .object(fields.mapValues { .number(Decimal($0)) })
    }
}
