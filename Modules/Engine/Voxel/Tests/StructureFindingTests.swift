import Foundation
import Voxel
import WorldModel
import XCTest

final class StructureFindingTests: XCTestCase {
    func testIntentionalBedrockAndSeparatePartsRemainFactsInSummaryAndBatchData() throws {
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(5, 1, 1),
            palette: [
                .init(name: "minecraft:bedrock", properties: [:]),
                .init(name: "minecraft:gold_block", properties: [:]),
                .init(name: "minecraft:chest", properties: [:]),
            ],
            indices: [0, 0, .max, 1, 2], objects: [])
        let full = try SelectionAnalysis.report(source)
        let summary = try SelectionAnalysis.summary(source)
        XCTAssertEqual(full.structure.blockCount, 4)
        XCTAssertEqual(full.structure.components, 2)
        XCTAssertEqual(full.structure.mainComponentSize, 2)
        XCTAssertEqual(full.structure.debrisFraction, 0.5)
        XCTAssertEqual(full.structure.bedrockFraction, 0.5)
        XCTAssertEqual(summary.structure.warnings, full.structure.warnings)
        let bedrock = try XCTUnwrap(
            summary.structure.findings.first {
                if case .bedrock = $0 { return true }
                return false
            })
        XCTAssertEqual(bedrock.amount, "50.0%")
        XCTAssertTrue(bedrock.detail.contains("may be intentional"))
        let separate = try XCTUnwrap(
            summary.structure.findings.first {
                if case .disconnected = $0 { return true }
                return false
            })
        XCTAssertEqual(separate.amount, "1")
        XCTAssertTrue(separate.detail.contains("separate parts may be intentional"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(full)) as? [String: Any])
        let structure = try XCTUnwrap(json["structure"] as? [String: Any])
        XCTAssertEqual(structure["bedrock_fraction"] as? Double, 0.5)
        XCTAssertEqual(structure["debris_fraction"] as? Double, 0.5)
        XCTAssertEqual(structure["warnings"] as? [String], full.structure.warnings)
        XCTAssertFalse(full.structure.warnings.contains { $0.contains("near-certain") || $0.contains("consider dropping") })
    }
}
