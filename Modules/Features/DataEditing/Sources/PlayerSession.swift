import Diagnostics
import DataUI
import Voxel
import Meshing
import Formats
import WorldFiles
import Concurrency
import WorldModel
import Foundation
import Combine

@MainActor  package final class PlayerSession: ObservableObject {
    @Published  package private(set) var players: [PlayerData] = []
    @Published  package private(set) var readIssues: [FileReadIssue] = []
    @Published  package private(set) var chosen: String?
    @Published  package var text = "" {
        didSet {
            guard let chosen,var value = drafts[chosen],value.text != text else { return }
            value.text = text; drafts[chosen] = value
            revision &+= 1
        }
    }
    @Published  package var status = ""
    @Published  package private(set) var busy = false
    package var world: URL? { didSet { invalidate() } }
    package let worker: WorkPool
    private var generation: UInt64 = 0
    private var lifetime = UUID()
    package private(set) var revision: UInt64 = 0
    private var drafts: [String: PlayerDraft] = [:]
    package var inventoryInputs: [String: InventoryInputSession] = [:]
    private var loaded = false
    private var reading: Task<PlayerCatalog,Error>?
    private var saving: Task<Bool,Never>?
    private var acceptedSaves: [UUID:Task<Bool,Never>] = [:]
    private var savingPlayerID: String?
    private var saveID = UUID()
    private var acceptsSaves = true
    private let issues: (any IssueSink)?
    private let load: @Sendable (URL) async throws -> PlayerCatalog
    private let write: @Sendable (PlayerData,String) async throws -> PlayerData

    package init(issues: (any IssueSink)? = nil,worker: WorkPool = WorkPool(name: "Players",count: 1),
         load: (@Sendable (URL) async throws -> FileCatalog<PlayerData>)? = nil,
         write: (@Sendable (PlayerData,String) async throws -> PlayerData)? = nil) {
        self.issues = issues
        self.worker = worker
        let read = load ?? { world in try await worker.runCancellable { check in try PlayerStorage.catalog(world,check: check) } }
        self.load = { world in
            let files = try await read(world)
            return try await worker.run { PlayerCatalog(files) }
        }
        self.write = write ?? { player,text in
            return try await worker.run {
                let updated = try SNBT.decode(text).preservingEmptyListTypes(from: player.player)
                return try PlayerStorage.save(player,updated)
            }
        }
    }

    package var selected: PlayerData? { chosen.flatMap { draftSource(for: $0) } }
    package var hasUnsavedChanges: Bool { dirtyCount > 0 }
    package var isSaving: Bool { !acceptedSaves.isEmpty }
    package func stopAcceptingSaves() { acceptsSaves = false }
    package func waitForSaving() async {
        for task in Array(acceptedSaves.values) { _ = await task.value }
    }
    package var dirtyCount: Int { drafts.keys.filter { drafts[$0]?.isDirty == true || inventoryInputs[$0]?.hasChanges == true }.count }
    package func draftText(for id: String) -> String? { drafts[id]?.text }
    package func draftSource(for id: String) -> PlayerData? { drafts[id]?.source }
    package func inventoryInputChanged() { objectWillChange.send(); revision &+= 1 }

    package func replaceDraft(_ id: String,expected: String,text: String) -> Bool {
        guard !busy,var value = drafts[id],value.text == expected else { return false }
        value.text = text; drafts[id] = value; revision &+= 1
        if chosen == id { self.text = text }
        return true
    }

    package func reset() { world = nil }

    private func invalidate() {
        for input in inventoryInputs.values { input.cancel() }
        inventoryInputs = [:]
        generation &+= 1
        lifetime = UUID(); revision &+= 1
        reading?.cancel(); reading = nil
        saving = nil; savingPlayerID = nil; saveID = UUID()
        acceptsSaves = true
        busy = false
        drafts = [:]; loaded = false
        players = []; readIssues = []; chosen = nil; text = ""; status = ""
    }

    package func loadIfNeeded() async { if !loaded { await reload() } }

    @discardableResult  package func reload(discardingDrafts: Bool = false) async -> Bool {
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

    private func install(_ catalog: PlayerCatalog,discardingDrafts: Bool = false) {
        var updated = catalog.drafts
        if discardingDrafts {
            for (id,previous) in drafts where (previous.isDirty || inventoryInputs[id]?.hasChanges == true) && updated[id] == nil { updated[id] = previous }
            for (id,input) in inventoryInputs where catalog.drafts[id] != nil { input.discard(); inventoryInputs[id] = nil }
        }
        if !discardingDrafts {
            for (id,previous) in drafts where previous.isDirty || inventoryInputs[id]?.hasChanges == true {
                updated[id] = previous
            }
        }
        drafts = updated; loaded = true; revision &+= 1
        players = catalog.files.items; readIssues = catalog.files.issues
        for value in drafts.values where !players.contains(where: { $0.id == value.source.id }) {
            players.append(value.source)
        }
        choose(chosen.flatMap { drafts[$0] == nil ? nil : $0 } ?? players.first?.id)
        status = "\(players.count) saved players"
        if discardingDrafts,hasUnsavedChanges { status += " · \(dirtyCount) drafts kept because their profiles could not be read" }
        if !readIssues.isEmpty { status += " · \(readIssues.count) unreadable files" }
        for issue in readIssues { issues?.report("Unable to read player data: "+issue.description) }
    }

    private func acceptSave(_ player: PlayerData,text: String) {
        guard var draft = drafts[player.id] else { return }
        draft.source = player; draft.baseline = text
        drafts[player.id] = draft
        if let index = players.firstIndex(where: { $0.id == player.id }) { players[index] = player }
        revision &+= 1
    }

    package func choose(_ id: String?) {
        chosen = id
        text = id.flatMap { drafts[$0]?.text } ?? ""
    }

    package func discardChanges(expectedRevision: UInt64) throws {
        guard revision == expectedRevision,!busy else { throw WorldError.invalid("Player data changed while the confirmation was open") }
        for (id,var value) in drafts { value.text = value.baseline; drafts[id] = value }
        for input in inventoryInputs.values { input.discard() }
        revision &+= 1
        choose(chosen)
    }

    package func saveAll() async throws {
        let scope = lifetime
        if let saving {
            let id = saveID
            _ = await saving.value
            if saveID == id { self.saving = nil; savingPlayerID = nil }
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

    @discardableResult  package func save() async -> Bool {
        guard let chosen else { return false }
        return await save(chosen)
    }

    private func save(_ playerID: String) async -> Bool {
        guard acceptsSaves else { return false }
        let scope = lifetime
        while let saving {
            let id = saveID,samePlayer = savingPlayerID == playerID
            let result = await saving.value
            if saveID == id { self.saving = nil; savingPlayerID = nil }
            guard lifetime == scope,!Task.isCancelled else { return false }
            if samePlayer { return result }
        }
        guard acceptsSaves,lifetime == scope,!Task.isCancelled else { return false }
        let id = UUID()
        saveID = id
        savingPlayerID = playerID
        let task = Task {
            guard lifetime == scope else { return false }
            return await saveDraft(for: playerID)
        }
        saving = task
        acceptedSaves[id] = task
        let result = await task.value
        acceptedSaves[id] = nil
        if saveID == id { saving = nil; savingPlayerID = nil }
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
            let saved = try await write(player,source)
            guard generation == ticket else { return false }
            acceptSave(saved,text: source)
            do {
                install(try await read(world,ticket: ticket))
                status = "Player saved"+(readIssues.isEmpty ? "" : " · \(readIssues.count) unreadable files")
                return true
            }
            catch {
                guard generation == ticket else { return false }
                status = "Player saved, but reloading failed: "+error.localizedDescription
                issues?.report(status)
                return true
            }
        } catch {
            if generation == ticket { status = error.localizedDescription }
            return false
        }
    }
}
