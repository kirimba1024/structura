import Analysis
import AppKit
import Assets
import Concurrency
import DataUI
import Diagnostics
import Observation
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ResourcePickerFailureTests: XCTestCase {
    func testFailedPickerIconReachesIssuesAndRecoversWithoutChangingTheField() async throws {
        let model = PickerModel(
            materials: MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Picker icon unavailable"))))
        let log = IssueLog(directory: nil)
        let host = makeHost(model, log: log)
        defer { host.rootView = AnyView(EmptyView()) }
        await waitForLayout(host, until: Self.hasWarning, when: { log.occurrenceCount == 1 })
        XCTAssertEqual(log.occurrenceCount, 1)
        XCTAssertTrue(log.details.contains("minecraft:stone"))
        XCTAssertTrue(log.details.contains("Picker icon unavailable"))
        XCTAssertEqual(model.identifier, "minecraft:stone")
        XCTAssertFalse(model.browsing)
        model.materials = try TestResources.materials()
        await waitForLayout(host, until: { !Self.hasWarning($0) }, when: { WorkPool.inventory.outstanding == 0 })
        XCTAssertEqual(log.occurrenceCount, 1)
        XCTAssertEqual(model.identifier, "minecraft:stone")
        XCTAssertFalse(model.browsing)
    }

    func testMissingModelAndClearingTheFieldRemainDistinctFromFailure() async throws {
        let materials = try TestResources.materials()
        let model = PickerModel(materials: materials)
        model.identifier = "minecraft:no_such_entity"
        model.kind = "entity"
        let log = IssueLog(directory: nil)
        let host = makeHost(model, log: log)
        defer { host.rootView = AnyView(EmptyView()) }
        await waitForLayout(host)
        let key = ResourceIconImages.Key(identifier: model.identifier, kind: model.kind, materials: materials.fingerprint)
        let image = try await ResourceIconImages.shared.image(key) {
            try ResourcePreview.catalog("minecraft:no_such_entity", kind: "entity", materials: materials, dataVersion: 3955)
        }
        XCTAssertNil(image)
        await waitForLayout(host)
        XCTAssertEqual(log.occurrenceCount, 0)
        XCTAssertEqual(model.identifier, "minecraft:no_such_entity")
        model.identifier = ""
        await waitForLayout(host, until: { !Self.hasWarning($0) }, when: { self.fields(host).contains { $0.stringValue.isEmpty } })
        XCTAssertEqual(log.occurrenceCount, 0)
        XCTAssertTrue(model.identifier.isEmpty)
        XCTAssertFalse(model.browsing)
    }

    private func makeHost(_ model: PickerModel, log: IssueLog) -> NSHostingView<AnyView> {
        let host = NSHostingView(
            rootView: AnyView(
                PickerForm(model: model).environment(
                    \.resourceIconFailure,
                    { identifier, message in log.report("Unable to prepare \(identifier): \(message)", code: "resource.icon") }
                )
                .font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle())
                .padding(8).background(Appearance.paper).preferredColorScheme(.light).hoverHints()))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(x: 0, y: 0, width: 340, height: 60)
        return host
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

    private func fields(_ view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields)
    }
}

@MainActor @Observable private final class PickerModel {
    var identifier = "minecraft:stone"
    var kind = "item"
    var browsing = false
    var materials: MaterialLibrary
    init(materials: MaterialLibrary) { self.materials = materials }
}

private struct PickerForm: View {
    @Bindable var model: PickerModel
    var body: some View {
        ResourcePicker(identifier: $model.identifier, materials: model.materials, kind: model.kind, browsing: $model.browsing)
    }
}
