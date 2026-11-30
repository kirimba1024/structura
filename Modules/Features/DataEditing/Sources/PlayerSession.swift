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
            guard let chosen, var value = documents[chosen], !value.text.utf8.elementsEqual(text.utf8) else { return }
            value.text = text
            dataRevision &+= 1
            documents[chosen] = value
            if text.utf8.elementsEqual(value.baseline.utf8) {
                documents[chosen]?.typeSource = value.source.player
            }
            revision &+= 1
        }
    }
    @Published package var status = ""
    @Published package private(set) var busy = false
    @Published package private(set) var savedFiles: [SavedFileChange] = []
    package var world: URL? { didSet { invalidate() } }
    package let worker: WorkPool
    package var acceptedChange: (@MainActor (PlayerChange) async -> Void)?
    private var generation: UInt64 = 0
    private var lifetime = UUID()
    package private(set) var revision: UInt64 = 0
    package private(set) var dataRevision: UInt64 = 0
    package var searchProfiles: [String: PlayerData] { documents.mapValues { $0.source.replacing($0.acceptedValue) } }
    private var documents: [String: PlayerDocument] = [:]
    package var inventoryInputs: [String: InventoryInputSession] = [:]
    package var propertyInputs: [String: NBTPropertiesInputSession] = [:]
    package var treeInputs: [String: NBTTreeInput] = [:]
    private var loaded = false
    private var reading: Task<PlayerCatalog, Error>?
    private var profileReading: Task<PlayerDocument, Error>?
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
                    let updated = try SNBT.decode(text).preservingEmptyListTypes(from: player.player, entityRoot: true)
                    return try PlayerStorage.save(player, updated)
                }
            }
    }

    package var selected: PlayerData? { chosen.flatMap { documentData(for: $0) } }
    package var scopeID: UUID { lifetime }
    package struct HistoryState: Equatable {
        fileprivate struct Profile: Equatable {
            let draft: PlayerDocument
            let bytes: Int
            init(draft: PlayerDocument) {
                var accepted = draft
                accepted.text = draft.acceptedText
                accepted.typeSource = draft.acceptedValue
                self.draft = accepted
                bytes =
                    (accepted.text.utf8.count + accepted.baseline.utf8.count) * 2
                    + accepted.typeSource.byteCount + accepted.source.root.byteCount + accepted.source.player.byteCount
            }
            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.draft.text.utf8.elementsEqual(rhs.draft.text.utf8) && lhs.draft.typeSource == rhs.draft.typeSource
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
            profiles: documents.mapValues { HistoryState.Profile(draft: $0) })
    }
    package func restoreHistory(_ state: HistoryState) {
        guard state.scope == lifetime else { return }
        dataRevision &+= 1
        cancelFieldInput()
        for id in Array(documents.keys) where state.profiles[id] == nil {
            documents[id] = nil
            inventoryInputs[id]?.cancel()
            inventoryInputs[id] = nil
            propertyInputs[id] = nil
            treeInputs[id]?.discard()
            treeInputs[id] = nil
        }
        for (id, profile) in state.profiles {
            var restored = documents[id] ?? profile.draft
            restored.text = profile.draft.text
            restored.typeSource = profile.draft.typeSource
            restored.acceptedText = profile.draft.acceptedText
            restored.acceptedValue = profile.draft.acceptedValue
            restored.typeChanged = restored.text.utf8.elementsEqual(restored.baseline.utf8) && restored.typeSource != restored.source.player
            documents[id] = restored
        }
        if let id = state.chosen, documents[id] != nil { selectCached(id) } else if state.chosen == nil { selectCached(nil) }
        inventoryInputChanged()
    }
    package var hasUnsavedChanges: Bool { dirtyCount > 0 }
    package var isSaving: Bool { !acceptedSaves.isEmpty }
    package func stopAcceptingSaves() { acceptsSaves = false }
    package func waitForSaving() async {
        for task in Array(acceptedSaves.values) { _ = await task.result }
    }
    package var dirtyCount: Int { documents.keys.filter { hasUnsavedChanges(for: $0) }.count }
    package var pendingProfiles: [PlayerData] { profilesToSave() }
    package var profilesForSaveAll: [PlayerData] { profilesToSave(including: hasUnacceptedInput ? chosen : nil) }
    private func profilesToSave(including openProfile: String? = nil) -> [PlayerData] {
        documents.keys.sorted().filter { $0 == openProfile || hasUnsavedChanges(for: $0) }.compactMap { documentData(for: $0) }
    }
    package func hasUnsavedChanges(for id: String) -> Bool {
        documents[id]?.isDirty == true || inventoryInputs[id]?.hasAcceptedChanges == true
    }
    package func saveRestriction(for player: PlayerData?) -> String? {
        guard let player else { return "Choose a saved player first" }
        if let reason = playerSaveRestriction(for: player) { return reason }
        return hasUnsavedChanges(for: player.id) || hasUnacceptedInput(for: player.id) ? nil : "All player changes are saved"
    }
    package func storedProfile(for id: String) -> PlayerData? { documents[id]?.source }
    package func documentText(for id: String) -> String? { documents[id]?.text }
    package func documentData(for id: String) -> PlayerData? {
        guard let draft = documents[id] else { return nil }
        return draft.source.replacing(draft.typeSource)
    }

    package func acceptedData(for id: String) -> (text: String, player: PlayerData)? {
        guard let document = documents[id] else { return nil }
        return (document.acceptedText, document.source.replacing(document.acceptedValue))
    }

    package var hasUnacceptedInput: Bool { chosen.map { hasUnacceptedInput(for: $0) } ?? false }
    package func hasUnacceptedInput(for id: String) -> Bool {
        guard let document = documents[id] else { return false }
        return !document.text.utf8.elementsEqual(document.acceptedText.utf8) || hasPendingInput(for: id)
    }
    package func historyDocument(for id: String, matching text: String, value: NBT) async throws -> PlayerDocument? {
        try Task.checkCancellation()
        guard !busy, !hasUnacceptedInput(for: id) else { return nil }
        if let draft = documents[id] { return draft }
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
                var draft = try PlayerDocument(player)
                if draft.typeSource == value {
                    draft.baseline = text
                    draft.text = text
                    draft.acceptedText = text
                }
                try check()
                return draft
            }
            guard scope == lifetime, requestedRevision == revision, requestedGeneration == generation, !busy, !hasUnacceptedInput(for: id), !Task.isCancelled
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
    package func replaceHistoryDocument(_ draft: PlayerDocument, text: String, typeSource: NBT) -> Bool {
        let id = draft.source.id
        guard !busy, world == draft.source.world, !hasUnacceptedInput(for: id) else { return false }
        if let current = documents[id] {
            guard current.text.utf8.elementsEqual(draft.text.utf8), current.typeSource == draft.typeSource else { return false }
        } else {
            documents[id] = draft
            players.append(draft.source)
        }
        return replaceData(id, expected: draft.text, text: text, typeSource: typeSource)
    }
    package func cancelUnacceptedText() {
        for id in Array(documents.keys) {
            guard var document = documents[id], !document.text.utf8.elementsEqual(document.acceptedText.utf8) else { continue }
            document.text = document.acceptedText
            document.typeSource = document.acceptedValue
            document.typeChanged = document.acceptedText.utf8.elementsEqual(document.baseline.utf8) && document.acceptedValue != document.source.player
            documents[id] = document
            revision &+= 1
            dataRevision &+= 1
        }
        if let chosen, let document = documents[chosen] { text = document.text }
    }

    package func hasPendingInput(for id: String) -> Bool {
        inventoryInputs[id]?.hasChanges == true || propertyInputs[id]?.hasChanges == true || treeInputs[id]?.hasChanges == true
    }
    package func inventoryInputChanged() {
        objectWillChange.send()
        revision &+= 1
    }

    package func replaceData(_ id: String, expected: String, text: String, typeSource: NBT? = nil) -> Bool {
        guard !busy, var value = documents[id], value.text.utf8.elementsEqual(expected.utf8) else { return false }
        if let typeSource {
            value.typeSource = typeSource
            value.acceptedValue = typeSource
            value.acceptedText = text
            value.typeChanged = text.utf8.elementsEqual(value.baseline.utf8) && typeSource != value.source.player
        } else if text.utf8.elementsEqual(value.baseline.utf8) {
            value.typeSource = value.source.player
        }
        value.text = text
        documents[id] = value
        dataRevision &+= 1
        revision &+= 1
        if chosen == id { self.text = text }
        return true
    }

    package func applySupport(_ action: PlayerSupportAction, for id: String) async throws -> PlayerChange {
        guard !busy, chosen == id, let player = documentData(for: id), player.canSave else {
            throw WorldError.invalid("Choose an editable player profile and wait for the current operation to finish")
        }
        let prepared = try await prepareInput(for: id)
        return try await applyPrepared(prepared, for: id, title: action.title) { input, check in
            switch action {
            case .move(let destination): return try PlayerSupport.move(input.player, to: destination)
            case .restoreInventory(let file, let ender):
                let backup = try PlayerBackup.read(file, for: input, check: check)
                return try PlayerSupport.restoreInventory(input.player, from: backup, enderChest: ender)
            }
        }
    }

    package func applyTransform(
        for id: String, expected: PlayerData, candidate: WorldEntity, isCurrent: @escaping @MainActor () -> Bool = { true }
    ) async throws -> PlayerChange {
        guard !busy, chosen == id, let player = documentData(for: id), player.canSave,
            player.player["Pos"] == expected.player["Pos"], player.player["Rotation"] == expected.player["Rotation"], player.dimension == expected.dimension
        else { throw WorldError.invalid("This player changed or is read-only. Cancel the preview and review the current profile.") }
        let prepared = try await prepareInput(for: id)
        guard prepared.root["Pos"] == expected.player["Pos"], prepared.root["Rotation"] == expected.player["Rotation"],
            prepared.root["Dimension"] == expected.player["Dimension"], isCurrent()
        else {
            throw WorldError.invalid("The player's pose changed during this preview. Cancel and review the current profile.")
        }
        return try await applyPrepared(prepared, for: id, title: "Transform player", current: isCurrent) { input, _ in
            var updated = input.player
            if candidate.data["Pos"] != expected.player["Pos"] {
                updated = try PlayerSupport.move(updated, to: PlayerDestination(position: candidate.position, dimension: input.dimension))
            }
            guard case .compound(var fields) = updated else { throw WorldError.invalid("Player NBT must remain a compound") }
            fields["Rotation"] = candidate.data["Rotation"]
            return .compound(fields)
        }
    }

    private func applyPrepared(
        _ prepared: NBTInputPreparation, for id: String, title: String, current: @escaping @MainActor () -> Bool = { true },
        transform: @escaping @Sendable (PlayerData, @Sendable () throws -> Void) throws -> NBT
    ) async throws -> PlayerChange {
        guard let player = documentData(for: id), player.canSave, let before = acceptedData(for: id) else { throw CancellationError() }
        let scope = lifetime
        let acceptedRevision = revision
        let stillCurrent = {
            !Task.isCancelled && self.lifetime == scope && self.chosen == id && !self.busy && self.revision == acceptedRevision && current()
        }
        let activity = issues?.beginActivity(command: title, screen: "Players", revision: revision)
        defer { issues?.endActivity(activity) }
        let input = player.replacing(prepared.root)
        let result: (text: String, root: NBT)?
        do {
            result = try await worker.runCancellable { check in
                try check()
                _ = try PlayerStorage.rootForEdit(player, input.player)
                let updated = try transform(input, check)
                try check()
                guard updated != input.player else { return nil }
                _ = try PlayerStorage.rootForEdit(player, updated)
                return (try SNBT.encode(updated), updated)
            }
        } catch {
            guard stillCurrent() else { throw CancellationError() }
            throw error
        }
        guard stillCurrent() else { throw CancellationError() }
        let updated = result?.root ?? prepared.root
        let after = result?.text ?? prepared.text
        let change = PlayerChange(player: player.replacing(updated), before: before.text, after: after, beforeValue: before.player.player)
        let changed = change.hasChanges
        try prepared.accept(
            result: result, current: { self.documentText(for: id) ?? "" },
            update: { text in
                if changed || !prepared.source.utf8.elementsEqual(text.utf8) {
                    _ = self.replaceData(id, expected: prepared.source, text: text, typeSource: updated)
                }
            })
        status = changed ? title + " applied · Undo is available · Save player writes the profile" : "No player changes"
        return change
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
        documents = [:]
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

    @discardableResult package func reload() async -> Bool { await refreshCatalog() != nil }

    @discardableResult package func refreshCatalog(revertingChanges: Bool = false) async -> Set<String>? {
        guard !busy, !Task.isCancelled, let world else { return nil }
        let requestedRevision = revision
        let activity = issues?.beginActivity(command: revertingChanges ? "Revert player changes" : "Read players", screen: "Players", revision: revision)
        defer { issues?.endActivity(activity) }
        generation &+= 1
        let ticket = generation
        busy = true
        defer { if generation == ticket { busy = false } }
        do {
            let catalog = try await read(world, ticket: ticket)
            if revertingChanges, revision != requestedRevision {
                status = "Player data changed while the saved files were being read. Your changes are kept."
                return nil
            }
            return install(catalog, revertingChanges: revertingChanges)
        } catch {
            guard generation == ticket, !Task.isCancelled, !(error is CancellationError) else { return nil }
            status = error.localizedDescription
            issues?.report("Unable to read saved players in \(world.lastPathComponent): " + status, code: "player.read", operation: nil)
        }
        return nil
    }

    private func read(_ world: URL, ticket: UInt64) async throws -> PlayerCatalog {
        let load = load
        let retained = Array(documents.keys)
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

    @discardableResult private func install(_ catalog: PlayerCatalog, revertingChanges: Bool = false) -> Set<String> {
        var updated = catalog.documents
        var changedProfiles = Set<String>()
        let unreadable = Set(catalog.files.issues.map(\.file))
        for (id, previous) in documents {
            let fresh = catalog.documents[id]
            let hasChanges = previous.isDirty || hasUnacceptedInput(for: id)
            let keepChanges = hasChanges && (!revertingChanges || fresh == nil)
            if keepChanges || (fresh == nil && unreadable.contains(previous.source.file)) {
                updated[id] = previous
            } else if !hasChanges, let fresh, fresh.source.file == previous.source.file, fresh.source.digest == previous.source.digest {
                var kept = previous
                kept.source = fresh.source
                updated[id] = kept
            } else {
                changedProfiles.insert(id)
            }
        }
        if revertingChanges, let chosen, hasUnacceptedInput, catalog.documents[chosen] != nil { cancelFieldInput() }
        if loaded { dataRevision &+= 1 }
        documents = updated
        loaded = true
        revision &+= 1
        players = catalog.files.items
        readIssues = catalog.files.issues
        profiles = catalog.profiles
        let readIDs = Set(players.map(\.id))
        for value in documents.values where !readIDs.contains(value.source.id) {
            players.append(value.source)
        }
        let indexedIDs = Set(profiles.map(\.id))
        for value in documents.values where !indexedIDs.contains(value.source.id) { profiles.append(PlayerReference(value.source)) }
        selectCached(chosen.flatMap { documents[$0] == nil ? nil : $0 } ?? players.first?.id)
        status = "\(profiles.count) saved players"
        if revertingChanges {
            let kept = profilesForSaveAll.count
            if kept > 0 { status += " · \(kept) documents kept because their profiles could not be read" }
        }
        if !readIssues.isEmpty { status += " · \(readIssues.count) issues" }
        for issue in readIssues { issues?.report("Unable to read player data: " + issue.description) }
        return changedProfiles
    }

    private func acceptSave(_ player: PlayerData, text: String) {
        dataRevision &+= 1
        guard var draft = documents[player.id] else { return }
        draft.source = player
        draft.baseline = text
        draft.incompleteSave = false
        draft.typeSource = player.player
        draft.acceptedValue = player.player
        draft.acceptedText = text
        draft.typeChanged = false
        documents[player.id] = draft
        if let index = players.firstIndex(where: { $0.id == player.id }) { players[index] = player }
        revision &+= 1
    }

    private func selectCached(_ id: String?) {
        if chosen != id { cancelFieldInput() }
        chosen = id
        text = id.flatMap { documents[$0]?.text } ?? ""
        if let id {
            recentProfiles.removeAll { $0 == id }
            recentProfiles.append(id)
            let keep = Set(recentProfiles.suffix(16))
            for key in Array(documents.keys) where !keep.contains(key) && documents[key]?.isDirty == false && !hasUnacceptedInput(for: key) {
                documents[key] = nil
                inventoryInputs[key]?.cancel()
                inventoryInputs[key] = nil
                propertyInputs[key] = nil
                treeInputs[key] = nil
                players.removeAll { $0.id == key }
            }
            recentProfiles = Array(recentProfiles.suffix(16))
        }
    }

    package func inspectProfile(_ id: String) async throws -> PlayerData {
        try Task.checkCancellation()
        if let current = acceptedData(for: id) { return current.player }
        guard let world, let profile = profiles.first(where: { $0.id == id }) else {
            throw WorldError.invalid("This saved profile is unavailable. Reload or choose another player.")
        }
        let scope = lifetime
        do {
            let value = try await readProfile(profile)
            try Task.checkCancellation()
            guard lifetime == scope, self.world == world else { throw CancellationError() }
            guard value.id == profile.id, value.world == profile.world else {
                throw WorldError.invalid("The saved player profile identity changed")
            }
            readIssues.removeAll { $0.file == profile.file }
            return acceptedData(for: id)?.player ?? value
        } catch {
            guard lifetime == scope, self.world == world, !Task.isCancelled else { throw CancellationError() }
            if !(error is CancellationError) { _ = reportProfileReadFailure(error, profile: profile) }
            throw error
        }
    }

    private func reportProfileReadFailure(_ error: Error, profile: PlayerReference) -> FileReadIssue {
        let issue = FileReadIssue(file: profile.file, message: profile.name + ": " + error.localizedDescription)
        readIssues.removeAll { $0.file == profile.file }
        readIssues.append(issue)
        issues?.report("Unable to read player data: " + issue.description, code: "player.read", operation: nil)
        return issue
    }

    @discardableResult package func choose(
        _ id: String?, validating validateProfile: (@MainActor (PlayerData) -> Bool)? = nil, accepting: @MainActor () -> Bool = { true }
    ) async -> Bool {
        guard accepting(), !Task.isCancelled else { return false }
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
        if let cached = documents[id] {
            guard validateProfile?(cached.source.replacing(cached.acceptedValue)) != false else { return false }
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
                do { return try PlayerDocument(player) } catch { throw WorldError.invalid(player.name + ": " + error.localizedDescription) }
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
            guard accepting(), validateProfile?(draft.source) != false else {
                status = previousStatus
                return false
            }
            documents[id] = draft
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
            guard accepting() else {
                status = previousStatus
                return false
            }
            status = reportProfileReadFailure(error, profile: profile).description
            return false
        }
    }

    package func discardChanges(expectedRevision: UInt64) throws {
        guard revision == expectedRevision, !busy else { throw WorldError.invalid("Player data changed while the confirmation was open") }
        for id in Set(documents.keys).union(inventoryInputs.keys).union(propertyInputs.keys).union(treeInputs.keys) { revertDocument(id) }
        revision &+= 1
        selectCached(chosen)
    }

    package func discardChanges(for id: String, expectedRevision: UInt64) throws {
        guard revision == expectedRevision, !busy, let value = documents[id] else {
            throw WorldError.invalid("Player data changed while the confirmation was open")
        }
        revertDocument(id)
        revision &+= 1
        selectCached(chosen)
        status = "Player changes discarded · " + value.source.name
    }

    private func revertDocument(_ id: String) {
        dataRevision &+= 1
        if var value = documents[id] {
            value.text = value.baseline
            value.acceptedText = value.baseline
            value.acceptedValue = value.source.player
            value.typeSource = value.source.player
            value.typeChanged = false
            value.incompleteSave = false
            documents[id] = value
        }
        inventoryInputs[id]?.discard()
        propertyInputs[id]?.discard()
        treeInputs[id]?.discard()
    }

    package func saveAll() async throws {
        let scope = lifetime
        if let saving {
            _ = await saving.task.result
            if self.saving?.id == saving.id { self.saving = nil }
        }
        guard scope == lifetime, !Task.isCancelled else { throw CancellationError() }
        guard !busy else { throw WorldError.invalid("Player data is busy; wait for it to finish") }
        if let chosen { try await acceptInventoryInput(for: chosen) }
        guard scope == lifetime, !Task.isCancelled else { throw CancellationError() }
        let ids = documents.keys.filter { hasUnsavedChanges(for: $0) }.sorted()
        for id in ids {
            guard let player = documents[id]?.source, player.canSave else {
                throw WorldError.invalid(playerSaveRestriction(for: documents[id]?.source) ?? "Player saving is unavailable")
            }
        }
        for id in ids {
            try await savePlayer(id, acceptingInput: false, reloadingCatalog: id == ids.last)
            guard scope == lifetime, !Task.isCancelled else { throw CancellationError() }
        }
        guard !hasUnsavedChanges, !hasUnacceptedInput else { throw WorldError.invalid("Player data changed while saving") }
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

    private func savePlayer(_ playerID: String, acceptingInput: Bool = true, reloadingCatalog: Bool = true) async throws {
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
            try await saveDocument(for: playerID, acceptingInput: acceptingInput, reloadingCatalog: reloadingCatalog)
        }
        saving = SaveOperation(id: id, playerID: playerID, task: task)
        acceptedSaves[id] = task
        defer {
            acceptedSaves[id] = nil
            if saving?.id == id { saving = nil }
        }
        try await task.value
    }

    private func saveDocument(for playerID: String, acceptingInput: Bool, reloadingCatalog: Bool) async throws {
        guard !busy else { throw WorldError.invalid("Player data is busy; wait for it to finish") }
        guard let player = documentData(for: playerID), let world else { throw WorldError.invalid("Choose a saved player first") }
        let activity = issues?.beginActivity(command: "Save player", screen: "Players", revision: revision)
        defer { issues?.endActivity(activity) }
        let scope = lifetime
        guard player.canSave else {
            let reason = playerSaveRestriction(for: player) ?? "Player saving is unavailable"
            status = reason
            throw WorldError.invalid(reason)
        }
        if acceptingInput {
            do { try await acceptInventoryInput(for: player.id, acceptedForSave: true) } catch {
                if lifetime == scope { showSaveFailure(error, player: player) }
                throw error
            }
        }
        guard lifetime == scope, self.world == world, !Task.isCancelled else { throw CancellationError() }
        guard !busy, let accepted = acceptedData(for: playerID) else { throw WorldError.invalid("Player data changed while preparing its save") }
        guard hasUnsavedChanges(for: playerID) else {
            status = "All changes are saved"
            return
        }
        generation &+= 1
        let ticket = generation
        busy = true
        defer { if generation == ticket { busy = false } }
        do {
            let saved = try await write(accepted.player, accepted.text)
            guard generation == ticket else { throw CancellationError() }
            recordSavedFile(saved, in: world)
            acceptSave(saved, text: accepted.text)
            if reloadingCatalog {
                do {
                    install(try await read(world, ticket: ticket))
                } catch {
                    guard generation == ticket else { throw CancellationError() }
                    status = "Player saved, but reloading failed: " + error.localizedDescription
                    issues?.report(status)
                    return
                }
            }
            status = "Player saved" + (readIssues.isEmpty ? "" : " · \(readIssues.count) issues")
        } catch {
            if generation == ticket {
                if let failure = error as? PlayerSaveInstallationFailure {
                    recordSavedFile(failure.player, in: world)
                    acceptSave(failure.player, text: accepted.text)
                    documents[playerID]?.incompleteSave = true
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
