import Foundation

enum MinecraftClient {
    static let preferredVersion = "1.21.1"
    static let versions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions")

    static func jar(_ version: String,in directory: URL = versions) -> URL {
        directory.appendingPathComponent(version).appendingPathComponent(version+".jar")
    }

    static func automatic(in directory: URL = versions) -> URL? {
        let exact = jar(preferredVersion,in: directory)
        if FileManager.default.fileExists(atPath: exact.path) { return exact }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let releases = names.compactMap { name -> (String,[Int])? in
            let parts = name.split(separator: ".").map { Int($0) }
            guard parts.count >= 2,parts.allSatisfy({ $0 != nil }),FileManager.default.fileExists(atPath: jar(name,in: directory).path) else { return nil }
            return (name,parts.map { $0! })
        }
        let sameLine = releases.filter { $0.1.starts(with: [1,21]) }
        let best = (sameLine.isEmpty ? releases : sameLine).max { $0.1.lexicographicallyPrecedes($1.1) }
        return best.map { jar($0.0,in: directory) }
    }

    static func version(of jar: URL) -> String { jar.deletingPathExtension().lastPathComponent }

    static let missing = "Minecraft Java textures were not found. Install Minecraft Java \(preferredVersion) or choose a client in Resources → Choose Minecraft client…"
}
