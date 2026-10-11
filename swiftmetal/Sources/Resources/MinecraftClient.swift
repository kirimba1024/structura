import Foundation

enum MinecraftClient {
    static let preferredVersion = "1.21.1"
    static let versions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions")

    static func jar(_ version: String,in directory: URL = versions) -> URL {
        directory.appendingPathComponent(version).appendingPathComponent(version+".jar")
    }

    static func automatic(in directory: URL = versions) -> URL? {
        let exact = jar(preferredVersion,in: directory)
        return FileManager.default.fileExists(atPath: exact.path) ? exact : nil
    }

    static func version(of jar: URL) -> String { jar.deletingPathExtension().lastPathComponent }

    static let missing = "Minecraft Java \(preferredVersion) resources were not found. Install that version or choose its client JAR in Resources → Choose Minecraft client…"
}
