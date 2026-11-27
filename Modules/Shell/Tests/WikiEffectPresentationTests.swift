import Analysis
import AppKit
import Assets
import DataUI
import Editing
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class WikiEffectPresentationTests: XCTestCase {
    func testEffectArticlesRenderTheirNativeColoredPixelsAtBothScalesWithoutAnEmptyModelCard() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let materials = try TestResources.java1211Materials()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.exportMaterials = materials
        let bytes = try Data(contentsOf: fixture.file)
        let history = editing.statusModel.history
        let revision = editing.documentRevision
        for identifier in ["minecraft:poison", "minecraft:regeneration"] {
            let entry = try XCTUnwrap(materials.guide?.entry(identifier))
            let native = try XCTUnwrap(ResourcePreview.catalog(identifier, kind: "effect", materials: materials, dataVersion: MinecraftTarget.dataVersion))
            session.openWiki()
            session.wiki.open(.resource(entry, kind: "effect"))
            let host = host(WikiWorkspace(session: session, editing: editing, height: 500))
            var visible = false
            for _ in 0..<100 {
                host.layoutSubtreeIfNeeded()
                if nativePixels(try capture(host, scale: 1), matching: native) > 16 {
                    visible = true
                    break
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(visible, identifier)
            XCTAssertNotNil(session.wiki.article)
            XCTAssertLessThanOrEqual(host.fittingSize.height, 500, "The prepared article must scroll within its panel")
            host.frame.size.height = host.fittingSize.height
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(session.wiki.entryKind, "effect")
            XCTAssertEqual(
                targets(host).filter {
                    $0.accessibilityHelp()?.hasPrefix(entry.name + " icon\n") == true
                }.count, 1)
            XCTAssertFalse(targets(host).contains { $0.accessibilityHelp()?.contains("3D model\n") == true })
            for scale in [1, 2] {
                let image = try capture(host, scale: scale)
                XCTAssertGreaterThan(nativePixels(image, matching: native), 16 * scale * scale)
                if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    let name = identifier.split(separator: ":").last!
                    try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("wiki-\(name)-\(scale)x.png"))
                }
            }
        }
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testWitherEffectKeepsItsTypedArticleWhenReturningFromTheCreature() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let materials = try TestResources.java1211Materials()
        editing.exportMaterials = materials
        let entry = try XCTUnwrap(materials.guide?.entry("minecraft:wither"))
        session.openWiki()
        session.wiki.open(.resource(entry, kind: "effect"))
        session.wiki.open(.resource(entry, kind: "entity"))
        let view = host(WikiWorkspace(session: session, editing: editing, height: 500))
        await waitForLayout(
            view,
            when: {
                session.wiki.article?.resource?.kind == .entity && !session.wiki.loading
                    && self.targets(view).contains { $0.accessibilityHelp()?.contains("3D model\n") == true }
            })
        XCTAssertTrue(targets(view).contains { $0.accessibilityHelp()?.contains("3D model\n") == true })
        XCTAssertTrue(session.wiki.goBack())
        await waitForLayout(
            view,
            when: {
                session.wiki.article?.resource?.kind == .effect && !session.wiki.loading
                    && !self.targets(view).contains { $0.accessibilityHelp()?.contains("3D model\n") == true }
            })
        XCTAssertEqual(session.wiki.entryKind, "effect")
        XCTAssertEqual(session.wiki.entryID, entry.id)
        XCTAssertEqual(session.wiki.article?.resource?.kind, .effect)
        XCTAssertFalse(targets(view).contains { $0.accessibilityHelp()?.contains("3D model\n") == true })
        await session.shutdown()
    }

    private func host(_ content: some View) -> NSHostingView<AnyView> {
        let view = NSHostingView(
            rootView: AnyView(
                content.font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper).preferredColorScheme(.light).hoverHints()))
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
        view.layoutSubtreeIfNeeded()
        return view
    }
    private func targets(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets) }
    private func capture(_ view: NSView, scale: Int) throws -> NSBitmapImageRep {
        let image = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        image.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: image)
        return image
    }
    private func nativePixels(_ image: NSBitmapImageRep, matching native: RasterImage) -> Int {
        let colors = Set(
            stride(from: 0, to: native.pixels.count, by: 4).compactMap { index -> [Int]? in
                let rgb = (0..<3).map { Int(native.pixels[index + $0]) }
                return native.pixels[index + 3] == 255 && rgb.max()! - rgb.min()! > 40 && rgb.max()! > 100 ? rgb : nil
            })
        var count = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let rgb = [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
                if colors.contains(where: { zip($0, rgb).allSatisfy { abs($0 - $1) <= 12 } }) { count += 1 }
            }
        }
        return count
    }
}
