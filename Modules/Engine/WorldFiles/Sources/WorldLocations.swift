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

    package static func discover(
        recent: [String], in savesDirectory: URL = minecraftSaves
    ) -> (recent: [WorldShortcut], discovered: Result<[WorldShortcut], any Error>) {
        let remembered = shortcuts(recent.map { URL(fileURLWithPath: $0) }, keepingUnavailable: true)
        let discovered = Result {
            let worlds = try entries(in: savesDirectory)
            return shortcuts(
                worlds.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending },
                keepingUnavailable: false)
        }
        return (remembered, discovered)
    }

    private static func shortcuts(_ urls: [URL], keepingUnavailable: Bool) -> [WorldShortcut] {
        var seen = Set<String>()
        return urls.compactMap { url in
            let world = root(url)
            guard seen.insert(world.path).inserted else { return nil }
            let available = FileManager.default.fileExists(atPath: world.appendingPathComponent("level.dat").path)
            return available || keepingUnavailable ? WorldShortcut(url: world, available: available) : nil
        }
    }

    private static func entries(in directory: URL) throws -> [URL] {
        let manager = FileManager.default
        do {
            return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
        } catch let error as CocoaError where isMissing(error) {
            do { _ = try manager.attributesOfItem(atPath: directory.path) } catch let lookup as CocoaError where isMissing(lookup) { return [] }
            throw error
        }
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        guard error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile else { return false }
        guard let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError, cause.domain == NSPOSIXErrorDomain else { return true }
        return cause.code == Int(POSIXErrorCode.ENOENT.rawValue)
    }

    private static func root(_ input: URL) -> URL {
        let folder = input.lastPathComponent == "level.dat" ? input.deletingLastPathComponent() : input
        return (try? WorldDirectory(folder).profileRoot) ?? folder.standardizedFileURL
    }
}
