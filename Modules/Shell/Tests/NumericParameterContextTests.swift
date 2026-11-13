import AppKit
import DataEditing
import DataUI
import Document
import Editing
import Formats
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NumericParameterContextTests: XCTestCase {
    private var windows: [NSWindow] = []

    func testParameterFormsNameTheirQuantitiesAndExposeTheirActualRanges() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        editing.select(BlockSelection(.zero, .init(x: 3, y: 3, z: 3)))
        await editing.waitForSelection()
        editing.generationModel.profile.glassLayers = 2
        for generator in [StructureGenerator.ground, .dome] {
            editing.generationModel.selectedGenerator = generator
            let expected =
                generator == .ground
                ? ["Generation seed", "Rim", "Clearance", "Depth", "Bulge", "Soil"]
                : ["Generation seed", "Rim", "Clearance", "Terrain reach", "Glass", "Layers", "Gap"]
            _ = try await verify(
                StructureGenerationPanel(editing: editing, maximumHeight: 560), name: generator.rawValue, titles: expected, count: expected.count,
                width: 320)
        }
        for operation in [BrushOperation.raise, .level] {
            editing.brushModel.brushOperation = operation
            _ = try await verify(
                TerrainBrushPanel(editing: editing), name: operation.rawValue,
                titles: ["Brush size", operation == .level ? "Target height" : "Height change"], count: 2)
        }
        editing.selectionModel.shape = .hollow
        _ = try await verify(SelectionMaskPanel(editing: editing), name: "selection", titles: ["Selection layers"], count: 1)
        _ = try await verify(
            BlockMixturePanel(
                identifier: .constant("minecraft:stone"), expression: .constant("3 * stone; 1 * dirt"), seed: .constant(17),
                gradient: .constant("Random"), materials: nil), name: "mixture", titles: ["Material share", "Mixture seed"], count: 3)
        _ = try await verify(
            BlockConditionsPanel(expression: .constant("y=-2..8"), materials: nil, height: -64...319), name: "condition",
            titles: ["Minimum height", "Maximum height"], count: 2)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await fixture.session.shutdown()
    }

    func testPropertiesShowOwnedNumericRulesAndKeepTypedSourceAndPendingText() async throws {
        defer { closeHosts() }
        let text = "{Health:20f,Age:-1200,foodLevel:4s,SpawnCount:2s,SpawnRange:4s,Pos:[-0.125d,1.25d,5d],Foreign:9007199254740993L}"
        let input = NBTPropertiesInputSession()
        await input.refresh(text, dataVersion: 3955)
        let original = input.snapshot
        let host = try await verify(
            NBTPropertiesPanel(text: .constant(text), input: input, dataVersion: 3955, scrolls: false), name: "properties",
            titles: ["Health", "Age", "Food", "Creatures per spawn", "Spawn radius", "Position"], count: 8, requiresRangePrefix: false)
        let helps = hints(host).compactMap { $0.accessibilityHelp() }
        XCTAssertTrue(helps.contains { $0.hasPrefix("Health\n") && $0.contains("Minimum: 0.") && $0.contains("Unit: HP.") })
        XCTAssertTrue(helps.contains { $0.hasPrefix("Age\n") && $0.contains("Unit: ticks.") })
        XCTAssertTrue(helps.contains { $0.hasPrefix("Position · Y\n") && $0.contains("≤ value < 2048") && $0.contains("blocks") })
        XCTAssertEqual(input.snapshot, original)
        XCTAssertFalse(input.hasChanges)
        var coordinates = ["-", "1.25", "30000001"]
        let destination = try await verify(
            PositionTextFields(
                title: "Destination", values: { axis in Binding(get: { coordinates[axis] }, set: { coordinates[axis] = $0 }) },
                detail: { NBTFieldRule.player([.key("Pos"), .index($0)])!.hint + " blocks. Apply move validates the destination." }),
            name: "player-destination", titles: ["Destination"], count: 3, requiresRangePrefix: false)
        let values = fields(destination).map(\.stringValue)
        XCTAssertEqual(Set(values), Set(coordinates))
        XCTAssertThrowsError(try PlayerSupport.destination(x: coordinates[0], y: coordinates[1], z: coordinates[2], dimension: "minecraft:overworld"))
        XCTAssertEqual(coordinates, ["-", "1.25", "30000001"])
    }

    func testRotationHintsUseTheSelectedCreaturesRangeAndKeepDegreeUnits() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        XCTAssertTrue(session.entityTransform.supportsPitch(in: session))
        let host = try await verify(
            EntityTransformPanel(session: session, compact: true), name: "rotation", titles: ["Position", "Body facing", "Head tilt"], count: 5,
            requiresRangePrefix: false)
        let helps = hints(host).compactMap { $0.accessibilityHelp() }
        XCTAssertTrue(
            helps.contains { $0.hasPrefix("Head tilt") && $0.contains(session.entityTransform.headTiltDetail(in: session)) && $0.contains("degrees") })
        XCTAssertTrue(helps.contains { $0.hasPrefix("Body facing") && $0.contains("360°") && $0.contains("degrees") })
        let separate = try await verify(
            RotationValuesPanel(
                axes: [0], values: { _ in .constant(0) }, detail: { _ in session.entityTransform.headTiltDetail(in: session) }, reset: {}, finish: {}),
            name: "separate-rotation", titles: ["Head tilt"], count: 1, requiresRangePrefix: false)
        XCTAssertTrue(hints(separate).contains { $0.accessibilityHelp()?.contains(session.entityTransform.headTiltDetail(in: session)) == true })
        XCTAssertEqual(editing.selectedEntity?.data, entity.data)
        await session.shutdown()
    }

    private func verify(
        _ view: some View, name: String, titles: [String], count: Int, width: CGFloat = 304, requiresRangePrefix: Bool = true
    ) async throws -> NSView {
        let host = NSHostingView(
            rootView: view.font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Appearance.paper))
        host.frame.size = CGSize(width: width, height: 640)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        windows.append(window)
        await waitForLayout(host, when: { self.numericFields(host, titles: titles).count == count })
        let targets = hints(host)
        for title in titles { XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix(title) == true }, name + ": " + title) }
        for field in numericFields(host, titles: titles) {
            let rect = field.convert(field.bounds, to: host)
            XCTAssertTrue(host.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rect), name + ": " + String(describing: rect))
            let matching = targets.filter { $0.convert($0.bounds, to: host).contains(CGPoint(x: rect.midX, y: rect.midY)) }
            XCTAssertEqual(matching.count, 1, name)
            if requiresRangePrefix { XCTAssertTrue(matching.first?.accessibilityHelp()?.contains("Range:") == true, name) }
        }
        try capture(host, name: name)
        return host
    }

    private func numericFields(_ host: NSView, titles: [String]) -> [NSTextField] {
        let targets = hints(host).filter { target in titles.contains { target.accessibilityHelp()?.hasPrefix($0) == true } }
        return fields(host).filter { field in
            let bounds = field.convert(field.bounds, to: host)
            return targets.contains { $0.convert($0.bounds, to: host).contains(CGPoint(x: bounds.midX, y: bounds.midY)) }
        }
    }

    private func closeHosts() {
        for window in windows {
            XCTAssertFalse(window.isVisible)
            window.contentView = nil
            window.close()
        }
        windows = []
    }

    private func capture(_ host: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("numeric-" + name + ".png"))
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func hints(_ view: NSView) -> [HoverHintTarget] { descendants(view).compactMap { $0 as? HoverHintTarget } }
    private func fields(_ view: NSView) -> [NSTextField] { descendants(view).compactMap { $0 as? NSTextField }.filter(\.isEditable) }
}
