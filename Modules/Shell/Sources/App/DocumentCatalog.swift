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
    private let savesDirectory: URL
    @ObservationIgnored private var discoveredWorlds: [WorldShortcut] = []

    init(preferences: WorkspacePreferences, issues: IssueLog, savesDirectory: URL = WorldLocations.minecraftSaves) {
        self.preferences = preferences
        self.issues = issues
        self.savesDirectory = savesDirectory
        refreshWorlds()
    }

    func refreshWorlds() {
        refreshing = true
        let recent = preferences.recentWorlds
        let savesDirectory = savesDirectory
        worlds.start { [self] ticket in
            do {
                let items = try await files.run { WorldLocations.discover(recent: recent, in: savesDirectory) }
                if worlds.accepts(ticket) {
                    guard preferences.recentWorlds == recent else {
                        refreshWorlds()
                        return
                    }
                    let paths = items.recent.map(\.id)
                    if paths != recent { preferences.recentWorlds = paths }
                    switch items.discovered {
                    case .success(let found): discoveredWorlds = found
                    case .failure(let error): issues.report("Unable to read worlds: " + error.localizedDescription)
                    }
                    let remembered = Set(paths)
                    worldShortcuts = items.recent + discoveredWorlds.filter { !remembered.contains($0.id) }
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
