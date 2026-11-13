import AppKit
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NumericControlMeaningTests: XCTestCase {
    func testIntegerFieldAndStepperKeepOneMatchingAxisRangeAndPurposeHint() async throws {
        let host = NSHostingView(rootView: NumericMeaningHost())
        host.frame.size = CGSize(width: 220, height: 80)
        await waitForLayout(host, when: { self.fields(host).count == 2 })
        let fields = fields(host)
        let hints = descendants(host).compactMap { $0 as? HoverHintTarget }
        for field in fields {
            let rect = field.convert(field.bounds, to: host)
            let matching = hints.filter { $0.convert($0.bounds, to: host).contains(CGPoint(x: rect.midX, y: rect.midY)) }
            XCTAssertEqual(matching.count, 1)
            let hint = try XCTUnwrap(matching.first?.accessibilityHelp())
            XCTAssertTrue(hint.hasPrefix("Layer offset · Y\n"), hint)
            XCTAssertTrue(hint.contains("Range: -4…8."), hint)
            XCTAssertTrue(hint.contains("Move the selected layer in whole blocks."), hint)
            XCTAssertEqual(field.stringValue, "2")
            XCTAssertTrue(host.bounds.contains(rect))
        }
        let stepperHints = hints.compactMap { $0.accessibilityHelp() }.filter { $0.hasPrefix("Layer offset · Y\n") }
        XCTAssertEqual(stepperHints.count, 3)
        XCTAssertTrue(stepperHints.allSatisfy { $0.contains("Range: -4…8.") })
    }

    func testRotationAxisPairsStayTogetherAtNarrowPanelWidths() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 1, z: 2)))
        await editing.waitForSelection()
        for width in [CGFloat(172), 236] {
            let host = NSHostingView(rootView: BlockRotationPanel(editing: editing, compact: true))
            host.frame.size = CGSize(width: width, height: 160)
            await waitForLayout(host)
            let hints = descendants(host).compactMap { $0 as? HoverHintTarget }
            for axis in ["X", "Y", "Z"] {
                let negative = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Rotate −90° around " + axis + "\n") == true })
                let positive = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Rotate +90° around " + axis + "\n") == true })
                let left = negative.convert(negative.bounds, to: host)
                let right = positive.convert(positive.bounds, to: host)
                XCTAssertEqual(left.midY, right.midY, accuracy: 0.5)
                XCTAssertGreaterThan(right.minX, left.maxX)
                XCTAssertLessThanOrEqual(right.minX - left.maxX, Appearance.grid + 0.5)
                XCTAssertTrue(host.bounds.contains(left))
                XCTAssertTrue(host.bounds.contains(right))
            }
        }
        await fixture.session.shutdown()
    }

    func testCoordinateFieldsExposeAxesLimitsAndUnitsAtPanelWidth() async throws {
        let host = NSHostingView(rootView: DecimalCoordinateHost())
        host.frame.size = CGSize(width: 304, height: 80)
        await waitForLayout(host, when: { self.fields(host).count == 3 })
        let hints = descendants(host).compactMap { $0 as? HoverHintTarget }
        for field in fields(host) {
            let rect = field.convert(field.bounds, to: host)
            let hint = try XCTUnwrap(hints.first { $0.convert($0.bounds, to: host).contains(CGPoint(x: rect.midX, y: rect.midY)) })
            let help = try XCTUnwrap(hint.accessibilityHelp())
            XCTAssertTrue(help.contains("blocks"), help)
            XCTAssertTrue(host.bounds.contains(rect))
            if help.hasPrefix("Position · Y\n") {
                XCTAssertTrue(help.contains("-2048"), help)
                XCTAssertTrue(help.contains("≤ value < 2048"), help)
            } else {
                XCTAssertTrue(help.contains("-30000000…30000000"), help)
            }
        }
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let image = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 608, pixelsHigh: 160, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            image.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: image)
            let directory = URL(fileURLWithPath: folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("coordinate-fields.png"))
        }
    }

    func testDecimalFieldNamesIncludedAndExcludedUpperBounds() async throws {
        let host = NSHostingView(rootView: DecimalBoundaryHost())
        host.frame.size = CGSize(width: 220, height: 80)
        await waitForLayout(host, when: { self.fields(host).count == 2 })
        let hints = descendants(host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
        XCTAssertEqual(hints.filter { $0.contains("Range: -2…3.") }.count, 1)
        XCTAssertEqual(hints.filter { $0.contains("Range: -2 ≤ value < 3.") }.count, 1)
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func fields(_ view: NSView) -> [NSTextField] { descendants(view).compactMap { $0 as? NSTextField }.filter(\.isEditable) }
}

private struct DecimalCoordinateHost: View {
    var body: some View {
        HStack(spacing: Appearance.grid) {
            ForEach(BlockAxis.allCases, id: \.self) { axis in
                EditingCoordinateField(title: "Position", value: .constant(-0.125), axis: axis, detail: "Position in blocks. Decimal values are preserved.")
            }
        }
    }
}

private struct DecimalBoundaryHost: View {
    var body: some View {
        VStack(spacing: Appearance.grid) {
            PixelDecimalField("Closed range", value: .constant(1.25), range: -2...3, detail: "Exact fractional value.")
            PixelDecimalField("Open upper bound", value: .constant(1.25), range: -2..<3, detail: "Exact fractional value.")
        }
    }
}

private struct NumericMeaningHost: View {
    @State private var value = 2
    var body: some View {
        VStack(spacing: Appearance.grid) {
            PixelIntegerField("Layer offset", value: $value, range: -4...8, axis: 1, detail: "Move the selected layer in whole blocks.")
            PixelIntegerStepper("Layer offset", value: $value, range: -4...8, axis: 1, detail: "Move the selected layer in whole blocks.")
        }
    }
}
