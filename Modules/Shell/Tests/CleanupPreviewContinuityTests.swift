import Assets
import Document
import Editing
import Formats
import Foundation
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class CleanupPreviewContinuityTests: XCTestCase {
    func testFiveCleanupResultsKeepTheirBodiesThroughPartialReplacementSaveAndHistory() async throws {
        for operation in CleanupContinuityOperation.allCases {
            try await withFixture { fixture in
                let editing = fixture.editing
                let renderer = fixture.scene.renderer
                let original = await fixture.scene.pixels()
                let before = await editing.document.snapshot()
                let bytes = try Data(contentsOf: fixture.source.file)
                fixture.run(operation)
                await editing.waitForAction()
                await editing.previewWork.wait()
                let presentation = try XCTUnwrap(editing.presentedPreview, operation.rawValue)
                let command = try XCTUnwrap(presentation.edit?.identifier)
                let body = try XCTUnwrap(renderer.resolvePreview(presentation.render))
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                let shown = await fixture.scene.pixels(preview: body)
                XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8, operation.rawValue)
                let pending = await editing.document.snapshot()
                XCTAssertEqual(pending.stateDigest, before.stateDigest)
                let pendingHistory = await editing.document.history()
                XCTAssertTrue(pendingHistory.entries.isEmpty)
                editing.apply()
                await editing.waitForAction()
                let change = try XCTUnwrap(fixture.probe.snapshot.change)
                let retained = try XCTUnwrap(fixture.probe.snapshot.acceptedRender)
                XCTAssertEqual(change.commandID, command)
                XCTAssertEqual(fixture.probe.snapshot.accepted, [command])
                XCTAssertTrue(retained.geometry?.buffer === body.geometry?.buffer)
                XCTAssertTrue(retained.mask.buffer === body.mask.buffer)
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let accepted = await fixture.scene.pixels()
                let packets = try await fixture.packets()
                XCTAssertEqual(packets.count, 2)
                XCTAssertTrue(packets.allSatisfy { !$0.entityRanges.isEmpty })
                let stale = try await renderer.install(packets, documentRevision: change.revision - 1)
                XCTAssertNil(stale)
                let rejected = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(accepted, rejected), 0, operation.rawValue)
                _ = try await renderer.install([packets[0]], documentRevision: change.revision)
                let partial = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(accepted, partial), 0, operation.rawValue)
                let awaiting = await renderer.pendingPreviewBounds
                XCTAssertFalse(awaiting.isEmpty)
                _ = try await renderer.install([packets[1]], documentRevision: change.revision)
                let installed = await fixture.scene.pixels()
                let reference = await fixture.scene.pixels(pending: false)
                XCTAssertEqual(fixture.scene.difference(accepted, installed), 0, operation.rawValue)
                XCTAssertEqual(fixture.scene.difference(installed, reference), 0, operation.rawValue)
                let finished = await renderer.pendingPreviewBounds
                XCTAssertTrue(finished.isEmpty)
                try await fixture.assertContent(operation)
                let after = await editing.document.snapshot()
                XCTAssertNotEqual(after.stateDigest, before.stateDigest)
                let afterValue = try await editing.document.readSelection(fixture.source.bounds)
                XCTAssertEqual(try Data(contentsOf: fixture.source.file), bytes)
                try await editing.saveAccepted(refreshView: false)
                let savedBytes = try Data(contentsOf: fixture.source.file)
                XCTAssertNotEqual(savedBytes, bytes)
                fixture.assertValue(try StructureSource(file: fixture.source.file).clipboard, operation: operation)
                editing.undo()
                await editing.waitForAction()
                let undone = try await editing.document.readSelection(fixture.source.bounds)
                fixture.assertMatches(undone, fixture.original)
                try await fixture.installCurrent()
                let restored = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, restored), 0, operation.rawValue)
                XCTAssertEqual(try Data(contentsOf: fixture.source.file), savedBytes)
                editing.redo()
                await editing.waitForAction()
                let redone = try await editing.document.readSelection(fixture.source.bounds)
                fixture.assertMatches(redone, afterValue)
                try await fixture.installCurrent()
                let repeated = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(installed, repeated), 0, operation.rawValue)
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertEqual(history.cursor, 1)
                try await fixture.assertContent(operation)
            }
        }
    }

    func testCleanupCancellationDuringCalculationOrUploadKeepsTheSourceAndRejectsLateWork() async throws {
        for uploading in [false, true] {
            try await withFixture { fixture in
                let editing = fixture.editing
                let before = await editing.document.snapshot()
                let bytes = try Data(contentsOf: fixture.source.file)
                let original = await fixture.scene.pixels()
                let began = expectation(description: uploading ? "Cleanup upload held" : "Cleanup worker held")
                let gate = uploading ? PlacementBodyReadGate(began) : nil
                let release = DispatchSemaphore(value: 0)
                defer { release.signal() }
                let worker = editing.files
                let holding: Task<Bool, Error>?
                if uploading {
                    fixture.uploads.next = gate
                    holding = nil
                } else {
                    holding = Task {
                        try await worker.run {
                            began.fulfill()
                            release.wait()
                            return true
                        }
                    }
                    await fulfillment(of: [began], timeout: 5)
                }
                fixture.run(.expand)
                if uploading {
                    await editing.waitForAction()
                    await fulfillment(of: [began], timeout: 5)
                } else {
                    let queued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in worker.outstanding >= 2 }, object: nil)
                    await fulfillment(of: [queued], timeout: 5)
                    XCTAssertGreaterThanOrEqual(worker.outstanding, 2)
                }
                let pending = editing.previewWork.task
                let held = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, held), 0)
                editing.cancel()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let cancelled = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, cancelled), 0)
                release.signal()
                _ = try await holding?.value
                await gate?.release()
                await pending?.value
                await editing.settleCurrentAction()
                await editing.previewWork.wait()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                XCTAssertNil(editing.previewFailure)
                XCTAssertTrue(fixture.probe.snapshot.accepted.isEmpty)
                let late = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, late), 0)
                let after = await editing.document.snapshot()
                XCTAssertEqual(after.stateDigest, before.stateDigest)
                let history = await editing.document.history()
                XCTAssertTrue(history.entries.isEmpty)
                XCTAssertEqual(try Data(contentsOf: fixture.source.file), bytes)
            }
        }
    }

    func testColdImmediateCleanupAcceptsWithoutWaitingForUploadAndKeepsIntentUntilBothMeshesArrive() async throws {
        try await withFixture { fixture in
            let editing = fixture.editing
            let renderer = fixture.scene.renderer
            let original = await fixture.scene.pixels()
            let gate = PlacementBodyReadGate(XCTestExpectation(description: "Optional cold cleanup upload"))
            fixture.uploads.next = gate
            let probe = fixture.probe
            let applied = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in probe.snapshot.change != nil }, object: nil)
            editing.setApplyImmediately(true)
            fixture.run(.expand)
            await fulfillment(of: [applied], timeout: 5)
            XCTAssertNotNil(probe.snapshot.change, "Immediate must accept the edit while a cold upload is held")
            await gate.release()
            await editing.waitForAction()
            await editing.previewWork.wait()
            let change = try XCTUnwrap(probe.snapshot.change)
            XCTAssertTrue(probe.snapshot.accepted.isEmpty)
            XCTAssertNil(editing.preview)
            XCTAssertNil(editing.presentedPreview)
            let marked = await fixture.scene.pixels()
            let packets = try await fixture.packets()
            XCTAssertEqual(packets.count, 2)
            let stale = try await renderer.install(packets, documentRevision: change.revision - 1)
            XCTAssertNil(stale)
            let rejected = await fixture.scene.pixels()
            XCTAssertEqual(fixture.scene.difference(marked, rejected), 0)
            _ = try await renderer.install([packets[0]], documentRevision: change.revision)
            let awaiting = await renderer.pendingPreviewBounds
            XCTAssertFalse(awaiting.isEmpty)
            _ = try await renderer.install([packets[1]], documentRevision: change.revision)
            let installed = await fixture.scene.pixels()
            let reference = await fixture.scene.pixels(pending: false)
            XCTAssertEqual(fixture.scene.difference(installed, reference), 0)
            XCTAssertGreaterThan(fixture.scene.difference(original, installed), 8)
            let finished = await renderer.pendingPreviewBounds
            XCTAssertTrue(finished.isEmpty)
            try await fixture.assertContent(.expand)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
        }
    }

    private func withFixture(verify: @MainActor (CleanupContinuityFixture) async throws -> Void) async throws {
        let input = try EditorFeedbackFixture(size: SIMD3(32, 6, 16), floorHeight: 0)
        defer { input.remove() }
        try StructureFormat.write(CleanupContinuityFixture.value(input.value), to: input.file)
        let source = try StructureSource(file: input.file)
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let fixture = try await CleanupContinuityFixture(source: source, materials: materials)
        do {
            try await verify(fixture)
        } catch {
            await fixture.finish()
            throw error
        }
        await fixture.finish()
    }
}

