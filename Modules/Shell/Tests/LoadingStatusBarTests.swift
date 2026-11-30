import AppKit
import Concurrency
import Meshing
import PixelUI
import Streaming
import SwiftUI
import XCTest

@testable import Shell

@MainActor final class LoadingStatusBarTests: XCTestCase {
    func testTerrainBarStaysFullAfterLoadingAndDoesNotShowSaveState() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.show(terrain(loaded: 34))
        let loading = SceneLoadingState(session: session)
        XCTAssertTrue(loading.active)
        XCTAssertEqual(loading.fraction, 0.34)
        session.show(terrain(loaded: 100))
        let ready = SceneLoadingState(session: session)
        XCTAssertFalse(ready.active)
        XCTAssertEqual(ready.title, "Terrain ready")
        XCTAssertEqual(ready.fraction, 1)
        editing.statusModel.saveProgress = LoadingProgress(name: "Save", step: LoadingStep(title: "Writing save probe", completed: 1, total: 2))
        editing.statusModel.saveNotice = "Save failure probe"
        editing.statusModel.isDirty = true
        let saving = SceneLoadingState(session: session)
        XCTAssertEqual(saving.title, ready.title)
        XCTAssertEqual(saving.fraction, ready.fraction)
        XCTAssertEqual(saving.messages, ready.messages)
        XCTAssertFalse(saving.failed)
        let host = NSHostingView(rootView: LoadingStatusBar(session: session))
        host.frame = CGRect(x: 0, y: 0, width: 152, height: 28)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        await waitForLayout(host) { bitmap in
            let rows = (0..<bitmap.pixelsHigh).filter { y in
                (0..<bitmap.pixelsWide).filter { x in
                    bitmap.colorAt(x: x, y: y).map { $0.alphaComponent > 0.95 } ?? false
                }.count >= bitmap.pixelsWide - 4
            }.count
            let maximum = Int(ceil(4 * Double(bitmap.pixelsHigh) / Double(host.bounds.height)))
            return rows >= 3 && rows <= maximum
        }
        await session.shutdown()
    }

    func testWaitingAndFailedTerrainRemainDistinctFromReady() throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        let waiting = SceneLoadingState(session: session)
        XCTAssertEqual(waiting.title, "Waiting for terrain")
        XCTAssertNil(waiting.fraction)
        session.show(terrain(loaded: 98, failed: 2))
        let failed = SceneLoadingState(session: session)
        XCTAssertEqual(failed.title, "Terrain incomplete")
        XCTAssertTrue(failed.failed)
        XCTAssertFalse(failed.active)
        XCTAssertTrue(failed.messages.contains { $0.contains("2 unavailable") })
    }

    func testModelLightingWarningsAndTerrainReadFailuresKeepSeparateCounts() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off"]))
        let models = [
            "flowering_azalea", "big_dripleaf", "big_dripleaf_stem", "small_dripleaf", "spore_blossom", "pointed_dripstone", "azalea", "chain", "candle",
        ]
        let warnings = models.map { TerrainPacket.approximateModelLightingIssue(for: "minecraft:" + $0) }
        session.show(terrain(loaded: 100, issues: warnings))
        session.show(terrain(loaded: 100, issues: warnings))
        XCTAssertEqual(SceneLoadingState(session: session).title, "Terrain ready")
        XCTAssertEqual(session.issues.errorCount, 0)
        XCTAssertEqual(session.issues.warningCount, 9)
        XCTAssertTrue(session.issues.issues.allSatisfy { $0.occurrences == 1 })
        XCTAssertTrue(session.issues.details.contains("· Warning\n" + warnings[0]))

        let record = "Chunk 0, 0: 1 saved record is quarantined."
        session.show(terrain(loaded: 99, failed: 1, issues: warnings + [record]))
        XCTAssertEqual(SceneLoadingState(session: session).title, "Terrain incomplete")
        XCTAssertEqual(session.issues.errorCount, 2)
        XCTAssertEqual(session.issues.warningCount, 9)
        XCTAssertEqual(session.issues.countDescription, "2 errors, 9 warnings")
        XCTAssertTrue(session.issues.details.contains("· Error\n" + record))
        XCTAssertTrue(session.issues.details.contains("· Error\nTerrain load error: Unreadable test chunk"))
        await session.shutdown()
    }

    private func terrain(loaded: Int, failed: Int = 0, issues: [String] = []) -> StreamingStatus {
        StreamingStatus(
            loaded: loaded, requested: 100, missing: 0, active: loaded + failed < 100 ? 1 : 0,
            readCount: loaded, reuseCount: 0, meshMilliseconds: 0, cpuBytes: 0, approximateStates: [],
            products: TerrainProductStatistics(sourceReads: loaded, sourceReuse: 0, decodes: 0, sourceBytes: 0, meshBuilds: 0, cache: nil),
            completeRadiusMilliseconds: nil, errors: failed > 0 ? ["Unreadable test chunk"] : [], issues: issues, failed: failed)
    }
}
