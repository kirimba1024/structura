import AppKit
import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IntegerStepperTests: XCTestCase {
    func testCommonStepperChangesByOneAndStopsAtBothSignedBounds() async throws {
        let input = StepperInputFixture(ExactIntegerHost(value: 0, range: -2...2))
        defer { input.close() }
        await waitForLayout(input.host, when: { input.steppers.count == 1 && input.fields.first?.stringValue == "0" })
        let stepper = try XCTUnwrap(input.steppers.first)
        for value in [1, 2, 2] {
            try input.change(stepper, increasing: true)
            await waitForLayout(input.host, when: { input.fields.first?.stringValue == String(value) })
            XCTAssertEqual(input.fields.first?.stringValue, String(value))
        }
        for value in [1, 0, -1, -2, -2] {
            try input.change(stepper, increasing: false)
            await waitForLayout(input.host, when: { input.fields.first?.stringValue == String(value) })
            XCTAssertEqual(input.fields.first?.stringValue, String(value))
        }
    }

    func testStepperKeepsIntegersBeyondDoublePrecisionAndDoesNotOverflow() async throws {
        for initial in [9_007_199_254_740_993, Int.min, Int.max] {
            let input = StepperInputFixture(ExactIntegerHost(value: initial, range: Int.min...Int.max))
            await waitForLayout(input.host, when: { input.steppers.count == 1 && input.fields.first?.stringValue == String(initial) })
            let stepper = try XCTUnwrap(input.steppers.first)
            if initial == Int.max {
                try input.change(stepper, increasing: true)
                await waitForLayout(input.host, when: { input.fields.first?.stringValue == String(Int.max) })
                XCTAssertEqual(input.fields.first?.stringValue, String(Int.max))
                try input.change(stepper, increasing: false)
                await waitForLayout(input.host, when: { input.fields.first?.stringValue == String(Int.max - 1) })
                XCTAssertEqual(input.fields.first?.stringValue, String(Int.max - 1))
            } else {
                if initial == Int.min { try input.change(stepper, increasing: false) }
                try input.change(stepper, increasing: true)
                await waitForLayout(input.host, when: { input.fields.first?.stringValue == String(initial + 1) })
                XCTAssertEqual(input.fields.first?.stringValue, String(initial + 1))
                try input.change(stepper, increasing: false)
                await waitForLayout(input.host, when: { input.fields.first?.stringValue == String(initial) })
                XCTAssertEqual(input.fields.first?.stringValue, String(initial))
            }
            input.close()
        }
    }

    func testPaintAndTerrainArrowActionsAndTypedEvenWidthsReachTheSameSettings() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for terrain in [false, true] {
            session.choosePointerTool(terrain ? .terrain : .paint)
            editing.brushModel.brushWidth = 1
            editing.brushModel.brushHeight = 7
            editing.brushModel.terrainAmount = 1
            let view = terrain ? AnyView(TerrainBrushPanel(editing: editing)) : AnyView(PaintWorkspace(session: session, editing: editing, height: 600))
            let input = StepperInputFixture(view)
            await waitForLayout(input.host, when: { (try? input.stepper("Brush size")) != nil })
            let stepper = try input.stepper("Brush size")
            for (increase, expected) in [(true, 2), (true, 3), (false, 2)] {
                if increase { try input.change(stepper, increasing: true) } else { try input.change(stepper, increasing: false) }
                await waitForLayout(input.host, when: { editing.brushModel.brushWidth == expected })
                XCTAssertEqual(editing.brushSettings.width, expected)
                XCTAssertEqual(try input.field("Brush size").stringValue, String(expected))
                XCTAssertEqual(editing.brushModel.brushHeight, 7)
                XCTAssertEqual(editing.brushModel.terrainAmount, 1)
            }
            for width in [32, 2] {
                try await input.enter(String(width), title: "Brush size")
                await waitForLayout(
                    input.host, when: { editing.brushModel.brushWidth == width && (try? input.field("Brush size").stringValue) == String(width) })
                XCTAssertEqual(editing.brushSettings.width, width)
            }
            if terrain, let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                let bitmap = try XCTUnwrap(input.host.bitmapImageRepForCachingDisplay(in: input.host.bounds))
                input.host.cacheDisplay(in: input.host.bounds, to: bitmap)
                let directory = URL(fileURLWithPath: folder)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("brush-size-2.png"))
            }
            input.close()
        }
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testTerrainFillControlsKeepTheManualFieldWhileReplacingItsText() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        fixture.session.choosePointerTool(.terrain)
        let input = StepperInputFixture(TerrainBrushPanel(editing: editing))
        defer { input.close() }
        let title = "Resource name or ID"
        editing.brushModel.terrainAutomaticSubsoil = false
        editing.brushModel.terrainFill = "minecraft:stone"
        await waitForLayout(input.host, when: { (try? input.field(title).stringValue) == "minecraft:stone" })
        try await input.enter("", title: title)
        await waitForLayout(input.host, when: { (try? input.field(title).stringValue) == "" })
        XCTAssertEqual(try input.field(title).stringValue, "")
        XCTAssertFalse(editing.brushModel.terrainAutomaticSubsoil)
        try await input.enter("minecraft:dirt", title: title)
        await waitForLayout(input.host, when: { editing.brushModel.terrainFill == "minecraft:dirt" })
        XCTAssertEqual(editing.brushModel.terrainFill, "minecraft:dirt")

        let scenarios: [(TerrainOperation, TerrainLevelMode, Bool)] = [
            (.lower, .both, false), (.level, .cut, false), (.level, .fill, true), (.smooth, .both, true),
        ]
        for (operation, mode, showsFill) in scenarios {
            editing.brushModel.terrainOperation = operation
            editing.brushModel.terrainLevelMode = mode
            await waitForLayout(input.host, when: { (input.hint("Automatic subsoil") != nil) == showsFill })
            XCTAssertEqual(input.hint("Automatic subsoil") != nil, showsFill)
            XCTAssertEqual(input.hint(title) != nil, showsFill)
            XCTAssertNotNil(input.hint("Move with terrain"))
        }
        await fixture.session.shutdown()
    }

    func testLevelTargetInIsolateFollowsBoundsAndUndo() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        parent.editing?.selectDocument()
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let room = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        room.choosePointerTool(.terrain)
        editing.brushModel.terrainOperation = .level
        let input = StepperInputFixture(TerrainBrushPanel(editing: editing))
        defer { input.close() }
        let title = "Target height · Y"
        await waitForLayout(input.host, when: { (try? input.field(title).stringValue) == "7" })
        XCTAssertEqual(editing.terrainTargetRange, 0...7)
        XCTAssertTrue(input.hint(title)?.contains("Range: 0…7.") == true)
        try await input.enter("6", title: title)
        await waitForLayout(input.host, when: { editing.terrainTargetY == 6 })
        let stepper = try input.stepper(title)
        try input.change(stepper, increasing: true)
        await waitForLayout(input.host, when: { editing.brushModel.terrainTargetY == 7 })
        try input.change(stepper, increasing: true)
        XCTAssertEqual(editing.brushModel.terrainTargetY, 7)

        var ray = fixture.ray(6.5)
        ray.terrain = true
        editing.beginStroke(ray)
        await editing.waitForStroke()
        editing.releaseStroke()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        editing.apply()
        await editing.waitForAction()
        let raised = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(raised?.sections[0]?.state(6, 7, 2).name, "minecraft:stone")
        editing.undo()
        await editing.waitForAction()

        editing.prepareStructureBounds()
        await editing.waitForAction()
        let bounds = try XCTUnwrap(editing.currentStructureBounds?.bounds)
        let reduced = BlockSelection(bounds.lower, bounds.upper.replacing(.y, with: 5))
        editing.proposeStructureBounds(reduced, accepting: true)
        await editing.waitForAction()
        await waitForLayout(input.host, when: { input.hint(title)?.contains("Range: 0…5.") == true })
        XCTAssertEqual(editing.terrainTargetRange, 0...5)
        XCTAssertTrue(input.hint(title)?.contains("Range: 0…5.") == true)
        XCTAssertEqual(editing.terrainTargetProblem, "Target height must be within 0…5 blocks.")
        XCTAssertEqual(try input.field(title).stringValue, "7")
        editing.beginStroke(ray)
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertEqual(editing.statusModel.actionError, editing.terrainTargetProblem)

        editing.undo()
        await editing.waitForAction()
        await waitForLayout(input.host, when: { input.hint(title)?.contains("Range: 0…7.") == true })
        XCTAssertTrue(input.hint(title)?.contains("Range: 0…7.") == true)
        XCTAssertEqual(editing.terrainTargetRange, 0...7)
        XCTAssertEqual(editing.terrainTargetY, 7)
        XCTAssertNil(editing.terrainTargetProblem)
        await parent.shutdown()
    }

    func testEraseTypedWidthIsExactAndIndependentOfCylinderHeight() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        fixture.session.choosePointerTool(.erase)
        editing.brushModel.brushShape = .cylinder
        editing.brushModel.brushHeight = 5
        let input = StepperInputFixture(PointerTools(editing: editing, session: fixture.session))
        defer { input.close() }
        await waitForLayout(input.host, when: { (try? input.field("Brush size")) != nil })
        try await input.enter("4", title: "Brush size")
        await waitForLayout(input.host, when: { editing.brushModel.brushWidth == 4 && (try? input.field("Brush size").stringValue) == "4" })
        XCTAssertEqual(editing.brushSettings.width, 4)
        XCTAssertEqual(editing.brushSettings.height, 5)
        XCTAssertEqual(editing.brushSettings.offsets.count, 60)
        await fixture.session.shutdown()
    }
}

