import DataUI
import Voxel
import Meshing
import Concurrency
import Formats
import Document
@testable import Concurrency
import XCTest
@testable import Shell

@MainActor final class NBTFieldSessionTests: XCTestCase {
    func testLargeNBTRefreshIsScheduledOutsideTheMainActorAndFieldChangesKeepTypes() async throws {
        let worker = WorkPool(name: "NBT field fixture",count: 1)
        let gate = DispatchSemaphore(value: 0),started = expectation(description: "Worker blocked")
        let holding = Task { try await worker.run { started.fulfill(); gate.wait(); return true } }
        await fulfillment(of: [started],timeout: 5)
        let fields = NBTFieldSession(worker: worker)
        let text = "{Health:13f,values:["+Array(repeating: "1L",count: 10_000).joined(separator: ",")+"]}"
        let refresh = Task { await fields.refresh(text,expanded: [],search: "") }
        for _ in 0..<200 where worker.outstanding < 2 { await Task.yield() }
        XCTAssertGreaterThan(worker.outstanding,1)
        XCTAssertNil(fields.root)
        gate.signal(); _ = try await holding.value; await refresh.value
        XCTAssertEqual(fields.rows.count,2)
        let updated = try await fields.replacing(text,at: [.key("Health")],with: "14",player: false)
        XCTAssertEqual(fields.root?["Health"],.float(14))
        XCTAssertEqual(try SNBT.decode(updated)["Health"],.float(14))
        await fields.refresh(updated,expanded: [[.key("values")]],search: "")
        XCTAssertEqual(fields.rows.count,NBTOutline.rowLimit)
        await fields.refresh(updated,expanded: [],search: "Health")
        XCTAssertEqual(fields.rows.map(\.label),["Health"])
        await fields.refresh("{invalid",expanded: [],search: "")
        XCTAssertNil(fields.root); XCTAssertTrue(fields.problem.contains("error"))
    }
}
