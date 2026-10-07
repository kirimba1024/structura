import Foundation
import Combine

@MainActor final class PlayerSession: ObservableObject {
    @Published private(set) var players: [PlayerData] = []
    @Published private(set) var readIssues: [FileReadIssue] = []
    @Published var chosen: String?
    @Published var text = ""
    @Published var status = ""
    @Published private(set) var busy = false
    var world: URL? { didSet { invalidate() } }
    var draft: (any HistoryStore)?
    private var generation: UInt64 = 0
    private var reading: Task<FileCatalog<PlayerData>,Error>?
    private let issues: IssueLog?
    private let load: @Sendable (URL) async throws -> FileCatalog<PlayerData>
    private let write: @Sendable (PlayerData,String,any HistoryStore) async throws -> Void

    init(issues: IssueLog? = nil,worker: WorkPool = WorkPool(name: "Players",count: 1),
         load: (@Sendable (URL) async throws -> FileCatalog<PlayerData>)? = nil,
         write: (@Sendable (PlayerData,String,any HistoryStore) async throws -> Void)? = nil) {
        self.issues = issues
        self.load = load ?? { world in try await worker.runCancellable { check in try PlayerStorage.catalog(world,check: check) } }
        self.write = write ?? { player,text,draft in try await worker.run { try PlayerStorage.save(player,SNBT.decode(text),draft: draft) } }
    }

    var selected: PlayerData? { players.first { $0.id == chosen } }

    func reset() { world = nil; draft = nil }

    private func invalidate() {
        generation &+= 1
        reading?.cancel(); reading = nil
        busy = false
        players = []; readIssues = []; chosen = nil; text = ""; status = ""
    }

    func reload() async {
        guard !busy,let world else { return }
        generation &+= 1
        let ticket = generation
        busy = true
        defer { if generation == ticket { busy = false } }
        do { install(try await read(world,ticket: ticket)) }
        catch is CancellationError {}
        catch { if generation == ticket { status = error.localizedDescription } }
    }

    private func read(_ world: URL,ticket: UInt64) async throws -> FileCatalog<PlayerData> {
        let load = load
        let task = Task { try await load(world) }
        reading = task
        defer { if generation == ticket { reading = nil } }
        let catalog = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        guard generation == ticket,!Task.isCancelled else { throw CancellationError() }
        return catalog
    }

    private func install(_ catalog: FileCatalog<PlayerData>,saved: Bool = false) {
        players = catalog.items; readIssues = catalog.issues
        choose(players.first { $0.id == chosen }?.id ?? players.first?.id)
        status = saved ? "Player saved; a backup was kept" : "\(players.count) saved players"
        if !readIssues.isEmpty { status += " · \(readIssues.count) unreadable files" }
        for issue in readIssues { issues?.report("Unable to read player data: "+issue.description) }
    }

    func choose(_ id: String?) {
        chosen = id
        text = selected.flatMap { try? SNBT.encode($0.player) } ?? ""
    }

    @discardableResult func save() async -> Bool {
        guard !busy,let player = selected,let draft,let world else { return false }
        let source = text
        generation &+= 1
        let ticket = generation
        busy = true
        defer { if generation == ticket { busy = false } }
        do {
            try await write(player,source,draft)
            guard generation == ticket,!Task.isCancelled else { return false }
            do { install(try await read(world,ticket: ticket),saved: true); return true }
            catch {
                if generation == ticket { status = "Player saved, but reloading failed: "+error.localizedDescription }
                return false
            }
        } catch {
            if generation == ticket { status = error.localizedDescription }
            return false
        }
    }
}
