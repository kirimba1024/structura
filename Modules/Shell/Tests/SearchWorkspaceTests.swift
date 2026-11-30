import AppKit
import Assets
import Concurrency
import DataEditing
import DataUI
import Document
import Formats
import Inspection
import Meshing
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SearchWorkspaceTests: XCTestCase {
    func testVisualChoiceKeepsExactKindQueryAndExistingResultsWithoutStartingAnEditOrSearch() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let search = editing.search
        search.kind = .blocks
        search.text = "chest"
        search.find(selection: nil, cells: nil, center: session.camera.position)
        await search.waitUntilIdle()
        let total = search.result?.total
        let query = search.resultQuery
        let searchedArea = search.resultArea
        let generation = search.generation
        let source = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        func entry(_ id: String, _ kinds: Set<String>) -> ResourceGuide.Entry {
            .init(id: id, name: id, kinds: kinds, description: "", tags: [], properties: [:])
        }
        search.text = "f2d259bb-9d44-4012-9475-d24746d9a740"
        let text = search.text
        let kinds = search.kinds
        _ = ResourceBrowserSession(materials: editing.exportMaterials, kind: "block")
        XCTAssertEqual(search.text, text)
        XCTAssertEqual(search.kinds, kinds)
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:wither", ["entity", "effect"]), kind: "entity"), editing: editing))
        XCTAssertEqual(search.text, "minecraft:wither")
        XCTAssertEqual(search.kinds, [.creatures])
        XCTAssertEqual(search.target?.kind, .entity)
        XCTAssertEqual(search.target?.id, "minecraft:wither")
        XCTAssertFalse(session.chooseSearchTarget(.resource(entry("minecraft:wither", ["entity", "effect"]), kind: "effect"), editing: editing))
        XCTAssertEqual(search.kinds, [.creatures])
        search.kinds = [.inventory]
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:stone", ["block", "item"]), kind: "block"), editing: editing))
        XCTAssertEqual(search.kinds, [.inventory])
        XCTAssertEqual(search.target?.kind, .item)
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:diamond_sword", ["item"]), kind: "item"), editing: editing))
        XCTAssertEqual(search.kinds, [.inventory])
        search.kinds = [.blocks]
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:diamond_sword", ["item"]), kind: "item"), editing: editing))
        XCTAssertEqual(search.kinds, [.items])
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:item", ["entity"]), kind: "entity"), editing: editing))
        XCTAssertEqual(search.kinds, [.items])
        XCTAssertEqual(search.result?.total, total)
        XCTAssertEqual(search.resultQuery, query)
        XCTAssertEqual(search.resultArea, searchedArea)
        XCTAssertEqual(search.generation, generation)
        XCTAssertFalse(search.running)
        XCTAssertNil(editing.preview)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testMissingSelectionCannotBroadenSearchAndMissingProfilesExplainTheirSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let search = editing.search
        search.kind = .blocks
        search.text = "stone"
        search.inSelection = true
        search.find(selection: BlockSelection(.zero, .init(x: 1, y: 0, z: 1)), cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 4)
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 0)
        XCTAssertEqual(search.result?.searchedColumns, 0)
        XCTAssertTrue(search.status.contains("Select an area or turn off In selection"), search.status)
        search.inSelection = false
        search.kind = .players
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertTrue(search.status.contains("Open a world to search saved player profiles"), search.status)
        XCTAssertEqual(search.result?.total, 0)
        await fixture.session.shutdown()
    }

    func testUnfinishedChunksAreCountedAsSkippedAndCorruptionStillAppearsInIssues() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/search-coverage")) { address in
            if address == ColumnAddress(x: 1, z: 0) { throw WorldError.notGenerated }
            if address == ColumnAddress(x: 2, z: 0) { throw WorldError.invalid("Bad NBT") }
            return DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let issues = IssueLog(directory: nil)
        let search = ObjectSearchSession(document: document)
        search.issues = issues
        search.inSelection = true
        search.kind = .blocks
        search.find(selection: BlockSelection(.zero, .init(x: 47, y: 15, z: 15)), cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.searchedColumns, 1)
        XCTAssertEqual(search.result?.unfinishedColumns, 1)
        XCTAssertEqual(search.result?.unavailableColumns, 1)
        XCTAssertTrue(search.status.contains("1 unfinished chunk skipped · partial coverage"), search.status)
        XCTAssertEqual(issues.issues.count, 1)
        XCTAssertTrue(issues.issues.first?.text.contains("Bad NBT") == true)
    }

    func testSearchNavigationRejectsAnOldResultBeforeMovingTheCamera() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openSearch()
        editing.search.kind = .blocks
        editing.search.text = "chest"
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        let match = try XCTUnwrap(editing.search.chosen)
        editing.search.documentChanged(revision: editing.documentRevision + 1)
        let original = session.camera.position
        await session.goToSearchResult(match, editing: editing)
        XCTAssertEqual(session.camera.position, original)
        await session.openSearchResultProperties(match, editing: editing)
        XCTAssertNil(session.dataEditor)
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        await session.goToSearchResult(try XCTUnwrap(editing.search.chosen), editing: editing)
        XCTAssertNotEqual(session.camera.position, original)
        XCTAssertEqual(session.toolWorkspace, .search)
        await session.shutdown()
    }

    func testEarlierSearchActionsCannotReplaceTheNewSection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openSearch()
        editing.search.kind = .blocks
        editing.search.text = "chest"
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        let match = try XCTUnwrap(editing.search.chosen)
        let navigation = session.beginSearchNavigation(editing)
        let camera = session.camera.position
        session.toggleTools(.history)
        await session.goToSearchResult(match, editing: editing, navigation: navigation)
        await session.openSearchResultProperties(match, editing: editing, navigation: navigation)
        XCTAssertEqual(session.toolWorkspace, .history)
        XCTAssertNil(session.dataEditor)
        XCTAssertEqual(session.camera.position, camera)
        session.toggleTools(.history)
        XCTAssertNil(session.toolWorkspace)

        session.openSearch()
        let beforeFlight = session.beginSearchNavigation(editing)
        session.chooseFly()
        await session.goToSearchResult(match, editing: editing, navigation: beforeFlight)
        await session.openSearchResultProperties(match, editing: editing, navigation: beforeFlight)
        XCTAssertTrue(session.isFlying)
        XCTAssertNil(session.dataEditor)
        XCTAssertEqual(session.camera.position, camera)

        session.startSelecting()
        session.openSearch()
        let beforeSelection = session.beginSearchNavigation(editing)
        let next = BlockPosition(x: 6, y: 1, z: 6)
        editing.choose(next, extending: false)
        await editing.waitForSelection()
        await session.goToSearchResult(match, editing: editing, navigation: beforeSelection)
        await session.openSearchResultProperties(match, editing: editing, navigation: beforeSelection)
        XCTAssertEqual(editing.selection, BlockSelection(next, next))
        XCTAssertNil(session.dataEditor)
        XCTAssertEqual(session.camera.position, camera)

        await session.goToSearchResult(match, editing: editing)
        XCTAssertNotEqual(session.camera.position, camera)
        XCTAssertEqual(session.toolWorkspace, .search)
        await session.shutdown()
    }

    func testSearchKeepsAreaPickingAndRejectsTransformReleasesBeforeAndAfterPreparation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = await editing.document.snapshot().stateDigest
        let entities = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        let camera = CameraSnapshot(
            position: SIMD3(14, 12, -10), forward: simd_normalize(SIMD3<Float>(-8, -10, 16)), aspect: 1.6, inputAt: nil, orthographicSpan: 18)
        editing.setApplyImmediately(true)
        for groupMove in [false, true] {
            for prepared in [false, true] {
                session.choosePointerTool(.select)
                if groupMove {
                    try await editing.selectEntities(entities)
                } else {
                    editing.select(BlockSelection(.init(x: 5, y: 0, z: 5), .init(x: 5, y: 0, z: 5)))
                }
                session.input.prefersLook = false
                session.input.active = true
                let viewport = MetalViewport(session: session)
                viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
                viewport.layout()
                viewport.updateGizmo(camera: camera)
                let gizmo = viewport.gizmo
                let handle = try XCTUnwrap(gizmo.handles.first { $0.axis == 0 })
                let start =
                    groupMove
                    ? CGPoint(x: 0.25 * handle.start.x + 0.75 * handle.end.x, y: 0.25 * handle.start.y + 0.75 * handle.end.y)
                    : try XCTUnwrap(handle.expansion)
                let projection = try XCTUnwrap(gizmo.projection)
                let center = gizmo.bodyBox.map { ($0.lower + $0.upper) / 2 } ?? projection.center
                let from = try XCTUnwrap(projection.project(center))
                let end = try XCTUnwrap(projection.project(center + SIMD3(1, 0, 0)))
                let release = CGPoint(x: start.x + end.x - from.x, y: start.y + end.y - from.y)
                func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
                    try XCTUnwrap(
                        NSEvent.mouseEvent(
                            with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                            pressure: 0))
                }
                gizmo.mouseDown(with: try mouse(.leftMouseDown, start))
                XCTAssertTrue(gizmo.isDragging)
                gizmo.mouseDragged(with: try mouse(.leftMouseDragged, release))
                if prepared {
                    await editing.waitForAction()
                    await editing.previewWork.wait()
                    XCTAssertNotNil(editing.preview)
                }
                session.openSearch()
                XCTAssertEqual(session.toolWorkspace, .search)
                XCTAssertTrue(session.canPickScene)
                XCTAssertFalse(session.canManipulateScene)
                gizmo.mouseUp(with: try mouse(.leftMouseUp, release))
                await editing.waitForAction()
                await editing.previewWork.wait()
                XCTAssertNil(editing.preview)
                XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
                viewport.updateGizmo(camera: camera)
                XCTAssertTrue(gizmo.handles.isEmpty)
            }
        }

        let viewport = MetalViewport(session: session)
        session.input.prefersLook = false
        session.input.active = true
        for (key, position) in [(ViewportKey.cornerA, SIMD3<Double>(4, 0, 4)), (ViewportKey.cornerB, SIMD3<Double>(6, 2, 6))] {
            session.camera.position = position
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key))
            viewport.keyDown(with: event)
        }
        let area = BlockSelection(.init(x: 4, y: 0, z: 4), .init(x: 6, y: 2, z: 6))
        XCTAssertEqual(editing.selection, area)
        XCTAssertEqual(session.toolWorkspace, .search)
        editing.search.kind = .blocks
        editing.search.text = "chest"
        editing.search.inSelection = true
        editing.search.find(selection: editing.selection, cells: editing.selectedCells, center: session.camera.position)
        await editing.search.waitUntilIdle()
        XCTAssertEqual(editing.search.result?.total, 1)
        XCTAssertFalse(EditorCommand.delete.enabled(in: session))
        let unchanged = await editing.document.snapshot().stateDigest
        XCTAssertEqual(unchanged, original)
        await session.shutdown()
    }

    func testSearchAndLocalGoKeepPinnedPasteThroughCancelAndApply() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        editing.select(BlockSelection(.init(x: 5, y: 0, z: 5), .init(x: 6, y: 1, z: 5)))
        session.copySelection()
        await editing.waitForAction()
        let original = await editing.document.snapshot()
        let camera = session.camera
        let initialCamera = session.cameraPresentation

        for command in [EditorCommand.cancel, .apply] {
            session.camera = camera
            session.pasteClipboard()
            editing.setPlacementCoordinate(.x, to: 3)
            editing.setPlacementCoordinate(.y, to: 1)
            editing.setPlacementCoordinate(.z, to: 1)
            await editing.previewWork.wait()
            editing.transform(mirror: false)
            await editing.waitForAction()
            await editing.previewWork.wait()
            let published = try XCTUnwrap(editing.presentedPreview)
            let plan = try XCTUnwrap(published.proposal.placement)
            let render = try XCTUnwrap(published.render?.identity)
            XCTAssertNotNil(published.edit)
            XCTAssertTrue(editing.placement.pinnedCopy)
            XCTAssertEqual(plan.clipboard.size, SIMD3(1, 2, 2))

            WorkspaceCommand.findObjects.perform(in: session)
            XCTAssertEqual(session.toolWorkspace, .search)
            XCTAssertFalse(session.canPickScene)
            XCTAssertFalse(session.canManipulateScene)
            XCTAssertEqual(editing.presentedPreview?.generation, published.generation)
            editing.search.kind = .blocks
            editing.search.text = "chest"
            editing.search.find(selection: nil, cells: nil, center: session.camera.position)
            await editing.search.waitUntilIdle()
            let match = try XCTUnwrap(editing.search.chosen)
            let panel = ObjectSearchPanel(search: editing.search, editing: editing, session: session)
            XCTAssertEqual(panel.rowNavigationHint(for: match), "Double-click to go to \(match.name) · \(match.identity)")
            let playerID = "22345678-1234-1234-1234-123456789abc"
            let remotePlayer = ObjectMatch(
                id: 0, isCreature: true, identity: playerID, block: nil, position: SIMD3(12, 16, 12), label: "Alex", playerID: playerID,
                dimension: "minecraft:the_nether")
            let playerWithoutPosition = ObjectMatch(
                id: 0, isCreature: true, identity: playerID, block: nil, position: nil, label: "Alex", playerID: playerID,
                dimension: "minecraft:the_nether")
            XCTAssertEqual(
                panel.rowNavigationHint(for: remotePlayer), "Alex · \(playerID)\nApply or cancel the current preview before changing dimensions.")
            XCTAssertEqual(
                panel.rowNavigationHint(for: playerWithoutPosition),
                "Alex · \(playerID)\nThis profile has no valid saved position. Apply or cancel the current preview first.")
            let selected = await session.selectSearchResult(match, editing: editing)
            XCTAssertFalse(selected)
            XCTAssertEqual(session.searchPropertiesUnavailable(editing: editing), "Apply or cancel the current preview first.")
            await session.openSearchResultProperties(match, editing: editing)
            XCTAssertNil(session.dataEditor)
            await session.goToSearchResult(match, editing: editing)
            XCTAssertNotEqual(session.cameraPresentation, initialCamera)
            XCTAssertEqual(session.toolWorkspace, .search)
            XCTAssertTrue(editing.placement.pinnedCopy)

            session.escapeWorkspace()
            XCTAssertEqual(session.selectedPointerTool, .paint)
            XCTAssertNil(session.toolWorkspace)
            XCTAssertEqual(editing.presentedPreview?.generation, published.generation)
            XCTAssertEqual(editing.presentedPreview?.render?.identity, render)
            XCTAssertEqual(editing.presentedPreview?.proposal.placement?.contentID, plan.contentID)
            XCTAssertEqual(editing.presentedPreview?.proposal.placement?.origin, plan.origin)
            XCTAssertTrue(editing.placement.pinnedCopy)
            XCTAssertTrue(command.enabled(in: session))
            command.perform(in: session)
            await editing.waitForAction()
            XCTAssertNil(editing.preview)
            if command == .cancel {
                XCTAssertNil(session.searchPropertiesUnavailable(editing: editing))
                XCTAssertEqual(
                    panel.rowNavigationHint(for: playerWithoutPosition),
                    "Alex · \(playerID)\nThis profile has no valid saved position. Open Properties to inspect it.")
            }
            let after = await editing.document.snapshot()
            XCTAssertEqual(after.stateDigest == original.stateDigest, command == .cancel)
            XCTAssertEqual(editing.statusModel.history.entries.count, command == .apply ? 1 : 0)
        }
        await session.shutdown()
    }

    func testNewPlayerGoRejectsEarlierFramingWhileTheProfileLoads() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        guard case .compound(var profile) = scenario.player.player else { return XCTFail("Expected saved player fields") }
        let targetID = "22345678-1234-1234-1234-123456789abc"
        profile["Pos"] = .list(type: 6, [.double(12.5), .double(16), .double(12.5)])
        let targetFile = scenario.file.deletingLastPathComponent().appendingPathComponent(targetID + ".dat")
        try Deflater.encode(NBTWriter.encode(.compound(profile)), gzip: true).write(to: targetFile)
        let readStarted = expectation(description: "The newer Go is reading its saved profile")
        let allowRead = ExecutionGate()
        let delayTargetRead = Mutex(false)
        let worker = WorkPool(name: "Search profile", count: 1)
        let players = PlayerSession(
            worker: worker,
            readProfile: { reference in
                if reference.id == targetID, delayTargetRead.withLock({ $0 }) {
                    readStarted.fulfill()
                    await allowRead.wait()
                }
                return try await worker.run { try PlayerStorage.load(reference) }
            })
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]), players: players)
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        session.openSearch()
        await players.loadIfNeeded()
        XCTAssertEqual(players.chosen, scenario.player.id)
        let center = SIMD3<Double>(4.5, 15.5, 4.5)
        editing.search.kinds = [.blocks, .players]
        editing.search.find(selection: nil, cells: nil, center: center, playersWorld: scenario.world, dimension: session.dimensionID)
        await editing.search.waitUntilIdle()
        let results = try XCTUnwrap(editing.search.result)
        let block = try XCTUnwrap(results.matches.first { $0.position == center && $0.playerID == nil })
        let player = try XCTUnwrap(results.matches.first { $0.playerID == targetID })
        let camera = session.camera
        let initialCamera = session.cameraPresentation
        await session.goToSearchResult(block, editing: editing)
        XCTAssertNotEqual(session.cameraPresentation, initialCamera)
        session.camera = camera

        let frameFinished = expectation(description: "The earlier frame completed while the profile read was held")
        let first = session.beginSearchNavigation(editing)
        let pendingFrame = try XCTUnwrap(session.goToObject(center, searchNavigation: first))
        let generation = editing.search.generation
        let second = session.beginSearchNavigation(editing)
        delayTargetRead.withLock { $0 = true }
        let pendingPlayer = Task { await session.goToSearchResult(player, editing: editing, navigation: second) }
        Task {
            await pendingFrame.value
            frameFinished.fulfill()
        }
        await fulfillment(of: [readStarted, frameFinished], timeout: 5)
        XCTAssertEqual(editing.search.generation, generation)
        XCTAssertEqual(session.cameraPresentation, initialCamera)
        XCTAssertNil(session.framingMessage)
        await allowRead.release()
        await pendingPlayer.value
        XCTAssertEqual(players.chosen, targetID)
        XCTAssertNotEqual(session.cameraPresentation, initialCamera)
        XCTAssertEqual(session.toolWorkspace, .search)
        await session.shutdown()
    }

    func testChangingSearchRowOrPageRejectsThePendingPlayerAction() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let targetID = "22345678-1234-1234-1234-123456789abc"
        let targetFile = scenario.file.deletingLastPathComponent().appendingPathComponent(targetID + ".dat")
        var profile = try SaveWorldFixture.fields(scenario.player.root)
        profile["Name"] = .string("Riley")
        profile["Pos"] = .list(type: 6, [.double(12.5), .double(75), .double(12.5)])
        try Deflater.encode(NBTWriter.encode(.compound(profile)), gzip: true).write(to: targetFile)

        var otherProfile = try SaveWorldFixture.fields(scenario.player.root)
        otherProfile["Pos"] = .list(type: 6, [.double(3.5), .double(22), .double(3.5)])
        try Deflater.encode(NBTWriter.encode(.compound(otherProfile)), gzip: true).write(to: scenario.file)
        let started = [expectation(description: "Properties starts reading"), expectation(description: "Go starts reading")]
        let releases = [ExecutionGate(), ExecutionGate()]
        let delayed = Mutex<Int?>(nil)
        let worker = WorkPool(name: "Search choice", count: 1)
        let players = PlayerSession(
            worker: worker,
            readProfile: { reference in
                if reference.id == targetID, let index = delayed.withLock({ $0 }) {
                    started[index].fulfill()
                    await releases[index].wait()
                }
                return try await worker.run { try PlayerStorage.load(reference) }
            })
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]), players: players)
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        session.openSearch()
        await players.loadIfNeeded()
        XCTAssertEqual(players.chosen, scenario.player.id)

        let search = editing.search
        search.kinds = [.blocks, .players]
        search.find(selection: nil, cells: nil, center: SIMD3(8, 75, 0), playersWorld: scenario.world, dimension: session.dimensionID)
        await search.waitUntilIdle()
        XCTAssertGreaterThan(search.pageCount, 1)
        let target = try XCTUnwrap(search.rows.first { $0.playerID == targetID })
        let other = try XCTUnwrap(search.rows.first { $0.playerID == scenario.player.id })
        let camera = session.cameraPresentation

        for index in started.indices {
            search.chosen = target
            let navigation = session.beginSearchNavigation(editing)
            delayed.withLock { $0 = index }
            let pending = Task {
                if index == 0 {
                    await session.openSearchResultProperties(target, editing: editing, navigation: navigation)
                } else {
                    await session.goToSearchResult(target, editing: editing, navigation: navigation)
                }
            }
            await fulfillment(of: [started[index]], timeout: 5)
            if index == 0 {
                search.chosen = other
                search.chosen = target
            } else {
                search.turnPage(1)
                XCTAssertEqual(search.page, 1)
            }
            await releases[index].release()
            await pending.value
            delayed.withLock { $0 = nil }
            XCTAssertEqual(players.chosen, scenario.player.id)
            XCTAssertEqual(session.cameraPresentation, camera)
            XCTAssertEqual(session.toolWorkspace, .search)
            XCTAssertNil(session.dataEditor)
            XCTAssertNil(session.framingMessage)
        }

        search.turnPage(-1)
        search.chosen = other
        await session.goToSearchResult(other, editing: editing)
        XCTAssertNotEqual(session.cameraPresentation, camera, session.framingMessage ?? session.details)
        await session.openSearchResultProperties(other, editing: editing)
        XCTAssertEqual(session.dataEditor?.playerID, scenario.player.id)
        await session.shutdown()
    }

    func testUnloadedPlayerInventoryPropertiesRequireTheOriginalStackAtItsPath() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let targetID = "22345678-1234-1234-1234-123456789abc"
        let targetFile = scenario.file.deletingLastPathComponent().appendingPathComponent(targetID + ".dat")
        let diamond = try XCTUnwrap(scenario.player.player["EnderItems"]?.items.first)
        let stone: NBT = .compound(["id": .string("minecraft:stone"), "count": .int(2), "Slot": .byte(7)])
        var profile = try SaveWorldFixture.fields(scenario.player.root)
        profile["Name"] = .string("Riley")
        func write(_ items: [NBT]) throws {
            profile["EnderItems"] = .list(type: 10, items)
            try Deflater.encode(NBTWriter.encode(.compound(profile)), gzip: true).write(to: targetFile, options: .atomic)
        }

        try write([diamond, stone])
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        session.openSearch()
        await session.players.loadIfNeeded()
        XCTAssertEqual(session.players.chosen, scenario.player.id)

        let search = editing.search
        search.kind = .inventory
        search.includesPlayers = true
        search.text = "diamond"
        for replacement in [[stone, diamond], [stone], [diamond, stone]] {
            try write([diamond, stone])
            search.find(selection: nil, cells: nil, center: .zero, playersWorld: scenario.world, dimension: session.dimensionID)
            await search.waitUntilIdle()
            let match = try XCTUnwrap(search.rows.first { $0.playerID == targetID }, search.status)
            XCTAssertEqual(match.item?.path, [.key("EnderItems"), .index(0)])
            search.chosen = match
            if replacement != [diamond, stone] { try write(replacement) }
            await session.openSearchResultProperties(match, editing: editing)
            if replacement == [diamond, stone] {
                XCTAssertEqual(session.dataEditor?.playerID, targetID)
                XCTAssertEqual(session.dataEditor?.focusPath, [.key("EnderItems"), .index(0), .key("count")])
                XCTAssertEqual(session.dataEditor?.tab, .fields)
            } else {
                XCTAssertNil(session.dataEditor)
                XCTAssertEqual(session.toolWorkspace, .search)
                XCTAssertEqual(session.players.chosen, scenario.player.id)
                XCTAssertTrue(search.stale)
                XCTAssertTrue(search.status.contains("Run Find again"), search.status)
            }
        }
        await session.shutdown()
    }

    func testPropertiesOfSearchResultsOpenExactBlockAndEntityInventoryFieldsInTheSharedEditor() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let item: NBT = .compound(["id": .string("minecraft:diamond"), "count": .int(3), "Slot": .byte(2), "Foreign": .long(42)])
        let source = fixture.value
        let objects = try source.objects.map { object in
            BlockEntity(
                position: object.position,
                data: try NBTPath(components: [.key("Items")]).replacing(in: object.data, with: .list(type: 10, [item])))
        }
        let first = try XCTUnwrap(source.entities?.first)
        guard case .compound(var root) = first else { return XCTFail("Expected an entity compound") }
        root["HandItems"] = .list(type: 10, [item])
        let value = BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: source.palette, indices: source.indices, objects: objects,
            entities: [.compound(root)])
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let before = await editing.document.snapshot()
        let search = editing.search
        search.kind = .inventory
        search.text = "diamond"
        search.find(selection: nil, cells: nil, center: session.camera.position)
        await search.waitUntilIdle()
        let matches = try XCTUnwrap(search.result?.matches)
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(Set(matches.map(\.isCreature)), [false, true])
        for match in matches {
            await session.openSearchResultProperties(match, editing: editing)
            await editing.waitForDataChange()
            let context = try XCTUnwrap(session.dataEditor)
            let expected: [NBTPath.Component] =
                match.isCreature
                ? [.key("Entities"), .index(0), .key("HandItems"), .index(0), .key("count")]
                : [.key("Items"), .index(0), .key("count")]
            XCTAssertEqual(context.target, match.isCreature ? .entities : .block)
            XCTAssertEqual(context.focusPath, expected)
            XCTAssertEqual(context.tab, .fields)
            XCTAssertEqual(context.request?.selection, editing.selection)
            if match.isCreature { XCTAssertEqual(editing.selectedEntity, match.entity) }
            session.closeDataEditor()
        }
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testPropertiesOfSavedPlayerResultsKeepTheirProfileAndExactInventoryPath() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let search = editing.search
        for inventory in [false, true] {
            search.kind = inventory ? .inventory : .players
            search.includesPlayers = inventory
            search.text = inventory ? "diamond" : "Alex"
            search.find(selection: nil, cells: nil, center: .zero, playersWorld: scenario.world, dimension: session.dimensionID)
            await search.waitUntilIdle()
            let match = try XCTUnwrap(search.chosen, search.status)
            XCTAssertEqual(match.playerID, scenario.player.id)
            await session.openSearchResultProperties(match, editing: editing)
            let context = try XCTUnwrap(session.dataEditor)
            XCTAssertEqual(context.target, .player)
            XCTAssertEqual(context.playerID, scenario.player.id)
            XCTAssertEqual(context.tab, inventory ? .fields : .properties)
            XCTAssertEqual(context.focusPath, inventory ? [.key("EnderItems"), .index(0), .key("count")] : nil)
            XCTAssertEqual(session.players.selected?.id, scenario.player.id)
            session.closeDataEditor()
        }
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    func testSearchTabAndMenuUseTheExistingSearchAndKeepItsSettingsAndResults() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.search.text = "chest"
        editing.search.kind = .blocks
        editing.search.scope = .wholeWorld
        session.choosePointerTool(.paint)
        session.openSearch()
        XCTAssertEqual(session.toolWorkspace, .search)
        XCTAssertFalse(session.paintCatalogShown)
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        let result = try XCTUnwrap(editing.search.result)
        XCTAssertGreaterThan(result.total, 0)
        let search = editing.search
        session.choosePointerTool(.erase)
        let menus = ApplicationMenu(session: session)
        let find = try XCTUnwrap(menus.root.item(withTitle: "Edit")?.submenu?.item(withTitle: WorkspaceCommand.findObjects.title))
        let action = try XCTUnwrap(find.action)
        XCTAssertEqual(find.keyEquivalent, "f")
        XCTAssertTrue(find.keyEquivalentModifierMask.contains(.command))
        let firstRequest = session.searchFocusRequest
        _ = find.perform(action, with: find)
        XCTAssertEqual(session.searchFocusRequest, firstRequest + 1)
        let section = session.workspaceRevision
        let pendingNavigation = session.beginSearchNavigation(editing)
        XCTAssertTrue(pendingNavigation.isCurrent(in: session, editing: editing))
        _ = find.perform(action, with: find)
        XCTAssertEqual(session.searchFocusRequest, firstRequest + 2)
        XCTAssertEqual(session.workspaceRevision, section)
        XCTAssertTrue(pendingNavigation.isCurrent(in: session, editing: editing))
        XCTAssertEqual(session.toolWorkspace, .search)
        XCTAssertTrue(editing.search === search)
        XCTAssertEqual(editing.search.text, "chest")
        XCTAssertEqual(editing.search.kind, .blocks)
        XCTAssertEqual(editing.search.scope, .wholeWorld)
        XCTAssertEqual(editing.search.result?.total, result.total)
        XCTAssertTrue(ObjectSearchKind.allCases.contains(.inventory))
        XCTAssertTrue(ObjectSearchKind.allCases.contains(.blockData))
        await session.shutdown()
    }

    func testPlayersAreFoundByNameAndUUIDAcrossDimensionsWithoutChangingFiles() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        for query in ["Alex", String(scenario.player.id.prefix(8))] {
            editing.search.kind = .players
            editing.search.text = query
            editing.search.find(selection: nil, cells: nil, center: .zero, playersWorld: scenario.world, dimension: session.dimensionID)
            await editing.search.waitUntilIdle()
            let found = try XCTUnwrap(editing.search.chosen, editing.search.status)
            XCTAssertEqual(found.playerID, scenario.player.id)
            XCTAssertEqual(found.position, scenario.player.position)
            XCTAssertEqual(found.dimension, scenario.player.dimension)
            XCTAssertEqual(found.name, scenario.player.name)
            XCTAssertEqual(editing.search.result?.searchedColumns, 0)
        }
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }
}
