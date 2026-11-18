import Concurrency
import Foundation
import Observation
import WorldFiles

@Observable @MainActor final class DocumentCatalog {
    private(set) var worldShortcuts: [WorldShortcut] = []
    private(set) var refreshing = false
    let files = WorkPool(name: "Document catalog", count: 1)
    private let worlds = LatestTask()
    private let preferences: WorkspacePreferences
    private let issues: IssueLog

    init(preferences: WorkspacePreferences, issues: IssueLog) {
        self.preferences = preferences
        self.issues = issues
        refreshWorlds()
    }

    func refreshWorlds() {
        refreshing = true
        let recent = preferences.recentWorlds
        worlds.start { [self] ticket in
            do {
                let items = try await files.run { WorldLocations.discover(recent: recent) }
                if worlds.accepts(ticket) {
                    guard preferences.recentWorlds == recent else {
                        refreshWorlds()
                        return
                    }
                    if items.recent != recent { preferences.recentWorlds = items.recent }
                    worldShortcuts = items.shortcuts
                    refreshing = false
                }
            } catch is CancellationError {} catch {
                if worlds.accepts(ticket) {
                    refreshing = false
                    issues.report("Unable to read worlds: " + error.localizedDescription)
                }
            }
        }
    }

    func stop() { worlds.cancel() }
}
