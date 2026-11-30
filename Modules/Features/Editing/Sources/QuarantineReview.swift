import Concurrency
import Document
import Formats
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class QuarantineReview {
    package struct PageRequest: Equatable, Sendable {
        package let offset: Int
        private let id = UUID()

        fileprivate init(offset: Int) { self.offset = offset }
    }

    package nonisolated static let rawPreviewByteLimit = 64 << 10
    package private(set) var query: QuarantineQuery?
    package private(set) var pageRequest = PageRequest(offset: 0)
    package private(set) var loading = false
    private var loadProblem = ""
    package var chosen: QuarantineEntry? {
        didSet {
            if oldValue?.record != chosen?.record {
                rows = []
                raw = ""
                inspectedRecord = nil
                inspectionProblem = ""
            }
        }
    }
    package private(set) var rows: [NBTRow] = []
    package private(set) var raw = ""
    private var inspectedRecord: QuarantinedRecord?
    private var inspectionProblem = ""
    package var inspecting: Bool {
        guard let record = chosen?.record else { return false }
        return inspectedRecord != record
    }
    package var problem: String {
        var problems = [query?.errors.joined(separator: "\n") ?? "", loadProblem]
        if !problems.contains(inspectionProblem) { problems.append(inspectionProblem) }
        return problems.filter { !$0.isEmpty }.joined(separator: "\n")
    }
    package var recordDetails: String {
        guard let chosen else { return "" }
        return "Unreadable record · " + chosen.id + "\n" + chosen.record.reason + "\nPreserved raw NBT: \(chosen.record.payload.count) bytes\n"
            + chosen.record.removalDescription
    }
    package private(set) var offset = 0
    package var offersRecords: Bool { (query?.total ?? 0) > 0 || hasLoadProblem }
    package var hasLoadProblem: Bool { !loadProblem.isEmpty || query?.errors.isEmpty == false }
    package var recordCountDescription: String? {
        query.map { $0.errors.isEmpty ? $0.total.formatted() : "at least \($0.total.formatted())" }
    }
    private var previousOffsets: [Int] = []
    private var loadID = UUID()
    private let worker: WorkPool

    package init(worker: WorkPool) { self.worker = worker }

    @discardableResult package func load(document: WorldDocument, center: ColumnAddress, request: PageRequest? = nil) async -> QuarantineQuery? {
        let request = request ?? pageRequest
        guard !Task.isCancelled, pageRequest == request else { return nil }
        let id = UUID()
        let requestedOffset = request.offset
        loadID = id
        loading = true
        defer {
            if loadID == id, pageRequest == request { loading = false }
        }
        do {
            let query = try await document.quarantined(around: center, offset: requestedOffset)
            guard !Task.isCancelled, loadID == id, pageRequest == request else { return nil }
            if requestedOffset > offset {
                previousOffsets.append(offset)
            } else if requestedOffset < offset, previousOffsets.last == requestedOffset {
                previousOffsets.removeLast()
            }
            offset = requestedOffset
            self.query = query
            chosen = query.entries.first
            loadProblem = ""
            return query
        } catch {
            guard !Task.isCancelled, loadID == id, pageRequest == request else { return nil }
            loadProblem = error is CancellationError ? "Reading nearby records was interrupted." : error.localizedDescription
            return nil
        }
    }

    package var canGoBack: Bool { !loading && !previousOffsets.isEmpty }
    package var canGoForward: Bool { !loading && query.map { !$0.entries.isEmpty && offset + $0.entries.count < $0.total } == true }
    package func nextPage() {
        guard canGoForward, let query else { return }
        requestPage(offset + query.entries.count)
    }
    package func previousPage() {
        guard canGoBack, let previous = previousOffsets.last else { return }
        requestPage(previous)
    }
    package func retry() {
        guard !loading, hasLoadProblem else { return }
        requestPage(pageRequest.offset)
    }
    private func requestPage(_ offset: Int) {
        pageRequest = PageRequest(offset: offset)
        loading = true
    }

    package var selectionMessage: String {
        if loading { return "Reading nearby records…" }
        guard let query else { return loadProblem.isEmpty ? "Reading nearby records…" : "Nearby records could not be read." }
        if !query.entries.isEmpty { return "Select a record to inspect." }
        if !query.errors.isEmpty { return "Some nearby columns could not be read. See the errors below." }
        if query.total > 0 { return "No records on this page. Return to the previous page." }
        return "No unreadable records nearby."
    }

    package func inspect() async {
        guard let record = chosen?.record, inspectedRecord != record else { return }
        do {
            let result = try await worker.runCancellable { check in
                let payload = record.payload.prefix(Self.rawPreviewByteLimit)
                let digits = Array("0123456789abcdef".utf8)
                var bytes: [UInt8] = []
                bytes.reserveCapacity(payload.count * 3)
                for (index, byte) in payload.enumerated() {
                    if index.isMultiple(of: 1024) { try check() }
                    bytes.append(digits[Int(byte >> 4)])
                    bytes.append(digits[Int(byte & 15)])
                    bytes.append((index + 1).isMultiple(of: 16) ? UInt8(ascii: "\n") : UInt8(ascii: " "))
                }
                let raw = String(decoding: bytes, as: UTF8.self)
                do {
                    try check()
                    let node = try QuarantinedNBT.read(record)
                    let rows = try NBTOutline.rows(node, expanded: [], allExpanded: true, check: check)
                    return (rows: rows, raw: raw, problem: "")
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    return (rows: [], raw: raw, problem: error.localizedDescription)
                }
            }
            guard !Task.isCancelled, chosen?.record == record else { return }
            rows = result.rows
            raw = result.raw
            inspectionProblem = result.problem
            inspectedRecord = record
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, chosen?.record == record else { return }
            inspectionProblem = error.localizedDescription
            inspectedRecord = record
        }
    }

    package func rawBase64(for record: QuarantinedRecord) async throws -> String {
        try await worker.run { record.payload.base64EncodedString() }
    }
}
