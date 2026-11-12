import AppKit
import Concurrency
import DataEditing
import DataUI
import Document
import Formats
import PixelUI
import SwiftUI
import XCTest

@MainActor final class PixelChoiceMenuTests: XCTestCase {
    func testMenusFitTheirLongestChoiceStayStableAndRespectAvailableWidth() async throws {
        let values = ChoiceValues(selection: "Relief", options: ["Material", "Height", "Slope", "Relief"])
        let host = NSHostingView(rootView: ChoiceView(values: values, label: { $0 }))
        let button = try await popup(host)
        let width = button.bounds.width
        XCTAssertLessThan(width, 140)
        XCTAssertGreaterThan(width, 70)
        for value in values.options {
            values.selection = value
            try await settle(host)
            XCTAssertEqual(button.bounds.width, width)
        }
        values.options.append("A much longer choice")
        try await settle(host)
        XCTAssertGreaterThan(button.bounds.width, width)
        XCTAssertLessThanOrEqual(button.bounds.width, 304)
        host.frame.size.width = 96
        try await settle(host)
        XCTAssertLessThanOrEqual(button.bounds.width, 96)
    }

    func testMenusShowDisclosureAndNeverCutTheChosenLabel() async throws {
        let values = ChoiceValues(selection: "Icons", options: ["Auto", "Icons", "Names", "Hidden"])
        var widths: [CGFloat] = []
        var labels: [Int] = []
        for room in [nil, 24] as [CGFloat?] {
            let host = NSHostingView(rootView: ChoiceView(values: values, label: { $0 }).frame(width: room))
            host.appearance = NSAppearance(named: .aqua)
            let button = try await popup(host)
            XCTAssertNotEqual((button.cell as? NSPopUpButtonCell)?.arrowPosition, .noArrow)
            XCTAssertEqual(button.accessibilityLabel(), "Choice")
            widths.append(button.bounds.width)
            labels.append(try labelColumns(host))
        }
        XCTAssertLessThan(widths[1], widths[0])
        XCTAssertGreaterThan(labels[0], 20)
        XCTAssertEqual(labels[1], labels[0], accuracy: 2)
    }

    func testMenuCheckmarkFollowsNativeAndExternalWeatherChoices() async throws {
        let values = ChoiceValues(selection: "World", options: ["World", "Clear", "Rain", "Thunder"])
        let host = NSHostingView(rootView: ChoiceView(values: values, label: { $0 }))
        let button = try await popup(host)
        button.selectItem(at: 2)
        button.item(at: 0)?.state = .on
        button.item(at: 2)?.state = .off
        button.sendAction(button.action, to: button.target)
        try await settle(host)
        XCTAssertEqual(values.selection, "Rain")
        XCTAssertEqual(button.titleOfSelectedItem, "Rain")
        XCTAssertEqual(button.itemArray.map(\.state), [.off, .off, .on, .off])
        values.selection = "Clear"
        try await settle(host)
        XCTAssertEqual(button.itemArray.map(\.state), [.off, .on, .off, .off])
        values.options.reverse()
        try await settle(host)
        XCTAssertEqual(button.titleOfSelectedItem, "Clear")
        XCTAssertEqual(button.itemArray.map(\.state), [.off, .off, .on, .off])
    }

    func testEqualTitlesKeepBothValuesAndSelectionAfterReordering() async throws {
        let values = ChoiceValues(selection: "right", options: ["left", "right"])
        let host = NSHostingView(rootView: ChoiceView(values: values, label: { _ in "Chest" }))
        let button = try await popup(host)
        XCTAssertEqual(button.itemTitles, ["Chest", "Chest"])
        XCTAssertEqual(button.indexOfSelectedItem, 1)
        button.selectItem(at: 0)
        button.sendAction(button.action, to: button.target)
        XCTAssertEqual(values.selection, "left")
        button.selectItem(at: 1)
        button.sendAction(button.action, to: button.target)
        XCTAssertEqual(values.selection, "right")
        values.options = ["right", "left"]
        try await settle(host)
        XCTAssertEqual(button.indexOfSelectedItem, 0)
        button.selectItem(at: 1)
        button.sendAction(button.action, to: button.target)
        XCTAssertEqual(values.selection, "left")
    }

    func testUnknownSelectionStaysVisibleWithoutNormalizingIt() async throws {
        let values = ChoiceValues(selection: "5", options: ["0", "1", "2", "3"])
        let labels = ["0": "Survival", "1": "Creative", "2": "Adventure", "3": "Spectator"]
        let host = NSHostingView(rootView: ChoiceView(values: values, label: { labels[$0] ?? $0 }))
        let button = try await popup(host)
        XCTAssertEqual(button.titleOfSelectedItem, "5")
        XCTAssertEqual(values.selection, "5")
        button.selectItem(at: 2)
        button.sendAction(button.action, to: button.target)
        XCTAssertEqual(values.selection, "2")
        try await settle(host)
        XCTAssertEqual(button.titleOfSelectedItem, "Adventure")
        XCTAssertEqual(button.itemTitles, ["Survival", "Creative", "Adventure", "Spectator"])
    }