private enum CleanupContinuityOperation: String, CaseIterable { case largest, small, blocks, expand, shrink }

@MainActor private final class CleanupContinuityFixture {
    static let selection = BlockSelection(.init(x: 12, y: 0, z: 0), .init(x: 22, y: 3, z: 10))
    static let stray = BlockPosition(x: 20, y: 1, z: 8)
    static let outside = BlockPosition(x: 21, y: 1, z: 8)
    static let above = BlockPosition(x: 16, y: 2, z: 3)
    static let growth = BlockPosition(x: 19, y: 1, z: 4)
    static var group: [BlockPosition] { (15...18).flatMap { x in (3...4).map { BlockPosition(x: x, y: 1, z: $0) } } }
    let source: StructureSource
    let original: BlockClipboard
    let scene: HandoffRenderFixture
    let editing: EditingSession
    let uploads = HandoffUploadProbe()
    let probe = PlacementBodyProbe()

    static func value(_ original: BlockClipboard) -> BlockClipboard {
        var indices = original.indices
        for p in group + [stray, outside, above] {
            indices[p.x + p.z * original.size.x + p.y * original.size.x * original.size.z] = UInt32(original.palette.count)
        }
        let entities: [NBT] = [15.5, 16.5].enumerated().map { index, x in
            .compound([
                "id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, Int32(99 + index)]),
                "Pos": .list(type: 6, [.double(x), .double(1), .double(7.5)]),
                "Health": .float(20), "NoAI": .byte(1), "CustomCow": .long(42),
            ])
        }
        return BlockClipboard(
            dataVersion: original.dataVersion, size: original.size,
            palette: original.palette + [.init(name: "minecraft:bedrock", properties: [:])], indices: indices,
            objects: original.objects, entities: entities)
    }

