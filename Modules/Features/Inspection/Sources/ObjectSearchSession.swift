import Voxel
import Meshing
import MapsCore
import Document
import WorldFiles
import Concurrency
import WorldModel
import Diagnostics
import Foundation
import Combine

@MainActor  package final class ObjectSearchSession: ObservableObject {
    package static let pageSize = 64
    package static let nearbyRadius = 8

    @Published  package var text = ""
    @Published  package var kind: ObjectSearchKind = .all
    @Published  package var inSelection = false
    @Published  package var includesPlayers = false
    @Published  package var chosen: ObjectMatch?
    @Published  package private(set) var result: ObjectSearchResult?
    @Published  package private(set) var page = 0
    @Published  package private(set) var status = "Find blocks and creatures by name or ID, for example chest or zombie."
    @Published  package private(set) var running = false
    @Published  package private(set) var stale = false
    private var revision: UInt64 = 0
    private let document: WorldDocument
    package weak var issues: (any IssueSink)?
    private let pool = WorkPool(name: "Object search",count: 1)
    private let work = LatestTask()

    package init(document: WorldDocument) { self.document = document }

    package var rows: ArraySlice<ObjectMatch> {
        guard let matches = result?.matches else { return [] }
        let start = min(page*Self.pageSize,matches.count)
        return matches[start..<min(start+Self.pageSize,matches.count)]
    }

    package var pageCount: Int { max(1,((result?.matches.count ?? 0)+Self.pageSize-1)/Self.pageSize) }

    package func turnPage(_ delta: Int) {
        page = max(0,min(pageCount-1,page+delta))
        chosen = nil
    }

    package func find(selection: BlockSelection?,cells: Set<BlockPosition>?,center: SIMD3<Double>,playersWorld: URL? = nil,documentRevision: UInt64? = nil) {
        let text = text,kind = kind,document = document,pool = pool
        let playersWorld = kind == .inventory && includesPlayers ? playersWorld : nil
        let region = inSelection ? selection : nil
        running = true; status = "Searching…"
        let activity = issues?.beginActivity(command: "Find",screen: "Objects",revision: documentRevision)
        let issues = issues
        work.start { [self] ticket in
            defer { issues?.endActivity(activity); if work.accepts(ticket) { running = false } }
            do {
                let (columns,scope) = try await Self.scope(region: region,bounds: document.bounds,center: center)
                let revision = await document.revision
                var loaded: [ChunkColumn] = [],missing = 0
                for address in columns {
                    try Task.checkCancellation()
                    do {
                        if let column = try await document.column(address) { loaded.append(column) } else { missing += 1 }
                    } catch is CancellationError { throw CancellationError() } catch { missing += 1 }
                }
                let captured = loaded
                let (matches,playerIssues) = try await pool.runCancellable { check -> (ObjectSearchResult,[FileReadIssue]) in
                    if kind == .inventory {
                        let catalog = try playersWorld.map { try PlayerStorage.catalog($0,check: check) } ?? FileCatalog<PlayerData>()
                        return (try InventorySearch.search(captured,text: text,region: region,cells: region == nil ? nil : cells,players: catalog.items,center: center,check: check),catalog.issues)
                    }
                    return (try ObjectSearch.search(captured,text: text,kind: kind,region: region,cells: region == nil ? nil : cells,center: center,check: check),[])
                }
                var found = matches
                found.unavailableColumns = missing
                let currentRevision = await document.revision
                guard work.accepts(ticket) else { return }
                guard currentRevision == revision else {
                    stale = true
                    status = "The document changed; search again for current results"
                    return
                }
                self.revision = revision; stale = false
                result = found; page = 0; chosen = found.matches.first
                status = summary(found,scope: scope+(playersWorld == nil ? "" : " and saved player profiles"))
                if !playerIssues.isEmpty { status += "\n"+playerIssues.map(\.description).joined(separator: "\n") }
            } catch is CancellationError {
            } catch { if work.accepts(ticket) { status = error.localizedDescription } }
        }
    }

    private static func scope(region: BlockSelection?,bounds: BlockSelection?,center: SIMD3<Double>) throws -> ([ColumnAddress],String) {
        func limited(_ area: BlockSelection) throws -> [ColumnAddress] {
            let width = area.upper.column.x-area.lower.column.x+1,depth = area.upper.column.z-area.lower.column.z+1
            guard width <= 33,depth <= 33 else { throw WorldError.invalid("Choose a smaller area: search covers up to 33 × 33 chunks") }
            return area.columns
        }
        if let region { return (try limited(region),"in the selection") }
        if let bounds { return (try limited(bounds),"in the structure") }
        let middle = ColumnAddress(x: Int(floor(center.x/16)),z: Int(floor(center.z/16))),r = nearbyRadius
        let columns = (-r...r).flatMap { dz in (-r...r).map { ColumnAddress(x: middle.x+$0,z: middle.z+dz) } }
        return (columns,"within \(r) chunks of the camera")
    }

    package func waitUntilIdle() async { await work.wait() }

    package func validate() async -> Bool {
        guard !running else { status = "Wait for the current search to finish"; return false }
        guard !stale,await document.revision == revision else {
            stale = true; status = "The document changed; search again before inspecting a result"
            return false
        }
        return true
    }

    package func cancel() {
        work.cancel()
        running = false
    }

    package func documentChanged(revision: UInt64) {
        if result != nil,revision != self.revision { stale = true }
    }

    private func summary(_ found: ObjectSearchResult,scope: String) -> String {
        var text = found.total == 0 ? "No matches \(scope)" : "\(found.total.formatted()) matches \(scope)"
        if !found.isComplete { text += "; showing the nearest \(found.matches.count.formatted()), narrow the search to see the rest" }
        if found.total > 0 { text += " · double-click to go there" }
        if found.unavailableColumns > 0 { text += " · \(found.unavailableColumns.formatted()) chunks unavailable" }
        return text
    }
}
