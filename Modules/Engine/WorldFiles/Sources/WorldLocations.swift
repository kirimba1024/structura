import Foundation

package struct WorldShortcut: Identifiable, Sendable {
    package let url: URL
    package let available: Bool
    package var id: String { url.path }
    package var name: String { url.lastPathComponent }
    package init(url: URL, available: Bool = true) {
        self.url = url
        self.available = available
    }
}

package enum WorldLocations {
    package static var minecraftSaves: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/saves", isDirectory: true)
    }

    package static func discover(recent: [String]) -> [WorldShortcut] {
        let manager = FileManager.default
        let found = (try? manager.contentsOfDirectory(at: minecraftSaves, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        let candidates =
            recent.map { URL(fileURLWithPath: $0) } + found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var seen = Set<String>()
        let remembered = Set(recent.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        return candidates.compactMap { url in
            let world = url.lastPathComponent == "level.dat" ? url.deletingLastPathComponent() : url
            guard seen.insert(world.standardizedFileURL.path).inserted else { return nil }
            let available = manager.fileExists(atPath: world.appendingPathComponent("level.dat").path)
            guard available || remembered.contains(url.standardizedFileURL.path) else { return nil }
            return WorldShortcut(url: world, available: available)
        }
    }
}
