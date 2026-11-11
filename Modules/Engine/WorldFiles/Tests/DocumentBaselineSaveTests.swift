import Concurrency
import Document
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class DocumentBaselineSaveTests: XCTestCase {
    func testBaselinePreparationKeepsTheDocumentResponsiveAndAcceptedSaveSurvivesCallerCancellation() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let backing = DocumentPersistence.world(world)
        let document = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: .air, id: UUID())
        let pool = await document.compute
        let gate = DispatchSemaphore(value: 0)
        let entered = expectation(description: "Preparation worker is occupied")
        defer { gate.signal() }
        let blocked = Task {
            try await pool.run {
                entered.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [entered], timeout: 3)
        let save = Task { try await document.save() }
        try await waitForQueuedWork(pool, 2)
        let responsive = expectation(description: "Document answers while baseline work is queued")
        let reader = Task {
            let status = await document.status()
            XCTAssertTrue(status.saving)
            responsive.fulfill()
        }
        await fulfillment(of: [responsive], timeout: 2)
        await reader.value
        save.cancel()
        gate.signal()
        try await blocked.value
        _ = try await save.value
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.saving)
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1, 1, 1), .air)
        _ = try await document.undo(id: UUID())
        let undone = try await document.column(point.column)
        XCTAssertEqual(undone?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
    }
}
