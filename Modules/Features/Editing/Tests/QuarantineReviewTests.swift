import Concurrency
import Editing
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest

@testable import Document

@MainActor final class QuarantineReviewTests: XCTestCase {
    func testChoosingAnotherRecordImmediatelyHidesPreviousDetailsAndPreservesSameRecordReads() async throws {
        let review = QuarantineReview(worker: WorkPool(name: "Quarantine selection", count: 1))
        let first = try reviewEntry(column: 0, marker: 11)
        let second = try reviewEntry(column: 1, marker: 22)
        review.chosen = first
        XCTAssertTrue(review.inspecting)
        await review.inspect()
        XCTAssertFalse(review.inspecting)
        XCTAssertEqual(review.rows.first { $0.path == [.key("Marker")] }?.summary, "11")
        let raw = review.raw
        XCTAssertFalse(raw.isEmpty)
        review.chosen = first
        XCTAssertFalse(review.inspecting)
        XCTAssertEqual(review.raw, raw)
        review.chosen = second
        XCTAssertTrue(review.inspecting)
        XCTAssertTrue(review.rows.isEmpty)
        XCTAssertTrue(review.raw.isEmpty)
        await review.inspect()
        XCTAssertFalse(review.inspecting)
        XCTAssertEqual(review.rows.first { $0.path == [.key("Marker")] }?.summary, "22")
        let replacement = try reviewEntry(column: 1, marker: 33)
        XCTAssertEqual(replacement.id, second.id)
        review.chosen = replacement
        XCTAssertTrue(review.inspecting)
        XCTAssertTrue(review.rows.isEmpty)
        XCTAssertTrue(review.raw.isEmpty)
        await review.inspect()
        XCTAssertEqual(review.rows.first { $0.path == [.key("Marker")] }?.summary, "33")
        let copied = try await review.rawBase64()
        XCTAssertEqual(Data(base64Encoded: copied), replacement.record.payload)
        review.chosen = nil
        XCTAssertFalse(review.inspecting)
        XCTAssertTrue(review.rows.isEmpty)
        XCTAssertTrue(review.raw.isEmpty)
        XCTAssertTrue(review.problem.isEmpty)
    }

    func testLateInspectionSuccessAndFailureCannotPublishIntoAnotherRecord() async throws {
        for invalid in [false, true] {
            let pool = WorkPool(name: "Quarantine delayed inspection", count: 1)
            let review = QuarantineReview(worker: pool)
            review.chosen = try reviewEntry(column: 0, marker: 11, invalid: invalid)
            let next = try reviewEntry(column: 1, marker: 22)
            let began = expectation(description: "Quarantine worker held")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let blocking = Task {
                try await pool.run {
                    began.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [began], timeout: 5)
            let pending = Task { await review.inspect() }
            try await waitForQueuedWork(pool, 2)
            review.chosen = next
            release.signal()
            try await blocking.value
            await pending.value
            XCTAssertTrue(review.inspecting)
            XCTAssertTrue(review.rows.isEmpty)
            XCTAssertTrue(review.raw.isEmpty)
            XCTAssertTrue(review.problem.isEmpty)
            await review.inspect()
            XCTAssertFalse(review.inspecting)
            XCTAssertEqual(review.rows.first { $0.path == [.key("Marker")] }?.summary, "22")
            XCTAssertTrue(review.problem.isEmpty)
        }
    }

    func testColumnReadProblemsSurviveInspectionFailureAndRecoveryOfTheSelectedRecord() async throws {
        let review = QuarantineReview(worker: WorkPool(name: "Quarantine error ownership", count: 1))
        let failed = WorldDocument(world: URL(fileURLWithPath: "/in-memory/quarantine-read-failure")) { _ in
            throw WorldError.invalid("Unreadable neighbour")
        }
        await review.load(document: failed, center: .init(x: 0, z: 0))
        let readProblem = review.problem
        XCTAssertTrue(readProblem.contains("Unreadable neighbour"))
        let invalid = try reviewEntry(column: 0, marker: 11, invalid: true)
        review.chosen = invalid
        await review.inspect()
        XCTAssertFalse(review.inspecting)
        XCTAssertTrue(review.problem.hasPrefix(readProblem))
        XCTAssertNotEqual(review.problem, readProblem)
        let copied = try await review.rawBase64()
        XCTAssertEqual(Data(base64Encoded: copied), invalid.record.payload)
        review.chosen = try reviewEntry(column: 0, marker: 22)
        XCTAssertTrue(review.inspecting)
        XCTAssertEqual(review.problem, readProblem)
        await review.inspect()
        XCTAssertFalse(review.inspecting)
        XCTAssertEqual(review.problem, readProblem)
        XCTAssertEqual(review.rows.first { $0.path == [.key("Marker")] }?.summary, "22")
        let empty = WorldDocument(world: URL(fileURLWithPath: "/in-memory/quarantine-empty")) { _ in nil }
        await review.load(document: empty, center: .init(x: 0, z: 0))
        XCTAssertNil(review.chosen)
        XCTAssertFalse(review.inspecting)
        XCTAssertTrue(review.rows.isEmpty)
        XCTAssertTrue(review.raw.isEmpty)
        XCTAssertTrue(review.problem.isEmpty)
    }

    private func reviewEntry(column: Int, marker: Int32, invalid: Bool = false) throws -> QuarantineEntry {
        let payload: Data
        if invalid {
            payload = Data([127])
        } else {
            payload = try NBTWriter.encode(.compound(["Marker": .int(marker), "Foreign": .long(99)]))
        }
        let record = QuarantinedRecord(
            column: .init(x: column, z: 0), folder: "entities", path: [], index: nil, payload: payload,
            reason: "Invalid entity container", position: nil, dataVersion: 3955)
        return QuarantineEntry(record: record, selection: .init(.zero, .zero), sourceDigest: Data())
    }
}
