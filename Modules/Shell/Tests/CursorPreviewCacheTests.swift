import Assets
import Combine
import CoreGraphics
import Document
import Foundation
import Inspection
import Observation
import Synchronization
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class CursorPreviewCacheTests: XCTestCase {
    func testCurrentPreviewFailureIsReportedThroughItsInspectionOwner() async throws {
        let issues = IssueLog(directory: nil)
        let inspection = SceneInspection()
        inspection.issues = issues
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-failure")) { _ in
            throw WorldError.invalid("Unreadable cursor chunk")
        }
        inspection.preview.update(CursorPreviewFixture.request(0), revision: 0, document: document, materials: CursorPreviewFixture.materials())
        await inspection.preview.waitUntilIdle()
        XCTAssertNil(inspection.preview.image)
        XCTAssertFalse(inspection.preview.running)
        XCTAssertTrue(inspection.preview.message.contains("Unreadable cursor chunk"))
        XCTAssertEqual(issues.issues.filter { $0.text.contains("Unreadable cursor chunk") }.count, 1)
        inspection.preview.update(CursorPreviewFixture.request(0), revision: 0, document: document, materials: CursorPreviewFixture.materials())
        await inspection.preview.waitUntilIdle()
        XCTAssertEqual(issues.issues.count, 1)
        inspection.preview.clear()
        XCTAssertTrue(inspection.preview.message.isEmpty)
    }

    func testCancellationAndAnEmptyPreviewDoNotReportAReadFailure() async throws {
        let issues = IssueLog(directory: nil)
        let preview = CursorPreview()
        preview.issues = issues
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-cancelled")) { _ in throw CancellationError() }
        preview.update(CursorPreviewFixture.request(0), revision: 0, document: document, materials: CursorPreviewFixture.materials())
        await preview.waitUntilIdle()
        XCTAssertNil(preview.image)
        XCTAssertFalse(preview.running)
        XCTAssertTrue(preview.message.isEmpty)
        XCTAssertTrue(issues.issues.isEmpty)
        let empty = CursorPreviewFixture(state: .air)
        preview.update(CursorPreviewFixture.request(0), revision: 0, document: empty.document, materials: empty.resources)
        await preview.waitUntilIdle()
        XCTAssertNil(preview.image)
        XCTAssertNil(preview.model)
        XCTAssertFalse(preview.running)
        XCTAssertTrue(preview.message.isEmpty)
        XCTAssertTrue(issues.issues.isEmpty)
    }

    func testReturningToARejectsTheLateSuccessAndFailureOfB() async throws {
        for fails in [false, true] {
            let began = expectation(description: "Replacement held")
            let finished = expectation(description: "Replacement released")
            let gate = CursorPreviewReadGate()
            let issues = IssueLog(directory: nil)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-return")) { address in
                if address.x != 0 {
                    began.fulfill()
                    await gate.wait()
                    finished.fulfill()
                    if fails { throw WorldError.invalid("Retired cursor failure") }
                }
                return CursorPreviewFixture.source(address, state: address.x == 0 ? CursorPreviewFixture.stone : CursorPreviewFixture.dirt, objects: [])
            }
            let preview = CursorPreview()
            let materials = CursorPreviewFixture.materials()
            preview.issues = issues
            preview.update(CursorPreviewFixture.request(0), revision: 0, document: document, materials: materials)
            await preview.waitUntilIdle()
            let first = try XCTUnwrap(preview.image)
            preview.update(CursorPreviewFixture.request(32), revision: 0, document: document, materials: materials)
            await fulfillment(of: [began], timeout: 5)
            preview.update(CursorPreviewFixture.request(0), revision: 0, document: document, materials: materials)
            await preview.waitUntilIdle()
            XCTAssertTrue(preview.image === first)
            let late = expectation(description: "Retired cursor result must not publish")
            late.isInverted = true
            withObservationTracking {
                _ = preview.image
            } onChange: {
                late.fulfill()
            }
            let errors = issues.$issues.sink { if !$0.isEmpty { late.fulfill() } }
            await gate.release()
            await fulfillment(of: [finished], timeout: 5)
            await fulfillment(of: [late], timeout: 0.1)
            XCTAssertTrue(preview.image === first)
            XCTAssertFalse(preview.running)
            XCTAssertTrue(preview.message.isEmpty)
            XCTAssertTrue(issues.issues.isEmpty)
            withExtendedLifetime(errors) {}
        }
    }

    func testPendingTargetRejectsThePreviousModelsDelayedFailure() async throws {
        let began = expectation(description: "Replacement target held")
        let gate = CursorPreviewReadGate()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-late-model-failure")) { address in
            if address.x != 0 {
                began.fulfill()
                await gate.wait()
            }
            return CursorPreviewFixture.source(address, state: address.x == 0 ? CursorPreviewFixture.stone : CursorPreviewFixture.dirt, objects: [])
        }
        let preview = CursorPreview()
        let materials = try TestResources.materials()
        let issues = IssueLog(directory: nil)
        preview.issues = issues
        preview.update(CursorPreviewFixture.request(0), revision: 0, document: document, materials: materials)
        await preview.waitUntilIdle()
        let first = try XCTUnwrap(preview.image)
        let retired = preview.modelID
        XCTAssertNotNil(preview.model)
        preview.update(CursorPreviewFixture.request(32), revision: 0, document: document, materials: materials)
        await fulfillment(of: [began], timeout: 5)
        XCTAssertTrue(preview.running)
        preview.modelFailed("Retired target frame failed", id: retired)
        XCTAssertTrue(preview.message.isEmpty)
        XCTAssertTrue(issues.issues.isEmpty)
        XCTAssertTrue(preview.image === first)
        await gate.release()
        await preview.waitUntilIdle()
        XCTAssertFalse(preview.running)
        XCTAssertNotNil(preview.model)
        XCTAssertFalse(preview.image === first)
        XCTAssertNotEqual(preview.modelID, retired)
        XCTAssertTrue(preview.message.isEmpty)
        XCTAssertTrue(issues.issues.isEmpty)
        preview.modelFailed("Late retired target frame failed", id: retired)
        XCTAssertTrue(preview.message.isEmpty)
        XCTAssertTrue(issues.issues.isEmpty)
    }

    func testCurrentModelFailureIsReportedOnceAndCannotReturnAfterClear() async throws {
        let fixture = CursorPreviewFixture()
        let preview = CursorPreview()
        let issues = IssueLog(directory: nil)
        preview.issues = issues
        let image = try await fixture.show(0, in: preview, materials: TestResources.materials())
        let id = preview.modelID
        XCTAssertNotNil(preview.model)
        preview.modelFailed("Current target frame failed", id: id)
        XCTAssertNil(preview.model)
        XCTAssertTrue(preview.image === image)
        XCTAssertTrue(preview.message.contains("Current target frame failed"))
        XCTAssertEqual(issues.issues.first?.text, preview.message)
        XCTAssertEqual(issues.occurrenceCount, 1)
        for _ in 0..<8 { preview.modelFailed("Current target frame failed", id: id) }
        XCTAssertEqual(issues.occurrenceCount, 1, "Queued callbacks for the failed model must not become new issues")
        preview.clear()
        preview.modelFailed("Late frame failed after clearing", id: id)
        XCTAssertNil(preview.image)
        XCTAssertNil(preview.model)
        XCTAssertFalse(preview.running)
        XCTAssertTrue(preview.message.isEmpty)
        XCTAssertEqual(issues.occurrenceCount, 1)
    }

    func testFailedModelRecoversFromTheCachedPreviewWithANewRenderIdentity() async throws {
        let fixture = CursorPreviewFixture()
        let preview = CursorPreview()
        let issues = IssueLog(directory: nil)
        let materials = try TestResources.materials()
        preview.issues = issues
        let first = try await fixture.show(0, in: preview, materials: materials)
        let failedID = preview.modelID
        _ = try XCTUnwrap(preview.model)
        let content = try await fixture.document.readSelection(CursorPreviewFixture.request(0))
        preview.modelFailed("Transient model upload failure", id: failedID)
        XCTAssertNil(preview.model)
        XCTAssertTrue(preview.image === first)
        let message = preview.message
        for _ in 0..<4 {
            preview.update(CursorPreviewFixture.request(0), revision: 0, document: fixture.document, materials: materials, prepared: content.value)
            XCTAssertNil(preview.model)
            XCTAssertEqual(preview.modelID, failedID)
            XCTAssertEqual(preview.message, message)
            XCTAssertFalse(preview.running)
        }
        preview.update(CursorPreviewFixture.request(1), revision: 0, document: fixture.document, materials: materials, prepared: content.value)
        XCTAssertFalse(preview.running)
        XCTAssertTrue(preview.image === first)
        _ = try XCTUnwrap(preview.model, "The cached model must recover when the user moves to the next target")
        XCTAssertNotEqual(preview.modelID, failedID)
        XCTAssertTrue(preview.message.isEmpty)
        let recoveredID = preview.modelID
        preview.modelFailed("Retired upload failure", id: failedID)
        for x in 2..<16 {
            preview.update(CursorPreviewFixture.request(x), revision: 0, document: fixture.document, materials: materials, prepared: content.value)
            XCTAssertFalse(preview.running)
            XCTAssertNotNil(preview.model)
            XCTAssertEqual(preview.modelID, recoveredID)
            XCTAssertTrue(preview.image === first)
        }
        XCTAssertTrue(preview.message.isEmpty)
        XCTAssertEqual(issues.occurrenceCount, 1)
        await preview.waitUntilIdle()
    }

    func testCachedBlockChangesDoNotPublishBlankOrIdenticalImages() async throws {
        let fixture = CursorPreviewFixture()
        let preview = CursorPreview()
        let first = try await fixture.show(0, in: preview)
        let changes = Mutex(0)
        withObservationTracking {
            _ = preview.image
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        for x in 1..<16 {
            let image = try await fixture.show(x, in: preview)
            XCTAssertTrue(image === first)
        }
        XCTAssertEqual(changes.withLock { $0 }, 0)
        preview.clear()
        XCTAssertEqual(changes.withLock { $0 }, 1)
        XCTAssertNil(preview.image)
    }

    func testPreparedCachedBlocksDoNotFlashTheLoadingStateWhileMovingAcrossPositions() async throws {
        let fixture = CursorPreviewFixture()
        let preview = CursorPreview()
        let first = try await fixture.show(0, in: preview)
        let model = preview.modelID
        let content = try await fixture.document.readSelection(CursorPreviewFixture.request(0))
        let changes = Mutex(0)
        withObservationTracking {
            _ = preview.running
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        for x in 1..<16 {
            preview.update(CursorPreviewFixture.request(x), revision: 0, document: fixture.document, materials: fixture.resources, prepared: content.value)
            XCTAssertFalse(preview.running)
            XCTAssertTrue(preview.image === first)
            XCTAssertEqual(preview.modelID, model)
            await preview.waitUntilIdle()
        }
        XCTAssertEqual(changes.withLock { $0 }, 0, "Cached targets must keep their ready preview without switching to a spinner")
    }

    func testPendingReplacementKeepsTheReadyImageAndFailureClearsIt() async throws {
        let started = expectation(description: "Replacement source requested")
        let gate = CursorPreviewReadGate()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-replacement")) { address in
            if address.x != 0 {
                started.fulfill()
                await gate.wait()
                throw WorldError.invalid("Replacement source unavailable")
            }
            return CursorPreviewFixture.source(address, state: CursorPreviewFixture.stone, objects: [])
        }
        let preview = CursorPreview()
        let materials = CursorPreviewFixture.materials()
        preview.update(CursorPreviewFixture.request(0), revision: 0, document: document, materials: materials)
        await preview.waitUntilIdle()
        let first = try XCTUnwrap(preview.image)
        preview.update(CursorPreviewFixture.request(32), revision: 0, document: document, materials: materials)
        await fulfillment(of: [started], timeout: 5)
        XCTAssertTrue(preview.running)
        XCTAssertTrue(preview.image === first)
        await gate.release()
        await preview.waitUntilIdle()
        XCTAssertNil(preview.image)
        XCTAssertFalse(preview.running)
    }

    func testOneHundredEqualBlocksShareAnImageAcrossCoordinatesAndUnrelatedEdits() async throws {
        let fixture = CursorPreviewFixture()
        let preview = CursorPreview()
        let first = try await fixture.show(0, in: preview)
        for x in 1..<100 {
            let image = try await fixture.show(x, in: preview)
            XCTAssertTrue(image === first)
        }
        let far = BlockPosition(x: 200, y: 1, z: 1)
        let change = try await fixture.document.fill(BlockSelection(far, far), with: CursorPreviewFixture.dirt, id: UUID())
        let unchanged = try await fixture.show(0, in: preview, revision: change.revision)
        XCTAssertTrue(unchanged === first)
        preview.reset()
        XCTAssertNil(preview.image)
        XCTAssertFalse(preview.running)
    }

    func testChangingMaterialsAtTheSameTargetReplacesTheImage() async throws {
        let fixture = CursorPreviewFixture()
        let preview = CursorPreview()
        let first = try await fixture.show(0, in: preview)
        let blue = CursorPreviewFixture.materials(red: false)
        let changed = try await fixture.show(0, in: preview, materials: blue)
        XCTAssertFalse(changed === first)
        XCTAssertNotEqual(try XCTUnwrap(first.dataProvider?.data) as Data, try XCTUnwrap(changed.dataProvider?.data) as Data)
        let restored = try await fixture.show(0, in: preview)
        XCTAssertTrue(restored === first)
    }

    func testBlockEntityMetadataIsNotSharedBetweenTargetsOrRevisions() async throws {
        let fields = [NBT.byte(3), .int(3), .float(Float(bitPattern: 0x7fc0_0001))]
        let objects = fields.enumerated().map { x, value in
            BlockEntity(
                position: BlockPosition(x: x, y: 1, z: 1),
                data: .compound([
                    "id": .string("example:container"), "x": .int(Int32(x)), "y": .int(1), "z": .int(1), "Custom": value,
                ]))
        }
        let fixture = CursorPreviewFixture(objects: objects)
        let preview = CursorPreview()
        let first = try await fixture.show(0, in: preview)
        let second = try await fixture.show(1, in: preview)
        let third = try await fixture.show(2, in: preview)
        XCTAssertFalse(first === second)
        XCTAssertFalse(first === third)
        let repeated = try await fixture.show(0, in: preview)
        let changed = try await fixture.show(0, in: preview, revision: 1)
        XCTAssertTrue(repeated === first)
        XCTAssertFalse(changed === first)
    }

    func testSwitchingDocumentsAtTheSameCoordinateReadsTheNewTarget() async throws {
        let first = CursorPreviewFixture()
        let next = CursorPreviewFixture(state: CursorPreviewFixture.dirt)
        let preview = CursorPreview()
        let stone = try await first.show(0, in: preview)
        let dirt = try await next.show(0, in: preview)
        XCTAssertFalse(stone === dirt)
        XCTAssertNotEqual(try XCTUnwrap(stone.dataProvider?.data) as Data, try XCTUnwrap(dirt.dataProvider?.data) as Data)
    }

    func testClearingAPendingTargetRejectsItsLateRead() async throws {
        let started = expectation(description: "Cursor source requested")
        let finished = expectation(description: "Cursor source released")
        let gate = CursorPreviewReadGate()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-late")) { address in
            started.fulfill()
            await gate.wait()
            finished.fulfill()
            return CursorPreviewFixture.source(address, state: CursorPreviewFixture.stone, objects: [])
        }
        let preview = CursorPreview()
        let point = BlockPosition(x: 0, y: 1, z: 1)
        preview.update(CursorPreviewFixture.request(point.x), revision: 0, document: document, materials: CursorPreviewFixture.materials())
        await fulfillment(of: [started], timeout: 5)
        preview.clear()
        let late = expectation(description: "Cleared cursor must not publish")
        late.isInverted = true
        withObservationTracking {
            _ = preview.image
        } onChange: {
            late.fulfill()
        }
        await gate.release()
        await fulfillment(of: [finished], timeout: 5)
        await fulfillment(of: [late], timeout: 0.1)
        XCTAssertNil(preview.image)
        XCTAssertFalse(preview.running)
    }
}

