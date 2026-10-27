import Darwin
import Formats
import Foundation
import JigsawCore
import TestSupport
import WorldModel
import XCTest

final class JigsawMeasurementsTests: XCTestCase {
    func testHundredPartsThousandConnectors() throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_JIGSAW_MEASURE"] == "1" else { throw XCTSkip("Explicit Release measurement") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let connector = JigsawConnector(point: .zero, name: "benchmark:door", target: "benchmark:door", pool: "benchmark:rooms")
        let block = try connector.block()
        let objects = (0..<10).map { block.objects[0].moved(to: BlockPosition(x: $0, y: 0, z: 0)) }
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(10, 1, 1), palette: block.palette, indices: [UInt32](repeating: 0, count: 10), objects: objects)
        let template = try JigsawPart(id: "benchmark:source", clipboard: clipboard).template
        var project = JigsawProject(id: "benchmark:main")
        for index in 0..<100 { try project.put(JigsawPart(id: "benchmark:room_\(index)", template: template)) }
        project.pools = [JigsawPool(id: "benchmark:rooms", elements: project.parts.map { JigsawPoolElement(template: $0.id) })]
        project.generation.startPool = "benchmark:rooms"
        var samples: [[String: Double]] = []
        for index in 0..<3 {
            var sample: [String: Double] = [:]
            var started = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(project.findings().isEmpty)
            sample["cached_validation_ms"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
            started = ProcessInfo.processInfo.systemUptime
            let verified = try project.verified()
            sample["verify_templates_ms"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
            XCTAssertEqual(verified.parts.reduce(0) { $0 + $1.connectors.count }, 1000)
            started = ProcessInfo.processInfo.systemUptime
            let matches = try project.connections(for: connector)
            sample["connections_ms"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
            XCTAssertEqual(matches.count, 1000)
            started = ProcessInfo.processInfo.systemUptime
            let output = directory.appendingPathComponent("pack-\(index)")
            _ = try JigsawProjectFiles.export(project, to: output)
            sample["durable_export_ms"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
            started = ProcessInfo.processInfo.systemUptime
            let file = directory.appendingPathComponent("project-\(index).structurajigsaw")
            _ = try JigsawProjectFiles.save(project, to: file, expected: nil)
            sample["durable_save_ms"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
            started = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(try JigsawProjectFiles.read(file).0, project)
            sample["reopen_ms"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
            samples.append(sample)
        }
        var usage = rusage()
        _ = getrusage(RUSAGE_SELF, &usage)
        let report: [String: Any] = [
            "scope": "One headless process, three descriptive samples, warm OS cache; no Minecraft, Metal, live input or frame latency claim",
            "parts": 100, "connectors": 1000, "compressed_template_bytes": project.parts.reduce(0) { $0 + $1.template.count },
            "process_peak_rss_bytes": usage.ru_maxrss, "samples": samples,
        ]
        let output = try TestResources.repositoryURL("build/dev/evidence/jigsaw-measurements")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
        try data.write(to: output.appendingPathComponent("core.json"))
        print(String(decoding: data, as: UTF8.self))
    }
}
