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

    package static func discover(recent: [String]) -> (shortcuts: [WorldShortcut], recent: [String]) {
        let manager = FileManager.default
        let found = (try? manager.contentsOfDirectory(at: minecraftSaves, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        var seen = Set<String>()
        var remembered = Set<String>()
        var paths: [String] = []
        var shortcuts: [WorldShortcut] = []
        func append(_ world: URL, keepingUnavailable: Bool) {
            guard seen.insert(world.path).inserted else { return }
            let available = manager.fileExists(atPath: world.appendingPathComponent("level.dat").path)
            guard available || keepingUnavailable else { return }
            shortcuts.append(WorldShortcut(url: world, available: available))
        }
        for path in recent {
            let world = root(URL(fileURLWithPath: path))
            guard remembered.insert(world.path).inserted else { continue }
            paths.append(world.path)
            append(world, keepingUnavailable: true)
        }
        for url in found.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            append(root(url), keepingUnavailable: false)
        }
        return (shortcuts, paths)
    }

    private static func root(_ input: URL) -> URL {
        let folder = input.lastPathComponent == "level.dat" ? input.deletingLastPathComponent() : input
        return (try? WorldDirectory(folder).profileRoot) ?? folder.standardizedFileURL
    }
}
