import Diagnostics
import Formats
import Foundation
import JigsawCore
import WorldModel
import XCTest

final class JigsawPartValidationTests: XCTestCase {
    func testDecoderRebuildsDerivedFieldsAndRejectsInvalidTemplate() throws {
        let connector = try JigsawConnector(point: .zero).block()
        let part = try JigsawPart(id: "test:port", clipboard: connector)
        var fields: [String: Any] = [
            "id": part.id, "template": part.template.base64EncodedString(), "fingerprint": "forged", "dimensions": [128, 128, 128],
            "connectors": [], "findings": [], "jigsawBlocks": 0,
        ]
        let decoded = try JSONDecoder().decode(JigsawPart.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertEqual(decoded.template, part.template)
        XCTAssertEqual(decoded.fingerprint, part.fingerprint)
        XCTAssertEqual(decoded.dimensions, part.dimensions)
        XCTAssertEqual(decoded.connectors, part.connectors)
        XCTAssertEqual(decoded.connectorCount, 1)
        fields["template"] = Data("broken".utf8).base64EncodedString()
        XCTAssertThrowsError(try JSONDecoder().decode(JigsawPart.self, from: JSONSerialization.data(withJSONObject: fields)))
        fields["template"] = Data(repeating: 0, count: (8 << 20) + 1).base64EncodedString()
        XCTAssertThrowsError(try JSONDecoder().decode(JigsawPart.self, from: JSONSerialization.data(withJSONObject: fields)))
    }

    func testVerificationReusesImmutablePartsAndMeasuresTheRemovedReparsingWork() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(16, 4, 16), palette: [BlockState(name: "minecraft:stone", properties: [:]), .air],
            indices: (0..<1024).map { UInt32($0 % 2) }, objects: [])
        let template = try StructureFormat.encodedRoot(StructureFormat.root(value, spongeVersion: nil), extension: "nbt")
        for count in [5, 32] {
            var project = JigsawProject(id: "test:main")
            var entryChecks = 0
            for index in 0..<count { try project.put(JigsawPart(id: "test:part_\(index)", template: template) { entryChecks += 1 }) }
            project.generation.startPool = "test:start"
            project.pools = [JigsawPool(id: "test:start", elements: [JigsawPoolElement(template: project.parts[0].id)])]
            XCTAssertEqual(entryChecks, count * 2)
            let before = ProcessMemory.read()
            let baselineStart = ContinuousClock.now
            var baselineChecks = 0
            for _ in 0..<2 {
                var reparsed = project
                reparsed.parts = []
                for part in project.parts { try reparsed.put(JigsawPart(id: part.id, template: part.template) { baselineChecks += 1 }) }
                _ = try reparsed.verified()
            }
            let baseline = baselineStart.duration(to: .now)
            let baselineMemory = ProcessMemory.read()
            let start = ContinuousClock.now
            var reuseChecks = 0
            for _ in 0..<2 {
                let verified = try project.verified { reuseChecks += 1 }
                XCTAssertEqual(verified.parts, project.parts)
                XCTAssertEqual(verified.parts.map(\.template), project.parts.map(\.template))
            }
            let reused = start.duration(to: .now)
            XCTAssertEqual(reuseChecks, count * 2)
            XCTAssertEqual(baselineChecks, count * 4)
            let data = try JigsawProjectFiles.encode(project)
            let reopened = try JSONDecoder().decode(JigsawProject.self, from: data).verified()
            XCTAssertEqual(reopened.parts.map(\.template), project.parts.map(\.template))
            XCTAssertEqual(try reopened.resources(), try project.resources())
            print(
                "AUD11-29 \(count) templates × \(template.count) bytes: two old reparse passes \(baseline), reuse \(reused), eliminated parses \(count * 2), before \(before?.fields ?? [:]), baseline memory \(baselineMemory?.fields ?? [:]), after \(ProcessMemory.read()?.fields ?? [:])"
            )
        }
    }
}
