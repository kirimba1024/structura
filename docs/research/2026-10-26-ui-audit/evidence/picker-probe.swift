import AppKit
import SwiftUI

enum Appearance {
    static let controlHeight: CGFloat = 28
    static let paper = Color.white
    static let ink = Color.black
    static let muted = Color.gray
}

@main struct PickerProbe {
    @MainActor static func main() async throws {
        let modes = ["0": "Survival", "1": "Creative", "2": "Adventure", "3": "Spectator"]
        let unknown = NSHostingView(rootView: PixelChoiceMenu(selection: .constant("5"), values: ["0", "1", "2", "3"], label: { modes[$0] ?? $0 }))
        let repeated = NSHostingView(rootView: PixelChoiceMenu(selection: .constant("right"), values: ["left", "right"], label: { _ in "Chest" }))
        let known = NSHostingView(rootView: PixelChoiceMenu(selection: .constant("2"), values: ["0", "1", "2", "3"], label: { modes[$0] ?? $0 }))
        var rows: [[String: Any]] = []
        for (name, host, expected) in [("unknown_player_game_type", unknown as NSView, "5"), ("repeated_label_second_value", repeated as NSView, "right"), ("known_game_type_control", known as NSView, "2")] {
            host.frame = NSRect(x: 0, y: 0, width: 240, height: 28)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let buttons = popups(host)
            guard buttons.count == 1, let button = buttons.first else { throw NSError(domain: "AuditProbe", code: 1) }
            rows.append(["case": name, "binding_value": expected, "displayed_title": button.titleOfSelectedItem ?? "", "selected_index": button.indexOfSelectedItem, "accessibility_label": button.accessibilityLabel() ?? "", "item_titles": button.itemTitles])
        }
        let data = try JSONSerialization.data(withJSONObject: ["windows_created": 0, "control_source": "Modules/UI/PixelUI/Sources/PixelChoiceMenu.swift", "appearance_stub_only": true, "cases": rows], options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }

    @MainActor static func popups(_ view: NSView) -> [NSPopUpButton] {
        if let button = view as? NSPopUpButton { return [button] }
        return view.subviews.flatMap(popups)
    }
}