    init(source: StructureSource, materials: MaterialLibrary) async throws {
        self.source = source
        original = source.clipboard
        let scene = try await HandoffRenderFixture(focus: SIMD3(17, 1.5, 5.5), materials: materials)
        self.scene = scene
        let renderer = scene.renderer
        let uploads = uploads
        let probe = probe
        let document = DocumentContent(world: source.file, structure: source, persistence: DocumentPersistence.structure(source)).document
        editing = EditingSession(
            document: document, structure: source, showPreview: { try await uploads.show($0, renderer: renderer) },
            acceptPreview: { ready, change, erasing in
                if let render = renderer.resolvePreview(ready) { probe.accept(render, change: change) }
                await renderer.commitPreview(ready, revision: change.revision, addresses: change.affected, erasing: erasing)
            },
            acceptBounds: { bounds, change, erasing in
                await renderer.commitPreviewBounds(bounds, revision: change.revision, addresses: change.affected, erasing: erasing)
            }
        ) { change in
            probe.change(change)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
        }
        editing.exportMaterials = materials
        editing.setApplyImmediately(false)
        editing.groundModel.morphologyRadius = 1
        editing.groundModel.shapeMaterial = "gold_block"
        await editing.refreshStatus()
        editing.select(Self.selection)
        editing.selectionModel.shape = .floor
        editing.selectionModel.thickness = 2
        editing.selectedCells = Set(Self.group + [Self.stray, Self.growth, Self.above])
        await editing.waitForSelection()
        _ = await renderer.retain(Set(source.bounds.columns), revision: 2)
        let initial = try await packets()
        XCTAssertEqual(initial.count, 2)
        XCTAssertTrue(initial.allSatisfy { !$0.entityRanges.isEmpty })
        _ = try await renderer.install(initial, documentRevision: 0)
    }

