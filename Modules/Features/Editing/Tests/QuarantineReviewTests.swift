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
        let copied = try await review.rawBase64(for: replacement.record)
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
        let limit = QuarantineReview.rawPreviewByteLimit
        let prefix = Data(repeating: 0xa5, count: limit)
        let record = QuarantinedRecord(
            column: .init(x: 0, z: 0), folder: "entities", path: [], index: nil, payload: prefix + Data([0xbc]),
            reason: "Invalid entity container", position: nil, dataVersion: 3955)
        let invalid = QuarantineEntry(record: record, selection: .init(.zero, .zero), sourceDigest: Data())
        review.chosen = invalid
        await review.inspect()
        XCTAssertFalse(review.inspecting)
        XCTAssertTrue(review.rows.isEmpty)
        XCTAssertEqual(review.raw, String(repeating: String(repeating: "a5 ", count: 15) + "a5\n", count: limit / 16))
        XCTAssertTrue(review.problem.hasPrefix(readProblem))
        XCTAssertNotEqual(review.problem, readProblem)
        let copied = try await review.rawBase64(for: invalid.record)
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

    func testPageRangesAndBackHistoryChangeOnlyWhenTheRequestedPageIsReady() async throws {
        let review = QuarantineReview(worker: WorkPool(name: "Quarantine pages", count: 1))
        let document = reviewDocument(source: try reviewSource(count: 700))
        let center = ColumnAddress(x: 0, z: 0)
        XCTAssertEqual(review.selectionMessage, "Reading nearby records…")
        await review.load(document: document, center: center)
        XCTAssertEqual(review.query?.total, 700)
        XCTAssertEqual(review.query?.entries.count, 256)
        XCTAssertEqual(review.query?.entries.first?.record.index, 0)
        XCTAssertEqual(review.offset, 0)
        XCTAssertFalse(review.canGoBack)
        XCTAssertTrue(review.canGoForward)
        await review.inspect()
        let raw = review.raw
        XCTAssertFalse(raw.isEmpty)
        review.nextPage()
        review.nextPage()
        XCTAssertTrue(review.loading)
        XCTAssertFalse(review.canGoForward)
        XCTAssertFalse(review.canGoBack)
        XCTAssertEqual(review.pageRequest.offset, 256)
        XCTAssertEqual(review.offset, 0)
        XCTAssertEqual(review.query?.entries.first?.record.index, 0)
        XCTAssertEqual(review.raw, raw)
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 256)
        XCTAssertEqual(review.chosen?.record.index, 256)
        XCTAssertTrue(review.raw.isEmpty)
        review.previousPage()
        review.previousPage()
        XCTAssertEqual(review.pageRequest.offset, 0)
        XCTAssertEqual(review.offset, 256)
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 0)
        XCTAssertFalse(review.canGoBack)
        review.nextPage()
        await review.load(document: document, center: center)
        review.nextPage()
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 512)
        XCTAssertEqual(review.query?.entries.count, 188)
        XCTAssertEqual(review.chosen?.record.index, 512)
        XCTAssertFalse(review.canGoForward)
        review.previousPage()
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 256)
        review.previousPage()
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 0)
        XCTAssertFalse(review.canGoBack)
    }

    func testCancelledForwardAndBackwardReadsPreserveThePublishedPageAndBackHistory() async throws {
        let source = try reviewSource(count: 700)
        let document = reviewDocument(source: source)
        let center = source.column.address
        for forward in [true, false] {
            let review = QuarantineReview(worker: WorkPool(name: "Quarantine cancelled page", count: 1))
            await review.load(document: document, center: center)
            if !forward {
                review.nextPage()
                await review.load(document: document, center: center)
            }
            let offset = review.offset
            let chosen = review.chosen?.id
            if forward { review.nextPage() } else { review.previousPage() }
            let request = review.pageRequest
            let began = expectation(description: "Page read held")
            let gate = QuarantineReadGate()
            let delayed = WorldDocument(world: URL(fileURLWithPath: "/in-memory/quarantine-cancelled-page")) { address in
                guard address == source.column.address else { return nil }
                began.fulfill()
                await gate.wait()
                return source
            }
            let pending = Task { await review.load(document: delayed, center: center) }
            await fulfillment(of: [began], timeout: 5)
            XCTAssertTrue(review.loading)
            XCTAssertEqual(review.offset, offset)
            pending.cancel()
            await gate.release()
            _ = await pending.value
            XCTAssertFalse(review.loading)
            XCTAssertEqual(review.offset, offset)
            XCTAssertEqual(review.pageRequest, request)
            XCTAssertEqual(review.chosen?.id, chosen)
            XCTAssertTrue(review.problem.isEmpty)
            XCTAssertEqual(review.canGoBack, !forward)
            XCTAssertTrue(review.canGoForward)
            if forward { review.nextPage() } else { review.previousPage() }
            await review.load(document: document, center: center)
            XCTAssertEqual(review.offset, forward ? 256 : 0)
            if forward {
                review.previousPage()
                await review.load(document: document, center: center)
            }
            XCTAssertEqual(review.offset, 0)
            XCTAssertFalse(review.canGoBack)
        }
    }

    func testLateCancelledPageCannotReplaceOrResetANewerAcceptedPage() async throws {
        let source = try reviewSource(count: 700)
        let document = reviewDocument(source: source)
        let review = QuarantineReview(worker: WorkPool(name: "Quarantine late page", count: 1))
        let center = source.column.address
        await review.load(document: document, center: center)
        review.nextPage()
        let began = expectation(description: "Old page read held")
        let gate = QuarantineReadGate()
        let delayed = WorldDocument(world: URL(fileURLWithPath: "/in-memory/quarantine-late-page")) { address in
            guard address == source.column.address else { return nil }
            began.fulfill()
            await gate.wait()
            return source
        }
        let pending = Task { await review.load(document: delayed, center: center) }
        await fulfillment(of: [began], timeout: 5)
        pending.cancel()
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 256)
        XCTAssertEqual(review.chosen?.record.index, 256)
        review.nextPage()
        XCTAssertEqual(review.pageRequest.offset, 512)
        XCTAssertTrue(review.loading)
        await gate.release()
        _ = await pending.value
        XCTAssertEqual(review.offset, 256)
        XCTAssertEqual(review.pageRequest.offset, 512)
        XCTAssertTrue(review.loading)
        XCTAssertEqual(review.chosen?.record.index, 256)
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 512)
        XCTAssertFalse(review.loading)
        review.previousPage()
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 256)
        review.previousPage()
        await review.load(document: document, center: center)
        XCTAssertEqual(review.offset, 0)
        XCTAssertFalse(review.canGoBack)
    }

    func testEmptyResultsDistinguishUnreadColumnsKnownEmptyAndAnOutOfRangePage() async throws {
        let review = QuarantineReview(worker: WorkPool(name: "Quarantine empty page", count: 1))
        let center = ColumnAddress(x: 0, z: 0)
        let unread = WorldDocument(world: URL(fileURLWithPath: "/in-memory/quarantine-unread-columns")) { _ in
            throw WorldError.invalid("Unreadable neighbour")
        }
        await review.load(document: unread, center: center)
        XCTAssertEqual(review.query?.total, 0)
        XCTAssertEqual(review.query?.errors.count, 9)
        XCTAssertTrue(review.offersRecords)
        XCTAssertTrue(review.hasLoadProblem)
        XCTAssertEqual(review.recordCountDescription, "at least 0")
        XCTAssertEqual(review.selectionMessage, "Some nearby columns could not be read. See the errors below.")
        let empty = WorldDocument(world: URL(fileURLWithPath: "/in-memory/quarantine-known-empty")) { _ in nil }
        await review.load(document: empty, center: center)
        XCTAssertTrue(review.problem.isEmpty)
        XCTAssertFalse(review.offersRecords)
        XCTAssertFalse(review.hasLoadProblem)
        XCTAssertEqual(review.selectionMessage, "No unreadable records nearby.")
        let source = try reviewSource(count: 700)
        let partial = WorldDocument(world: URL(fileURLWithPath: "/in-memory/quarantine-partial-columns")) { address in
            if address == source.column.address { return source }
            throw WorldError.invalid("Unreadable neighbour")
        }
        await review.load(document: partial, center: center)
        XCTAssertEqual(review.query?.total, 700)
        XCTAssertEqual(review.query?.errors.count, 8)
        XCTAssertEqual(review.query?.entries.count, 256)
        XCTAssertNotNil(review.chosen)
        review.nextPage()
        let smaller = reviewDocument(source: try reviewSource(count: 5))
        await review.load(document: smaller, center: center)
        XCTAssertEqual(review.query?.total, 5)
        XCTAssertTrue(review.query?.entries.isEmpty == true)
        XCTAssertEqual(review.offset, 256)
        XCTAssertTrue(review.canGoBack)
        XCTAssertFalse(review.canGoForward)
        XCTAssertNil(review.chosen)
        XCTAssertTrue(review.problem.isEmpty)
        XCTAssertEqual(review.selectionMessage, "No records on this page. Return to the previous page.")
        review.previousPage()
        XCTAssertEqual(review.selectionMessage, "Reading nearby records…")
        await review.load(document: smaller, center: center)
        XCTAssertEqual(review.query?.entries.count, 5)
        XCTAssertEqual(review.offset, 0)
        XCTAssertFalse(review.canGoBack)
    }

    func testInterruptedFirstReadOffersRetryAfterSave() async throws {
        let source = try reviewSource(count: 300)
        let document = reviewDocument(source: source)
        let center = source.column.address
        let review = QuarantineReview(worker: WorkPool(name: "Quarantine retry", count: 1))
        let original = review.pageRequest
        await document.holdQuarantineReadsForSave(true)
        await review.load(document: document, center: center, request: original)
        XCTAssertEqual(review.pageRequest, original)
        XCTAssertFalse(review.loading)
        XCTAssertNil(review.query)
        XCTAssertTrue(review.offersRecords)
        XCTAssertTrue(review.hasLoadProblem)
        XCTAssertEqual(review.selectionMessage, "Nearby records could not be read.")
        XCTAssertTrue(review.problem.contains("interrupted"))

        await document.holdQuarantineReadsForSave(false)
        review.retry()
        let retry = review.pageRequest
        XCTAssertNotEqual(retry, original)
        XCTAssertEqual(retry.offset, 0)
        XCTAssertTrue(review.loading)
        let stale = await review.load(document: document, center: center, request: original)
        XCTAssertNil(stale)
        await review.load(document: document, center: center, request: retry)
        XCTAssertFalse(review.loading)
        XCTAssertEqual(review.query?.total, 300)
        XCTAssertEqual(review.query?.entries.count, 256)
        XCTAssertEqual(review.offset, 0)
        XCTAssertFalse(review.hasLoadProblem)
        XCTAssertTrue(review.problem.isEmpty)
        XCTAssertTrue(review.canGoForward)
    }

    private func reviewDocument(source: DocumentSource) -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/quarantine-pages")) { address in
            address == source.column.address ? source : nil
        }
    }

    private func reviewSource(count: Int) throws -> DocumentSource {
        let payload = try NBTWriter.encode(.compound(["Marker": .int(11)])).dropFirst(3)
        let address = ColumnAddress(x: 0, z: 0)
        let records = (0..<count).map { index in
            QuarantinedRecord(
                column: address, folder: "entities", path: ["Entities"], index: index, payload: Data(payload),
                reason: "Invalid entity position", position: nil, dataVersion: 3955)
        }
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, quarantined: records)
        return DocumentSource(column: column, digest: Data())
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

extension WorldDocument {
    fileprivate func holdQuarantineReadsForSave(_ enabled: Bool) { saveBarrier = enabled }
}

private actor QuarantineReadGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { if !released { await withCheckedContinuation { waiters.append($0) } } }
    func release() {
        released = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}
