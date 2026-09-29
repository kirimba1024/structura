import Foundation

struct WorldShortcut: Identifiable, Sendable {
    let url: URL
    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

enum WorldLocations {
    static var minecraftSaves: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/saves",isDirectory: true) }

    static func discover(recent: [String]) -> [WorldShortcut] {
        let manager = FileManager.default
        let found = (try? manager.contentsOfDirectory(at: minecraftSaves,includingPropertiesForKeys: [.isDirectoryKey],options: .skipsHiddenFiles)) ?? []
        let candidates = recent.map { URL(fileURLWithPath: $0) }+found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var seen = Set<String>()
        return candidates.compactMap { url in
            let world = url.lastPathComponent == "level.dat" ? url.deletingLastPathComponent() : url
            guard seen.insert(world.standardizedFileURL.path).inserted,manager.fileExists(atPath: world.appendingPathComponent("level.dat").path) else { return nil }
            return WorldShortcut(url: world)
        }
    }
}
