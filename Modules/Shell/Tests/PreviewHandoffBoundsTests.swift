import Rendering
import Voxel
import WorldModel
import XCTest

final class PreviewHandoffBoundsTests: XCTestCase {
    private let a = ColumnAddress(x: 0, z: 0), b = ColumnAddress(x: 1, z: 0), c = ColumnAddress(x: 2, z: 0)
    private func box(_ x: Int) -> BlockSelection { BlockSelection(.init(x: x, y: 0, z: 0), .init(x: x + 2, y: 3, z: 2)) }

    func testEachAcceptedCopyWaitsForItsOwnInstalledRevision() {
        var handoffs = PreviewHandoffs()
        XCTAssertTrue(handoffs.append([box(0)], revision: 1, addresses: [a], retained: [a, b], installed: [:]))
        XCTAssertTrue(handoffs.append([box(16)], revision: 2, addresses: [b], retained: [a, b], installed: [:]))
        XCTAssertEqual(handoffs.bounds(), [box(0), box(16)])
        XCTAssertEqual(handoffs.bounds(excluding: 2), [box(0)])
        handoffs.retire(retained: [a, b], installed: [a: 1, b: 1])
        XCTAssertEqual(handoffs.bounds(), [box(16)])
        handoffs.retire(retained: [a, b], installed: [a: 1, b: 2])
        XCTAssertTrue(handoffs.bounds().isEmpty)
    }

    func testBoundedCompactionKeepsTheOriginalPerColumnRequirements() {
        var handoffs = PreviewHandoffs()
        for revision in 1...100 {
            let address = revision == 1 ? a : revision == 2 ? b : c
            XCTAssertTrue(handoffs.append([box(revision)], revision: UInt64(revision), addresses: [address], retained: [a, b, c], installed: [:]))
            XCTAssertLessThanOrEqual(handoffs.count, PreviewHandoffs.capacity)
        }
        XCTAssertEqual(handoffs.count, PreviewHandoffs.capacity)
        XCTAssertTrue(handoffs.bounds().first?.contains(box(1).lower) == true)
        XCTAssertTrue(handoffs.bounds().first?.contains(box(101 - PreviewHandoffs.capacity).upper) == true)
        handoffs.retire(retained: [a, b, c], installed: [a: 1, b: 2, c: 100])
        XCTAssertEqual(handoffs.count, 0)
        XCTAssertEqual(handoffs.dependencyCount, 0)
    }

    func testLeavingTheRetainedAreaDropsBoundsAndLateCommandsStayRejected() {
        var handoffs = PreviewHandoffs()
        XCTAssertTrue(handoffs.append([box(0)], revision: 3, addresses: [a, b], retained: [a], installed: [:]))
        XCTAssertEqual(handoffs.dependencyCount, 1)
        handoffs.retire(retained: [b], installed: [:])
        XCTAssertTrue(handoffs.bounds().isEmpty)
        XCTAssertFalse(handoffs.append([box(16)], revision: 2, addresses: [b], retained: [b], installed: [:]))
        XCTAssertFalse(handoffs.append([box(16)], revision: 3, addresses: [b], retained: [b], installed: [:]))
        XCTAssertEqual(handoffs.latestRevision, 3)
    }

    func testIdenticalBoundsShareOneMarkWithoutDroppingEarlierDependencies() {
        var handoffs = PreviewHandoffs()
        handoffs.append([box(0)], revision: 1, addresses: [a], retained: [a, b], installed: [:])
        handoffs.append([box(0)], revision: 2, addresses: [b], retained: [a, b], installed: [:])
        XCTAssertEqual(handoffs.count, 1)
        XCTAssertEqual(handoffs.dependencyCount, 2)
        handoffs.retire(retained: [a, b], installed: [a: 1, b: 1])
        XCTAssertEqual(handoffs.bounds(), [box(0)])
        handoffs.retire(retained: [a, b], installed: [a: 1, b: 2])
        XCTAssertTrue(handoffs.bounds().isEmpty)
    }
    func testRemovalToneSurvivesCompactionAndMixedEditsHaveANeutralMark() {
        var removals = PreviewHandoffs()
        for revision in 1...100 {
            removals.append([box(revision)], revision: UInt64(revision), addresses: [a], retained: [a], installed: [:], tone: .removal)
        }
        XCTAssertLessThanOrEqual(removals.count, PreviewHandoffs.capacity)
        XCTAssertEqual(removals.bounds(tone: .removal), removals.bounds())
        XCTAssertTrue(removals.bounds(tone: .change).isEmpty)
        XCTAssertTrue(removals.bounds(tone: .mixed).isEmpty)
        removals.retire(retained: [a], installed: [a: 100])
        XCTAssertTrue(removals.bounds().isEmpty)

        var mixed = PreviewHandoffs()
        for revision in 1...17 {
            mixed.append(
                [box(revision)], revision: UInt64(revision), addresses: [a], retained: [a], installed: [:],
                tone: revision.isMultiple(of: 2) ? .removal : .change)
        }
        XCTAssertEqual(mixed.bounds(tone: .mixed), [box(1).union(box(2))])
        XCTAssertFalse(mixed.bounds(tone: .removal).contains(box(1).union(box(2))))
        XCTAssertFalse(mixed.bounds(tone: .change).contains(box(1).union(box(2))))
    }

    func testTheLatestIntentReplacesAnIdenticalMarkWithoutLosingDependencies() {
        var handoffs = PreviewHandoffs()
        handoffs.append([box(0)], revision: 1, addresses: [a], retained: [a, b], installed: [:], tone: .removal)
        handoffs.append([box(0)], revision: 2, addresses: [b], retained: [a, b], installed: [:])
        XCTAssertTrue(handoffs.bounds(tone: .removal).isEmpty)
        XCTAssertEqual(handoffs.bounds(tone: .change), [box(0)])
        handoffs.retire(retained: [a, b], installed: [a: 1, b: 1])
        XCTAssertEqual(handoffs.bounds(), [box(0)])
        handoffs.retire(retained: [a, b], installed: [a: 1, b: 2])
        XCTAssertTrue(handoffs.bounds().isEmpty)
    }

    func testAnUnmarkedChangeSupersedesTheSameRemovalAndAdvancesTheRevision() {
        var handoffs = PreviewHandoffs(showsChangeBounds: false)
        XCTAssertTrue(handoffs.append([box(0)], revision: 1, addresses: [a], retained: [a], installed: [:], tone: .removal))
        XCTAssertEqual(handoffs.bounds(tone: .removal), [box(0)])
        XCTAssertTrue(handoffs.append([box(0)], revision: 3, addresses: [a], retained: [a, b], installed: [:]))
        XCTAssertTrue(handoffs.bounds().isEmpty)
        XCTAssertEqual(handoffs.dependencyCount, 0)
        XCTAssertFalse(handoffs.append([box(16)], revision: 2, addresses: [b], retained: [a, b], installed: [:], tone: .removal))
        XCTAssertEqual(handoffs.latestRevision, 3)
    }

}
