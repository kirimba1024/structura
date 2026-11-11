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
            (0..<bitmap.pixelsHigh).filter { y in
                (0..<bitmap.pixelsWide).filter { x in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return color.alphaComponent > 0.95 && color.redComponent > 0.9 && color.greenComponent > 0.9 && color.blueComponent > 0.9
                }.count >= bitmap.pixelsWide - 4
            }.count >= 3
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

    private func terrain(loaded: Int, failed: Int = 0) -> StreamingStatus {
        StreamingStatus(
            loaded: loaded, requested: 100, missing: 0, active: loaded + failed < 100 ? 1 : 0,
            readCount: loaded, reuseCount: 0, meshMilliseconds: 0, cpuBytes: 0, approximateStates: [],
            products: TerrainProductStatistics(sourceReads: loaded, sourceReuse: 0, decodes: 0, sourceBytes: 0, meshBuilds: 0, cache: nil),
            completeRadiusMilliseconds: nil, errors: failed > 0 ? ["Unreadable test chunk"] : [], failed: failed)
    }
}
