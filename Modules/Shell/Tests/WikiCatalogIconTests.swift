import Analysis
import Assets
import CoreGraphics
import DataUI
import Foundation
import Meshing
import Minecraft
import TestSupport
import XCTest

@MainActor final class WikiCatalogIconTests: XCTestCase {
    func testTypedCatalogEntriesLoadTheirOwnGameImagesInsteadOfItemLookups() async throws {
        let materials = try TestResources.java1211Materials()
        for (kind, identifier) in [("entity", "minecraft:cow"), ("effect", "minecraft:strength"), ("item", "minecraft:stone")] {
            let browser = ResourceBrowserSession(materials: materials, kind: kind, waitForSearch: {})
            browser.search = identifier
            await browser.update()
            XCTAssertEqual(browser.content?.choices.first?.kind, kind)
            let expected = try XCTUnwrap(ResourcePreview.catalog(identifier, kind: kind, materials: materials, dataVersion: MinecraftTarget.dataVersion))
            try compare(try XCTUnwrap(browser.images[identifier]), expected: expected)
        }
    }

    func testEveryStatusEffectPageKeepsVisibleClientPixelsWithTheModelToggleOnOrOff() async throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let expected = Set(guide.entries.filter { $0.kinds.contains("effect") }.map(\.id))
        XCTAssertGreaterThan(expected.count, 30)
        for models in [false, true] {
            let browser = ResourceBrowserSession(materials: materials, kind: "effect", waitForSearch: {})
            browser.models = models
            await browser.update()
            var seen = Set<String>()
            while let content = browser.content {
                XCTAssertTrue(browser.isCurrent)
                XCTAssertEqual(content.kind, "effect")
                for choice in content.choices {
                    XCTAssertEqual(choice.kind, "effect")
                    seen.insert(choice.identifier)
                    let icon = try XCTUnwrap(
                        ResourcePreview.catalog(choice.identifier, kind: "effect", materials: materials, dataVersion: MinecraftTarget.dataVersion))
                    XCTAssertTrue(stride(from: 3, to: icon.pixels.count, by: 4).contains { icon.pixels[$0] > 0 }, choice.identifier)
                    try compare(try XCTUnwrap(browser.images[choice.identifier], choice.identifier), expected: icon)
                }
                if content.index + 1 >= content.count { break }
                browser.turnPage(1)
                await browser.update()
            }
            XCTAssertEqual(seen, expected)
        }
    }

    func testWitherEffectAndCreatureDoNotShareTheSameBrowserImage() async throws {
        let materials = try TestResources.java1211Materials()
        var images: [Data] = []
        for kind in ["effect", "entity"] {
            let browser = ResourceBrowserSession(materials: materials, kind: kind, waitForSearch: {})
            browser.search = "minecraft:wither"
            await browser.update()
            let choice = try XCTUnwrap(browser.content?.choices.first { $0.identifier == "minecraft:wither" })
            XCTAssertEqual(choice.kind, kind)
            let image = try XCTUnwrap(browser.images[choice.identifier])
            images.append(try XCTUnwrap(image.dataProvider?.data) as Data)
        }
        XCTAssertNotEqual(images.first, images.last)
    }

    private func compare(_ image: CGImage, expected: RasterImage) throws {
        XCTAssertEqual(image.width, expected.width)
        XCTAssertEqual(image.height, expected.height)
        XCTAssertEqual(try XCTUnwrap(image.dataProvider?.data) as Data, Data(expected.pixels))
    }
}
