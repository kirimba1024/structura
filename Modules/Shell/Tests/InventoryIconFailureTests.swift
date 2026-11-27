import AppKit
import Assets
import DataEditing
import DataUI
import Diagnostics
import Formats
import Observation
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class InventoryIconFailureTests: XCTestCase {
    func testStoredAndPendingSlotErrorsReachIssuesWithoutChangingItemsAndTextureRecoveryKeepsInput() async throws {
        let root: NBT = .compound([
            "Items": .list(
                type: 10,
                [
                    .compound(["Slot": .byte(0), "id": .string("minecraft:stone"), "count": .int(3), "Foreign": .long(99)])
                ]),
            "Foreign": .list(type: 4, [.long(9_007_199_254_740_993)]),
        ])
        let text = try SNBT.encode(root)
        let input = InventoryInputSession()
        let document = try await input.roots.read(text, worker: InventoryInputSession.worker)
        let grid = try await InventoryInputSession.worker.run {
            try InventoryGridData(document: document, key: "Items", path: [], player: false, equipment: false, dataVersion: 3955)
        }
        let editor = input.editor(key: "Items", path: [], dataVersion: 3955)
        editor.reconcile(entries: grid.entries, owner: grid.owner, slots: grid.slots)
        editor.choose(26, entries: grid.entries)
        let model = InventoryIconModel(
            text: text, materials: MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Inventory texture unavailable"))))
        let log = IssueLog(directory: nil)
        let host = NSHostingView(
            rootView: AnyView(
                InventoryIconForm(model: model, input: input).environment(
                    \.resourceIconFailure,
                    { identifier, message in log.report("Unable to prepare \(identifier): \(message)", code: "resource.icon") }
                )
                .font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle())
                .padding(8).background(Appearance.paper).preferredColorScheme(.light).hoverHints()))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(x: 0, y: 0, width: 540, height: 380)
        defer { host.rootView = AnyView(EmptyView()) }
        await waitForLayout(host, until: Self.hasWarning, when: { log.details.contains("minecraft:stone") })
        XCTAssertEqual(editor.selected, 26)
        XCTAssertTrue(editor.item.isEmpty)
        XCTAssertEqual(model.text, text)
        XCTAssertTrue(log.details.contains("Inventory texture unavailable"))
        editor.item = "minecraft:diamond"
        editor.countText = "5"
        await waitForLayout(host, until: Self.hasWarning, when: { log.details.contains("minecraft:diamond") })
        XCTAssertEqual(model.text, text)
        model.materials = try TestResources.materials()
        await waitForLayout(host, until: { !Self.hasWarning($0) })
        XCTAssertEqual(editor.selected, 26)
        XCTAssertEqual(editor.item, "minecraft:diamond")
        XCTAssertEqual(editor.countText, "5")
        XCTAssertEqual(model.text, text)
        XCTAssertEqual(try SNBT.decode(model.text), root)
    }

    private static func hasWarning(_ bitmap: NSBitmapImageRep) -> Bool {
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.alphaComponent > 0.8, color.redComponent > 0.8,
                    color.greenComponent > 0.2, color.greenComponent < 0.8, color.blueComponent < 0.25
                {
                    return true
                }
            }
        }
        return false
    }
}

@MainActor @Observable private final class InventoryIconModel {
    var text: String
    var materials: MaterialLibrary
    init(text: String, materials: MaterialLibrary) {
        self.text = text
        self.materials = materials
    }
}

private struct InventoryIconForm: View {
    @Bindable var model: InventoryIconModel
    let input: InventoryInputSession
    var body: some View {
        InventoryGridPanel(text: $model.text, dataVersion: 3955, materials: model.materials, input: input)
    }
}
