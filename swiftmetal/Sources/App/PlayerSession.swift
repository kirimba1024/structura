import Foundation
import Combine

@MainActor final class PlayerSession: ObservableObject {
    @Published private(set) var players: [PlayerData] = []
    @Published private(set) var readIssues: [FileReadIssue] = []
    @Published private(set) var chosen: String?
    @Published var text = "" {
        didSet {
            guard let chosen,var value = drafts[chosen],value.text != text else { return }
            value.text = text; drafts[chosen] = value
            revision &+= 1
        }
    }
    @Published var status = ""
    @Published private(set) var busy = false
    var world: URL? { didSet { invalidate() } }
    let worker: WorkPool
    private var generation: UInt64 = 0
    private var lifetime = UUID()
    private(set) var revision: UInt64 = 0
    private var drafts: [String: PlayerDraft] = [:]
    var inventoryInputs: [String: InventoryInputSession] = [:]
    private var loaded = false
    private var reading: Task<PlayerCatalog,Error>?
    private var saving: Task<Bool,Never>?
    private var saveID = UUID()
    private let issues: IssueLog?
    private let load: @Sendable (URL) async throws -> PlayerCatalog
    private let write: @Sendable (PlayerData,String) async throws -> Void

    init(issues: IssueLog? = nil,worker: WorkPool = WorkPool(name: "Players",count: 1),
         load: (@Sendable (URL) async throws -> FileCatalog<PlayerData>)? = nil,
         write: (@Sendable (PlayerData,String) async throws -> Void)? = nil) {
        self.issues = issues
        self.worker = worker
        let read = load ?? { world in try await worker.runCancellable { check in try PlayerStorage.catalog(world,check: check) } }
        self.load = { world in
            let files = try await read(world)
            return try await worker.run { try PlayerCatalog(files) }
        }
        self.write = write ?? { player,text in
            try await worker.run {
                let updated = try SNBT.decode(text).preservingEmptyListTypes(from: player.player)
                try PlayerStorage.save(player,updated)
            }
        }
    }

    var selected: PlayerData? { chosen.flatMap { draftSource(for: $0) } }
    var hasUnsavedChanges: Bool { dirtyCount > 0 }
    var dirtyCount: Int { drafts.keys.filter { drafts[$0]?.isDirty == true || inventoryInputs[$0]?.hasChanges == true }.count }
    func draftText(for id: String) -> String? { drafts[id]?.text }
    func draftSource(for id: String) -> PlayerData? { drafts[id]?.source }
    func inventoryInputChanged() { objectWillChange.send(); revision &+= 1 }

    func replaceDraft(_ id: String,expected: String,text: String) -> Bool {
        guard !busy,var value = drafts[id],value.text == expected else { return false }
        value.text = text; drafts[id] = value; revision &+= 1
        if chosen == id { self.text = text }
        return true
    }

    func reset() { world = nil }

    private func invalidate() {
        for input in inventoryInputs.values { input.cancel() }
        inventoryInputs = [:]
        generation &+= 1
        lifetime = UUID(); revision &+= 1
        reading?.cancel(); reading = nil
        saving = nil; saveID = UUID()
        busy = false
        drafts = [:]; loaded = false
        players = []; readIssues = []; chosen = nil; text = ""; status = ""
    }

    func loadIfNeeded() async { if !loaded { await reload() } }

    @discardableResult func reload(discardingDrafts: Bool = false) async -> Bool {
        guard !busy,let world else { return false }
        generation &+= 1
        let ticket = generation
        busy = true
        defer { if generation == ticket { busy = false } }
        do {
            install(try await read(world,ticket: ticket),discardingDrafts: discardingDrafts)
            return true
        }
        catch is CancellationError { return false }
        catch { if generation == ticket { status = error.localizedDescription } }
        return false
    }

    private func read(_ world: URL,ticket: UInt64) async throws -> PlayerCatalog {
        let load = load
        let task = Task { try await load(world) }
        reading = task
        defer { if generation == ticket { reading = nil } }
        let catalog = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        guard generation == ticket,!Task.isCancelled else { throw CancellationError() }
        return catalog
    }

