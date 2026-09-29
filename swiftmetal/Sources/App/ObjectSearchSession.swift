import Foundation
import Combine

@MainActor final class ObjectSearchSession: ObservableObject {
    static let pageSize = 64
    static let nearbyRadius = 8
    static let columnLimit = 33*33

    @Published var text = ""
    @Published var kind: ObjectSearchKind = .all
    @Published var inSelection = false
    @Published var chosen: ObjectMatch?
    @Published private(set) var result: ObjectSearchResult?
    @Published private(set) var page = 0
    @Published private(set) var status = "Find blocks and creatures by name or ID, for example chest or zombie."
    @Published private(set) var running = false
    @Published private(set) var stale = false
    private var revision: UInt64 = 0
    private let document: WorldDocument
    private let pool = WorkPool(name: "Object search",count: 1)
    private var task: Task<Void,Never>?
    private var ticket = 0

    init(document: WorldDocument) { self.document = document }

    var rows: ArraySlice<ObjectMatch> {
        guard let matches = result?.matches else { return [] }
        let start = min(page*Self.pageSize,matches.count)
        return matches[start..<min(start+Self.pageSize,matches.count)]
    }

    var pageCount: Int { max(1,((result?.matches.count ?? 0)+Self.pageSize-1)/Self.pageSize) }

    func turnPage(_ delta: Int) {
        page = max(0,min(pageCount-1,page+delta))
        chosen = nil
    }

    func find(selection: BlockSelection?,cells: Set<BlockPosition>?,center: SIMD3<Double>) {
        task?.cancel(); ticket += 1
        let ticket = ticket,text = text,kind = kind,document = document,pool = pool
        let region = inSelection ? selection : nil
        running = true; status = "Searching…"
        task = Task {
            defer { if ticket == self.ticket { running = false } }
            do {
                let (columns,scope) = await Self.scope(region: region,bounds: document.bounds,center: center)
                guard columns.count <= Self.columnLimit else { throw WorldError.invalid("Choose a smaller area: search covers up to 33 × 33 chunks") }
                let revision = await document.status().revision
                var loaded: [ChunkColumn] = [],missing = 0
                for address in columns {
                    try Task.checkCancellation()
                    do {
                        if let column = try await document.column(address) { loaded.append(column) } else { missing += 1 }
                    } catch is CancellationError { throw CancellationError() } catch { missing += 1 }
                }
                let captured = loaded
                var found = try await pool.run {
                    try ObjectSearch.search(captured,text: text,kind: kind,region: region,cells: region == nil ? nil : cells)
                }
                found.unavailableColumns = missing
                guard ticket == self.ticket,!Task.isCancelled else { return }
                self.revision = revision; stale = false
                result = found; page = 0; chosen = nil
                status = summary(found,scope: scope)
            } catch is CancellationError {
            } catch { if ticket == self.ticket { status = error.localizedDescription } }
        }
    }

    private static func scope(region: BlockSelection?,bounds: BlockSelection?,center: SIMD3<Double>) -> ([ColumnAddress],String) {
        if let region { return (region.columns,"in the selection") }
        if let bounds { return (bounds.columns,"in the structure") }
        let middle = ColumnAddress(x: Int(floor(center.x/16)),z: Int(floor(center.z/16))),r = nearbyRadius
        let columns = (-r...r).flatMap { dz in (-r...r).map { ColumnAddress(x: middle.x+$0,z: middle.z+dz) } }
        return (columns,"within \(r) chunks of the camera")
    }

    func waitUntilIdle() async { await task?.value }

    func cancel() {
        task?.cancel(); ticket += 1
        running = false
    }

    func documentChanged(revision: UInt64) {
        if result != nil,revision != self.revision { stale = true }
    }

    private func summary(_ found: ObjectSearchResult,scope: String) -> String {
        var text = found.total == 0 ? "No matches \(scope)" : "\(found.total.formatted()) matches \(scope)"
        if !found.isComplete { text += "; showing the first \(found.matches.count.formatted()), narrow the search to see the rest" }
        if found.unavailableColumns > 0 { text += " · \(found.unavailableColumns.formatted()) chunks unavailable" }
        return text
    }
}
