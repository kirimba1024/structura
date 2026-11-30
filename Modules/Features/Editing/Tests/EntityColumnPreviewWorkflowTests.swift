import Assets
import Document
import Editing
import Formats
import Foundation
import Meshing
import Synchronization
import TestSupport
import WorldModel
import XCTest

@MainActor final class EntityColumnPreviewWorkflowTests: XCTestCase {
    func testEntityOnlyPasteReadsItsDestinationAndGrowsOnlyForTheRoot() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let passenger = NBT.compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([0, 0, 0, 8]),
            "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]), "Foreign": .short(7),
        ])
        let root = NBT.compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 7]),
            "Pos": .list(type: 6, [.double(0.25), .double(0.25), .double(0.5)]),
            "Foreign": .long(9_007_199_254_740_993), "Passengers": .list(type: 10, [passenger]),
        ])
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(65, 4, 1), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: Array(repeating: 0, count: 260), objects: [], entities: [root])
        let room = BlockSelection(.zero, .init(x: 15, y: 2, z: 15))
        let inside = BlockPosition(x: 12, y: 1, z: 8)
        let outside = BlockPosition(x: 16, y: 1, z: 8)
        let scenarios: [(bounds: BlockSelection?, origin: BlockPosition, growth: BlockSelection?)] = [
            (nil, .init(x: 8, y: 318, z: 8), nil),
            (room, inside, nil),
            (room, outside, room.union(.init(outside, outside))),
        ]
        for scenario in scenarios {
            let context = PastePreviewContext(isWorld: scenario.bounds == nil)
            let origin = scenario.origin
            let originalColumn = ColumnAddress(x: 0, z: 0)
            let reads = Mutex(Set<ColumnAddress>())
            let document = WorldDocument(world: context.url, bounds: scenario.bounds, context: context) { address in
                reads.withLock { _ = $0.insert(address) }
                return address == originalColumn ? DocumentSource.vacant(address, version: 3955) : nil
            }
            let shown = Mutex<PreviewGeometry?>(nil)
            let editing = EditingSession(
                document: document,
                showPreview: { geometry in
                    shown.withLock { $0 = geometry }
                    return geometry.map { PreparedPreview(origin: $0.origin) }
                }, changed: { _ in })
            editing.exportMaterials = materials
            editing.setApplyImmediately(false)
            await editing.refreshStatus()
            let before = await document.snapshot().stateDigest
            if origin == inside {
                editing.retainClipboard(clipboard)
                editing.paste(stamping: true)
                editing.setPlacement(blocks: false, creatures: true)
                try editing.stamp(at: origin)
            } else {
                let plan = PlacementPlan(clipboard: clipboard, origin: origin, blocks: false, creatures: true)
                editing.replacePreview(.placement(plan), accepting: nil)
            }
            await editing.previewWork.wait()
            XCTAssertNil(editing.previewFailure, editing.previewDetail)
            let ready = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
            XCTAssertTrue(editing.canApplyPreview)
            XCTAssertEqual(editing.preview?.showsBlockBounds, false)
            XCTAssertEqual(ready.structureGrowth, scenario.growth)
            XCTAssertEqual(editing.schematicExpansion, scenario.growth)
            let geometry = try XCTUnwrap(shown.withLock { $0 })
            XCTAssertEqual(geometry.origin, origin)
            XCTAssertFalse(geometry.vertices.isEmpty)
            let beforeApply = await document.snapshot()
            XCTAssertEqual(beforeApply.stateDigest, before)

            editing.apply()
            await editing.waitForAction()
            let column = try await document.column(origin.column)
            let placed = try XCTUnwrap(column?.entities.first { $0.id == "minecraft:pig" })
            XCTAssertEqual(placed.position, origin.vector + SIMD3(0.25, 0.25, 0.5))
            XCTAssertEqual(placed.data["Foreign"], .long(9_007_199_254_740_993))
            let placedPassenger = try XCTUnwrap(placed.data["Passengers"]?.items.first)
            XCTAssertEqual(try EntityTree.position(placedPassenger), origin.vector + SIMD3(0.5, 1, 0.5))
            XCTAssertEqual(placedPassenger["Foreign"], .short(7))
            XCTAssertTrue(column?.sections.isEmpty == true)
            let bounds = await document.bounds
            XCTAssertEqual(bounds, scenario.growth ?? scenario.bounds)
            let history = await document.history()
            XCTAssertEqual(history.entries.map(\.label), ["Paste"])
            editing.undo()
            await editing.waitForAction()
            let restored = await document.snapshot()
            let restoredBounds = await document.bounds
            XCTAssertEqual(restored.stateDigest, before)
            XCTAssertEqual(restoredBounds, scenario.bounds)
            XCTAssertEqual(reads.withLock { $0 }, Set([originalColumn, origin.column]))
            await editing.finish()
        }
    }

    func testSingleEntityDataPreviewIncludesTheNewlyAdmittedUnchangedCreature() async throws {
        try await verify(group: false)
    }

    func testGroupDataPreviewIncludesTheNewlyAdmittedUnchangedCreature() async throws {
        try await verify(group: true)
    }

    func testBurstPublishesOnlyTheLatestPoseAndKeepsTheComputedAdmission() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let columns = try EntityBudgetFixture.columns(long: false)
        let owner = ColumnAddress(x: 0, z: 0)
        let pig = try XCTUnwrap(columns[owner]?.entities.last)
        let began = expectation(description: "Source read held")
        let gate = EntityPreviewSourceGate(began)
        defer { Task { await gate.release() } }
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-pose-burst")) { address in
            if address == owner { await gate.wait() }
            return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let shown = Mutex(0)
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil { shown.withLock { $0 += 1 } }
                return geometry.map { PreparedPreview(origin: $0.origin) }
            }, changed: { _ in })
        editing.exportMaterials = materials
        editing.replacePreview(.entity(try move(pig, by: 0.125)), accepting: nil)
        await fulfillment(of: [began], timeout: 5)
        var final = try move(pig, by: 0.125)
        for index in 2...32 {
            final = try move(pig, by: Double(index) / 64)
            editing.replacePreview(.entity(final), accepting: nil)
        }
        await gate.release()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.presentedPreview?.proposal.displayedEntity?.position, final.after.position)
        XCTAssertEqual(shown.withLock { $0 }, 1)
        XCTAssertEqual(editing.entityPreviewReuse.baseBuilds, 1)
        XCTAssertEqual(editing.entityPreviewReuse.fastUpdates, 2)
        XCTAssertTrue(editing.canApplyPreview)
        XCTAssertNil(editing.previewFailure)
        editing.apply()
        await editing.waitForAction()
        let saved = try await document.column(owner)
        XCTAssertEqual(saved?.entities.last?.data, final.after.data)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        await editing.finish()
        XCTAssertEqual(editing.entityPreviewReuse.byteCount, 0)
    }

    func testCancelRejectsTheLatePoseAndItsAdmission() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let columns = try EntityBudgetFixture.columns(long: false)
        let owner = ColumnAddress(x: 0, z: 0)
        let pig = try XCTUnwrap(columns[owner]?.entities.last)
        let began = expectation(description: "Cancelled source read held")
        let gate = EntityPreviewSourceGate(began)
        defer { Task { await gate.release() } }
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-pose-cancel")) { address in
            if address == owner { await gate.wait() }
            return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let editing = EditingSession(document: document, changed: { _ in })
        editing.exportMaterials = materials
        editing.replacePreview(.entity(try move(pig, by: 0.25)), accepting: nil)
        await fulfillment(of: [began], timeout: 5)
        let pending = try XCTUnwrap(editing.previewWork.task)
        editing.cancel()
        await gate.release()
        await pending.value
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertEqual(editing.entityPreviewReuse.byteCount, 0)
        let saved = try await document.column(owner)
        XCTAssertEqual(saved?.entities.last?.data, pig.data)
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    private func move(_ entity: WorldEntity, by delta: Double) throws -> EntityTransformPlan {
        let moved = try EntityTree.translated([entity.data], by: SIMD3(delta, 0, 0), dataVersion: 3955, scope: .entity)
        let after = try XCTUnwrap(WorldEntity.read(.list(type: 10, moved), dataVersion: 3955, containerColumn: entity.containerColumn).first)
        return EntityTransformPlan(before: entity, after: after, label: "Move entity")
    }

    private func verify(group: Bool) async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let columns = try EntityBudgetFixture.columns(long: true)
        let owner = ColumnAddress(x: 0, z: 0)
        let original = try XCTUnwrap(columns[owner]?.entities[9])
        let pig = try XCTUnwrap(columns[owner]?.entities.last)
        let changed = try XCTUnwrap(
            WorldEntity.read(.list(type: 10, [EntityBudgetFixture.display(9, count: 1)]), dataVersion: 3955, containerColumn: owner).first)
        let plan = EntityTransformPlan(before: original, after: changed, label: "Edit display text")
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-column-workflow-" + UUID().uuidString)) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let shown = Mutex<PreviewGeometry?>(nil)
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                shown.withLock { $0 = geometry }
                return geometry.map { PreparedPreview(origin: $0.origin) }
            }, changed: { _ in })
        editing.exportMaterials = materials
        let proposal: EditProposal =
            group
            ? .entityGroup(try EntityGroupEdit(before: EntitySelection([original]), after: EntitySelection([plan.after])))
            : .entity(plan)
        editing.replacePreview(proposal, accepting: nil)
        await editing.previewWork.wait()
        let geometry = try XCTUnwrap(shown.withLock { $0 })
        XCTAssertEqual(geometry.vertices.count / 6, 47)
        XCTAssertTrue(geometry.replacedEntities.contains(try EntityTree.renderKey(pig)))
        XCTAssertNotNil(editing.presentedPreview?.edit)
        XCTAssertNil(editing.previewFailure)
        XCTAssertTrue(editing.canApplyPreview)
        let stillOriginal = try await document.column(owner)
        XCTAssertEqual(stillOriginal?.entities[9].data, original.data)
        editing.apply()
        await editing.waitForAction()
        let saved = try await document.column(owner)
        XCTAssertEqual(saved?.entities.count, 11)
        XCTAssertEqual(saved?.entities.last?.data, pig.data)
        XCTAssertTrue(saved?.entities.contains { $0.data == plan.after.data } == true)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        await editing.finish()
    }
}

private struct PastePreviewContext: DocumentContext {
    let url = URL(fileURLWithPath: "/in-memory/entity-only-paste")
    let isWorld: Bool
    var structureVersion: Int? { isWorld ? nil : 3955 }
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: 3955, height: .overworld) }
    func editingHeight() throws -> WorldHeight? { isWorld ? .overworld : nil }
}

private actor EntityPreviewSourceGate {
    private let began: XCTestExpectation
    private var announced = false
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(_ began: XCTestExpectation) { self.began = began }

    func wait() async {
        guard !released else { return }
        if !announced {
            announced = true
            began.fulfill()
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}
