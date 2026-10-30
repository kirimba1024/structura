import CoreText
import DataUI
import Editing
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class ControlContractTests: XCTestCase {
    func testGroupUnavailabilityReachesHintsAndClearsWithoutMovingControls() async throws {
        let local = "Choose an item first"
        let inherited = "Wait for the inventory update to finish"
        var original: [String: CGRect]?
        for (index, reason) in [nil, inherited, nil].enumerated() {
            let host = try await layout(
                HStack(spacing: 4) {
                    IconActionButton("doc.on.doc", title: "Copy", detail: "Copy this item.", disabledReason: local) {}
                    Toggle("Grid", isOn: .constant(true)).hoverHint("Grid\nShow the grid.")
                    PixelPicker(title: "Category", selection: .constant("All"), values: ["All", "Blocks"], label: { $0 })
                        .frame(width: 100)
                }.disabled(reason: reason), size: CGSize(width: 320, height: 28), name: "control-availability-\(index)"
            )
            let targets = hints(in: host)
            let copy = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Copy\n") == true })
            let grid = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Grid\n") == true })
            let category = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Category · All") == true })
            XCTAssertEqual(copy.accessibilityHelp(), "Copy\nCopy this item.\nUnavailable: " + (reason ?? local))
            XCTAssertEqual(grid.accessibilityHelp(), "Grid\nShow the grid." + (reason.map { "\nUnavailable: " + $0 } ?? ""))
            XCTAssertEqual(category.accessibilityHelp(), "Category · All" + (reason.map { "\nUnavailable: " + $0 } ?? ""))
            let frames = ["Copy": copy, "Grid": grid, "Category": category].mapValues { $0.convert($0.bounds, to: host) }
            if let original { XCTAssertEqual(frames, original) } else { original = frames }
        }
    }

    func testToggleSelectionAndDisabledStateKeepTheirSizeAndReadableColors() throws {
        registerFont()
        for selected in [false, true] {
            for enabled in [false, true] {
                let view = Toggle("Grid", isOn: .constant(selected)).toggleStyle(PixelToggleStyle()).disabled(!enabled)
                    .frame(width: 160, height: Appearance.controlHeight, alignment: .leading).background(Appearance.paper)
                for scale in [CGFloat(1), CGFloat(2)] {
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = scale
                    let image = try XCTUnwrap(renderer.cgImage)
                    XCTAssertEqual(image.width, Int(160 * scale))
                    XCTAssertEqual(image.height, Int(Appearance.controlHeight * scale))
                    let bitmap = NSBitmapImageRep(cgImage: image)
                    let ink = try XCTUnwrap(NSColor(enabled ? Appearance.ink : Appearance.secondaryInk).usingColorSpace(.sRGB))
                    XCTAssertGreaterThan(try pixels(in: image, matching: ink), 20)
                    if selected {
                        let highlight = try XCTUnwrap(NSColor(Appearance.highlight).usingColorSpace(.sRGB))
                        XCTAssertGreaterThan(try pixels(in: image, matching: highlight), 20)
                    }
                    try save(bitmap, name: "toggle-\(selected)-\(enabled)-\(Int(scale))x")
                }
            }
        }
    }

    func testIndividualFeedbackUsesTheHeaderAndLeavesActionsAtTheBottom() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        XCTAssertNotNil(individual.draft)
        let messages = ["", "Preparing preview…", "The item quantity is invalid. Enter a whole number and try again; your input is kept.", "Preview updated"]
        for size in [CGSize(width: 320, height: 480), CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            var original: [String: CGRect]?
            for (index, message) in messages.enumerated() {
                individual.message = message
                let host = try await layout(
                    IndividualWorkspace(session: session, editing: editing, individual: individual), size: size,
                    name: "individual-feedback-\(Int(size.width))-\(index)"
                )
                let targets = hints(in: host)
                var frames: [String: CGRect] = [:]
                for title in ["Back to scene", "Browse individuals", "Edit properties", "Update preview", "Place in structure"] {
                    let target = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix(title) == true }, title)
                    let frame = target.convert(target.bounds, to: host)
                    XCTAssertGreaterThanOrEqual(frame.minX, 7.5)
                    XCTAssertLessThanOrEqual(frame.maxX, size.width - 7.5)
                    frames[title] = frame
                }
                XCTAssertEqual(try XCTUnwrap(frames["Update preview"]).maxY, size.height - 8 - Appearance.grid, accuracy: 0.5)
                XCTAssertEqual(try XCTUnwrap(frames["Place in structure"]).maxY, size.height - 8 - Appearance.grid, accuracy: 0.5)
                if let original { XCTAssertEqual(frames, original) } else { original = frames }
                if !message.isEmpty {
                    let feedback = try XCTUnwrap(targets.first { $0.accessibilityHelp() == message })
                    let frame = feedback.convert(feedback.bounds, to: host)
                    XCTAssertLessThanOrEqual(frame.maxY, 48)
                    XCTAssertLessThanOrEqual(frame.height, Appearance.controlHeight)
                    XCTAssertGreaterThan(frame.width, 30)
                }
            }
        }
        await session.shutdown()
    }

    private func layout<Content: View>(_ content: Content, size: CGSize, name: String) async throws -> NSView {
        registerFont()
        let host = NSHostingView(
            rootView: content.font(Appearance.body).foregroundStyle(Appearance.ink)
                .preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle())
                .disclosureGroupStyle(PixelDisclosureStyle()).hoverHints())
        host.appearance = NSAppearance(named: .aqua)
        host.frame.size = size
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        if ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] != nil {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try save(bitmap, name: name)
        }
        return host
    }

    private func hints(in view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap { hints(in: $0) }
    }

    private func pixels(in image: CGImage, matching color: NSColor) throws -> Int {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))
        let pixels = try XCTUnwrap(context.data).bindMemory(to: UInt8.self, capacity: context.bytesPerRow * image.height)
        var count = 0
        for y in 0..<image.height {
            for x in 0..<image.width {
                let offset = y * context.bytesPerRow + x * 4
                if abs(CGFloat(pixels[offset]) / 255 - color.redComponent) < 0.03,
                    abs(CGFloat(pixels[offset + 1]) / 255 - color.greenComponent) < 0.03,
                    abs(CGFloat(pixels[offset + 2]) / 255 - color.blueComponent) < 0.03
                {
                    count += 1
                }
            }
        }
        return count
    }

    private func registerFont() {
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        }
    }

    private func save(_ bitmap: NSBitmapImageRep, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
