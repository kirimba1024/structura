import Editing
import Formats
import WorldModel
import Foundation
import AppKit

extension DocumentSession {
    func recordPlayerChange(player: PlayerData,before: String,after: String,editing: EditingSession) {
        editing.editHistory.recordPlayer("Move player · \(player.name)",identity: player.id,before: before,after: after,snapshot: { [weak self,weak editing] in
            guard let self,let editing,self.editing === editing,!closing,players.world == player.world,!players.busy else { return nil }
            return players.draftText(for: player.id)
        }) { [weak self,weak editing] forward in
            guard let self,let editing,self.editing === editing,!closing,players.world == player.world,!players.busy else {
                throw WorldError.invalid("This player's document is no longer active")
            }
            let expected = forward ? before : after,updated = forward ? after : before
            let value = try await players.worker.run { try SNBT.decode(updated) }
            guard self.editing === editing,!closing,players.world == player.world,!Task.isCancelled else { throw CancellationError() }
            guard players.replaceDraft(player.id,expected: expected,text: updated) else {
                throw WorldError.invalid("The player draft changed after this move; keep or reload those changes before using Undo")
            }
            if scenePlayer.displayed?.id == player.id {
                showPlayer(player.replacing(value))
                await waitForPlayerGeometry()
            }
        }
        editing.updateHistoryStatus()
    }

    func savePlayerData() async {
        guard let editing,let player = players.selected else { return }
        let saved = await players.save()
        guard saved,self.editing === editing,!closing,players.world == player.world,
              let current = players.players.first(where: { $0.id == player.id }) else { return }
        if scenePlayer.displayed?.id == current.id || scenePlayer.selected?.id == current.id {
            if current.dimension == dimensionID { showPlayer(current); await waitForPlayerGeometry() }
            else { scenePlayer.reset(); try? await renderer?.setSceneObjects(nil) }
        }
    }

    func reloadPlayersDiscardingDrafts() async {
        let revision = players.revision,editing = editing
        if players.hasUnsavedChanges {
            let alert = NSAlert()
            alert.messageText = "Discard all player drafts?"
            alert.informativeText = "Reload will discard unsaved changes for \(players.dirtyCount) players. Saved files will be read again."
            alert.addButton(withTitle: "Discard and reload"); alert.addButton(withTitle: "Cancel")
            guard await dialogs.response(to: alert) == .alertFirstButtonReturn else { return }
        }
        guard self.editing === editing,!closing,players.revision == revision else { return }
        let loaded = await players.reload(discardingDrafts: true)
        guard loaded,self.editing === editing,!closing else { return }
        if !players.hasUnsavedChanges { editing?.editHistory.discardPlayerActions(); editing?.updateHistoryStatus() }
        if let displayed = scenePlayer.displayed,let current = players.players.first(where: { $0.id == displayed.id }),!players.hasUnsavedChanges {
            showPlayer(current); await waitForPlayerGeometry()
        }
    }
}
