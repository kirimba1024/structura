import Analysis
import DataEditing
import Document
import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EditorParameterOwnershipTests: XCTestCase {
    func testEditingParametersShareApplyModeAndKeepDocumentTargetsDraftsHistoryAndConditions() async throws {
        let preferences = WorkspacePreferences()
        preferences.preview = PreviewSettings(shown: false, layers: [], coloring: .blocks)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let column = ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.init(name: "minecraft:stone", properties: [:])], indices: .init(repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
        let first = makeEditing("first", preferences: preferences, column: column)
        let second = makeEditing("second", preferences: preferences, column: column)
        first.choose(point, extending: false)
        await first.waitForSelection()
        first.perform { document, id in
            try await document.fill(.init(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: id)
        }
        await first.waitForAction()
        _ = first.objectModel.drafts.install(.block(point), revision: first.documentRevision, text: "{}", reload: false)
        first.objectModel.objectNBT = "{Owner:1}"
        assertIndependentModels(first, second)
        first.setApplyImmediately(true)
        XCTAssertTrue(second.brushModel.applyImmediately)
        second.setApplyImmediately(false)
        XCTAssertFalse(first.brushModel.applyImmediately)
        let third = makeEditing("third", preferences: preferences, column: column)
        XCTAssertEqual(third.projections.layers, .envelope)
        XCTAssertEqual(second.projections.layers, [])
        let firstHistory = await first.document.history()
        let secondHistory = await second.document.history()
        XCTAssertEqual(firstHistory.entries.count, 1)
        XCTAssertTrue(secondHistory.entries.isEmpty)
        let firstColumn = try await first.document.column(point.column)
        let secondColumn = try await second.document.column(point.column)
        XCTAssertEqual(firstColumn?.sections[0]?.state(1, 1, 1).name, "minecraft:glass")
        XCTAssertEqual(secondColumn?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        XCTAssertTrue(first.statusModel.isDirty)
        XCTAssertFalse(second.statusModel.isDirty)
        await third.finish()
        await second.finish()
        await first.finish()
    }

    func testSharedViewDefaultsDoNotMoveExistingCamerasOrChangeTheirViewOptions() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-owners-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let options = try LaunchOptions(["--no-cache", "--logs", folder.path])
        let first = DocumentSession(options: options)
        let second = DocumentSession(options: options, application: first.application)
        let position = second.camera.position
        let yaw = second.camera.yaw
        let original = second.viewOptions
        first.camera.position = SIMD3(100, 20, -40)
        first.camera.yaw = 35
        first.viewOptions.brightness = 0.73
        XCTAssertEqual(second.camera.position, position)
        XCTAssertEqual(second.camera.yaw, yaw)
        XCTAssertEqual(second.viewOptions, original)
        XCTAssertFalse(first.maps === second.maps)
        XCTAssertTrue(first.preferences.applyMode === second.preferences.applyMode)
        let third = DocumentSession(options: options, application: first.application)
        XCTAssertEqual(third.viewOptions.brightness, 0.73)
        XCTAssertEqual(second.viewOptions, original)
        await third.shutdown()
        await second.shutdown()
        await first.shutdown()
    }

    private func makeEditing(_ name: String, preferences: WorkspacePreferences, column: ChunkColumn) -> EditingSession {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/owners-\(name)")) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        return EditingSession(document: document, preferences: preferences) { _ in }
    }

    private func assertIndependentModels(_ first: EditingSession, _ second: EditingSession) {
        first.materialModel.filterExpression = "minecraft:stone"
        first.materialModel.replacement.filterExpression = "minecraft:dirt"
        first.pasteOptions.filter = "minecraft:sand"
        first.groundModel.groundKeep = "minecraft:glass"
        first.brushModel.brushWidth = 9
        first.brushModel.brushHeight = 4
        first.projections.layers = .envelope
        XCTAssertEqual(first.materialModel.filterExpression, "minecraft:stone")
        XCTAssertEqual(first.materialModel.replacement.filterExpression, "minecraft:dirt")
        XCTAssertEqual(first.pasteOptions.filter, "minecraft:sand")
        XCTAssertEqual(first.objectModel.objectNBT, "{Owner:1}")
        XCTAssertTrue(first.objectModel.drafts.isDirty)
        XCTAssertNotNil(first.selection)
        XCTAssertNil(second.selection)
        XCTAssertFalse(second.objectModel.drafts.isDirty)
        XCTAssertTrue(second.materialModel.filterExpression.isEmpty)
        XCTAssertTrue(second.materialModel.replacement.filterExpression.isEmpty)
        XCTAssertTrue(second.pasteOptions.filter.isEmpty)
        XCTAssertTrue(second.groundModel.groundKeep.isEmpty)
        XCTAssertEqual(second.brushModel.brushWidth, 1)
        XCTAssertEqual(second.brushModel.brushHeight, 1)
        for tool in [PointerTool.paint, .erase] {
            first.choosePointerTool(tool)
            XCTAssertEqual(first.brushSettings.radius, 4)
            XCTAssertEqual(first.brushModel.brushWidth, 9)
        }
        first.choosePointerTool(.paint, terrain: true)
        XCTAssertEqual(first.brushSettings.radius, 4)
        XCTAssertEqual(first.brushSettings.height, 1)
        XCTAssertEqual(first.brushModel.brushWidth, 9)
        XCTAssertEqual(first.objectModel.objectNBT, "{Owner:1}")
        XCTAssertTrue(first.objectModel.drafts.isDirty)
    }
}
