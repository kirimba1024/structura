import AppKit
import Assets
import Concurrency
import Diagnostics
import PixelUI
import SwiftUI
import Synchronization
import TestSupport
import WorldModel
import XCTest

@testable import DataUI
@testable import Shell

@MainActor final class ResourceBrowserFailureTests: XCTestCase {
    func testOneFailedImageKeepsOtherCardsAndTheNextSearchReplacesItsProblem() async throws {
        let browser = try makeBrowser()
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertTrue(browser.error.isEmpty)
        XCTAssertEqual(browser.content?.choices.count, 3)
        XCTAssertEqual(browser.imageProblems, ["block|minecraft:oak_wall_sign": "Wall sign catalog unavailable"])
        XCTAssertNotNil(browser.images["minecraft:apple"])
        XCTAssertNil(browser.images["minecraft:oak_wall_sign"])
        XCTAssertNil(browser.images["example:unknown_entity"])

        browser.search = "apple"
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.choices.map(\.identifier), ["minecraft:apple"])
        XCTAssertEqual(Set(browser.images.keys), ["minecraft:apple"])
        XCTAssertTrue(browser.imageProblems.isEmpty)

        browser.search = "oak_wall_sign"
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertTrue(browser.images.isEmpty)
        XCTAssertEqual(browser.imageProblems, ["block|minecraft:oak_wall_sign": "Wall sign catalog unavailable"])

        browser.search = "no matching resource"
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertTrue(browser.images.isEmpty)
        XCTAssertTrue(browser.imageProblems.isEmpty)
    }

    func testFailedCardReachesIssuesAndStillRequiresAnExplicitChoice() async throws {
        let browser = try makeBrowser()
        browser.search = "oak_wall_sign"
        let log = IssueLog(directory: nil)
        var chosen: String?
        let host = NSHostingView(
            rootView: AnyView(
                ResourceBrowser(browser: browser, selected: "minecraft:apple", embedded: true, allows3DPreviews: false) {
                    chosen = $0.identifier
                }.environment(
                    \.resourceIconFailure,
                    { identifier, message in log.report("Unable to prepare \(identifier): \(message)", code: "resource.icon") }
                )
                .font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle())
                .padding(8).background(Appearance.paper).preferredColorScheme(.light).hoverHints()))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(x: 0, y: 0, width: 416, height: 320)
        defer { host.rootView = AnyView(EmptyView()) }
        await waitForLayout(host, until: Self.hasWarning, when: { browser.isCurrent && log.occurrenceCount == 1 })
        XCTAssertTrue(log.details.contains("minecraft:oak_wall_sign"))
        XCTAssertTrue(log.details.contains("Wall sign catalog unavailable"))
        XCTAssertTrue(browser.error.isEmpty)
        XCTAssertNil(chosen)
        let keys = try XCTUnwrap(descendants(host).compactMap { $0 as? ResourceBrowserKeyView }.first)
        for (text, code) in [("\u{f701}", UInt16(125)), ("\r", UInt16(36))] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            XCTAssertTrue(keys.handle?(event) == true)
            await waitForLayout(host)
        }
        XCTAssertEqual(chosen, "minecraft:oak_wall_sign")
        XCTAssertEqual(log.occurrenceCount, 1)
    }

    func testAnInternalCancellationStaysNeutralAndTheCatalogCanRetry() async {
        let calls = Mutex(0)
        let guide = ResourceGuide(entries: [
            .init(id: "minecraft:stone", name: "Stone", kinds: ["block"], description: "", tags: [], properties: [:])
        ])
        let browser = ResourceBrowserSession(
            materials: nil, kind: "block",
            fallbackGuide: {
                let attempt = calls.withLock {
                    $0 += 1
                    return $0
                }
                if attempt == 1 { throw CancellationError() }
                return guide
            }, waitForSearch: {})
        await browser.update()
        XCTAssertFalse(browser.loading)
        XCTAssertFalse(browser.isCurrent)
        XCTAssertTrue(browser.error.isEmpty)
        XCTAssertTrue(browser.imageProblems.isEmpty)
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.choices.map(\.identifier), ["minecraft:stone"])
        XCTAssertTrue(browser.error.isEmpty)
        XCTAssertTrue(browser.imageProblems.isEmpty)
    }

    private func makeBrowser() throws -> ResourceBrowserSession {
        let source = try TestResources.java1211Materials()
        let guide = ResourceGuide(entries: [
            .init(id: "minecraft:apple", name: "Apple", kinds: ["item"], description: "", tags: [], properties: [:]),
            .init(id: "minecraft:oak_wall_sign", name: "Oak Wall Sign", kinds: ["block"], description: "", tags: [], properties: [:]),
            .init(id: "example:unknown_entity", name: "Unknown entity", kinds: ["entity"], description: "", tags: [], properties: [:]),
        ])
        let materials = MaterialLibrary(
            textures: source.textures, layers: source.layers, models: source.models, objects: source.objects, guide: guide,
            blockCatalog: .failure(WorldError.invalid("Wall sign catalog unavailable")))
        return ResourceBrowserSession(materials: materials, kind: nil, guide: guide, waitForSearch: {})
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private static func hasWarning(_ bitmap: NSBitmapImageRep) -> Bool {
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.alphaComponent > 0.8, color.redComponent > 0.8,
                    color.greenComponent > 0.2, color.greenComponent < 0.8, color.blueComponent < 0.25
                {
                    return true
                }
            }
        }
        return false
    }
}
