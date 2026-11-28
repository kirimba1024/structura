import AppKit
import DataEditing
import Document
import Editing
import Formats
import Foundation
import WorldModel

extension DocumentSession {
    func refreshPlayerDataPreview(_ context: DataEditorContext) {
        guard context.target == .player, activeDataContext?.id == context.id, let id = context.playerID,
            players.chosen == id, let editing, !editing.retired
        else { return }
        let navigation = workspaceRevision
        playerData.start { [self] ticket in
            var requested = players.documentText(for: id)
            do {
                let prepared = try await players.prepareInput(for: id)
                guard playerData.accepts(ticket), self.editing === editing, activeDataContext?.id == context.id,
                    workspaceRevision == navigation, players.chosen == id
                else { return }
                let text = prepared.source
                requested = text
                let root = prepared.root
                let entity = try await editing.files.run {
                    guard case .compound(var fields) = root else { throw WorldError.invalid("Player data must be a compound") }
                    fields["id"] = .string("minecraft:player")
                    return try WorldEntity.read(.list(type: 10, [.compound(fields)])).first
                }
                guard playerData.accepts(ticket), self.editing === editing, !editing.retired, activeDataContext?.id == context.id,
                    workspaceRevision == navigation, players.chosen == id, prepared.matches(players.documentText(for: id) ?? ""), let entity
                else { return }
                editing.projections.showEntity(entity)
                editing.statusModel.clearDataError()
            } catch is CancellationError {} catch {
                guard playerData.accepts(ticket), activeDataContext?.id == context.id, players.documentText(for: id) == requested else { return }
                editing.statusModel.showDataError(error.localizedDescription)
                issues.report(error.localizedDescription)
            }
        }
    }

    func applyPlayerDataChanges() {
        guard let context = playerSaveContext, let id = context.playerID, players.chosen == id, let editing else { return }
        let scope = players.scopeID
        dataWork.accept { [weak self] ticket in
            guard let self, dataWork.acceptsAcceptance(ticket), self.editing === editing, players.scopeID == scope, playerSaveContext?.id == context.id else {
                return
            }
            do {
                try await players.acceptInventoryInput(for: id)
                guard dataWork.acceptsAcceptance(ticket), self.editing === editing, players.scopeID == scope, playerSaveContext?.id == context.id else {
                    return
                }
                players.status = "Player changes applied · Undo is available · Save player writes the profile"
            } catch is CancellationError {} catch {
                guard dataWork.acceptsAcceptance(ticket), self.editing === editing, players.scopeID == scope, playerSaveContext?.id == context.id else {
                    return
                }
                players.status = error.localizedDescription
                issues.report(error.localizedDescription)
            }
        }
    }

    @discardableResult func requestPlayerSupport(
        _ action: PlayerSupportAction, id: String, completion: @escaping @MainActor (Bool) -> Void = { _ in }
    ) -> Bool {
        guard !dataWork.accepting, canNavigateWorkspace, let editing, players.chosen == id else { return false }
        let scope = players.scopeID
        return dataWork.accept { [weak self] ticket in
            guard let self, dataWork.acceptsAcceptance(ticket), self.editing === editing, !closing,
                players.scopeID == scope, players.chosen == id
            else { return }
            let applied = await applyPlayerSupport(action, id: id)
            guard dataWork.acceptsAcceptance(ticket), self.editing === editing, !closing, players.scopeID == scope else { return }
            completion(applied)
        }
    }

    func applyPlayerSupport(_ action: PlayerSupportAction, id: String) async -> Bool {
        guard canNavigateWorkspace, let editing, !editing.busy, !editing.fileBusy, editing.preview == nil,
            !editing.playerPreview, players.chosen == id
        else { return false }
        let scope = players.scopeID
        do {
            let change = try await players.applySupport(action, for: id)
            guard self.editing === editing, !closing, players.scopeID == scope else { return false }
            if !change.before.utf8.elementsEqual(change.after.utf8) || change.beforeValue != change.player.player {
                await recordPlayerChange(
                    player: change.player, before: change.before, after: change.after, editing: editing, title: action.title, beforeValue: change.beforeValue)
            }
            await updatePlayerDisplay(change.player)
            return true
        } catch is CancellationError { return false } catch {
            guard self.editing === editing, !closing, players.scopeID == scope else { return false }
            players.status = error.localizedDescription
            issues.report(action.title + ": " + error.localizedDescription)
            return false
        }
    }

