import Concurrency
import Document
import Formats
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class QuarantineReview {
    package private(set) var query: QuarantineQuery?
    package private(set) var loading = false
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
    private var loadProblem = ""
    private var inspectionProblem = ""
    package var inspecting: Bool {
        guard let record = chosen?.record else { return false }
        return inspectedRecord != record
    }
    package var problem: String {
        var problems = [loadProblem]
        if inspectionProblem != loadProblem { problems.append(inspectionProblem) }
        return problems.filter { !$0.isEmpty }.joined(separator: "\n")
    }
    package var expanded = Set<[NBTPath.Component]>()
    package private(set) var offset = 0
    package private(set) var requestedOffset = 0
    private var previousOffsets: [Int] = []
    private var loadID = UUID()
    private let worker: WorkPool

    package init(worker: WorkPool) { self.worker = worker }

    package func load(document: WorldDocument, center: ColumnAddress) async {
        let id = UUID()
        let requestedOffset = requestedOffset
        loadID = id
        loading = true
        defer {
            if loadID == id {
                self.requestedOffset = offset
                loading = false
            }
        }
        do {
            let query = try await document.quarantined(around: center, offset: requestedOffset)
            guard !Task.isCancelled, loadID == id else { return }
            if requestedOffset > offset {
                previousOffsets.append(offset)
            } else if requestedOffset < offset, previousOffsets.last == requestedOffset {
                previousOffsets.removeLast()
            }
            offset = requestedOffset
            self.query = query
            chosen = query.entries.first
            loadProblem = query.errors.joined(separator: "\n")
        } catch is CancellationError {} catch {
            if !Task.isCancelled, loadID == id { loadProblem = error.localizedDescription }
        }
    }

    package var canGoBack: Bool { !loading && !previousOffsets.isEmpty }
    package var canGoForward: Bool { !loading && query.map { !$0.entries.isEmpty && offset + $0.entries.count < $0.total } == true }
    package func nextPage() {
        guard canGoForward, let query else { return }
        requestedOffset = offset + query.entries.count
        loading = true
    }
    package func previousPage() {
        guard canGoBack, let previous = previousOffsets.last else { return }
        requestedOffset = previous
        loading = true
    }

    package var selectionMessage: String {
        guard let query, !loading else { return "Reading nearby records…" }
        if !query.entries.isEmpty { return "Select a record to inspect." }
        if !query.errors.isEmpty { return "Some nearby columns could not be read. See the errors below." }
        if query.total > 0 { return "No records on this page. Return to the previous page." }
        return "No unreadable records nearby."
    }

    package func inspect() async {
        guard let record = chosen?.record else {
            rows = []
            raw = ""
            inspectedRecord = nil
            inspectionProblem = ""
            return
        }
        let expanded = expanded
        do {
            let result = try await worker.runCancellable { check in
                let node = try QuarantinedNBT.read(record)
                let rows = try NBTOutline.rows(node, expanded: expanded, allExpanded: true, check: check)
                let raw = record.payload.prefix(65536).enumerated().map { index, byte in
                    String(format: "%02x", byte) + ((index + 1) % 16 == 0 ? "\n" : " ")
                }.joined()
                return (rows, raw)
            }
            guard !Task.isCancelled, chosen?.record == record else { return }
            rows = result.0
            raw = result.1
            inspectionProblem = ""
            inspectedRecord = record
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, chosen?.record == record else { return }
            inspectionProblem = error.localizedDescription
            inspectedRecord = record
        }
    }

    package func rawBase64() async throws -> String {
        guard let record = chosen?.record else { return "" }
        return try await worker.run { record.payload.base64EncodedString() }
    }
}
