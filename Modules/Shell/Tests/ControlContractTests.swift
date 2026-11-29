import DataUI
import Editing
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class ControlContractTests: XCTestCase {
    func testNativeDisclosureHonorsItsBindingWhileSectionsRemainVisible() async throws {
        let state = DisclosureValues()
        let host = NSHostingView(
            rootView: VStack(alignment: .leading) {
                Section("Persistent") { Text("Persistent value").hoverHint("Persistent value") }
                DisclosureGroup("Optional fields", isExpanded: Binding(get: { state.expanded }, set: { state.expanded = $0 })) {
                    Text("Optional value").hoverHint("Optional value")
                }
            }.frame(width: 320).padding(8))
        host.frame.size = CGSize(width: 340, height: 180)
        for expanded in [false, true, false, true] {
            state.expanded = expanded
            await waitForLayout(
                host,
                when: {
                    let visible = self.hints(in: host).filter { $0.visibleRect.height > 0 }.compactMap { $0.accessibilityHelp() }
                    return visible.contains("Persistent value") && visible.contains("Optional value") == expanded
                })
            XCTAssertTrue(hints(in: host).contains { $0.accessibilityHelp() == "Persistent value" && $0.visibleRect.height > 0 })
            XCTAssertEqual(hints(in: host).contains { $0.accessibilityHelp() == "Optional value" && $0.visibleRect.height > 0 }, expanded)
        }
    }

    func testGroupUnavailabilityReachesHintsAndClearsWithoutMovingControls() async throws {
        let local = "Choose an item first"
        let inherited = "Wait for the inventory update to finish"
        var original: [String: CGRect]?
        for (index, reason) in [nil, inherited, nil].enumerated() {
            let copyHint = "Copy\nCopy this item.\nUnavailable: " + (reason ?? local)
            let disabledHint = reason.map { "\nUnavailable: " + $0 } ?? ""
            let gridHint = "Grid\nShow the grid." + disabledHint
            let categoryHint = "Category · All" + disabledHint
            let host = try await layout(
                HStack(spacing: 4) {
                    IconActionButton("doc.on.doc", title: "Copy", detail: "Copy this item.", disabledReason: local) {}
                    Toggle("Grid", isOn: .constant(true)).hoverHint("Grid\nShow the grid.")
                    PixelPicker(title: "Category", selection: .constant("All"), values: ["All", "Blocks"], label: { $0 })
                        .frame(width: 100)
                }.disabled(reason: reason), size: CGSize(width: 320, height: 28), name: "control-availability-\(index)",
                when: { host in
                    let visible = self.hints(in: host).compactMap { $0.accessibilityHelp() }
                    return [copyHint, gridHint, categoryHint].allSatisfy(visible.contains)
                }
            )
            let targets = hints(in: host)
            let copy = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Copy\n") == true })
            let grid = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Grid\n") == true })
            let category = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Category · All") == true })
            XCTAssertEqual(copy.accessibilityHelp(), copyHint)
            XCTAssertEqual(grid.accessibilityHelp(), gridHint)
            XCTAssertEqual(category.accessibilityHelp(), categoryHint)
            let frames = ["Copy": copy, "Grid": grid, "Category": category].mapValues { $0.convert($0.bounds, to: host) }
            if let original { XCTAssertEqual(frames, original) } else { original = frames }
        }
    }

    func testNativeToggleStatesKeepTheirSizeAndVisibleLabels() async throws {
        var unselected: [String: Data] = [:]
        for selected in [false, true] {
            for enabled in [false, true] {
                let view = Toggle("Grid", isOn: .constant(selected)).toggleStyle(PixelToggleStyle()).disabled(!enabled)
                    .frame(width: 160, height: Appearance.controlHeight, alignment: .leading).background(Appearance.paper)
                for scale in [CGFloat(1), CGFloat(2)] {
                    let host = try await layout(view, size: CGSize(width: 160, height: Appearance.controlHeight), name: "native-toggle")
                    let bitmap = try XCTUnwrap(
                        NSBitmapImageRep(
                            bitmapDataPlanes: nil, pixelsWide: Int(160 * scale), pixelsHigh: Int(Appearance.controlHeight * scale),
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                            bytesPerRow: 0, bitsPerPixel: 0))
                    bitmap.size = host.bounds.size
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let image = try XCTUnwrap(bitmap.cgImage)
                    XCTAssertEqual(image.width, Int(160 * scale))
                    XCTAssertEqual(image.height, Int(Appearance.controlHeight * scale))
                    XCTAssertGreaterThan(try visibleLabelPixels(in: bitmap, scale: scale), 20)
                    let key = "\(enabled)-\(Int(scale))"
                    let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
                    if selected {
                        XCTAssertNotEqual(bytes, try XCTUnwrap(unselected[key]))
                    } else {
                        unselected[key] = bytes
                    }
                    try save(bitmap, name: "toggle-\(selected)-\(enabled)-\(Int(scale))x")
                }
            }
        }
    }

    func testItemCopyKeepsItsActionsAndVisibleRefusalInTheCompactForm() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        let input = draft.value.text
        let refusal = "The item quantity is invalid. Enter a whole number and try again; your input is kept."
        let titles = ["Close item copy", "Validate copy", "Place in structure"]
        for size in [CGSize(width: 320, height: 480), CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            for failed in [false, true] {
                draft.failure = failed ? refusal : nil
                let host = try await layout(
                    TemplateFieldsPanel(session: session, editing: editing, individual: individual),
                    size: size, name: "item-copy-feedback-\(Int(size.width))-\(failed)",
                    when: { host in
                        let visible = self.hints(in: host).compactMap { $0.accessibilityHelp() }
                        return titles.allSatisfy { title in visible.contains { $0.hasPrefix(title + "\n") } }
                            && (!failed || visible.contains { $0.contains(refusal) })
                    })
                let targets = hints(in: host)
                for title in titles {
                    let target = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }, title)
                    XCTAssertTrue(host.bounds.contains(target.convert(target.bounds, to: host)), title)
                    XCTAssertGreaterThan(target.visibleRect.height, 10, title)
                }
                if failed {
                    let feedback = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.contains(refusal) == true })
                    XCTAssertGreaterThan(feedback.visibleRect.height, 10)
                    XCTAssertLessThanOrEqual(feedback.bounds.height, Appearance.controlHeight)
                }
                XCTAssertEqual(draft.value.text, input)
                XCTAssertTrue(individual.draft === draft)
                XCTAssertNil(editing.preview)
                XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            }
        }
        await session.shutdown()
    }

    private func layout<Content: View>(
        _ content: Content, size: CGSize, name: String, when ready: (@MainActor (NSView) -> Bool)? = nil
    ) async throws -> NSView {
        let host = NSHostingView(
            rootView: content.font(Appearance.body).foregroundStyle(Appearance.ink)
                .preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle())
                .hoverHints())
        host.appearance = NSAppearance(named: .aqua)
        host.frame.size = size
        await waitForLayout(host, when: { ready?(host) ?? true })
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

    private func visibleLabelPixels(in bitmap: NSBitmapImageRep, scale: CGFloat) throws -> Int {
        let background = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide - 1, y: 0)?.usingColorSpace(.sRGB))
        var count = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in Int(28 * scale)..<bitmap.pixelsWide {
                let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                if max(
                    abs(pixel.redComponent - background.redComponent), abs(pixel.greenComponent - background.greenComponent),
                    abs(pixel.blueComponent - background.blueComponent)) > 0.12
                {
                    count += 1
                }
            }
        }
        return count
    }

    private func save(_ bitmap: NSBitmapImageRep, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}

@MainActor @Observable private final class DisclosureValues {
    var expanded = false
}
