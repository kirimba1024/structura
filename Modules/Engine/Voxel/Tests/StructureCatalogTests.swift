import Assets
import Formats
import Voxel
import WorldModel
import XCTest

final class StructureCatalogTests: XCTestCase {
    private let lamp = BlockState(name: "minecraft:redstone_lamp", properties: [:])
    private func value(_ state: BlockState) -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: .init(2, 1, 1), palette: [state, .air], indices: [0, 1], objects: [])
    }

    func testRefusedCatalogIsTheSameErrorInFullAndSummaryReports() {
        let refused: Result<BlockCatalog, Error> = .failure(WorldError.invalid("Analysis catalog refused"))
        XCTAssertThrowsError(try SelectionAnalysis.report(value(lamp), catalog: refused)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Analysis catalog refused"))
        }
        XCTAssertThrowsError(try SelectionAnalysis.summary(value(lamp), catalog: refused)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Analysis catalog refused"))
        }
        XCTAssertThrowsError(try StructureAnalysis.report(value(lamp), path: "refused", catalog: refused)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Analysis catalog refused"))
        }
    }

    func testFullAndSummaryReportsUseTheSamePreparedLightDefaults() throws {
        let original = try BlockCatalog.shared.get()
        var blocks = original.blocks
        let properties = try XCTUnwrap(blocks[lamp.name]).properties
        blocks[lamp.name] = .init(defaults: ["lit": "true"], properties: properties)
        let catalog = BlockCatalog(version: original.version, dataVersion: original.dataVersion, blocks: blocks)
        let source = value(lamp)
        let originalReport = try SelectionAnalysis.report(source)
        XCTAssertEqual(originalReport.structure.lightSourceCount, 0)
        let report = try SelectionAnalysis.report(source, catalog: .success(catalog))
        let summary = try SelectionAnalysis.summary(source, catalog: .success(catalog))
        XCTAssertEqual(report.structure.lightSourceCount, 1)
        XCTAssertEqual(report.structure.lightCoverage, 1)
        XCTAssertEqual(summary.structure.summary, report.structure.summary)
        let explicit = value(BlockState(name: lamp.name, properties: ["lit": "false"]))
        XCTAssertEqual(try SelectionAnalysis.report(explicit, catalog: .success(catalog)).structure.lightSourceCount, 0)
    }

    func testOnlyUsedMalformedLightPropertiesRefuseTheReport() throws {
        let invalid = BlockState(name: lamp.name, properties: ["lit": "unknown"])
        XCTAssertThrowsError(try SelectionAnalysis.report(value(invalid)))
        XCTAssertThrowsError(try SelectionAnalysis.summary(value(invalid)))
        let source = BlockClipboard(
            dataVersion: 3955, size: .init(2, 1, 1), palette: [lamp, .air, invalid], indices: [0, 1], objects: [])
        XCTAssertEqual(try SelectionAnalysis.report(source).structure.lightSourceCount, 0)
        XCTAssertEqual(try SelectionAnalysis.summary(source).structure.occupiedCells, 1)
        let unknown = value(BlockState(name: "minecraft:unknown_candle", properties: [:]))
        XCTAssertEqual(try SelectionAnalysis.report(unknown).structure.lightSourceCount, 0)
    }
}
