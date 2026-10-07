import Foundation
import Observation

@Observable @MainActor final class DocumentCatalog {
    private(set) var worldShortcuts: [WorldShortcut] = []
    private(set) var legacyDrafts: [LegacyDraftItem] = []
    private(set) var preservedDrafts: [PreservedDraft] = []
    let files = WorkPool(name: "Document catalog",count: 1)
    private let worlds = LatestTask()
    private let legacy = LatestTask()
    private let preserved = LatestTask()
    private let preferences: WorkspacePreferences
    private let issues: IssueLog

    init(preferences: WorkspacePreferences,issues: IssueLog) {
        self.preferences = preferences; self.issues = issues
        refreshWorlds()
        legacy.start { [self] ticket in
            do {
                let items = try await files.run { try LegacyDraftImport.list() }
                if legacy.accepts(ticket) { legacyDrafts = items }
            } catch is CancellationError {}
            catch { if legacy.accepts(ticket) { issues.report("Unable to read legacy drafts: "+error.localizedDescription) } }
        }
    }

    func refreshWorlds() {
        let recent = preferences.recentWorlds
        worlds.start { [self] ticket in
            do {
                let items = try await files.run { WorldLocations.discover(recent: recent) }
                if worlds.accepts(ticket) { worldShortcuts = items }
            } catch is CancellationError {}
            catch { if worlds.accepts(ticket) { issues.report("Unable to read worlds: "+error.localizedDescription) } }
        }
    }

    func refreshPreserved(for draft: (any HistoryStore)?) {
        preserved.cancel()
        guard let draft else { preservedDrafts = []; return }
        preserved.start { [self] ticket in
            do {
                let catalog = try await files.runCancellable { check in try PreservedDrafts.catalog(for: draft,check: check) }
                guard preserved.accepts(ticket) else { return }
                preservedDrafts = catalog.items
                for issue in catalog.issues { issues.report("Unable to read preserved edits: "+issue.description) }
            } catch is CancellationError {}
            catch { if preserved.accepts(ticket) { issues.report("Unable to read preserved edits: "+error.localizedDescription) } }
        }
    }

    func stop() { worlds.cancel(); legacy.cancel(); preserved.cancel() }
}