    private func install(_ catalog: PlayerCatalog,discardingDrafts: Bool = false,saved: (String,String)? = nil) {
        var updated = catalog.drafts
        if discardingDrafts {
            for (id,previous) in drafts where (previous.isDirty || inventoryInputs[id]?.hasChanges == true) && updated[id] == nil { updated[id] = previous }
            for (id,input) in inventoryInputs where catalog.drafts[id] != nil { input.discard(); inventoryInputs[id] = nil }
        }
        if !discardingDrafts {
            for (id,var previous) in drafts where previous.isDirty || inventoryInputs[id]?.hasChanges == true {
                if let saved,saved.0 == id,let fresh = updated[id] {
                    previous.source = fresh.source; previous.baseline = fresh.baseline
                    if previous.text == saved.1 { previous.text = fresh.text }
                }
                updated[id] = previous
            }
        }
        drafts = updated; loaded = true; revision &+= 1
        players = catalog.files.items; readIssues = catalog.files.issues
        for value in drafts.values where !players.contains(where: { $0.id == value.source.id }) {
            players.append(value.source)
        }
        choose(chosen.flatMap { drafts[$0] == nil ? nil : $0 } ?? players.first?.id)
        status = saved != nil ? "Player saved" : "\(players.count) saved players"
        if discardingDrafts,hasUnsavedChanges { status += " · \(dirtyCount) drafts kept because their profiles could not be read" }
        if !readIssues.isEmpty { status += " · \(readIssues.count) unreadable files" }
        for issue in readIssues { issues?.report("Unable to read player data: "+issue.description) }
    }

    func choose(_ id: String?) {
        chosen = id
        text = id.flatMap { drafts[$0]?.text } ?? ""
    }

    func discardChanges(expectedRevision: UInt64) throws {
        guard revision == expectedRevision,!busy else { throw WorldError.invalid("Player data changed while the confirmation was open") }
        for (id,var value) in drafts { value.text = value.baseline; drafts[id] = value }
        for input in inventoryInputs.values { input.discard() }
        revision &+= 1
        choose(chosen)
    }

    func saveAll() async throws {
        let scope = lifetime
        if let saving {
            let id = saveID
            _ = await saving.value
            if saveID == id { self.saving = nil }
        }
        guard scope == lifetime,!Task.isCancelled else { throw CancellationError() }
        guard !busy else { throw WorldError.invalid("Player data is busy; wait for it to finish") }
        let ids = drafts.keys.filter { drafts[$0]?.isDirty == true || inventoryInputs[$0]?.hasChanges == true }.sorted()
        for id in ids {
            guard let player = drafts[id]?.source,player.canSave else { throw WorldError.invalid(playerSaveRestriction(for: drafts[id]?.source) ?? "Player saving is unavailable") }
        }
        for id in ids {
            let saved = await save(id)
            guard scope == lifetime,!Task.isCancelled else { throw CancellationError() }
            guard saved else { throw WorldError.invalid(status.isEmpty ? "Unable to save player data" : status) }
        }
        guard !hasUnsavedChanges else { throw WorldError.invalid("Player data changed while saving") }
    }

    @discardableResult func save() async -> Bool {
        guard let chosen else { return false }
        return await save(chosen)
    }

    private func save(_ playerID: String) async -> Bool {
        if let saving { return await saving.value }
        let id = UUID(),scope = lifetime
        saveID = id
        let task = Task {
            guard lifetime == scope else { return false }
            return await saveDraft(for: playerID)
        }
        saving = task
        let result = await task.value
        if saveID == id { saving = nil }
        return result
    }

    private func saveDraft(for playerID: String) async -> Bool {
        guard !busy,let player = draftSource(for: playerID),let world else { return false }
        let scope = lifetime
        guard player.canSave else { status = playerSaveRestriction(for: player) ?? "Player saving is unavailable"; return false }
        do { try await acceptInventoryInput(for: player.id) }
        catch {
            if lifetime == scope { status = error.localizedDescription }
            return false
        }
        guard lifetime == scope,self.world == world,!busy,!Task.isCancelled,let source = draftText(for: playerID) else { return false }
        generation &+= 1
        let ticket = generation
        busy = true
        defer { if generation == ticket { busy = false } }
        do {
            try await write(player,source)
            guard generation == ticket,!Task.isCancelled else { return false }
            do { install(try await read(world,ticket: ticket),saved: (player.id,source)); return true }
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