private struct ExactIntegerHost: View {
    @State var value: Int
    let range: ClosedRange<Int>
    var body: some View { PixelIntegerStepper("Count", value: $value, range: range, detail: "A whole number.") }
}

@MainActor private final class StepperInputFixture {
    let host: NSHostingView<AnyView>
    private let window: StepperInputWindow

    init(_ view: some View) {
        host = NSHostingView(
            rootView: AnyView(view.font(Appearance.body).hoverHints().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)))
        host.frame.size = CGSize(width: 320, height: 640)
        window = StepperInputWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
    }

    var steppers: [NSStepper] { descendants(host).compactMap { $0 as? NSStepper } }
    var fields: [NSTextField] { descendants(host).compactMap { $0 as? NSTextField }.filter(\.isEditable) }

    func hint(_ title: String) -> String? {
        descendants(host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }.first { $0.hasPrefix(title + "\n") }
    }

    func change(_ stepper: NSStepper, increasing: Bool) throws {
        guard stepper.isEnabled else { return }
        let value = stepper.doubleValue + (increasing ? stepper.increment : -stepper.increment)
        guard value >= stepper.minValue, value <= stepper.maxValue else { return }
        stepper.doubleValue = value
        XCTAssertTrue(stepper.sendAction(try XCTUnwrap(stepper.action), to: stepper.target))
    }

    func field(_ title: String) throws -> NSTextField {
        let targets = descendants(host).compactMap { $0 as? HoverHintTarget }.filter { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }
        return try XCTUnwrap(
            fields.first { field in
                let bounds = field.convert(field.bounds, to: host)
                return targets.contains { $0.convert($0.bounds, to: host).contains(CGPoint(x: bounds.midX, y: bounds.midY)) }
            })
    }

    func stepper(_ title: String) throws -> NSStepper {
        let targets = descendants(host).compactMap { $0 as? HoverHintTarget }.filter { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }
        return try XCTUnwrap(
            steppers.first { stepper in
                let rect = stepper.convert(stepper.bounds, to: host)
                return targets.contains { $0.convert($0.bounds, to: host).contains(CGPoint(x: rect.midX, y: rect.midY)) }
            })
    }

    func enter(_ value: String, title: String) async throws {
        let field = try field(title)
        XCTAssertTrue(window.makeFirstResponder(field))
        await waitForLayout(host, when: { field.currentEditor() != nil })
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText(value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        XCTAssertTrue(window.makeFirstResponder(nil))
    }

    func close() {
        XCTAssertFalse(window.isVisible)
        window.contentView = nil
        window.close()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}

@MainActor private final class StepperInputWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