    func run(_ operation: CleanupContinuityOperation) {
        switch operation {
        case .largest: editing.proposePreparation(largest: true)
        case .small: editing.filterSmallParts()
        case .blocks: editing.proposePreparation(largest: false)
        case .expand: editing.proposeMorphology(dilate: true)
        case .shrink: editing.proposeMorphology(dilate: false)
        }
    }

    func packets() async throws -> [TerrainPacket] {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in source.bounds.columns { columns[address] = try await editing.document.column(address) }
        let objects = try XCTUnwrap(scene.materials.objects)
        return try source.bounds.columns.sorted().map { address in
            let column = try XCTUnwrap(columns[address])
            let terrain = TerrainMesher.build(column, neighbors: columns, materials: scene.materials)
            return try ObjectMesher(library: objects, materials: scene.materials).attach(to: terrain, column: column, neighbors: columns)
        }
    }

    func installCurrent() async throws {
        let revision = await editing.document.revision
        let current = try await packets()
        _ = try await scene.renderer.install(current, documentRevision: revision)
    }

    func assertContent(_ operation: CleanupContinuityOperation) async throws {
        assertValue(try await editing.document.readSelection(source.bounds), operation: operation)
    }

    func assertValue(_ value: BlockClipboard, operation: CleanupContinuityOperation) {
        let bedrock = BlockState(name: "minecraft:bedrock", properties: [:])
        let expected = operation == .shrink ? BlockState.air : operation == .blocks ? BlockState(name: "minecraft:cobblestone", properties: [:]) : bedrock
        for point in Self.group { XCTAssertEqual(value.state(point), expected, operation.rawValue) }
        XCTAssertEqual(value.state(Self.stray), operation == .blocks ? expected : operation == .expand ? bedrock : .air)
        XCTAssertEqual(value.state(Self.growth)?.name, operation == .expand ? "minecraft:gold_block" : "minecraft:air")
        XCTAssertEqual(value.state(Self.outside), bedrock)
        XCTAssertEqual(value.state(Self.above), bedrock)
        let changed = Set(Self.group + [Self.stray, Self.growth])
        for y in 0..<original.size.y {
            for z in 0..<original.size.z {
                for x in 0..<original.size.x {
                    let point = BlockPosition(x: x, y: y, z: z)
                    if !changed.contains(point) { XCTAssertEqual(value.state(point), original.state(point)) }
                }
            }
        }
        XCTAssertEqual(value.objects, original.objects)
        XCTAssertEqual(value.entities, original.entities)
    }

    func assertMatches(_ value: BlockClipboard, _ expected: BlockClipboard) {
        XCTAssertEqual(value.size, expected.size)
        for y in 0..<expected.size.y {
            for z in 0..<expected.size.z {
                for x in 0..<expected.size.x {
                    let point = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(value.state(point), expected.state(point))
                }
            }
        }
        XCTAssertEqual(value.objects, expected.objects)
        XCTAssertEqual(value.entities, expected.entities)
    }

    func finish() async {
        let pending = editing.previewWork.task
        await uploads.next?.release()
        await uploads.active?.release()
        await pending?.value
        await editing.finish()
        await scene.renderer.finish()
    }
}
