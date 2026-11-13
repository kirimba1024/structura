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

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func fields(_ view: NSView) -> [NSTextField] { descendants(view).compactMap { $0 as? NSTextField }.filter(\.isEditable) }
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