    func restorePlayerInventory(id: String, enderChest: Bool = false) {
        guard canNavigateWorkspace, let editing, players.chosen == id, !players.busy else { return }
        let scope = players.scopeID
        let revision = players.revision
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose this player's backup profile (.dat or .dat_old), level.dat, a world backup folder, or a ZIP."
        panel.prompt = "Restore items"
        Task {
            guard let file = await chooseFile(panel), self.editing === editing, !closing,
                players.scopeID == scope, players.revision == revision, players.chosen == id
            else { return }
            requestPlayerSupport(.restoreInventory(file, enderChest: enderChest), id: id)
        }
    }

    func goToLastDeath(id: String) async {
        guard canNavigateWorkspace, let editing, players.chosen == id, let text = players.documentText(for: id) else { return }
        let scope = players.scopeID
        do {
            let location = try await players.worker.run { try PlayerSupport.deathLocation(SNBT.decode(text)) }
            guard self.editing === editing, !closing, players.scopeID == scope, players.chosen == id, players.documentText(for: id) == text else { return }
            await goToPlayerLocation(location)?.value
        } catch {
            guard self.editing === editing, !closing, players.scopeID == scope else { return }
            players.status = error.localizedDescription
            issues.report(error.localizedDescription)
        }
    }

    @discardableResult func requestPlayerSaveData() -> Task<Void, Never>? {
        guard !closing, !exit.busy, let editing, let id = players.chosen, !players.busy, players.saveRestriction(for: players.selected) == nil else {
            return nil
        }
        let scope = players.scopeID
        players.status = "Preparing player save…"
        return Task { [weak self] in
            guard let self, self.editing === editing, !closing, players.scopeID == scope else { return }
            guard players.chosen == id else {
                players.status = "Player save cancelled: the selected profile changed"
                return
            }
            await savePlayerData()
        }
    }

    func saveCurrentPlayer() {
        guard !dataWork.accepting, case .player(let id) = saveOwner, let id, let editing else { return }
        let fromScene = playerSaveContext == nil
        dataWork.accept { [weak self] ticket in
            guard let self else { return }
            guard dataWork.acceptsAcceptance(ticket), self.editing === editing, !closing, saveOwner == .player(id) else { return }
            if fromScene { await entityTransform.savePlayer(in: self) } else if players.chosen == id { await savePlayerData() }
        }
    }

    func recordPlayerChange(player: PlayerData, before: String, after: String, editing: EditingSession, title: String = "Move player", beforeValue: NBT)
        async
    {
        let displayed = scenePlayer.displayed?.id == player.id
        let previous = beforeValue
        let scope = players.scopeID
        let change: @MainActor (Bool, Bool) async throws -> Void = { [weak self, weak editing] forward, keepingDisplay in
            guard let self, let editing, self.editing === editing, !closing, players.scopeID == scope, players.world == player.world, !players.busy,
                !players.hasUnacceptedInput(for: player.id)
            else {
                throw WorldError.invalid("This player's document is no longer active")
            }
            let expected = forward ? before : after
            let updated = forward ? after : before
            let expectedValue = forward ? previous : player.player
            let value = forward ? player.player : previous
            guard let draft = try await players.historyDocument(for: player.id, matching: expected, value: expectedValue),
                draft.text.utf8.elementsEqual(expected.utf8), draft.typeSource == expectedValue
            else { throw WorldError.invalid("The player data changed after this action; undo the newer changes or reload the profile before using Undo") }
            guard self.editing === editing, !closing, players.scopeID == scope, players.world == player.world, !Task.isCancelled else {
                throw CancellationError()
            }
            guard players.replaceHistoryDocument(draft, text: updated, typeSource: value) else {
                throw WorldError.invalid("The player data changed after this action; undo the newer changes or reload the profile before using Undo")
            }
            await updatePlayerDisplay(draft.source.replacing(value), previouslyDisplayed: keepingDisplay ? false : displayed)
        }
        editing.editHistory.recordPlayer(
            title + " · \(player.name)", identity: player.id,
            before: .init(text: before, value: previous), after: .init(text: after, value: player.player),
            snapshot: { [weak self, weak editing] expected in
                guard let self, let editing, self.editing === editing, !closing, players.scopeID == scope, players.world == player.world, !players.busy,
                    !players.hasUnacceptedInput(for: player.id)
                else { return nil }
                guard let value = expected.value, let draft = try await players.historyDocument(for: player.id, matching: expected.text, value: value),
                    self.editing === editing, !closing, players.scopeID == scope
                else { return nil }
                return .init(text: draft.text, value: draft.typeSource)
            },
            available: { [weak self, weak editing] in
                guard let self, let editing else { return false }
                return self.editing === editing && !closing && players.scopeID == scope && players.world == player.world && !players.busy
            },
            inspection: { [weak self, weak editing] text in
                guard let self, let editing, self.editing === editing, !closing, players.scopeID == scope, players.world == player.world else {
                    throw CancellationError()
                }
                let value = try await players.worker.run { try SNBT.decode(text) }
                guard self.editing === editing, !closing, players.scopeID == scope, players.world == player.world,
                    let entity = ScenePlayerSession.makeEntity(player.replacing(value))
                else { throw CancellationError() }
                return entity
            }, selectiveChange: { try await change($0, true) }
        ) { try await change($0, false) }
        editing.updateHistoryStatus()
    }

