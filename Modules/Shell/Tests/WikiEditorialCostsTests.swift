import AppKit
import Assets
import Concurrency
import DataUI
import Diagnostics
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class WikiEditorialCostsTests: XCTestCase {
    func testFirstCardAndFiftyVisitsWithoutAWorldRenderer() async throws {
        let materials = try TestResources.java1211Materials()
        let wiki = WikiSession()
        let before = try XCTUnwrap(ProcessMemory.read()).fields
        var host: NSHostingView<AnyView>? = NSHostingView(rootView: AnyView(EmptyView()))
        let first = ProcessInfo.processInfo.systemUptime
        wiki.open(title: "Skeleton", guide: materials.guide)
        await wiki.load(materials: materials)
        try await present(wiki, materials: materials, in: XCTUnwrap(host))
        let firstSeconds = ProcessInfo.processInfo.systemUptime - first
        let afterFirst = try XCTUnwrap(ProcessMemory.read()).fields
        let library = try XCTUnwrap(wiki.library)
        let resources = library.manifest.records.flatMap { record in record.kinds.map { WikiSchema.Resource(resourceID: record.resourceID, kind: $0) } }
        var samples: [Double] = []
        for index in 0..<50 {
            let start = ProcessInfo.processInfo.systemUptime
            wiki.open(resources[index * resources.count / 50])
            await wiki.load(materials: materials)
            try await present(wiki, materials: materials, in: XCTUnwrap(host))
            samples.append(ProcessInfo.processInfo.systemUptime - start)
        }
        let afterFifty = try XCTUnwrap(ProcessMemory.read()).fields
        host = nil
        wiki.retire()
        await Task.yield()
        let afterRetire = try XCTUnwrap(ProcessMemory.read()).fields
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_WIKI_OUTPUT"] {
            let report: [String: Any] = [
                "scenario": "One process after client materials load; first Wiki card then 50 visits over the prepared typed resources",
                "pid": ProcessInfo.processInfo.processIdentifier, "first_ready_seconds": firstSeconds, "visit_seconds": samples,
                "typed_resources": resources.count, "prepared_articles": library.index.articles.count,
                "before": before, "after_first": afterFirst, "after_fifty": afterFifty, "after_retire": afterRetire,
                "world_renderer": false, "world_opened": false, "window_opened": false, "network": false,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output))
        }
    }

    private func present(_ wiki: WikiSession, materials: MaterialLibrary, in host: NSHostingView<AnyView>) async throws {
        let page = try XCTUnwrap(wiki.article)
        let library = try XCTUnwrap(wiki.library)
        host.rootView = AnyView(
            WikiArticleCard(page: page, library: library, materials: materials, open: { _ in }, openResource: { _ in }, showDetails: {})
                .padding(8).frame(width: 304).foregroundStyle(Appearance.ink).background(Appearance.paper).preferredColorScheme(.light).hoverHints().id(
                    wiki.pageID))
        host.frame.size = host.fittingSize
        for _ in 0..<200 {
            host.layoutSubtreeIfNeeded()
            if WorkPool.inventory.outstanding == 0, !hints(host).contains(where: { $0.accessibilityHelp()?.contains("Type symbol.") == true }),
                hints(host).contains(where: {
                    guard let help = $0.accessibilityHelp(), help.hasPrefix(page.name + " preview\n") else { return false }
                    return !help.contains("Preparing the local 3D model")
                })
            {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The local resource preview did not become ready: " + page.name)
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints) }
}
