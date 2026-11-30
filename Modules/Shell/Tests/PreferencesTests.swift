import Analysis
import AppKit
import Document
import Editing
import Maps
import MapsCore
import Meshing
import Rendering
import TestSupport
import WorldFiles
import XCTest

@testable import Shell

@MainActor final class PreferencesTests: XCTestCase {
    func testSidebarWidthRestoresAndClampsWithoutChangingOtherPreferences() throws {
        let suite = "Structura.sidebar." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = WorkspacePreferences(defaults: defaults)
        preferences.recentMaterials = ["minecraft:stone"]
        XCTAssertEqual(preferences.sidebarWidth, 320)
        preferences.sidebarWidth = 420
        XCTAssertEqual(WorkspacePreferences(defaults: defaults).sidebarWidth, 420)
        for (value, expected) in [(CGFloat(0), CGFloat(240)), (900, 480), (.nan, 320), (.infinity, 320)] {
            preferences.sidebarWidth = value
            XCTAssertEqual(preferences.sidebarWidth, expected)
            XCTAssertEqual(WorkspacePreferences(defaults: defaults).sidebarWidth, expected)
        }
        XCTAssertEqual(preferences.recentMaterials, ["minecraft:stone"])
        XCTAssertEqual(WorkspacePreferences(defaults: defaults).recentMaterials, ["minecraft:stone"])
        XCTAssertEqual(preferences.recentWorlds, [])
    }

    func testBookmarkSizeLimitKeepsAllResourcePathsAndTheirOrder() throws {
        let suite = "structura-bookmark-budget-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [root.appendingPathComponent("second.zip"), root.appendingPathComponent("first.zip")]
        for file in files { try Data([1]).write(to: file) }
        let chosen = (0..<128).map { files[$0 % files.count] }
        let first = WorkspacePreferences(defaults: defaults)
        first.resourcePacks = chosen
        let data = try XCTUnwrap(defaults.data(forKey: WorkspacePreferences.keyPrefix + "resourcePacks"))
        XCTAssertLessThanOrEqual(data.count, 64 << 10)
        XCTAssertEqual(WorkspacePreferences(defaults: defaults).resourcePacks, chosen)
    }

