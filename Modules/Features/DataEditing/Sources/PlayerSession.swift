import Combine
import Concurrency
import Diagnostics
import Document
import Formats
import Foundation
import WorldFiles
import WorldModel

@MainActor package final class PlayerSession: ObservableObject {
    private struct SaveOperation {
        let id: UUID
        let playerID: String
        let task: Task<Void, Error>
    }

    @Published package private(set) var players: [PlayerData] = []
    @Published package private(set) var profiles: [PlayerReference] = []
    @Published package private(set) var readIssues: [FileReadIssue] = []
    @Published package private(set) var chosen: String? {
        didSet {
            if chosen != oldValue { for (id, input) in treeInputs where id != chosen { input.roots.clear() } }
        }
    }
    @Published package var text = "" {
        didSet {
            guard let chosen, var value = drafts[chosen], !value.text.utf8.elementsEqual(text.utf8) else { return }
            value.text = text
            drafts[chosen] = value
            if text.utf8.elementsEqual(value.baseline.utf8) {
                drafts[chosen]?.typeSource = value.source.player
                drafts[chosen]?.typeChanged = false
            }
            revision &+= 1
        }
    }
    @Published package var status = ""
    @Published package private(set) var busy = false
    @Published package private(set) var savedFiles: [SavedFileChange] = []
    package var world: URL? { didSet { invalidate() } }
    package let worker: WorkPool
    private var generation: UInt64 = 0
    private var lifetime = UUID()
    package private(set) var revision: UInt64 = 0
    private var drafts: [String: PlayerDraft] = [:]
    package var inventoryInputs: [String: InventoryInputSession] = [:]
    package var propertyInputs: [String: NBTPropertiesInputSession] = [:]
    package var treeInputs: [String: NBTTreeInput] = [:]
    private var loaded = false
    private var reading: Task<PlayerCatalog, Error>?
    private var profileReading: Task<PlayerDraft, Error>?
    private var recentProfiles: [String] = []
    private var saving: SaveOperation?
    private var acceptedSaves: [UUID: Task<Void, Error>] = [:]
    private var acceptsSaves = true
    private let issues: (any IssueSink)?
    private let load: @Sendable (URL, [String]) async throws -> PlayerCatalog
    private let readProfile: @Sendable (PlayerReference) async throws -> PlayerData
    private let write: @Sendable (PlayerData, String) async throws -> PlayerData

    package init(
        issues: (any IssueSink)? = nil, worker: WorkPool = WorkPool(name: "Players", count: 1),
        load: (@Sendable (URL) async throws -> FileCatalog<PlayerData>)? = nil,
        readProfile: (@Sendable (PlayerReference) async throws -> PlayerData)? = nil,
        write: (@Sendable (PlayerData, String) async throws -> PlayerData)? = nil
    ) {
        self.issues = issues
        self.worker = worker
        let readProfile = readProfile ?? { profile in try await worker.runCancellable { check in try PlayerStorage.load(profile, check: check) } }
        self.readProfile = readProfile
        self.load = { world, retained in
            if let load {
                let files = try await load(world)
                return try await worker.run { PlayerCatalog(files) }
            }
            let index = try await worker.runCancellable { check in try PlayerStorage.index(world, check: check) }
            let identities = Set(retained)
            var requested = index.items.filter { identities.contains($0.id) }
            if requested.isEmpty, let first = index.items.first { requested = [first] }
            var files = FileCatalog<PlayerData>(issues: index.issues)
            for profile in requested {
                try Task.checkCancellation()
                do { files.items.append(try await readProfile(profile)) } catch is CancellationError { throw CancellationError() } catch {
                    files.issues.append(FileReadIssue(file: profile.file, message: error.localizedDescription))
                }
            }
            let captured = files
            return try await worker.run { PlayerCatalog(captured, profiles: index.items) }
        }
        self.write =
            write ?? { player, text in
                return try await worker.run {
                    let updated = try SNBT.decode(text).preservingEmptyListTypes(from: player.player)
                    return try PlayerStorage.save(player, updated)
                }
            }
    }

    package var selected: PlayerData? { chosen.flatMap { draftSource(for: $0) } }
    package var scopeID: UUID { lifetime }
    package struct HistoryState: Equatable {
        fileprivate struct Profile: Equatable {
            let draft: PlayerDraft
            let inventory: [InventoryInputSession.Target: InventorySlotSession.HistoryState]
            let properties: NBTPropertiesInputSession.Snapshot?
            let tree: NBTTreeInput.Field?
            let bytes: Int
            init(
                draft: PlayerDraft, inventory: [InventoryInputSession.Target: InventorySlotSession.HistoryState],
                properties: NBTPropertiesInputSession.Snapshot?, tree: NBTTreeInput.Field?
            ) {
                self.draft = draft
                self.inventory = inventory
                self.properties = properties
                self.tree = tree
                bytes =
                    (draft.text.utf8.count + draft.baseline.utf8.count) * 2 + inventory.count * 2048
                    + draft.typeSource.byteCount + draft.source.root.byteCount + draft.source.player.byteCount
                    + (tree.map { ($0.source.utf8.count + $0.draft.utf8.count) * 2 } ?? 0)
            }
            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.draft.text.utf8.elementsEqual(rhs.draft.text.utf8) && lhs.draft.typeSource == rhs.draft.typeSource
                    && lhs.inventory == rhs.inventory && lhs.properties == rhs.properties && lhs.tree == rhs.tree
            }
        }
        fileprivate let chosen: String?
        fileprivate let scope: UUID
        fileprivate let profiles: [String: Profile]
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.scope == rhs.scope && lhs.chosen == rhs.chosen && lhs.profiles == rhs.profiles
        }
        package var texts: [String: String] { profiles.mapValues { $0.draft.text } }
        package var estimatedBytes: Int {
            profiles.values.reduce(0) { $0 + $1.bytes }
        }
    }
    package var inputBusy: Bool {
        inventoryInputs.values.contains(where: \.inputBusy) || propertyInputs.values.contains(where: \.busy) || treeInputs.values.contains(where: \.busy)
    }
    package var historyState: HistoryState {
        HistoryState(
            chosen: chosen, scope: lifetime,
            profiles: drafts.mapValues { draft in
                let id = draft.source.id
                let properties = propertyInputs[id].flatMap { $0.hasChanges ? $0.snapshot : nil }
                let tree = treeInputs[id].flatMap { $0.hasChanges ? $0.field : nil }
                return HistoryState.Profile(draft: draft, inventory: inventoryInputs[id]?.historyState ?? [:], properties: properties, tree: tree)
            })
    }
    package func restoreHistory(_ state: HistoryState) {
        guard state.scope == lifetime else { return }
        for id in Array(drafts.keys) where state.profiles[id] == nil {
            drafts[id] = nil
            inventoryInputs[id]?.cancel()
            inventoryInputs[id] = nil
            propertyInputs[id] = nil
            treeInputs[id]?.discard()
            treeInputs[id] = nil
        }
        for (id, profile) in state.profiles {
            var restored = drafts[id] ?? profile.draft
            restored.text = profile.draft.text
            restored.typeSource = profile.draft.typeSource
            restored.typeChanged = restored.text.utf8.elementsEqual(restored.baseline.utf8) && restored.typeSource != restored.source.player
            drafts[id] = restored
            if inventoryInputs[id] == nil, !profile.inventory.isEmpty { _ = inventoryInput(for: id) }
            inventoryInputs[id]?.restoreHistory(profile.inventory)
            if propertyInputs[id] == nil, profile.properties != nil { _ = propertyInput(for: id) }
            propertyInputs[id]?.restoreHistory(profile.properties)
            if treeInputs[id] == nil, profile.tree != nil { _ = treeInput(for: id) }
            treeInputs[id]?.cancel()
            treeInputs[id]?.field = profile.tree
        }
        if let id = state.chosen, drafts[id] != nil { selectCached(id) } else if state.chosen == nil { selectCached(nil) }
        inventoryInputChanged()
    }
    package var hasUnsavedChanges: Bool { dirtyCount > 0 }
    package var isSaving: Bool { !acceptedSaves.isEmpty }
    package func stopAcceptingSaves() { acceptsSaves = false }
    package func waitForSaving() async {
        for task in Array(acceptedSaves.values) { _ = await task.result }
    }
    package var dirtyCount: Int { drafts.keys.filter { hasUnsavedChanges(for: $0) }.count }
    package var pendingProfiles: [PlayerData] {
        drafts.keys.sorted().filter { hasUnsavedChanges(for: $0) }.compactMap { draftSource(for: $0) }
    }
    package func hasUnsavedChanges(for id: String) -> Bool { drafts[id]?.isDirty == true || hasPendingInput(for: id) }
    package func saveRestriction(for player: PlayerData?) -> String? {
        guard let player else { return "Choose a saved player first" }
        if let reason = playerSaveRestriction(for: player) { return reason }
        return hasUnsavedChanges(for: player.id) ? nil : "All player changes are saved"
    }
    package func storedProfile(for id: String) -> PlayerData? { drafts[id]?.source }
    package func draftText(for id: String) -> String? { drafts[id]?.text }
    package func draftSource(for id: String) -> PlayerData? {
        guard let draft = drafts[id] else { return nil }
        return draft.source.replacing(draft.typeSource)
    }
    package func historyDraft(for id: String, matching text: String, value: NBT) async throws -> PlayerDraft? {
        try Task.checkCancellation()
        guard !busy, !hasPendingInput(for: id) else { return nil }
        if let draft = drafts[id] { return draft }
        guard let profile = profiles.first(where: { $0.id == id }) else {
            throw WorldError.invalid("This saved player profile is unavailable. Reload or choose another player.")
        }
        let scope = lifetime
        let requestedRevision = revision
        let requestedGeneration = generation
        do {
            let player = try await readProfile(profile)
            guard player.id == id, player.world == profile.world else { throw WorldError.invalid("The saved player profile identity changed") }
            let draft = try await worker.runCancellable { check in
                try check()
                var draft = try PlayerDraft(player)
                if draft.typeSource == value {
                    draft.baseline = text
                    draft.text = text
                }
                try check()
                return draft
            }
            guard scope == lifetime, requestedRevision == revision, requestedGeneration == generation, !busy, !hasPendingInput(for: id), !Task.isCancelled
            else {
                throw CancellationError()
            }
            return draft
        } catch {
            guard scope == lifetime, requestedRevision == revision, requestedGeneration == generation, !Task.isCancelled else { throw CancellationError() }
            if error is CancellationError { throw error }
            throw WorldError.invalid("Unable to read player history: " + FileReadIssue(file: profile.file, message: error.localizedDescription).description)
        }
    }
    package func replaceHistoryDraft(_ draft: PlayerDraft, text: String, typeSource: NBT) -> Bool {
        let id = draft.source.id
        guard !busy, world == draft.source.world, !hasPendingInput(for: id) else { return false }
        if let current = drafts[id] {
            guard current.text.utf8.elementsEqual(draft.text.utf8), current.typeSource == draft.typeSource else { return false }
        } else {
            drafts[id] = draft
            players.append(draft.source)
        }
        return replaceDraft(id, expected: draft.text, text: text, typeSource: typeSource)
    }
    package func hasPendingInput(for id: String) -> Bool {
        inventoryInputs[id]?.hasChanges == true || propertyInputs[id]?.hasChanges == true || treeInputs[id]?.hasChanges == true
    }
    package func inventoryInputChanged() {
        objectWillChange.send()
        revision &+= 1
    }

    package func replaceDraft(_ id: String, expected: String, text: String, typeSource: NBT? = nil) -> Bool {
        guard !busy, var value = drafts[id], value.text.utf8.elementsEqual(expected.utf8) else { return false }
        if let typeSource {
            value.typeSource = typeSource
            value.typeChanged = text.utf8.elementsEqual(value.baseline.utf8) && typeSource != value.source.player
        } else if text.utf8.elementsEqual(value.baseline.utf8) {
            value.typeSource = value.source.player
            value.typeChanged = false
        }
        value.text = text
        drafts[id] = value
        revision &+= 1
        if chosen == id { self.text = text }
        return true
    }

    package func applySupport(_ action: PlayerSupportAction, for id: String) async throws -> PlayerDraftChange {
        guard !busy, chosen == id, let player = draftSource(for: id), player.canSave else {
            throw WorldError.invalid("Choose an editable player profile and wait for the current operation to finish")
        }
        let scope = lifetime
        let requestedRevision = revision
        let backup: NBT?
        if case .restoreInventory(let file, _) = action {
            backup = try await worker.runCancellable { check in try PlayerBackup.read(file, for: player, check: check) }
            guard scope == lifetime, chosen == id, !busy, revision == requestedRevision, !Task.isCancelled else { throw CancellationError() }
        } else {
            backup = nil
        }
        try await acceptInventoryInput(for: id)
        guard scope == lifetime, chosen == id, !busy, !hasPendingInput(for: id), let before = draftText(for: id) else { throw CancellationError() }
        let revision = revision
        let activity = issues?.beginActivity(command: action.title, screen: "Players", revision: revision)
        defer { issues?.endActivity(activity) }
        let (original, updated, after) = try await worker.runCancellable { check in
            let root = try SNBT.decode(before, check: check).preservingEmptyListTypes(from: player.player)
            let updated: NBT
            switch action {
            case .move(let destination): updated = try PlayerSupport.move(root, to: destination)
            case .restoreInventory(_, let ender):
                guard let backup else { throw WorldError.invalid("The inventory backup was not verified") }
                updated = try PlayerSupport.restoreInventory(root, from: backup, enderChest: ender)
            }
            try check()
            return (root, updated, try SNBT.encode(updated))
        }
        guard !Task.isCancelled, scope == lifetime else { throw CancellationError() }
        guard chosen == id, self.revision == revision, !hasPendingInput(for: id), replaceDraft(id, expected: before, text: after, typeSource: updated) else {
            throw WorldError.invalid("The player or its draft changed during this action. Review the current values and try again; your input was kept.")
        }
        status = action.title + " applied · Undo is available · Save player writes the profile"
        return PlayerDraftChange(player: player.replacing(updated), before: before, after: after, beforeValue: original)
    }

    package func reset() { world = nil }

    private func invalidate() {
        for input in inventoryInputs.values { input.cancel() }
        inventoryInputs = [:]
        propertyInputs = [:]
        for input in treeInputs.values { input.cancel() }
        treeInputs = [:]
        generation &+= 1
        lifetime = UUID()
        revision &+= 1
        reading?.cancel()
        reading = nil
        profileReading?.cancel()
        profileReading = nil
        recentProfiles = []
        saving = nil
        acceptsSaves = true
        busy = false
        drafts = [:]
        loaded = false
        players = []
        profiles = []
        readIssues = []
        chosen = nil
        text = ""
        status = ""
        savedFiles = []
    }

    package func loadIfNeeded() async { if !loaded { await reload() } }

    @discardableResult package func reload(discardingDrafts: Bool = false) async -> Bool {
        guard !busy, !Task.isCancelled, let world else { return false }
        let activity = issues?.beginActivity(command: "Read players", screen: "Players", revision: revision)
        defer { issues?.endActivity(activity) }
        generation &+= 1
        let ticket = generation
        busy = true
        defer { if generation == ticket { busy = false } }
        do {
            install(try await read(world, ticket: ticket), discardingDrafts: discardingDrafts)
            return true
        } catch {
            guard generation == ticket, !Task.isCancelled, !(error is CancellationError) else { return false }
            status = error.localizedDescription
            issues?.report("Unable to read saved players in \(world.lastPathComponent): " + status, code: "player.read", operation: nil)
        }
        return false
    }

    private func read(_ world: URL, ticket: UInt64) async throws -> PlayerCatalog {
        let load = load
        let retained = Array(drafts.keys)
        let task = Task { try await load(world, retained) }
        reading = task
        defer { if generation == ticket { reading = nil } }
        let catalog = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        guard generation == ticket, !Task.isCancelled else { throw CancellationError() }
        return catalog
    }

    private func install(_ catalog: PlayerCatalog, discardingDrafts: Bool = false) {
        var updated = catalog.drafts
        if discardingDrafts {
            for (id, previous) in drafts where (previous.isDirty || hasPendingInput(for: id)) && updated[id] == nil { updated[id] = previous }
            for (id, input) in inventoryInputs where catalog.drafts[id] != nil {
                input.discard()
                inventoryInputs[id] = nil
            }
            for (id, input) in propertyInputs where catalog.drafts[id] != nil {
                input.discard()
                propertyInputs[id] = nil
            }
            for (id, input) in treeInputs where catalog.drafts[id] != nil {
                input.discard()
                treeInputs[id] = nil
            }
        }
        if !discardingDrafts {
            for (id, previous) in drafts where previous.isDirty || hasPendingInput(for: id) {
                updated[id] = previous
            }
        }
        drafts = updated
        loaded = true
        revision &+= 1
        players = catalog.files.items
        readIssues = catalog.files.issues
        profiles = catalog.profiles
        let readIDs = Set(players.map(\.id))
        for value in drafts.values where !readIDs.contains(value.source.id) {
            players.append(value.source)
        }
        let indexedIDs = Set(profiles.map(\.id))
        for value in drafts.values where !indexedIDs.contains(value.source.id) { profiles.append(PlayerReference(value.source)) }
        selectCached(chosen.flatMap { drafts[$0] == nil ? nil : $0 } ?? players.first?.id)
        status = "\(profiles.count) saved players"
        if discardingDrafts, hasUnsavedChanges { status += " · \(dirtyCount) drafts kept because their profiles could not be read" }
        if !readIssues.isEmpty { status += " · \(readIssues.count) issues" }
        for issue in readIssues { issues?.report("Unable to read player data: " + issue.description) }
    }

    private func acceptSave(_ player: PlayerData, text: String) {
        guard var draft = drafts[player.id] else { return }
        draft.source = player
        draft.baseline = text
        draft.incompleteSave = false
        draft.typeSource = player.player
        draft.typeChanged = false
        drafts[player.id] = draft
        if let index = players.firstIndex(where: { $0.id == player.id }) { players[index] = player }
        revision &+= 1
    }

    private func selectCached(_ id: String?) {
        chosen = id
        text = id.flatMap { drafts[$0]?.text } ?? ""
        if let id {
            recentProfiles.removeAll { $0 == id }
            recentProfiles.append(id)
            let keep = Set(recentProfiles.suffix(16))
            for key in Array(drafts.keys) where !keep.contains(key) && drafts[key]?.isDirty == false && !hasPendingInput(for: key) {
                drafts[key] = nil
                inventoryInputs[key]?.cancel()
                inventoryInputs[key] = nil
                propertyInputs[key] = nil
                treeInputs[key] = nil
                players.removeAll { $0.id == key }
            }
            recentProfiles = Array(recentProfiles.suffix(16))
        }
    }

    @discardableResult package func choose(_ id: String?) async -> Bool {
        if profileReading != nil {
            generation &+= 1
            profileReading?.cancel()
            profileReading = nil
            busy = false
            status = "\(profiles.count) saved players"
        }
        guard let id else {
            selectCached(nil)
            return true
        }
        if drafts[id] != nil {
            selectCached(id)
            return true
        }
        guard !busy else {
            status = "Wait for the current player operation to finish"
            return false
        }
        guard let profile = profiles.first(where: { $0.id == id }) else {
            status = "This saved profile is unavailable. Reload or choose another player."
            return false
        }
        generation &+= 1
        let ticket = generation
        let readProfile = readProfile
        let worker = worker
        let activity = issues?.beginActivity(command: "Read player", screen: "Players", revision: revision)
        let previousStatus = status
        busy = true
        status = "Reading \(profile.name)…"
        let task = Task {
            let player = try await readProfile(profile)
            return try await worker.run {
                do { return try PlayerDraft(player) } catch { throw WorldError.invalid(player.name + ": " + error.localizedDescription) }
            }
        }
        profileReading = task
        defer {
            issues?.endActivity(activity)
            if generation == ticket {
                busy = false
                profileReading = nil
            }
        }
        do {
            let draft = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard generation == ticket else { return false }
            try Task.checkCancellation()
            drafts[id] = draft
            players.append(draft.source)
            if let index = profiles.firstIndex(where: { $0.id == id }) {
                profiles[index] = PlayerReference(
                    id: profile.id, file: profile.file, world: profile.world, nested: profile.nested, cachedName: draft.source.name, localID: profile.localID)
            }
            readIssues.removeAll { $0.file == profile.file }
            revision &+= 1
            selectCached(id)
            status = "\(profiles.count) saved players"
            return true
        } catch {
            guard generation == ticket else { return false }
            if Task.isCancelled || error is CancellationError {
                status = previousStatus
                return false
            }
            let issue = FileReadIssue(file: profile.file, message: profile.name + ": " + error.localizedDescription)
            readIssues.removeAll { $0.file == profile.file }
            readIssues.append(issue)
            status = issue.description
            issues?.report("Unable to read player data: " + issue.description, code: "player.read", operation: nil)
            return false
        }
    }

    package func discardChanges(expectedRevision: UInt64) throws {
        guard revision == expectedRevision, !busy else { throw WorldError.invalid("Player data changed while the confirmation was open") }
        for (id, var value) in drafts {
            value.text = value.baseline
            value.typeSource = value.source.player
            value.typeChanged = false
            value.incompleteSave = false
            drafts[id] = value
        }
        for input in inventoryInputs.values { input.discard() }
        for input in propertyInputs.values { input.discard() }
        for input in treeInputs.values { input.discard() }
        revision &+= 1
        selectCached(chosen)
    }

    package func saveAll() async throws {
        let scope = lifetime
        if let saving {
            _ = await saving.task.result
            if self.saving?.id == saving.id { self.saving = nil }
        }
        guard scope == lifetime, !Task.isCancelled else { throw CancellationError() }
        guard !busy else { throw WorldError.invalid("Player data is busy; wait for it to finish") }
        let ids = drafts.keys.filter { hasUnsavedChanges(for: $0) }.sorted()
        for id in ids {
            guard let player = drafts[id]?.source, player.canSave else {
                throw WorldError.invalid(playerSaveRestriction(for: drafts[id]?.source) ?? "Player saving is unavailable")
            }
        }
        for id in ids {
            try await savePlayer(id)
            guard scope == lifetime, !Task.isCancelled else { throw CancellationError() }
        }
        guard !hasUnsavedChanges else { throw WorldError.invalid("Player data changed while saving") }
    }

    @discardableResult package func save() async -> Bool {
        guard let chosen else { return false }
        return await save(chosen)
    }

    @discardableResult package func save(_ playerID: String) async -> Bool {
        do {
            try await savePlayer(playerID)
            return true
        } catch { return false }
    }

    private func savePlayer(_ playerID: String) async throws {
        guard acceptsSaves else { throw CancellationError() }
        let scope = lifetime
        while let saving {
            let result = await saving.task.result
            if self.saving?.id == saving.id { self.saving = nil }
            guard lifetime == scope, !Task.isCancelled else { throw CancellationError() }
            if saving.playerID == playerID { return try result.get() }
        }
        guard acceptsSaves, lifetime == scope, !Task.isCancelled else { throw CancellationError() }
        let id = UUID()
        let task = Task {
            guard lifetime == scope else { throw CancellationError() }
            try await saveDraft(for: playerID)
        }
        saving = SaveOperation(id: id, playerID: playerID, task: task)
        acceptedSaves[id] = task
        defer {
            acceptedSaves[id] = nil
            if saving?.id == id { saving = nil }
        }
        try await task.value
    }

    private func saveDraft(for playerID: String) async throws {
        guard !busy else { throw WorldError.invalid("Player data is busy; wait for it to finish") }
        guard let player = draftSource(for: playerID), let world else { throw WorldError.invalid("Choose a saved player first") }
        let activity = issues?.beginActivity(command: "Save player", screen: "Players", revision: revision)
        defer { issues?.endActivity(activity) }
        let scope = lifetime
        guard player.canSave else {
            let reason = playerSaveRestriction(for: player) ?? "Player saving is unavailable"
            status = reason
            throw WorldError.invalid(reason)
        }
        do { try await acceptInventoryInput(for: player.id) } catch {
            if lifetime == scope { showSaveFailure(error, player: player) }
            throw error
        }
        guard lifetime == scope, self.world == world, !Task.isCancelled else { throw CancellationError() }
        guard !busy, let source = draftText(for: playerID) else { throw WorldError.invalid("Player data changed while preparing its save") }
        guard hasUnsavedChanges(for: playerID) else {
            status = "All changes are saved"
            return
        }
        generation &+= 1
        let ticket = generation
        busy = true
        defer { if generation == ticket { busy = false } }
        do {
            let saved = try await write(player, source)
            guard generation == ticket else { throw CancellationError() }
            recordSavedFile(saved, in: world)
            acceptSave(saved, text: source)
            do {
                install(try await read(world, ticket: ticket))
                status = "Player saved" + (readIssues.isEmpty ? "" : " · \(readIssues.count) issues")
            } catch {
                guard generation == ticket else { throw CancellationError() }
                status = "Player saved, but reloading failed: " + error.localizedDescription
                issues?.report(status)
            }
        } catch {
            if generation == ticket {
                if let failure = error as? PlayerSaveInstallationFailure {
                    recordSavedFile(failure.player, in: world)
                    acceptSave(failure.player, text: source)
                    drafts[playerID]?.incompleteSave = true
                }
                showSaveFailure(error, player: player)
            }
            throw error
        }
    }

    private func showSaveFailure(_ error: Error, player: PlayerData) {
        if error is CancellationError {
            status = "Player save cancelled. Your input is kept."
            return
        }
        status = error.localizedDescription
        issues?.report("Save player · \(player.name) · \(player.id): " + status, code: "player.save", operation: nil)
    }

    private func recordSavedFile(_ saved: PlayerData, in world: URL) {
        let prefix = saved.world.standardizedFileURL.path + "/"
        let file = saved.file.standardizedFileURL
        let sessionFile = file.path.hasPrefix(prefix) ? world.appendingPathComponent(String(file.path.dropFirst(prefix.count))) : file
        savedFiles = SavedFileChange.merging(savedFiles, with: [SavedFileChange(file: sessionFile)])
    }
}