@MainActor struct CursorPreviewFixture {
    nonisolated static let stone = BlockState(name: "minecraft:stone", properties: [:])
    nonisolated static let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    let document: WorldDocument
    let resources: MaterialLibrary

    init(state: BlockState = stone, objects: [BlockEntity] = []) {
        resources = Self.materials()
        document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-" + UUID().uuidString)) { address in
            Self.source(address, state: state, objects: objects)
        }
    }

    nonisolated static func source(_ address: ColumnAddress, state: BlockState, objects: [BlockEntity]) -> DocumentSource {
        let page = SectionPage(y: 0, palette: [state], indices: [UInt16](repeating: 0, count: 4096))
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0,
            blockEntities: objects.filter { $0.position.column == address })
        return DocumentSource(column: column, digest: Data("cursor-source:\(address.x),\(address.z)".utf8))
    }

    static func materials(red: Bool = true) -> MaterialLibrary {
        let a: [UInt8] = red ? [220, 40, 30, 255] : [30, 40, 220, 255]
        return MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in a }),
                TexturePixels(name: "dirt", rgba: (0..<256).flatMap { _ in [UInt8(30), 210, 40, 255] }),
            ], layers: ["stone": 0, "dirt": 1])
    }

    static func request(_ x: Int) -> SelectionRequest {
        let point = BlockPosition(x: x, y: 1, z: 1)
        return SelectionRequest(selection: BlockSelection(point, point))
    }

    func show(_ x: Int, in preview: CursorPreview, revision: UInt64 = 0, materials: MaterialLibrary? = nil) async throws -> CGImage {
        preview.update(Self.request(x), revision: revision, document: document, materials: materials ?? resources)
        await preview.waitUntilIdle()
        return try XCTUnwrap(preview.image)
    }
}

private actor CursorPreviewReadGate {
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false
    func wait() async {
        if !released { await withCheckedContinuation { waiter = $0 } }
    }
    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
