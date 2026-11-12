import Analysis
import Document
import Foundation
import Meshing
import WorldModel
import XCTest

@MainActor final class ProjectionSectionTests: XCTestCase {
    func testInternalBoundariesUseWholeCoordinatesAndKeepBothSidesNonempty() {
        let session = makeSession()
        session.showVirtual(value(SIMD3(6, 4, 2)), at: .init(x: -16, y: 32, z: 64), reveal: false)
        XCTAssertEqual(session.sectionAxes, [0, 1, 2])
        XCTAssertEqual(session.sectionRange(axis: 0), -15 ... -11)
        XCTAssertEqual(session.sectionRange(axis: 1), 33...35)
        XCTAssertEqual(session.sectionRange(axis: 2), 65...65)
        XCTAssertNil(session.sectionRange(axis: -1))
        XCTAssertNil(session.sectionRange(axis: 3))
        XCTAssertEqual(session.centeredSection(axis: 1), .init(axis: 1, position: 34))
        session.section = .init(axis: 1, position: Int.min, reversed: true)
        XCTAssertEqual(session.section, .init(axis: 1, position: 33, reversed: true))
        session.section = .init(axis: 1, position: Int.max, reversed: true)
        XCTAssertEqual(session.section, .init(axis: 1, position: 35, reversed: true))
        XCTAssertEqual(session.centeredSection(axis: 0), .init(axis: 0, position: -13, reversed: true))
        session.section = .init(axis: 7, position: 0, reversed: true)
        XCTAssertEqual(session.section, .init(axis: 0, position: -13, reversed: true))
        XCTAssertFalse(session.running)
    }

    func testBoundsChangesReconcileTheCutawayWithoutMountingAPanel() {
        let session = makeSession()
        session.showVirtual(value(SIMD3(6, 4, 2)), reveal: false)
        session.section = .init(axis: 1, position: 2, reversed: true)
        session.showVirtual(value(SIMD3(6, 1, 2)), at: .init(x: 100, y: 8, z: -4), reveal: false)
        XCTAssertEqual(session.sectionAxes, [0, 2])
        XCTAssertEqual(session.section, .init(axis: 0, position: 103, reversed: true))
        session.showVirtual(value(SIMD3(1, 1, 2)), at: .init(x: 9, y: 10, z: 11), reveal: false)
        XCTAssertEqual(session.sectionAxes, [2])
        XCTAssertEqual(session.section, .init(axis: 2, position: 12, reversed: true))
        session.showVirtual(value(SIMD3(repeating: 1)), reveal: false)
        XCTAssertTrue(session.sectionAxes.isEmpty)
        XCTAssertNil(session.section)
        XCTAssertFalse(session.running)
    }

    func testIndependentViewsKeepTheirOwnCutawayDensityAndColoring() {
        let first = makeSession()
        let second = makeSession()
        first.showVirtual(value(SIMD3(4, 4, 4)), reveal: false)
        second.showVirtual(value(SIMD3(4, 4, 4)), reveal: false)
        first.section = .init(axis: 1, position: 2, reversed: true)
        first.volumeDensity = 0.73
        first.volumeContours = true
        first.coloring = .families
        XCTAssertNil(second.section)
        XCTAssertEqual(second.volumeDensity, VolumeOverlay.defaultDensity)
        XCTAssertFalse(second.volumeContours)
        XCTAssertEqual(second.coloring, .blocks)
        first.update(nil)
        XCTAssertNil(first.section)
        XCTAssertNotNil(second.requestedBounds)
        XCTAssertFalse(second.running)
    }

    private func makeSession() -> ProjectionSession {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cutaway-controls")) { _ in nil }
        return ProjectionSession(document: document, settings: PreviewSettings(shown: false, layers: [], coloring: .blocks), scope: .structure)
    }

    private func value(_ size: SIMD3<Int>) -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: size, palette: [.air], indices: .init(repeating: 0, count: size.x * size.y * size.z), objects: [])
    }
}
