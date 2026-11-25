import Foundation
import Voxel
import WorldModel
import XCTest

final class QuarantineCaptureTests: XCTestCase {
    func testKnownBlockRecordsUseTheActualShapeThicknessAndMask() throws {
        let region = BlockSelection(.zero, .init(x: 4, y: 4, z: 4))
        let corner = BlockPosition.zero
        let center = BlockPosition(x: 2, y: 2, z: 2)
        let edge = column(record(at: corner.vector))
        XCTAssertThrowsError(try ClipboardCapture.validateQuarantine(in: region, columns: edge))
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: region, columns: edge, shape: .ellipsoid))
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: region, columns: edge, shape: .interior))
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: region, columns: edge, cells: [center]))
        let middle = column(record(at: center.vector))
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: region, columns: middle, shape: .shell))
        XCTAssertThrowsError(try ClipboardCapture.validateQuarantine(in: region, columns: middle, shape: .shell, thickness: 3))
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: region, columns: middle, cells: []))
        XCTAssertThrowsError(try ClipboardCapture.validateQuarantine(in: region, columns: middle, cells: [center]))
    }

    func testUnlocatedRecordsBlockOnlyColumnsThatContainSelectedCells() throws {
        let region = BlockSelection(.zero, .init(x: 31, y: 4, z: 4))
        let known = BlockPosition(x: 20, y: 2, z: 2)
        let records = column(record(at: nil))
        XCTAssertThrowsError(try ClipboardCapture.validateQuarantine(in: region, columns: records))
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: region, columns: records, cells: [known]))
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: region, columns: records, cells: []))
        let flat = BlockSelection(.zero, .init(x: 4, y: 0, z: 4))
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: flat, columns: records, shape: .interior))
        let fractional = column(record(at: SIMD3(2.5, 1, 2)))
        XCTAssertThrowsError(try ClipboardCapture.validateQuarantine(in: region, columns: fractional, cells: [.zero]))
    }

    func testEntityRecordsUseFractionalAnchorsAndTheGuardDoesNotChangeRawData() throws {
        let point = BlockSelection(.zero, .zero)
        let outside = record(at: SIMD3(2.5, 0.25, 0.5), entity: true)
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: point, columns: column(outside)))
        let inside = record(at: SIMD3(0.5, 0.25, 0.5), entity: true)
        let sources = column(inside)
        XCTAssertThrowsError(try ClipboardCapture.validateQuarantine(in: point, columns: sources)) {
            XCTAssertTrue($0.localizedDescription.contains("Issues"))
            XCTAssertTrue($0.localizedDescription.contains("entity"))
        }
        XCTAssertEqual(sources.values.first?.quarantined?.first, inside)
        XCTAssertNoThrow(try ClipboardCapture.validateQuarantine(in: point, columns: sources, includingEntities: false))
        XCTAssertThrowsError(try ClipboardCapture.validateQuarantine(in: point, columns: column(record(at: nil, entity: true))))
        XCTAssertThrowsError(try ClipboardCapture.validateQuarantine(in: point, columns: sources, check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func record(at position: SIMD3<Double>?, entity: Bool = false) -> QuarantinedRecord {
        QuarantinedRecord(
            column: .init(x: 0, z: 0), folder: entity ? "entities" : "region", path: [entity ? "Entities" : "block_entities"],
            index: 0, payload: Data([0, 127, 255]), reason: "Preserve exact raw record", position: position, dataVersion: 3955)
    }

    private func column(_ record: QuarantinedRecord) -> [ColumnAddress: ChunkColumn] {
        [
            record.column: ChunkColumn(
                address: record.column, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [], quarantined: [record])
        ]
    }
}
