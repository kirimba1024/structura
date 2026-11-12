import Assets
import Document
import Editing
import Foundation
import Meshing
import Synchronization
import Voxel
import WorldModel
import XCTest

@MainActor final class IsolationReuseWorkflowTests: XCTestCase {
    func testPaintUndoRedoAndUnchangedRefreshKeepOnlyCurrentReusableGeometry() async throws {
        let fixture = Fixture()
        let editing = fixture.editing()
        editing.exportMaterials = materials()
        editing.isolation = fixture.bounds
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 16)
        let point = BlockPosition(x: 23, y: 8, z: 23)
        _ = try await fixture.document.fill(BlockSelection(point, point), with: fixture.stone, id: UUID())
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt, Set([point.column] + point.column.neighbors))
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertTrue(editing.isolationGeometry?.rebuilt.isEmpty == true)
        _ = try await fixture.document.undo(id: UUID())
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 9)
        _ = try await fixture.document.redo(id: UUID())
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 9)
        editing.isolation = nil
        XCTAssertNil(editing.isolationGeometry)
        editing.isolation = fixture.bounds
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 16)
        editing.retire()
        XCTAssertNil(editing.isolationGeometry)
        await editing.finish()
    }

    func testFreshSourceIdentityUnknownChunksAndMaterialReplacementInvalidateReuse() async throws {
        let fixture = Fixture()
        let editing = fixture.editing()
        let original = materials()
        editing.exportMaterials = original
        editing.isolation = fixture.bounds
        await editing.isolationWork.wait()
        fixture.state.value.withLock { $0.mode = 1 }
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 4)
        fixture.state.value.withLock { $0.mode = 2 }
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertNil(editing.isolationGeometry)
        XCTAssertTrue(editing.statusModel.message.contains("fully available"), editing.statusModel.message)
        fixture.state.value.withLock { $0.mode = 0 }
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 16)
        let replacement = materials()
        XCTAssertEqual(original.fingerprint, replacement.fingerprint)
        editing.exportMaterials = replacement
        XCTAssertNil(editing.isolationGeometry)
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 16)
        let beforeCancellation = fixture.state.value.withLock { $0.reads }
        fixture.state.value.withLock { $0.mode = 3 }
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        await editing.isolationWork.wait()
        XCTAssertNil(editing.isolationGeometry)
        XCTAssertEqual(fixture.state.value.withLock { $0.reads } - beforeCancellation, 2)
        XCTAssertTrue(editing.statusModel.message.contains("stable source"), editing.statusModel.message)
        editing.exportMaterials = nil
        XCTAssertNil(editing.isolationGeometry)
        await editing.finish()
    }

    func testRevisionChangingDuringUploadCannotPublishOrCacheTheOldResult() async throws {
        let fixture = Fixture()
        let gate = IsolationReuseUploadGate()
        let started = expectation(description: "Old isolation upload is held")
        let editing = fixture.editing { await gate.wait(started) }
        editing.exportMaterials = materials()
        editing.isolation = fixture.bounds
        await editing.isolationWork.wait()
        await gate.arm()
        let first = BlockPosition(x: 23, y: 8, z: 23)
        _ = try await fixture.document.fill(BlockSelection(first, first), with: fixture.stone, id: UUID())
        editing.updateIsolationGeometry()
        await fulfillment(of: [started], timeout: 10)
        let second = BlockPosition(x: 47, y: 8, z: 47)
        _ = try await fixture.document.fill(BlockSelection(second, second), with: fixture.stone, id: UUID())
        await gate.release()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 16)
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        let affected = Set([first.column, second.column] + first.column.neighbors + second.column.neighbors)
            .intersection(fixture.bounds.columns)
        XCTAssertEqual(editing.isolationGeometry?.rebuilt, affected)
        await editing.finish()
    }

    func testRetirementDuringUploadReleasesTheCacheAndRefusesLatePublication() async throws {
        let fixture = Fixture()
        let gate = IsolationReuseUploadGate()
        let started = expectation(description: "Retired isolation upload is held")
        let editing = fixture.editing { await gate.wait(started) }
        editing.exportMaterials = materials()
        editing.isolation = fixture.bounds
        await editing.isolationWork.wait()
        await gate.arm()
        let point = BlockPosition(x: 23, y: 8, z: 23)
        _ = try await fixture.document.fill(BlockSelection(point, point), with: fixture.stone, id: UUID())
        editing.updateIsolationGeometry()
        await fulfillment(of: [started], timeout: 10)
        let pending = editing.isolationWork.task
        editing.retire()
        XCTAssertNil(editing.isolationGeometry)
        await gate.release()
        await pending?.value
        XCTAssertNil(editing.isolationGeometry)
        await editing.finish()
    }

    func testNewRevisionRefusesALateUploadErrorWithoutDroppingTheAcceptedCache() async throws {
        let fixture = Fixture()
        let gate = IsolationReuseUploadGate()
        let started = expectation(description: "Failing old isolation upload is held")
        let failure = Mutex(false)
        let editing = EditingSession(
            document: fixture.document,
            showIsolation: { _ in
                await gate.wait(started)
                if failure.withLock({ $0 }) { throw WorldError.invalid("Stale upload failure") }
                return nil
            }
        ) { _ in }
        editing.exportMaterials = materials()
        editing.isolation = fixture.bounds
        await editing.isolationWork.wait()
        let message = editing.statusModel.message
        failure.withLock { $0 = true }
        await gate.arm()
        let first = BlockPosition(x: 23, y: 8, z: 23)
        _ = try await fixture.document.fill(BlockSelection(first, first), with: fixture.stone, id: UUID())
        editing.updateIsolationGeometry()
        await fulfillment(of: [started], timeout: 10)
        let second = BlockPosition(x: 47, y: 8, z: 47)
        _ = try await fixture.document.fill(BlockSelection(second, second), with: fixture.stone, id: UUID())
        await gate.release()
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolationGeometry?.rebuilt.count, 16)
        XCTAssertEqual(editing.statusModel.message, message)
        await editing.finish()
    }

    private func materials() -> MaterialLibrary {
        MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
    }

    private struct Fixture {
        let bounds = BlockSelection(.zero, .init(x: 63, y: 15, z: 63))
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let state = IsolationReuseSourceState()
        let document: WorldDocument

        init() {
            let page = SectionPage(
                y: 0, palette: [.air, stone], indices: (0..<4096).map { UInt16($0 >> 8 < 8 ? 1 : 0) })
            let state = state
            document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/isolation-reuse")) { address in
                let mode = state.value.withLock { value in
                    value.reads += 1
                    return value.mode
                }
                guard (0..<4).contains(address.x), (0..<4).contains(address.z) else { return nil }
                if mode == 2, address == ColumnAddress(x: 0, z: 0) { return nil }
                if mode == 3, address == ColumnAddress(x: 0, z: 0) { throw CancellationError() }
                let digest: UInt8 = mode == 1 && address == ColumnAddress(x: 0, z: 0) ? 2 : 1
                let column = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 1)
                return DocumentSource(column: column, digest: Data([digest]))
            }
        }

        @MainActor func editing(beforeUpload: @escaping @Sendable () async -> Void = {}) -> EditingSession {
            EditingSession(
                document: document,
                showIsolation: { _ in
                    await beforeUpload()
                    return nil
                }
            ) { _ in }
        }
    }
}

private final class IsolationReuseSourceState: Sendable {
    let value = Mutex((mode: 0, reads: 0))
}

private actor IsolationReuseUploadGate {
    private var armed = false
    private var pending: CheckedContinuation<Void, Never>?

    func arm() { armed = true }

    func wait(_ started: XCTestExpectation) async {
        guard armed else { return }
        armed = false
        started.fulfill()
        await withCheckedContinuation { pending = $0 }
    }

    func release() {
        pending?.resume()
        pending = nil
    }
}
