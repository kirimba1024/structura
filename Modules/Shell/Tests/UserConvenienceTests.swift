import AppKit
import Editing
import Formats
import Inspection
import Meshing
import Metal
import PixelUI
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class UserConvenienceTests: XCTestCase {
    func testMaterialReplacePreservesPropertiesInTheExactPreviewAndOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let document = editing.document
        let states = try (0..<20).map { i in
            try BlockCatalog.resolve("oak_leaves[distance=\(i%7+1),persistent=\(i%2 == 0 ? "true" : "false"),waterlogged=true]")
        }
        let value = try BlockClipboard(dataVersion: 3955, size: SIMD3(20, 1, 1), palette: states, indices: (0..<20).map(UInt32.init), objects: [])
            .compactingPalette()
        let selection = value.selection(at: .init(x: 1, y: 1, z: 1))
        _ = try await document.edit([RegionEdit(selection: selection, pasting: value)], label: "Leaves", id: UUID())
        await editing.refreshStatus()
        editing.select(selection)
        editing.materialModel.replaceIdentifier = "oak_leaves"
        editing.materialModel.replacement.blockIdentifier = "spruce_leaves"
        editing.materialModel.replaceMatch = .material
        editing.propose(erase: false, replace: true)
        await editing.previewWork.wait()
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
        let original = try await document.readSelection(selection)
        for i in 0..<20 { XCTAssertEqual(original.state(.init(x: i, y: 0, z: 0)), states[i]) }
        if case .edit(let request, _, _) = editing.preview {
            XCTAssertEqual(request.materialReplacement, try BlockState(identifier: "spruce_leaves"))
        } else {
            XCTFail("Missing material replacement")
        }
        try await snapshot(
            EditingPanel(editing: editing, session: fixture.session).frame(width: 320), size: CGSize(width: 320, height: 650), name: "replace-material")
        editing.apply()
        await editing.waitForAction()
        let accepted = try await document.readSelection(selection)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertEqual(history.entries.last?.commandID, prepared.command.identifier)
        XCTAssertEqual(history.entries.last?.label, "Replace Oak Leaves → Spruce Leaves · Material")
        for i in 0..<20 {
            XCTAssertEqual(accepted.state(.init(x: i, y: 0, z: 0))?.name, "minecraft:spruce_leaves")
            XCTAssertEqual(accepted.state(.init(x: i, y: 0, z: 0))?.properties, states[i].properties)
        }
        editing.undo()
        await editing.waitForAction()
        let restored = try await document.readSelection(selection)
        for i in 0..<20 { XCTAssertEqual(restored.state(.init(x: i, y: 0, z: 0)), states[i]) }
        editing.redo()
        await editing.waitForAction()
        let redone = try await document.readSelection(selection)
        XCTAssertEqual(redone.palette, accepted.palette)
        XCTAssertEqual(redone.indices, accepted.indices)
        await fixture.session.shutdown()
    }

    func testOpenFailureDoesNotClassifyArbitraryDiagnosticText() {
        for detail in ["NBT root must be a compound", "Unsupported structure format", "Truncated binary data at byte 12", "Trailing NBT bytes"] {
            let failure = DocumentOpenFailure(name: "broken.nbt", error: WorldError.invalid(detail), retry: {})
            XCTAssertEqual(failure.message, detail)
            XCTAssertEqual(failure.details, detail)
        }
    }

    func testFailedFirstOpenShowsItsReasonAndRetryReopensTheSameFile() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let broken = fixture.root.appendingPathComponent("broken.nbt")
        let session = fixture.session
        let invalidFiles = [
            (Data([0]), "NBT root must be a compound", "readable Minecraft data"),
            (Data([10]), "Truncated binary data", "incomplete or damaged"),
            (try NBTWriter.encode(.compound([:])) + Data([0]), "Trailing NBT bytes", "incomplete or damaged"),
            (try NBTWriter.encode(.compound(["DataVersion": .int(3955)])), "Unsupported structure format", "not a supported Minecraft structure"),
        ]
        for (bytes, reason, explanation) in invalidFiles {
            try bytes.write(to: broken)
            session.open(broken, preparedMaterials: try TestResources.materials())
            await session.waitForOpening()
            XCTAssertNil(session.editing)
            let failure = try XCTUnwrap(session.openingFailure)
            XCTAssertEqual(failure.name, "broken.nbt")
            XCTAssertTrue(failure.message.contains(explanation), failure.message)
            XCTAssertTrue(failure.details.hasPrefix(reason), failure.details)
            XCTAssertEqual(session.details, failure.message)
            XCTAssertTrue(session.issues.issues.contains { $0.text.contains(failure.details) })
            XCTAssertEqual(SceneLoadingState(session: session).messages, [failure.message, failure.details])
        }
        try await snapshot(
            WorkspaceView(session: session).frame(width: 1040, height: 480), size: CGSize(width: 1040, height: 480), name: "opening-error-with-retry")
        try StructureFormat.write(fixture.value, to: broken)
        session.retryOpening()
        await session.waitForOpening()
        XCTAssertNil(session.openingFailure)
        XCTAssertEqual(session.editing?.structure?.file, broken)
        await session.shutdown()
    }

    func testOpeningFailurePreservesTheCurrentDocumentAndCanBeDismissed() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let camera = AsyncTestCheckpoint(session.camera.position)
        let selection = editing.selection
        session.open(fixture.root.appendingPathComponent("missing.nbt"))
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        XCTAssertEqual(session.camera.position, camera.value)
        XCTAssertEqual(editing.selection, selection)
        let failure = try XCTUnwrap(session.openingFailure)
        XCTAssertTrue(failure.message.contains("no longer available"), failure.message)
        XCTAssertFalse(failure.details.isEmpty)
        session.dismissOpeningFailure()
        XCTAssertNil(session.openingFailure)
        XCTAssertTrue(session.editing === editing)
        await session.shutdown()
    }

    func testImportedPlacementRotatesAndMirrorsBeforeOneApplyAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        editing.setApplyImmediately(false)
        editing.importStructure(from: fixture.file)
        await editing.waitForDataChange()
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        let ray = fixture.ray(8.5)
        XCTAssertTrue(editing.beginStructureStroke(ray))
        editing.releaseStructureStroke(ray)
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        await editing.rotationWork.wait()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.rotationAxes.contains(.y))
        XCTAssertFalse(editing.placement.followsCursor)
        let viewport = MetalViewport(session: session)
        session.input.active = true
        session.input.prefersLook = false
        viewport.keyDown(with: try key(.init(), code: ViewportKey.rotate))
        await editing.waitForAction()
        await editing.rotationWork.wait()
        XCTAssertEqual(editing.preview?.placement?.clipboard.size, SIMD3(8, 8, 32))
        XCTAssertEqual(editing.virtualStructure?.value.size, fixture.value.size, "Adjusting a pinned copy keeps the source brush unchanged")
        XCTAssertFalse(editing.placement.followsCursor)
        editing.mirrorAxis = .x
        let beforeMirror = try XCTUnwrap(editing.preview?.placement)
        let anchor = editing.placementAnchor
        editing.transform(mirror: true)
        await editing.waitForAction()
        await editing.rotationWork.wait()
        let mirrored = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(mirrored.origin, beforeMirror.origin)
        XCTAssertEqual(editing.placementAnchor, BlockTransform(axis: .x, mirror: true).point(anchor, size: beforeMirror.clipboard.size))
        XCTAssertEqual(mirrored.clipboard.objects.first?.data["CustomChest"], .long(99))
        XCTAssertNil(mirrored.source)
        let target = BlockPosition(x: 10, y: 1, z: 2)
        editing.blockTransform.move(target, in: editing)
        await editing.blockTransform.waitUntilIdle()
        editing.blockTransform.finish(in: editing)
        await editing.blockTransform.waitUntilIdle()
        XCTAssertNotNil(editing.preview)
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        try await snapshot(
            WorkspaceInspector(session: session, editing: editing, height: 650), size: CGSize(width: 320, height: 650), name: "placement-rotate-mirror")
        editing.apply()
        await editing.waitForAction()
        let applied = await editing.document.history()
        XCTAssertEqual(applied.entries.count, 1)
        XCTAssertEqual(editing.selection?.lower, target)
        editing.undo()
        await editing.waitForAction()
        let restored = await editing.document.bounds
        XCTAssertEqual(restored, BlockSelection(.zero, BlockPosition(x: 31, y: 7, z: 7)))
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testAllStatesReplacementUsesSelectionBoundsAndKeepsUnselectedBlocks() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let first = BlockPosition(x: 7, y: 1, z: 6)
        let second = BlockPosition(x: 8, y: 1, z: 6)
        let filtered = BlockPosition(x: 9, y: 2, z: 6)
        let horizontal = try BlockCatalog.resolve("oak_log[axis=x]")
        let vertical = try BlockCatalog.resolve("oak_log[axis=y]")
        for (point, state) in [(first, horizontal), (second, vertical), (filtered, horizontal)] {
            _ = try await editing.document.fill(BlockSelection(point, point), with: state, id: UUID())
        }
        await editing.refreshStatus()
        editing.select(BlockSelection(first, second))
        editing.materialModel.replacement.filterExpression = ""
        editing.materialModel.replaceIdentifier = "oak_log"
        editing.materialModel.replacement.blockIdentifier = "glass"
        editing.materialModel.replaceMatch = .allStates
        editing.propose(erase: false, replace: true)
        editing.apply()
        await editing.waitForAction()
        let column = try await editing.document.column(first.column)
        XCTAssertEqual(column?.sections[0]?.state(7, 1, 6), try BlockCatalog.resolve("glass"))
        XCTAssertEqual(column?.sections[0]?.state(8, 1, 6), try BlockCatalog.resolve("glass"))
        XCTAssertEqual(column?.sections[0]?.state(9, 2, 6), horizontal)
        XCTAssertEqual(column?.sections[0]?.state(9, 1, 6), .air)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(first.column)
        XCTAssertEqual(undone?.sections[0]?.state(7, 1, 6), horizontal)
        XCTAssertEqual(undone?.sections[0]?.state(8, 1, 6), vertical)
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.column(first.column)
        XCTAssertEqual(redone?.sections[0]?.state(7, 1, 6), try BlockCatalog.resolve("glass"))
        try await snapshot(
            EditingPanel(editing: editing, session: fixture.session).frame(width: 320), size: CGSize(width: 320, height: 650), name: "replace-all-states")
        await fixture.session.shutdown()
    }

    func testPublishedSearchResultsAreUsableWhileTheNextChunkIsStillLoading() async throws {
        let gate = ConvenienceSearchGate()
        let document = WorldDocument(
            world: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bounds: BlockSelection(.zero, BlockPosition(x: 31, y: 0, z: 0))
        ) { try await gate.read($0) }
        let search = ObjectSearchSession(document: document)
        search.kind = .blocks
        search.text = "stone"
        search.find(selection: nil, cells: nil, center: .zero)
        await gate.waitUntilHeld()
        XCTAssertTrue(search.running)
        XCTAssertEqual(search.result?.total, 1)
        let generation = search.generation
        let ready = await search.validate(generation: generation)
        XCTAssertTrue(ready)
        XCTAssertTrue(search.running)
        XCTAssertTrue(search.status.hasPrefix("Searching"))
        search.documentChanged(revision: 1)
        let stale = await search.validate(generation: generation)
        XCTAssertFalse(stale)
        search.cancel()
        let obsolete = await search.validate(generation: generation)
        XCTAssertFalse(obsolete)
        await gate.release()
        await search.waitUntilIdle()
    }

    func testHiddenPanelsExpandTheFrameAndControlsWithoutMovingTheCameraOrLosingInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let original = try SNBT.decode(editing.objectModel.objectNBT)
        editing.objectModel.objectNBT = try SNBT.encode(NBTPath(components: [.key("CustomChest")]).replacing(in: original, with: .long(100)))
        let input = editing.objectModel.objectNBT
        let context = session.dataEditor?.id
        let camera = session.cameraPresentation
        let viewport = MetalViewport(session: session)
        let bounds = CGRect(x: 0, y: 0, width: 1040, height: 480)
        viewport.frame = bounds
        var focused = 0
        session.focusScene = { focused += 1 }
        let device = try XCTUnwrap(session.device)
        let texture = try XCTUnwrap(
            device.makeTexture(descriptor: MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1040, height: 480, mipmapped: false)))
        let view = CameraSnapshot(position: camera.position, forward: camera.forward, aspect: 1040.0 / 480, inputAt: nil)
        XCTAssertEqual(viewport.sceneFrame(texture: texture, camera: view).visibleArea, SIMD4(0, 0, 1040, 480))
        session.toggleSidePanels()
        XCTAssertFalse(session.sidePanelsShown)
        XCTAssertEqual(focused, 1)
        XCTAssertEqual(session.sceneControlBounds(bounds), bounds.insetBy(dx: 8, dy: 8))
        XCTAssertEqual(viewport.sceneFrame(texture: texture, camera: view).visibleArea, SIMD4(0, 0, 1040, 480))
        XCTAssertEqual(session.cameraPresentation, camera)
        XCTAssertEqual(session.dataEditor?.id, context)
        XCTAssertEqual(editing.objectModel.objectNBT, input)
        try await snapshot(
            WorkspaceOverlays(session: session, editing: editing).frame(width: 1040, height: 480), size: bounds.size, name: "scene-panels-hidden")
        session.toggleSidePanels()
        XCTAssertTrue(session.sidePanelsShown)
        XCTAssertEqual(focused, 1)
        XCTAssertEqual(session.dataEditor?.id, context)
        XCTAssertEqual(editing.objectModel.objectNBT, input)
        session.closeDataEditor()
        session.toggleSidePanels()
        session.choosePointerTool(.paint)
        XCTAssertTrue(session.sidePanelsShown)
        await session.shutdown()
    }

    func testANewSearchCannotAdoptAnEarlierPendingNavigationOrSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let search = editing.search
        search.kind = .blocks
        search.text = "chest"
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        let match = try XCTUnwrap(search.chosen)
        let generation = search.generation
        let camera = AsyncTestCheckpoint(session.cameraPresentation)
        let selection = editing.selection
        search.find(selection: nil, cells: nil, center: .zero)
        await session.goToSearchResult(match, editing: editing, generation: generation)
        let selected = await session.selectSearchResult(match, editing: editing, generation: generation)
        XCTAssertFalse(selected)
        XCTAssertEqual(session.cameraPresentation, camera.value)
        XCTAssertEqual(editing.selection, selection)
        await search.waitUntilIdle()
        await session.shutdown()
    }

    private func key(_ flags: NSEvent.ModifierFlags, code: UInt16) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil, characters: "r",
                charactersIgnoringModifiers: "r", isARepeat: false, keyCode: code))
    }

    private func snapshot<V: View>(_ view: V, size: CGSize, name: String) async throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let host = NSHostingView(
            rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle())
        )
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}

private actor ConvenienceSearchGate {
    private var held: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func read(_ address: ColumnAddress) async throws -> DocumentSource? {
        if address.x == 1 {
            await withCheckedContinuation { continuation in
                held = continuation
                for waiter in waiters { waiter.resume() }
                waiters.removeAll()
            }
        }
        try Task.checkCancellation()
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        let page = SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)
        return DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0), digest: Data())
    }

    func waitUntilHeld() async {
        if held != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        held?.resume()
        held = nil
    }
}