    func updatePlayerDisplay(_ player: PlayerData, previouslyDisplayed: Bool = false) async {
        guard previouslyDisplayed || scenePlayer.displayed?.id == player.id || scenePlayer.selected?.id == player.id else { return }
        if player.dimension == dimensionID {
            showPlayer(player)
            await waitForPlayerGeometry()
        } else {
            await hidePlayer()
        }
    }

    func savePlayerData() async {
        guard let editing, let player = players.selected else { return }
        let saved = await players.save()
        guard saved, self.editing === editing, !closing, players.world == player.world,
            let current = players.players.first(where: { $0.id == player.id })
        else { return }
        if scenePlayer.displayed?.id == current.id || scenePlayer.selected?.id == current.id {
            if current.dimension == dimensionID {
                showPlayer(current)
                await waitForPlayerGeometry()
            } else {
                await hidePlayer()
            }
        }
    }

    func reloadPlayers() async { await refreshPlayers(revertingChanges: false) }

    func revertPlayerChanges() async {
        let names = players.profilesForSaveAll.map(\.name)
        guard let first = names.first else { return }
        let revision = players.revision
        let editing = editing
        let alert = NSAlert()
        if names.count == 1 {
            alert.messageText = "Revert changes for “\(first)”?"
            alert.informativeText = "Restore the saved profile and discard its unsaved edits and open input."
        } else {
            alert.messageText = "Revert player changes?"
            alert.informativeText = "Restore saved data for \(names.count) changed profiles and discard their unsaved edits and open input."
        }
        alert.addButton(withTitle: "Revert")
        alert.addButton(withTitle: "Cancel")
        guard await dialogs.response(to: alert, allowingAttachedSheet: true) == .alertFirstButtonReturn else { return }
        guard self.editing === editing, !closing, players.revision == revision else { return }
        await refreshPlayers(revertingChanges: true)
    }

    private func refreshPlayers(revertingChanges: Bool) async {
        guard !closing, editing?.busy == false, !dataWork.accepting, !players.busy else { return }
        let scope = players.scopeID
        let owners = application.documentSessions.filter { $0.players === players }
        let contexts = owners.compactMap(\.historyContext)
        for context in contexts { context.beginSourceRead() }
        defer { for context in contexts { context.endSourceRead() } }
        guard let changed = await players.refreshCatalog(revertingChanges: revertingChanges), players.scopeID == scope, !changed.isEmpty else { return }
        for owner in owners {
            if let selected = owner.scenePlayer.selected, changed.contains(selected.id), owner.entityTransform.hasPlayerPreview {
                owner.entityTransform.cancel(in: owner)
            }
            owner.editing?.editHistory.discardPlayerActions(for: changed)
            owner.editing?.updateHistoryStatus()
        }
        if !closing, let displayed = scenePlayer.displayed, changed.contains(displayed.id) {
            if let current = players.acceptedData(for: displayed.id)?.player {
                await updatePlayerDisplay(current)
            } else {
                await hidePlayer()
            }
        }
    }

}
