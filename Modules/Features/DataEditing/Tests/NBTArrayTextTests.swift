import Concurrency
import DataEditing
import Formats
import Foundation
import WorldModel
import XCTest

@MainActor final class NBTArrayTextTests: XCTestCase {
    func testWorkerFieldEditKeepsTheLargeForeignByteArrayAndSiblingTypes() async throws {
        let bytes = Data((0..<262_144).map { UInt8(truncatingIfNeeded: $0) })
        let root = NBT.compound(["Health": .float(20), "Foreign": .bytes(bytes), "Count": .short(4)])
        let original = try SNBT.encode(root)
        let session = NBTFieldSession(worker: WorkPool(name: "Large array field edit", count: 1))
        let updated = try await session.replacing(original, at: [.key("Health")], with: "7", player: false)
        let parsed = try SNBT.decode(updated)
        XCTAssertEqual(parsed["Health"], .float(7))
        XCTAssertTrue(parsed["Foreign"] == .bytes(bytes))
        XCTAssertEqual(parsed["Count"], .short(4))
        await session.refresh(updated, search: "")
        XCTAssertEqual(session.root?["Health"], .float(7))
        XCTAssertTrue(session.root?["Foreign"] == .bytes(bytes))
        XCTAssertTrue(session.problem.isEmpty)
    }
}