    func testFilePreferencesFollowMovedParentAndRefreshForAnotherRestart() throws {
        let suite = "structura-bookmarks-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite).resolvingSymlinksInPath()
        let original = root.appendingPathComponent("Original")
        try FileManager.default.createDirectory(at: original.appendingPathComponent("World"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: original.appendingPathComponent("Collection"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["client.jar", "second.zip", "first.zip", "World/level.dat"] {
            try Data([1]).write(to: original.appendingPathComponent(path))
        }
        let first = WorkspacePreferences(defaults: defaults)
        first.client = original.appendingPathComponent("client.jar")
        first.resourcePacks = ["second.zip", "first.zip"].map { original.appendingPathComponent($0) }
        first.structureCollection = original.appendingPathComponent("Collection")
        first.recentWorlds = [original.appendingPathComponent("World").path]
        let moved = root.appendingPathComponent("Moved")
        try FileManager.default.moveItem(at: original, to: moved)
        let restored = WorkspacePreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(restored.client?.resolvingSymlinksInPath(), moved.appendingPathComponent("client.jar").resolvingSymlinksInPath())
        XCTAssertEqual(
            restored.resourcePacks.map { $0.resolvingSymlinksInPath() },
            ["second.zip", "first.zip"].map { moved.appendingPathComponent($0).resolvingSymlinksInPath() })
        XCTAssertEqual(restored.structureCollection?.resolvingSymlinksInPath().path, moved.appendingPathComponent("Collection").resolvingSymlinksInPath().path)
        XCTAssertEqual(
            restored.recentWorlds.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
            [moved.appendingPathComponent("World").resolvingSymlinksInPath().path])
        let shortcuts = WorldLocations.discover(recent: restored.recentWorlds, in: root.appendingPathComponent("saves")).recent
        XCTAssertEqual(shortcuts.first?.url.resolvingSymlinksInPath().path, moved.appendingPathComponent("World").resolvingSymlinksInPath().path)
        XCTAssertEqual(shortcuts.first?.available, true)
        let clientData = try XCTUnwrap(defaults.data(forKey: WorkspacePreferences.keyPrefix + "client"))
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: clientData) as? [String: Any])
        let savedURL = try XCTUnwrap((saved["url"] as? String).flatMap(URL.init(string:)))
        XCTAssertEqual(savedURL.resolvingSymlinksInPath(), moved.appendingPathComponent("client.jar").resolvingSymlinksInPath())
        XCTAssertNotNil(saved["bookmark"])
        let movedAgain = root.appendingPathComponent("Moved again")
        try FileManager.default.moveItem(at: moved, to: movedAgain)
        let restarted = WorkspacePreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(restarted.client?.resolvingSymlinksInPath(), movedAgain.appendingPathComponent("client.jar").resolvingSymlinksInPath())
        XCTAssertEqual(
            restarted.recentWorlds.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
            [movedAgain.appendingPathComponent("World").resolvingSymlinksInPath().path])
        XCTAssertEqual(restarted.resourcePacks.map { $0.lastPathComponent }, ["second.zip", "first.zip"])
    }

    func testLegacyFilePreferencesGainBookmarksWithoutReselectingFiles() throws {
        let suite = "structura-bookmark-migration-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = try makeTestWorld().resolvingSymlinksInPath()
        let moved = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: moved)
        }
        let client = root.appendingPathComponent("client.jar")
        try Data([1]).write(to: client)
        defaults.set(try JSONEncoder().encode(client), forKey: WorkspacePreferences.keyPrefix + "client")
        defaults.set(try JSONEncoder().encode([client]), forKey: WorkspacePreferences.keyPrefix + "resourcePacks")
        defaults.set(try JSONEncoder().encode(root), forKey: WorkspacePreferences.keyPrefix + "structureCollection")
        defaults.set(try JSONEncoder().encode([root.path]), forKey: WorkspacePreferences.keyPrefix + "recentWorlds")
        let migrated = WorkspacePreferences(defaults: defaults)
        XCTAssertEqual(migrated.client, client)
        XCTAssertEqual(migrated.recentWorlds.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }, [root.resolvingSymlinksInPath()])
        try FileManager.default.moveItem(at: root, to: moved)
        let restarted = WorkspacePreferences(defaults: defaults)
        XCTAssertEqual(restarted.client?.resolvingSymlinksInPath(), moved.appendingPathComponent("client.jar").resolvingSymlinksInPath())
        XCTAssertEqual(restarted.resourcePacks.map { $0.resolvingSymlinksInPath() }, [moved.appendingPathComponent("client.jar").resolvingSymlinksInPath()])
        XCTAssertEqual(restarted.structureCollection?.resolvingSymlinksInPath().path, moved.resolvingSymlinksInPath().path)
        XCTAssertEqual(restarted.recentWorlds.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }, [moved.resolvingSymlinksInPath().path])
    }

    func testCorruptBookmarkKeepsItsPathAndRepairsOnlyAnAvailableFile() throws {
        let suite = "structura-bookmark-recovery-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = try makeTestWorld().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("client.jar")
        try Data([1]).write(to: file)
        let corrupt: [String: String] = ["url": file.absoluteString, "bookmark": Data([1, 2, 3]).base64EncodedString()]
        let key = WorkspacePreferences.keyPrefix + "client"
        defaults.set(try JSONEncoder().encode(corrupt), forKey: key)
        let repaired = WorkspacePreferences(defaults: defaults)
        XCTAssertEqual(repaired.client, file)
        let data = try XCTUnwrap(defaults.data(forKey: key))
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
        XCTAssertNotEqual(saved["bookmark"], corrupt["bookmark"])
        defaults.set(try JSONEncoder().encode(["url": file.absoluteString, "bookmark": "invalid base64"]), forKey: key)
        XCTAssertEqual(WorkspacePreferences(defaults: defaults).client, file)
        try FileManager.default.removeItem(at: file)
        defaults.set(try JSONEncoder().encode(corrupt), forKey: key)
        let unavailable = WorkspacePreferences(defaults: defaults)
        XCTAssertEqual(unavailable.client, file)
        XCTAssertEqual(unavailable.resourcePacks, [])
        XCTAssertNotNil(defaults.data(forKey: key))
    }

    func testUnavailableRecentWorldOffersLocationWithoutOpeningOrClearingPreferences() async throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-world-" + UUID().uuidString)
        let preferences = WorkspacePreferences()
        preferences.recentWorlds = [missing.path]
        let presented = expectation(description: "Choose a new world location")
        let dialogs = WindowDialogs { sheet, complete in
            let panel = sheet as? NSOpenPanel
            XCTAssertNotNil(panel)
            XCTAssertTrue(panel?.message.contains(missing.path) == true)
            XCTAssertTrue(panel?.message.contains("Choose its new location") == true)
            XCTAssertFalse(sheet.isVisible)
            complete(.cancel)
            presented.fulfill()
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off"]), preferences: preferences, dialogs: dialogs)
        session.chooseShortcut(missing)
        await fulfillment(of: [presented], timeout: 5)
        XCTAssertNil(session.editing)
        XCTAssertNil(session.openingStage)
        XCTAssertEqual(preferences.recentWorlds, [missing.path])
        await session.shutdown()
    }

    func testMapNamesDefaultOnForLegacySettingsAndPersistWhenDisabled() throws {
        let settings = MapSettings(radius: 42, creatures: .icons, grid: true)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        old.removeValue(forKey: "names")
        let legacy = try JSONDecoder().decode(MapSettings.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(legacy.radius, 42)
        XCTAssertEqual(legacy.creatures, .icons)
        XCTAssertTrue(legacy.grid)
        var saved: MapSettings?
        let maps = MapSession(settings: legacy) { saved = $0 }
        XCTAssertTrue(maps.names)
        maps.names = false
        let restored = MapSession(settings: try JSONDecoder().decode(MapSettings.self, from: JSONEncoder().encode(XCTUnwrap(saved))))
        XCTAssertFalse(restored.names)
        XCTAssertEqual(restored.radius, 42)
        XCTAssertTrue(restored.chunkGrid)
    }

    func testStoredChoiceValuesRemainCompatibleWhenDisplayTitlesChange() throws {
        func check<Value: Codable & CaseIterable & Equatable>(_ type: Value.Type, _ stored: [String]) throws {
            let data = try JSONEncoder().encode(stored)
            let values = try JSONDecoder().decode([Value].self, from: data)
            XCTAssertEqual(values, Array(Value.allCases))
            XCTAssertEqual(try JSONDecoder().decode([String].self, from: JSONEncoder().encode(values)), stored)
        }
        try check(OrthographicProjection.self, ["Top", "Bottom", "North", "South", "East", "West"])
        try check(MapMode.self, ["Surface", "Projection", "Slice", "Cutaway", "Cave", "Auto", "Isometric"])
        try check(MapColoring.self, ["Material", "Height", "Slope", "Relief"])
        try check(CreatureMarkers.self, ["Auto", "Icons", "Dots", "Off"])
        try check(WeatherPreview.self, ["World", "Clear", "Rain", "Thunder"])
        try check(SelectionViewMode.self, ["3D", "Six sides"])
        try check(ProjectionColoring.self, ["Blocks", "Families"])
    }

    func testExistingMapAndPreviewJSONRestoreAllFields() throws {
        let suite = "structura-preferences-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let map = #"{"radius":42,"projection":"West","mode":"Projection","creatures":"Dots","colors":{"coloring":"Height","contours":true},"grid":true}"#
        let preview = #"{"shown":false,"mode":"Six sides","layers":8,"coloring":"Blocks"}"#
        XCTAssertFalse(try JSONDecoder().decode(PreviewSettings.self, from: Data(preview.utf8)).shown)
        defaults.set(Data(map.utf8), forKey: WorkspacePreferences.keyPrefix + "map")
        defaults.set(Data(preview.utf8), forKey: WorkspacePreferences.keyPrefix + "preview")
        let restored = WorkspacePreferences(defaults: defaults)
        XCTAssertEqual(restored.map.radius, 42)
        XCTAssertEqual(restored.map.projection, .west)
        XCTAssertEqual(restored.map.mode, .projection)
        XCTAssertEqual(restored.map.creatures, .dots)
        XCTAssertEqual(restored.map.colors, MapColorStyle(coloring: .height, contours: true))
        XCTAssertTrue(restored.map.grid)
        XCTAssertFalse(restored.preview.shown)
        XCTAssertEqual(restored.preview.mode, .sides)
        XCTAssertEqual(restored.preview.layers, .ground)
        XCTAssertEqual(restored.preview.coloring, .blocks)
    }

    func testMemoryOnlyPreferencesStayIsolatedWhenStorageIsNotRequested() {
        let first = WorkspacePreferences()
        let second = WorkspacePreferences()
        first.map = .init(radius: 0, projection: .north, mode: .slice, creatures: .dots, colors: MapColorStyle(coloring: .height, contours: true), grid: true)
        first.preview = .init(shown: false, mode: .model, layers: .envelope, coloring: .blocks)
        first.recentMaterials = ["minecraft:glass"]
        first.rememberExport("glb", kind: .model)
        XCTAssertEqual(first.map.radius, 0)
        XCTAssertEqual(first.map.projection, .north)
        XCTAssertEqual(first.map.colors, MapColorStyle(coloring: .height, contours: true))
        XCTAssertTrue(first.map.grid)
        XCTAssertFalse(first.preview.shown)
        XCTAssertEqual(first.exportFormat(.model), "glb")
        XCTAssertEqual(second.map.radius, 8)
        XCTAssertEqual(second.preview.layers, .ground)
        XCTAssertTrue(second.preview.shown)
        XCTAssertTrue(second.recentMaterials.isEmpty)
        XCTAssertNil(second.exportFormat(.model))
    }

    func testExplicitPreferenceStorageRestoresViewResourcesMapsAndBoundedRecentLists() throws {
        let suite = "structura-preferences-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = WorkspacePreferences(defaults: defaults)
        first.view = ViewOptions(
            faceShading: false, ambientOcclusion: false, animatedTextures: false, fluidFog: false, showsCreatures: false, chunkColumns: true, sectionGrid: true,
            surfaceGrid: true)
        first.client = URL(fileURLWithPath: "/tmp/client.jar")
        first.resourcePacks = [URL(fileURLWithPath: "/tmp/first.zip"), URL(fileURLWithPath: "/tmp/second.zip")]
        first.map = .init(radius: 42, projection: .west, mode: .projection, creatures: .icons, colors: .init(coloring: .slope, contours: true), grid: true)
        first.preview = .init(shown: false, mode: .model, layers: [.aura, .cavern], coloring: .blocks)
        first.recentWorlds = (0..<20).map { "/tmp/world-\($0)" }
        first.recentMaterials = (0..<20).map { "mod:block_\($0)" }
        first.rememberExport("nbt", kind: .structure)
        first.rememberExport("glb", kind: .model)
        let restored = WorkspacePreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(restored.view, first.view)
        XCTAssertEqual(restored.client, first.client)
        XCTAssertEqual(restored.resourcePacks, first.resourcePacks)
        XCTAssertEqual(restored.map.radius, 42)
        XCTAssertEqual(restored.map.projection, .west)
        XCTAssertEqual(restored.map.mode, .projection)
        XCTAssertEqual(restored.map.creatures, .icons)
        XCTAssertEqual(restored.map.colors, first.map.colors)
        XCTAssertTrue(restored.map.grid)
        XCTAssertFalse(restored.preview.shown)
        XCTAssertEqual(restored.preview.mode, .model)
        XCTAssertEqual(restored.preview.layers, [.aura, .cavern])
        XCTAssertEqual(restored.preview.coloring, .blocks)
        XCTAssertEqual(restored.recentWorlds, Array(first.recentWorlds.prefix(8)))
        XCTAssertEqual(restored.recentMaterials, Array(first.recentMaterials.prefix(12)))
        XCTAssertEqual(restored.exportFormat(.structure), "nbt")
        XCTAssertEqual(restored.exportFormat(.model), "glb")
        restored.client = nil
        restored.resourcePacks = []
        let cleared = WorkspacePreferences(defaults: defaults)
        XCTAssertNil(cleared.client)
        XCTAssertTrue(cleared.resourcePacks.isEmpty)
    }

    func testMalformedStoredCategoryFallsBackWithoutResettingOtherPreferences() throws {
        let suite = "structura-preferences-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = WorkspacePreferences(defaults: defaults)
        first.view.faceShading = false
        first.recentWorlds = ["/tmp/kept"]
        defaults.set(Data("{\"radius\":\"bad\"}".utf8), forKey: WorkspacePreferences.keyPrefix + "map")
        defaults.set(Data(repeating: 0, count: (64 << 10) + 1), forKey: WorkspacePreferences.keyPrefix + "preview")
        let restored = WorkspacePreferences(defaults: defaults)
        XCTAssertEqual(restored.map.radius, 8)
        XCTAssertEqual(restored.preview.layers, .ground)
        XCTAssertFalse(restored.view.faceShading)
        XCTAssertEqual(restored.recentWorlds, ["/tmp/kept"])
        defaults.set(try JSONEncoder().encode(MapSettings(radius: -10, projection: .bottom, mode: .auto)), forKey: WorkspacePreferences.keyPrefix + "map")
        let normalized = WorkspacePreferences(defaults: defaults)
        XCTAssertEqual(normalized.map.radius, -0.375)
        XCTAssertEqual(normalized.map.projection, .top)
        XCTAssertEqual(normalized.map.mode, .cave)
    }

    func testPreferenceBackedDelegateStartsWithoutOpeningTheRecentWorldOrCreatingHistory() async throws {
        let suite = "structura-preferences-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = WorkspacePreferences(defaults: defaults)
        first.view.fluidFog = false
        first.map.radius = 12
        first.recentWorlds = ["/tmp/recent-world"]
        first.client = URL(fileURLWithPath: "/tmp/missing-client-" + UUID().uuidString + ".jar")
        let restored = WorkspacePreferences(defaults: defaults)
        let delegate = ApplicationDelegate(options: try LaunchOptions(["--no-cache", "--diagnostics", "off"]), preferences: restored)
        let session = delegate.session
        XCTAssertFalse(session.viewOptions.fluidFog)
        XCTAssertEqual(session.maps.radius, 12)
        XCTAssertNil(session.editing)
        XCTAssertNil(session.renderer)
        XCTAssertNil(session.openingStage)
        XCTAssertNil(session.dialogs.window)
        XCTAssertEqual(session.preferences.recentWorlds, ["/tmp/recent-world"])
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Saved Minecraft client is unavailable") })
        XCTAssertEqual(restored.client, first.client)
        XCTAssertEqual(
            defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(WorkspacePreferences.keyPrefix) }.sorted(),
            ["client", "map", "recentDocuments", "view"].map { WorkspacePreferences.keyPrefix + $0 }.sorted())
        await session.shutdown()
    }

    func testInvalidSessionValuesAreNormalizedWithoutLimitingMapZoom() {
        let preferences = WorkspacePreferences()
        preferences.map = .init(radius: .nan, projection: .bottom, mode: .auto, creatures: .auto)
        XCTAssertEqual(preferences.map.radius, 8)
        XCTAssertEqual(preferences.map.projection, .top)
        XCTAssertEqual(preferences.map.mode, .cave)
        preferences.map = .init(radius: 1_000_000_000)
        XCTAssertEqual(preferences.map.radius, 1_000_000_000)
        preferences.map = .init(radius: .greatestFiniteMagnitude)
        XCTAssertEqual(preferences.map.radius, 8)
        preferences.preview = .init(layers: ProjectionLayers(rawValue: Int.max))
        XCTAssertEqual(preferences.preview.layers, [.envelope, .aura, .cavern, .ground])
    }

    func testEditingPanelsShareOnePreferenceStore() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world) { _ in nil }
        let preferences = WorkspacePreferences()
        let first = EditingSession(document: document, preferences: preferences) { _ in }
        first.projections.shown = false
        first.projections.mode = .model
        let next = EditingSession(document: document, preferences: preferences) { _ in }
        XCTAssertFalse(next.projections.shown)
        XCTAssertEqual(next.projections.mode, .model)
        XCTAssertTrue(EditingSession(document: document) { _ in }.projections.shown)
    }
}