    func testAnEmptyChoiceListDisplaysTheCurrentValueWithoutAllowingAWrite() async throws {
        let values = ChoiceValues(selection: "keep", options: [])
        let host = NSHostingView(rootView: ChoiceView(values: values, label: { $0 }))
        let button = try await popup(host)
        XCTAssertEqual(button.titleOfSelectedItem, "keep")
        XCTAssertFalse(button.isEnabled)
        button.sendAction(button.action, to: button.target)
        XCTAssertEqual(values.selection, "keep")
        values.options = ["other", "keep"]
        try await settle(host)
        XCTAssertTrue(button.isEnabled)
        XCTAssertEqual(button.indexOfSelectedItem, 1)
    }

    func testIdenticallyNamedPassengersSelectAndEditOnlyTheirOwnEquipment() async throws {
        let values = PassengerValues()
        let root = try SNBT.decode(values.text)
        let targets = try InventoryTargets.read(root, entities: true, includeEquipment: true)
        XCTAssertEqual(targets.count, 2)
        let host = NSHostingView(rootView: PassengerView(values: values))
        host.frame = NSRect(x: 0, y: 0, width: 304, height: 360)
        for _ in 0..<100 where popups(host).first?.numberOfItems != 2 { try await settle(host) }
        let button = try XCTUnwrap(popups(host).first)
        XCTAssertEqual(Set(button.itemTitles).count, 2)
        XCTAssertTrue(button.itemTitles[0].contains("Entities[0]"))
        XCTAssertTrue(button.itemTitles[1].contains("Entities[1]"))
        for (index, amount) in [(1, 7), (0, 4)] {
            button.selectItem(at: index)
            button.sendAction(button.action, to: button.target)
            let target = targets[index]
            let editor = values.input.editor(key: target.key, path: target.path, dataVersion: 3955, equipment: true)
            for _ in 0..<100 where editor.item.isEmpty { try await settle(host) }
            XCTAssertEqual(editor.item, "minecraft:stone")
            editor.countText = String(amount)
            try await values.input.acceptAll(current: { values.text }, accept: { values.text = $0 })
            try await settle(host)
            XCTAssertEqual(button.indexOfSelectedItem, index)
        }
        let updated = try SNBT.decode(values.text)
        for (index, amount) in [(0, 4), (1, 7)] {
            let passenger = try XCTUnwrap(updated["Entities"]?.items[index]["Passengers"]?.items.first)
            XCTAssertEqual(passenger["HandItems"]?.items.first?["count"], .int(Int32(amount)))
            XCTAssertEqual(passenger["mod:keep"], .long(Int64(index + 11)))
            XCTAssertEqual(passenger["UUID"], .ints([0, 0, 0, Int32(index + 11)]))
        }
    }

    private func labelColumns(_ view: NSView) throws -> Int {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return (0..<bitmap.pixelsWide).filter { x in
            (0..<bitmap.pixelsHigh).contains { y in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                return color.alphaComponent > 0.5 && color.redComponent + color.greenComponent + color.blueComponent < 1.2
            }
        }.count
    }

    private func popup<V: View>(_ host: NSHostingView<V>) async throws -> NSPopUpButton {
        host.frame = NSRect(x: 0, y: 0, width: 304, height: 28)
        try await settle(host)
        return try XCTUnwrap(popups(host).first)
    }

    private func popups(_ view: NSView) -> [NSPopUpButton] { (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(popups) }

    private func settle(_ host: NSView) async throws {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
    }
}

@MainActor private final class ChoiceValues: ObservableObject {
    @Published var selection: String
    @Published var options: [String]
    init(selection: String, options: [String]) {
        self.selection = selection
        self.options = options
    }
}

private struct ChoiceView: View {
    @ObservedObject var values: ChoiceValues
    let label: (String) -> String
    var body: some View { PixelPicker(title: "Choice", selection: $values.selection, values: values.options, label: label) }
}

@MainActor private final class PassengerValues: ObservableObject {
    @Published var text =
        #"{Entities:[{id:"minecraft:boat",UUID:[I;0,0,0,1],Passengers:[{id:"minecraft:zombie",UUID:[I;0,0,0,11],"mod:keep":11L,HandItems:[{id:"minecraft:stone",count:1},{}]}]},{id:"minecraft:boat",UUID:[I;0,0,0,2],Passengers:[{id:"minecraft:zombie",UUID:[I;0,0,0,12],"mod:keep":12L,HandItems:[{id:"minecraft:stone",count:1},{}]}]}]}"#
    let input = InventoryInputSession()
    let worker = WorkPool(name: "Passenger choices", count: 1)
}

private struct PassengerView: View {
    @ObservedObject var values: PassengerValues
    var body: some View {
        InventoryWorkspace(text: $values.text, entities: true, dataVersion: 3955, materials: nil, worker: values.worker, input: values.input)
    }
}
