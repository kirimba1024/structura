import Assets
import Document
import Editing
import Meshing
import Rendering
import WorldModel
import XCTest
@testable import Shell

@MainActor final class SceneEditingRegressionTests: XCTestCase {
    func testEntityFocusKeepsTheRegionAndEditCopyCapturesThatRegion() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.inheritedEnvironment = WorldEnvironment(time: 10620,raining: true,thundering: false)
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.select(bounds)
        let expected = try await editing.document.readSelection(bounds)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,fixture.value.entities ?? [])).first)
        editing.select(entity)
        XCTAssertEqual(editing.selectedEntity,entity)
        XCTAssertEqual(editing.regionRequest?.selection,bounds)
        session.workshop.editSelected()
        await session.workshop.waitUntilReady()
        let copy = try XCTUnwrap(session.workshop.editor?.editing)
        XCTAssertEqual(session.workshop.editor?.worldDayTime,10620)
        let copyBounds = try XCTUnwrap(copy.documentBounds)
        let actual = try await copy.document.readSelection(copyBounds)
        XCTAssertEqual(actual.size,expected.size)
        XCTAssertEqual(actual.indices,expected.indices)
        XCTAssertEqual(actual.entities,expected.entities)
        await session.shutdown()
    }

    func testPlacingTheSelectedCopyReturnsFromAPanelWithACursorGhost() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        editing.select(try XCTUnwrap(editing.documentBounds))
        session.workshop.editSelected()
        await session.workshop.waitUntilReady()
        session.openTools(.structure)
        session.workshop.returnToDocument()
        session.openTools(.structure)
        try await session.workshop.placeInDocument()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(editing.placement.followsCursor)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size,fixture.value.size)
        await session.shutdown()
    }

    func testIsolateKeepsTheDocumentAndEscapeReturnsToTheRegionBeforeShowingTheWorld() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.select(bounds)
        session.isolateSelection()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolation,bounds)
        XCTAssertNotNil(editing.isolatedTerrain)
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(session.canOrbitScene)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,fixture.value.entities ?? [])).first)
        editing.select(entity)
        session.escapeWorkspace(at: 1)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.selection,bounds)
        XCTAssertEqual(editing.isolation,bounds)
        session.escapeWorkspace(at: 2)
        XCTAssertNil(editing.isolation)
        XCTAssertEqual(editing.selection,bounds)
        await session.shutdown()
    }

    func testBrushHoverShowsTheMaterialWithoutCreatingAnEditAndClearsOnLeavingTheScene() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.chooseMaterial("minecraft:stone")
        editing.choosePointerTool(.paint)
        let before = await editing.document.revision
        let point = BlockPosition(x: 3,y: 1,z: 4)
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNotNil(editing.presentedPreview?.render)
        XCTAssertEqual(editing.placement.hint?.extent.lower,point)
        let after = await editing.document.revision
        XCTAssertEqual(after,before)
        editing.hoverBrush(at: nil)
        await editing.previewWork.wait()
        XCTAssertNil(editing.placement.hint)
        XCTAssertNil(editing.presentedPreview)
        await fixture.session.shutdown()
    }

    func testWeatherPreviewPreservesClockAndLegacyWeatherOff() throws {
        let saved = WorldEnvironment(time: 18000,raining: false,thundering: false)
        XCTAssertEqual(WeatherPreview.world.environment(saved),saved)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.time,18000)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.raining,true)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.thundering,false)
        XCTAssertEqual(WeatherPreview.thunder.environment(saved)?.thundering,true)
        XCTAssertEqual(WeatherPreview.clear.environment(saved)?.raining,false)
        var view = ViewOptions()
        view.weather = false
        XCTAssertEqual(view.effectiveWeather,.clear)
        view.weatherMode = .rain
        XCTAssertEqual(view.effectiveWeather,.rain)
        XCTAssertEqual(try JSONDecoder().decode(ViewOptions.self,from: JSONEncoder().encode(view)),view)
    }

    func testOpeningASchematicStartsItsGhostInTheWorldAndKeepsItsDraftAvailable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.openTools(.structures)
        try await session.workshop.openForPlacement(fixture.file)
        XCTAssertTrue(session.showsScene)
        XCTAssertFalse(session.workshop.active)
        XCTAssertNotNil(session.workshop.editor?.editing)
        XCTAssertTrue(editing.placement.followsCursor)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size,fixture.value.size)
        XCTAssertEqual(editing.clipboardAnchor,BlockPosition(x: fixture.value.size.x/2,y: 0,z: fixture.value.size.z/2))
        await session.shutdown()
    }

    func testImportFromTheFilesPanelReturnsToCursorPlacementWithoutChangingTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let before = await editing.document.revision
        session.openTools(.files)
        editing.importStructure(from: fixture.file)
        await editing.settleCurrentAction()
        session.showPlacementInScene()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(editing.placement.followsCursor)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size,fixture.value.size)
        let after = await editing.document.revision
        XCTAssertEqual(after,before)
        await session.shutdown()
    }
}
