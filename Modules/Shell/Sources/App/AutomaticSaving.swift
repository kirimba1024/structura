import Editing
import Foundation

extension DocumentSession {
    func scheduleAutomaticSave() {
        guard application.automaticallySavesEdits,let editing,!editing.isNewStructure,editing.statusModel.isDirty else { return }
        automaticSave?.cancel()
        automaticSave = Task { [weak self,weak editing] in
            guard let self,let editing else { return }
            await editing.waitForAction()
            await editing.waitForAcceptedWrites()
            guard !Task.isCancelled,!closing,self.editing === editing,!editing.isNewStructure,
                  editing.statusModel.isDirty,editing.canSaveToSource else { return }
            editing.saveAutomatically()
            await editing.waitForAcceptedWrites()
        }
    }

    func saveAcceptedPlayer(_ id: String,in editing: EditingSession) async {
        guard application.automaticallySavesEdits,self.editing === editing,!closing,!players.hasPendingInput(for: id) else { return }
        let saved = await players.save(id)
        guard self.editing === editing,!closing,!saved else { return }
        if !Task.isCancelled { issues.report(players.status) }
    }

    func waitForAutomaticSaving() async { await automaticSave?.value }
}
