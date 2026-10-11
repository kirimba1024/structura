import TestSupport
import Editing
import Analysis
import Meshing
import MapsCore
import Document
import XCTest
@testable import Shell

@MainActor final class PreferencesTests: XCTestCase {
    func testSessionPreferencesStayInMemoryAndDoNotLeakToAnotherSession() {
        let first = WorkspacePreferences(),second = WorkspacePreferences()
        first.map = .init(radius: 0,projection: .north,mode: .slice,creatures: .dots,colors: MapColorStyle(coloring: .height,contours: true),grid: true)
        first.preview = .init(shown: false,mode: .model,layers: .envelope,coloring: .blocks)
        first.recentMaterials = ["minecraft:glass"]
        first.rememberExport("glb",kind: .model)
        XCTAssertEqual(first.map.radius,0)
        XCTAssertEqual(first.map.projection,.north)
        XCTAssertEqual(first.map.colors,MapColorStyle(coloring: .height,contours: true))
        XCTAssertTrue(first.map.grid)
        XCTAssertFalse(first.preview.shown)
        XCTAssertEqual(first.exportFormat(.model),"glb")
        XCTAssertEqual(second.map.radius,8)
        XCTAssertEqual(second.preview.layers,.ground)
        XCTAssertTrue(second.preview.shown)
        XCTAssertTrue(second.recentMaterials.isEmpty)
        XCTAssertNil(second.exportFormat(.model))
    }

    func testInvalidSessionValuesAreNormalizedWithoutLimitingMapZoom() {
        let preferences = WorkspacePreferences()
        preferences.map = .init(radius: .nan,projection: .bottom,mode: .auto,creatures: .auto)
        XCTAssertEqual(preferences.map.radius,8)
        XCTAssertEqual(preferences.map.projection,.top)
        XCTAssertEqual(preferences.map.mode,.cave)
        preferences.map = .init(radius: 1_000_000_000)
        XCTAssertEqual(preferences.map.radius,1_000_000_000)
        preferences.map = .init(radius: .greatestFiniteMagnitude)
        XCTAssertEqual(preferences.map.radius,8)
        preferences.preview = .init(layers: ProjectionLayers(rawValue: Int.max))
        XCTAssertEqual(preferences.preview.layers,[.envelope,.aura,.cavern,.ground])
    }

    func testEditingPanelsShareOnePreferenceStore() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world) { _ in nil }
        let preferences = WorkspacePreferences()
        let first = EditingSession(document: document,preferences: preferences) { _ in }
        first.projections.shown = false
        first.projections.mode = .model
        let next = EditingSession(document: document,preferences: preferences) { _ in }
        XCTAssertFalse(next.projections.shown)
        XCTAssertEqual(next.projections.mode,.model)
        XCTAssertTrue(EditingSession(document: document) { _ in }.projections.shown)
    }
}
