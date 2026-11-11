import AppKit
import Document
import Inspection
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class UnavailableHoverTests: XCTestCase {
    func testMissingTerrainClearsTheOldTargetAndShowsAvailabilityWithoutFillingIssues() async throws {
        let known = source()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/unavailable-hover")) { $0 == known.column.address ? known : nil }
        let issues = IssueLog(directory: nil)
        let inspection = SceneInspection()
        inspection.issues = issues
        inspection.connect(document)
        for (entities, placing): (Bool, Bool?) in [(false, nil), (true, nil), (false, false), (false, true)] {
            inspection.update(ray(1.5), entities: entities, placing: placing)
            await inspection.waitUntilIdle()
            XCTAssertNotNil(inspection.block)
            for _ in 0..<3 {
                inspection.update(ray(17.5), entities: entities, placing: placing)
                await inspection.waitUntilIdle()
                XCTAssertEqual(inspection.label, "Terrain is unavailable here")
                XCTAssertNil(inspection.block)
                XCTAssertNil(inspection.entity)
                XCTAssertNil(inspection.state)
                XCTAssertNil(inspection.outline)
            }
        }
        XCTAssertTrue(issues.issues.isEmpty, issues.details)
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let revision = await document.revision
        XCTAssertEqual(revision, 0)
        inspection.clear()
        XCTAssertTrue(inspection.label.isEmpty)
    }

    func testReadFailuresAreStillReportedEvenWhenTheirTextMatchesAnAvailabilityMessage() async throws {
        for text in ["Corrupt NBT payload", "The selected ray reaches an unavailable column"] {
            let issues = IssueLog(directory: nil)
            let inspection = SceneInspection()
            inspection.issues = issues
            inspection.connect(WorldDocument(world: URL(fileURLWithPath: "/in-memory/corrupt-hover")) { _ in throw WorldError.invalid(text) })
            inspection.update(ray(1.5), entities: false)
            await inspection.waitUntilIdle()
            XCTAssertEqual(inspection.label, "Unable to inspect target: " + text)
            XCTAssertEqual(issues.issues.count, 1)
            XCTAssertTrue(issues.details.contains(text))
            XCTAssertNil(inspection.block)
        }
    }

    func testUnavailableStatusIsVisibleInTheCursorHUDAndClearsWithTheTarget() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.startSelecting()
        session.maps.shown = false
        XCTAssertTrue(session.cursorMode)
        let inspection = session.inspection
        inspection.connect(WorldDocument(world: URL(fileURLWithPath: "/in-memory/unavailable-hud")) { _ in nil })
        inspection.update(ray(17.5), entities: false)
        await inspection.waitUntilIdle()
        let host = NSHostingView(rootView: TargetMiniInspector(session: session, inspection: inspection, preview: inspection.preview))
        host.frame = CGRect(x: 0, y: 0, width: TargetMiniInspector.width, height: TargetMiniInspector.maximumHeight)
        func hints(_ view: NSView) -> [HoverHintTarget] {
            ([view] + view.subviews.flatMap(descendants)).compactMap { $0 as? HoverHintTarget }
        }
        await waitForLayout(host, until: { _ in hints(host).contains { $0.accessibilityHelp() == "Terrain is unavailable here" } })
        let status = try XCTUnwrap(hints(host).first { $0.accessibilityHelp() == "Terrain is unavailable here" })
        let frame = status.convert(status.bounds, to: host)
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
        XCTAssertTrue(host.bounds.insetBy(dx: -1, dy: -1).contains(frame))
        if let path = ProcessInfo.processInfo.environment["STRUCTURA_HOVER_CAPTURE"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
        }
        inspection.clear()
        await waitForLayout(host, until: { _ in hints(host).allSatisfy { $0.accessibilityHelp() != "Terrain is unavailable here" } })
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp() == "Terrain is unavailable here" })
        await session.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    func testLateUnavailableReadCannotReplaceTheTargetFromANewDocument() async throws {
        let began = expectation(description: "Old read started")
        let waiting = expectation(description: "Waiting for the old read")
        let gate = UnavailableHoverGate(began: began)
        let inspection = SceneInspection()
        let issues = IssueLog(directory: nil)
        inspection.issues = issues
        inspection.connect(
            WorldDocument(world: URL(fileURLWithPath: "/in-memory/old-hover")) { _ in
                await gate.wait()
                return nil
            })
        inspection.update(ray(17.5), entities: false)
        await fulfillment(of: [began], timeout: 3)
        let oldResult = Task {
            waiting.fulfill()
            await inspection.waitUntilIdle()
        }
        await fulfillment(of: [waiting], timeout: 3)
        let known = source()
        inspection.connect(WorldDocument(world: URL(fileURLWithPath: "/in-memory/current-hover")) { $0 == known.column.address ? known : nil })
        inspection.update(ray(1.5), entities: false)
        await inspection.waitUntilIdle()
        let target = inspection.block
        let label = inspection.label
        XCTAssertNotNil(target)
        await gate.release()
        await oldResult.value
        XCTAssertEqual(inspection.block, target)
        XCTAssertEqual(inspection.label, label)
        XCTAssertTrue(issues.issues.isEmpty)
    }

    private func ray(_ x: Double) -> BlockRay { BlockRay(origin: SIMD3(x, 20, 1.5), direction: SIMD3(0, -1, 0)) }

    private func source() -> DocumentSource {
        DocumentSource(
            column: ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.init(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))],
                sourceBytes: 0, fingerprint: 0), digest: Data([1]))
    }
}

private actor UnavailableHoverGate {
    let began: XCTestExpectation
    private var waiter: CheckedContinuation<Void, Never>?
    init(began: XCTestExpectation) { self.began = began }
    func wait() async {
        began.fulfill()
        await withCheckedContinuation { waiter = $0 }
    }
    func release() {
        waiter?.resume()
        waiter = nil
    }
}
