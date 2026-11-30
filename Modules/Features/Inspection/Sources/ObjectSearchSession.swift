import Combine
import Concurrency
import Diagnostics
import Document
import Foundation
import Meshing
import Voxel
import WorldFiles
import WorldModel

@MainActor package final class ObjectSearchSession: ObservableObject {
    package static let pageSize = 64
    package static let nearbyRadius = 8

    @Published package var text = "" { didSet { if text != oldValue { target = nil } } }
    @Published package private(set) var target: ObjectSearchTarget?
    @Published package var kinds = Set(ObjectSearchKind.selectable) {
        didSet {
            guard let target else { return }
            let compatible: Set<ObjectSearchKind>
            switch target.kind {
            case .block: compatible = [.blocks, .blockData]
            case .entity: compatible = [.creatures]
            case .item: compatible = [.items, .inventory]
            }
            if kinds.isDisjoint(with: compatible) {
                self.target = nil
                text = ""
            }
        }
    }
    package var kind: ObjectSearchKind {
        get { kinds.count == ObjectSearchKind.selectable.count ? .all : ObjectSearchKind.selectable.first(where: kinds.contains) ?? .all }
        set { kinds = newValue == .all ? Set(ObjectSearchKind.selectable) : [newValue] }
    }
    package struct Settings: Equatable {
        let text: String
        let target: ObjectSearchTarget?
        let kinds: Set<ObjectSearchKind>
        let inSelection: Bool
        let scope: ObjectSearchScope
        let includesPlayers: Bool
        package var estimatedBytes: Int { 512 + text.utf8.count * 2 }
    }
    package var settings: Settings {
        Settings(text: text, target: target, kinds: kinds, inSelection: inSelection, scope: scope, includesPlayers: includesPlayers)
    }
    package func restoreSettings(_ value: Settings) {
        work.cancel()
        running = false
        text = value.text
        target = value.target
        kinds = value.kinds
        inSelection = value.inSelection
        scope = value.scope
        includesPlayers = value.includesPlayers
    }
    @Published package var inSelection = false
    @Published package var scope = ObjectSearchScope.nearby
    @Published package var includesPlayers = false
    @Published package var chosen: ObjectMatch? {
        didSet { if chosen?.id != oldValue?.id { chosenRevision &+= 1 } }
    }
    package private(set) var chosenRevision: UInt64 = 0
    @Published package private(set) var marked = Set<EntityIdentity>()
    @Published package private(set) var result: ObjectSearchResult?
    @Published package private(set) var page = 0
    @Published package private(set) var status = "Find blocks, entities or players by name, ID or UUID. Choose Nearby or Whole world to set the search area."
    @Published package private(set) var running = false
    @Published package private(set) var stale = false
    @Published package private(set) var resultQuery = ""
    @Published package private(set) var resultArea = ""
    private var unavailableProfiles = 0
    private var unavailableRegions = 0
    private var checkedColumns = 0
    private var partial = ObjectSearchResult()
    private var nextProgress = ContinuousClock.now
    private var revision: UInt64 = 0
    private var profileRevision: UInt64?
    private var currentProfileRevision: (@MainActor () -> UInt64)?
    private let document: WorldDocument
    package weak var issues: (any IssueSink)?
    private let pool = WorkPool(name: "Object search", count: 1)
    private let work = LatestTask()

    package init(document: WorldDocument) { self.document = document }

    package func chooseTarget(_ target: ObjectSearchTarget, kinds: Set<ObjectSearchKind>) {
        text = target.id
        self.kinds = kinds
        self.target = target
    }

    package var rows: ArraySlice<ObjectMatch> {
        guard let matches = result?.matches else { return [] }
        let start = min(page * Self.pageSize, matches.count)
        return matches[start..<min(start + Self.pageSize, matches.count)]
    }

    package var pageCount: Int { max(1, ((result?.matches.count ?? 0) + Self.pageSize - 1) / Self.pageSize) }

    package var markedEntities: [WorldEntity] {
        var seen = Set<EntityIdentity>()
        return (result?.matches ?? []).compactMap { match in
            guard let identity = markIdentity(match), marked.contains(identity), seen.insert(identity).inserted else { return nil }
            return match.entity
        }
    }

    package func isMarked(_ match: ObjectMatch) -> Bool {
        markIdentity(match).map(marked.contains) ?? false
    }

    package func canToggleMark(_ match: ObjectMatch) -> Bool {
        guard !running, !stale, let identity = markIdentity(match), result?.matches.contains(match) == true else { return false }
        return marked.contains(identity) || marked.count < EntitySelection.limit
    }

    package func toggleMark(_ match: ObjectMatch) {
        guard canToggleMark(match), let identity = markIdentity(match) else { return }
        if marked.contains(identity) { marked.remove(identity) } else { marked.insert(identity) }
    }

    package func markPage() {
        guard !running, !stale else { return }
        let ids = Set(rows.compactMap(markIdentity))
        guard marked.union(ids).count <= EntitySelection.limit else { return }
        marked.formUnion(ids)
    }

    package func clearMarks() { marked.removeAll() }

    package var canMarkPage: Bool {
        let ids = Set(rows.compactMap(markIdentity))
        return !running && !stale && !ids.isEmpty && marked.union(ids).count <= EntitySelection.limit && !ids.isSubset(of: marked)
    }

    private func markIdentity(_ match: ObjectMatch) -> EntityIdentity? {
        guard match.playerID == nil, let entity = match.entity, entity.id != "minecraft:player" else { return nil }
        return EntityIdentity(entity.data)
    }

    package func turnPage(_ delta: Int) {
        page = max(0, min(pageCount - 1, page + delta))
        chosen = nil
    }

    package func find(
        selection: BlockSelection?, cells: Set<BlockPosition>?, center: SIMD3<Double>, playersWorld: URL? = nil, dimension: String? = nil,
        documentRevision: UInt64? = nil, shape: SelectionShape = .box, thickness: Int = 1,
        profiles: [String: PlayerData] = [:], profileRevision: (@MainActor () -> UInt64)? = nil
    ) {
        let playersWorld = kinds.contains(.players) || kinds.contains(.inventory) && includesPlayers ? playersWorld : nil
        currentProfileRevision = playersWorld == nil ? nil : profileRevision
        self.profileRevision = currentProfileRevision?()
        let request = Request(
            operation: UUID().uuidString, text: text, target: target, kinds: kinds, includesPlayerItems: includesPlayers, scope: scope,
            inSelection: inSelection, region: inSelection ? selection : nil, cells: cells, shape: shape, thickness: thickness, center: center,
            playersWorld: playersWorld, dimension: dimension, profiles: profiles)
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title =
            kinds.count == ObjectSearchKind.selectable.count
            ? ObjectSearchKind.all.rawValue : ObjectSearchKind.selectable.filter(kinds.contains).map(\.rawValue).joined(separator: " + ")
        resultQuery = title + " · " + (target.map { "Exact \($0.kind.rawValue) ID · \($0.id)" } ?? (query.isEmpty ? "all names" : "“" + query + "”"))
        result = ObjectSearchResult()
        resultArea =
            request.region.map { "Selection · " + $0.description }
            ?? (request.scope == .wholeWorld ? "Saved chunks · current dimension" : "Within 8 chunks of the camera")
        page = 0
        chosen = nil
        marked.removeAll()
        stale = false
        unavailableProfiles = 0
        unavailableRegions = 0
        checkedColumns = 0
        partial = ObjectSearchResult()
        nextProgress = .now
        running = true
        status = "Searching · " + resultQuery
        let activity = issues?.beginActivity(command: "Find", screen: "Objects", revision: documentRevision)
        let issues = issues
        work.start { [self] ticket in
            await performFind(request, ticket: ticket, activity: activity, issues: issues)
        }
    }

    private struct Request: Sendable {
        let operation: String
        let text: String
        let target: ObjectSearchTarget?
        let kinds: Set<ObjectSearchKind>
        let includesPlayerItems: Bool
        let scope: ObjectSearchScope
        let inSelection: Bool
        let region: BlockSelection?
        let cells: Set<BlockPosition>?
        let shape: SelectionShape
        let thickness: Int
        let center: SIMD3<Double>
        let playersWorld: URL?
        let dimension: String?
        let profiles: [String: PlayerData]
    }

    private func performFind(_ request: Request, ticket: LatestTask.Ticket, activity: UUID?, issues: (any IssueSink)?) async {
        defer {
            issues?.endActivity(activity)
            if work.accepts(ticket) { running = false }
        }
        do {
            guard !request.kinds.isEmpty else { throw WorldError.invalid("Choose at least one search category") }
            guard !request.inSelection || request.region != nil else { throw WorldError.invalid("Select an area or turn off In selection before searching") }
            guard request.text.count <= 256 else { throw WorldError.invalid("Search text must contain at most 256 characters") }
            let bounds = await document.bounds
            let profilesOnly = request.kinds == [.players]
            guard !profilesOnly || request.playersWorld != nil else { throw WorldError.invalid("Open a world to search saved player profiles") }
            guard !request.includesPlayerItems || !request.kinds.contains(.inventory) || request.playersWorld != nil else {
                throw WorldError.invalid("Open a world to include saved player profiles, or turn off Include saved player profiles")
            }
            let revision = await document.revision
            guard work.accepts(ticket) else { return }
            self.revision = revision
            let scope: String
            if profilesOnly {
                scope = request.region == nil ? "in saved player profiles" : "in the selection, saved player profiles"
                if request.region == nil { resultArea = "Saved player profiles" }
            } else if request.scope == .wholeWorld, request.region == nil, bounds == nil {
                scope = "in the current dimension"
                resultArea = "Saved chunks · current dimension"
                guard let context = await document.context, context.isWorld else {
                    throw WorldError.invalid("Whole world search needs an open Java world")
                }
                try await findWorld(context.url, request: request, ticket: ticket, issues: issues)
            } else {
                let (columns, description) = try Self.localScope(region: request.region, bounds: bounds, center: request.center)
                scope = description
                if request.region == nil { resultArea = description }
                try await findColumns(columns, progress: "of \(columns.count.formatted()) chunks", request: request, ticket: ticket, issues: issues)
            }
            try await findProfiles(request, ticket: ticket, issues: issues)
            let currentRevision = await document.revision
            guard work.accepts(ticket) else { return }
            guard currentRevision == revision, currentProfileRevision?() == profileRevision else {
                stale = true
                status = "The document changed; search again for current results"
                return
            }
            stale = false
            publish(force: true)
            status =
                resultQuery + "\n"
                + summary(result ?? ObjectSearchResult(), scope: scope + (request.playersWorld == nil || profilesOnly ? "" : " and saved player profiles"))
        } catch is CancellationError {
        } catch {
            if work.accepts(ticket) {
                publish(force: true)
                status = resultQuery + "\n" + error.localizedDescription
                issues?.report("Find: " + error.localizedDescription)
            }
        }
    }

    private func findWorld(_ world: URL, request: Request, ticket: LatestTask.Ticket, issues: (any IssueSink)?) async throws {
        let regions = try await pool.runCancellable { check in try AnvilReader(world: world).regionFiles(check: check) }
        var created = Set(await document.snapshot().created.keys)
        for (index, region) in regions.enumerated() {
            try Task.checkCancellation()
            let columns: [ColumnAddress]
            do { columns = try await pool.runCancellable { check in try region.columns(check: check) } } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard work.accepts(ticket) else { throw CancellationError() }
                unavailableRegions += 1
                let reason = error.localizedDescription
                issues?.report(
                    "Find · " + FileReadIssue(file: region.file, message: reason).description, code: "search.region.unreadable", operation: request.operation,
                    group: region.file.path + "\n" + reason)
                continue
            }
            created.subtract(columns)
            try await findColumns(
                columns, progress: "chunks checked · \((index+1).formatted()) / \(regions.count.formatted()) regions",
                request: request, ticket: ticket, issues: issues)
        }
        try await findColumns(created.sorted(), progress: "chunks checked", request: request, ticket: ticket, issues: issues)
    }

    private func findColumns(_ columns: [ColumnAddress], progress: String, request: Request, ticket: LatestTask.Ticket, issues: (any IssueSink)?) async throws {
        for address in columns {
            try Task.checkCancellation()
            do {
                if let column = try await document.column(address) {
                    let part = try await pool.runCancellable { check in
                        try ObjectSearch.search(
                            [column], text: request.text, kinds: request.kinds, region: request.region,
                            cells: request.region == nil ? nil : request.cells, center: request.center, target: request.target, shape: request.shape,
                            thickness: request.thickness, check: check)
                    }
                    try accept(part, request: request, ticket: ticket)
                }
            } catch is CancellationError { throw CancellationError() } catch WorldError.notGenerated {
                guard work.accepts(ticket) else { throw CancellationError() }
                partial.unfinishedColumns += 1
            } catch {
                guard work.accepts(ticket) else { throw CancellationError() }
                partial.unavailableColumns += 1
                let file = AnvilReader.regionFileName(address)
                let reason = error.localizedDescription
                issues?.report(
                    "Find · \(file) · chunk \(address.x), \(address.z): " + reason, code: "search.chunk.unreadable", operation: request.operation,
                    group: file + "\n" + reason)
            }
            guard work.accepts(ticket) else { throw CancellationError() }
            checkedColumns += 1
            if publish() { status = "Searching · " + resultQuery + "\n\(checkedColumns.formatted()) " + progress }
        }
    }

    private func findProfiles(_ request: Request, ticket: LatestTask.Ticket, issues: (any IssueSink)?) async throws {
        guard let world = request.playersWorld else { return }
        let catalog = try await pool.runCancellable { check in try PlayerStorage.index(world, check: check) }
        guard work.accepts(ticket) else { throw CancellationError() }
        unavailableProfiles += catalog.issues.count
        for issue in catalog.issues { issues?.report("Player search: " + issue.description) }
        for (index, profile) in catalog.items.enumerated() {
            try Task.checkCancellation()
            do {
                let part = try await pool.runCancellable { check in try Self.searchPlayer(profile, request: request, check: check) }
                try accept(part, request: request, ticket: ticket)
            } catch is CancellationError { throw CancellationError() } catch {
                guard work.accepts(ticket) else { throw CancellationError() }
                unavailableProfiles += 1
                issues?.report("Player search: " + FileReadIssue(file: profile.file, message: error.localizedDescription).description)
            }
            if publish() { status = "Searching · " + resultQuery + "\n\((index+1).formatted()) / \(catalog.items.count.formatted()) player profiles checked" }
        }
    }

    private func accept(_ part: ObjectSearchResult, request: Request, ticket: LatestTask.Ticket) throws {
        guard work.accepts(ticket) else { throw CancellationError() }
        partial.append(part, center: request.center, dimension: request.dimension)
    }

    @discardableResult private func publish(force: Bool = false) -> Bool {
        guard force || ContinuousClock.now >= nextProgress else { return false }
        nextProgress = .now + .milliseconds(100)
        result = partial
        if chosen == nil || !partial.matches.contains(where: { $0.id == chosen?.id }) { chosen = partial.matches.first }
        return true
    }

    nonisolated private static func searchPlayer(_ profile: PlayerReference, request: Request, check: @Sendable () throws -> Void) throws -> ObjectSearchResult
    {
        let words = ObjectSearch.words(request.text)
        let items = request.kinds.contains(.inventory) && request.includesPlayerItems && (request.target == nil || request.target?.kind == .item)
        let player = try request.profiles[profile.id] ?? PlayerStorage.load(profile, check: check)
        if request.region != nil, player.dimension != request.dimension { return ObjectSearchResult() }
        var result = ObjectSearchResult()
        if items {
            result = try InventorySearch.search(
                [], text: request.text, region: request.region, cells: request.region == nil ? nil : request.cells,
                players: [player], center: request.center, exactID: request.target?.id, shape: request.shape, thickness: request.thickness,
                dimension: request.dimension, check: check)
        }
        guard request.target == nil, request.kinds.contains(.players),
            ObjectSearch.matches(
                player.name + " " + player.id + " " + (EntityIdentity(player.player)?.uuid.uuidString ?? "") + " minecraft:player", words: words)
        else { return result }
        let point = player.position
        let block = point.map { BlockPosition(x: Int(floor($0.x)), y: Int(floor($0.y)), z: Int(floor($0.z))) }
        if let region = request.region {
            guard player.dimension == request.dimension, let block, request.shape.contains(block, in: region, thickness: request.thickness),
                request.cells?.contains(block) ?? true
            else { return result }
        }
        result.append(
            ObjectSearchResult(
                matches: [
                    ObjectMatch(
                        id: 0, isCreature: false, identity: player.id, block: block, position: point,
                        label: player.name, playerID: player.id, dimension: player.dimension)
                ], total: 1), center: request.center, dimension: request.dimension)
        return result
    }

    private static func localScope(region: BlockSelection?, bounds: BlockSelection?, center: SIMD3<Double>) throws -> ([ColumnAddress], String) {
        func limited(_ area: BlockSelection) throws -> [ColumnAddress] {
            let width = area.upper.column.x - area.lower.column.x + 1
            let depth = area.upper.column.z - area.lower.column.z + 1
            guard width <= 33, depth <= 33 else { throw WorldError.invalid("Choose a smaller area: search covers up to 33 × 33 chunks") }
            return area.columns
        }
        if let region { return (try limited(region), "in the selection") }
        if let bounds { return (try limited(bounds), "in the structure") }
        let middle = ColumnAddress(x: Int(floor(center.x / 16)), z: Int(floor(center.z / 16)))
        let r = nearbyRadius
        let columns = (-r...r).flatMap { dz in (-r...r).map { ColumnAddress(x: middle.x + $0, z: middle.z + dz) } }
        return (columns, "within \(r) chunks of the camera")
    }

    package func waitUntilIdle() async { await work.wait() }
    package var generation: UInt64 { work.generation }

    package func validate(generation: UInt64? = nil) async -> Bool {
        let expected = generation ?? work.generation
        let current = await document.revision
        guard expected == work.generation else { return false }
        guard !stale, current == revision, currentProfileRevision?() == profileRevision else {
            invalidateResults("The document changed; search again before inspecting a result")
            return false
        }
        return true
    }

    package func invalidateResults(_ message: String) {
        stale = true
        status = message
    }

    package func cancel() {
        let stopped = running
        work.cancel()
        running = false
        if stopped {
            publish(force: true)
            status = "Stopped · partial · " + resultQuery + "\n" + summary(result ?? ObjectSearchResult(), scope: "in the chunks and profiles checked so far")
        }
    }

    package func playerDataChanged() {
        if result != nil, currentProfileRevision?() != profileRevision { stale = true }
    }

    package func documentChanged(revision: UInt64) {
        if result != nil, revision != self.revision { stale = true }
    }

    private func summary(_ found: ObjectSearchResult, scope: String) -> String {
        var text = found.total == 0 ? "No matches \(scope)" : "\(found.total.formatted()) \(found.total == 1 ? "match" : "matches") \(scope)"
        if !found.isComplete { text += "; showing the nearest \(found.matches.count.formatted()), narrow the search to see the rest" }
        if found.total > 0 { text += " · double-click to go there" }
        if found.unavailableColumns > 0 {
            text += " · \(found.unavailableColumns.formatted()) \(found.unavailableColumns == 1 ? "chunk" : "chunks") unreadable · see Issues"
        }
        if found.unfinishedColumns > 0 {
            text += " · \(found.unfinishedColumns.formatted()) unfinished \(found.unfinishedColumns == 1 ? "chunk" : "chunks") skipped · partial coverage"
        }
        if unavailableProfiles > 0 {
            text += " · \(unavailableProfiles.formatted()) player \(unavailableProfiles == 1 ? "profile" : "profiles") unreadable · see Issues"
        }
        if unavailableRegions > 0 { text += " · \(unavailableRegions.formatted()) \(unavailableRegions == 1 ? "region" : "regions") unreadable · see Issues" }
        return text
    }
}
